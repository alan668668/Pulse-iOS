import Foundation

struct WiFiDevice: Identifiable {
    struct Advertisement {
        let name: String
        let service: String
        let host: String
        let addresses: [String]
    }

    let id: String
    let name: String
    let addresses: [String]
    let services: [String]

    // Bonjour publishes services, so count their target hosts, not service instances.
    static func group(_ ads: [Advertisement], excluding local: Set<String>) -> [WiFiDevice] {
        let hosts = Dictionary(grouping: ads) {
            $0.host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        }
        return hosts.compactMap { host, entries -> WiFiDevice? in
            let addresses = Set(entries.flatMap(\.addresses))
            guard !host.isEmpty, addresses.isDisjoint(with: local) else { return nil }
            let names = entries.filter { $0.service != "_raop._tcp" }.map(\.name).sorted()
            return WiFiDevice(id: host, name: names.first ?? host,
                              addresses: addresses.sorted(),
                              services: Set(entries.map(\.service)).sorted())
        }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }
}

#if !IMPORT_TESTS
import SwiftUI
import Network
import Darwin

// NWBrowser and NetService delegate callbacks are scheduled on the main thread.
private final class WiFiDiscovery: NSObject, ObservableObject, NetServiceDelegate {
    @Published private(set) var connected: Bool?
    @Published private(set) var devices: [WiFiDevice] = []
    @Published private(set) var local: Set<String> = []
    @Published private(set) var warning: String?
    @Published private(set) var denied = false

    private var monitor: NWPathMonitor?
    private var browsers: [String: NWBrowser] = [:]
    private var resolvers: [NWEndpoint: NetService] = [:]
    private var records: [NWEndpoint: WiFiDevice.Advertisement] = [:]
    private var problems: [String: Bool] = [:]

    func start() {
        stop()
        let pathMonitor = NWPathMonitor(requiredInterfaceType: .wifi)
        monitor = pathMonitor
        pathMonitor.pathUpdateHandler = { [weak self, weak pathMonitor] path in
            DispatchQueue.main.async {
                guard let self, let pathMonitor, self.monitor === pathMonitor else { return }
                self.reset()
                guard path.status == .satisfied,
                      let wifi = path.availableInterfaces.first(where: { $0.type == .wifi }) else {
                    self.connected = false
                    return
                }
                self.connected = true
                self.local = Self.addresses(on: wifi.name)
                self.browse(wifi)
            }
        }
        pathMonitor.start(queue: .main)
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
        connected = nil
        reset()
    }

    private func reset() {
        for browser in browsers.values { browser.cancel() }
        browsers.removeAll()
        for service in resolvers.values { service.delegate = nil; service.stop() }
        resolvers.removeAll()
        records.removeAll()
        problems.removeAll()
        warning = nil
        denied = false
        devices = []
        local = []
    }

    private func browse(_ wifi: NWInterface) {
        guard let types = Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String],
              !types.isEmpty else { warning = "缺少 Bonjour 服务配置。"; return }
        for type in types {
            let parameters = NWParameters()
            parameters.requiredInterface = wifi
            let browser = NWBrowser(for: .bonjour(type: type, domain: "local."), using: parameters)
            browsers[type] = browser
            browser.stateUpdateHandler = { [weak self, weak browser] state in
                guard let self, let browser, self.browsers[type] === browser else { return }
                switch state {
                case .waiting(let error), .failed(let error):
                    // kDNSServiceErr_PolicyDenied
                    if case .dns(-65570) = error { self.problems[type] = true }
                    else { self.problems[type] = false }
                    self.replace(type, with: [])
                case .ready:
                    self.problems[type] = nil
                default: return
                }
                self.denied = self.problems.values.contains(true)
                self.warning = self.denied ? "请在系统设置中允许「网络探测」访问本地网络。" :
                    (self.problems.isEmpty ? nil : "部分服务暂时不可用，请稍后刷新。")
            }
            browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
                guard let self, let browser, self.browsers[type] === browser else { return }
                self.replace(type, with: Set(results.map(\.endpoint)))
            }
            browser.start(queue: .main)
        }
    }

    private func replace(_ type: String, with endpoints: Set<NWEndpoint>) {
        for key in Array(resolvers.keys) where !endpoints.contains(key) {
            guard case let .service(_, kind, _, _) = key,
                  kind.trimmingCharacters(in: CharacterSet(charactersIn: ".")) == type else { continue }
            let old = resolvers.removeValue(forKey: key)
            old?.delegate = nil
            old?.stop()
            records[key] = nil
        }
        for key in endpoints where resolvers[key] == nil {
            guard case let .service(name, _, domain, _) = key else { continue }
            let service = NetService(domain: domain, type: type + ".", name: name)
            resolvers[key] = service
            service.delegate = self
            service.resolve(withTimeout: 6)
        }
        updateDevices()
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let key = resolvers.first(where: { $0.value === sender })?.key,
              let host = sender.hostName else { return }
        let addresses = (sender.addresses ?? []).compactMap { data -> String? in
            data.withUnsafeBytes { raw -> String? in
                guard raw.count >= MemoryLayout<sockaddr>.size, let base = raw.baseAddress else { return nil }
                let address = base.assumingMemoryBound(to: sockaddr.self)
                guard Int(address.pointee.sa_len) <= raw.count else { return nil }
                return Self.numeric(address)
            }
        }
        let type = sender.type.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        records[key] = .init(name: sender.name, service: type,
                             host: host, addresses: addresses)
        updateDevices()
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        guard let key = resolvers.first(where: { $0.value === sender })?.key else { return }
        resolvers[key] = nil
        records[key] = nil
        updateDevices()
        sender.delegate = nil
        sender.stop()
    }

    private func updateDevices() {
        devices = WiFiDevice.group(Array(records.values), excluding: local)
    }

    private static func numeric(_ address: UnsafePointer<sockaddr>) -> String? {
        guard [AF_INET, AF_INET6].contains(Int32(address.pointee.sa_family)) else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer,
                          socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return String(cString: buffer).components(separatedBy: "%")[0]
    }

    private static func addresses(on name: String) -> Set<String> {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(first) }
        var result = Set<String>()
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let info = item.pointee
            if String(cString: info.ifa_name) == name, let addr = info.ifa_addr,
               let ip = numeric(UnsafePointer(addr)) { result.insert(ip) }
        }
        return result
    }
}

struct WiFiDevices: View {
    @StateObject private var discovery = WiFiDiscovery()
    @State private var visible = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    private static let labels = [
        "_airplay._tcp": "AirPlay", "_raop._tcp": "音频", "_googlecast._tcp": "Google Cast",
        "_ipp._tcp": "打印", "_ipps._tcp": "加密打印", "_smb._tcp": "文件共享",
        "_hap._tcp": "HomeKit", "_http._tcp": "HTTP", "_https._tcp": "HTTPS",
        "_companion-link._tcp": "Apple 互联"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Glyph(symbol: "wifi", color: .pulseBlue)
                VStack(alignment: .leading, spacing: 4) {
                    if discovery.connected == true {
                        Text(discovery.denied ? "需要本地网络权限" : "已发现 \(discovery.devices.count) 台其他设备")
                            .font(.headline)
                        if let ip = discovery.local.sorted().first(where: { !$0.contains(":") }) {
                            Text("本机 \(ip)").font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(discovery.connected == nil ? "正在检查 Wi-Fi…" : "请先连接 Wi-Fi").font(.headline)
                    }
                }
                Spacer()
                Button { discovery.start() } label: { Image(systemName: "arrow.clockwise").pulseCircle() }
                    .accessibilityLabel("刷新设备")
            }
            if let warning = discovery.warning {
                Text(warning).font(.subheadline).foregroundStyle(.orange)
                if discovery.denied {
                    Button("打开设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            } else if discovery.connected == true && discovery.devices.isEmpty {
                Text("正在监听 Bonjour 广播，暂未发现可识别设备。").font(.subheadline)
            }
            Text("按 Bonjour 主机名合并，可能包含有线设备。休眠、隔离或未广播的设备可能不可见。完整 Wi-Fi 连接数请查看路由器。")
                .font(.footnote).foregroundStyle(.secondary)
        }.panel()
        .onAppear {
            visible = true
            if phase == .active { discovery.start() }
        }
        .onDisappear {
            visible = false
            discovery.stop()
        }
        .onChange(of: phase) { _, value in
            if value == .active && visible { discovery.start() }
            else if value == .background { discovery.stop() }
        }

        if !discovery.devices.isEmpty {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(discovery.devices) { device in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(device.name).font(.headline)
                        Text(device.services.map { Self.labels[$0] ?? $0 }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(Color.pulseBlue)
                        Text(([device.id] + device.addresses).joined(separator: "\n"))
                            .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }.frame(maxWidth: .infinity, alignment: .leading).panel()
                }
            }
        }
    }
}
#endif
