import SwiftUI
import Network

enum Mode: String, CaseIterable {
    case web = "网页响应"
    case tcp = "节点 TCP"
    case ping = "Ping"
    case path = "路由跟踪"

    var note: String {
        switch self {
        case .web: return "通过系统网络发送 HTTPS HEAD 请求。包含连接、加密握手和网站响应时间，是否走代理取决于分流规则。"
        case .tcp: return "填写节点域名或 IP 和端口。测量建立 TCP 连接的耗时，可能包含解析时间，不验证代理账号或转发能力。"
        case .ping: return "ICMP IPv4 回显。无回复可能是网络丢包或设备过滤。长测试请保持前台运行。"
        case .path: return "使用 IPv4 ICMP 逐跳探测。代理、VPN 和防火墙可能隐藏部分或全部路径，未响应不代表断网。"
        }
    }
}

struct Sample: Identifiable {
    let id: Int
    let ms: Double?
    let detail: String
}

func millis(_ value: Double?) -> String {
    guard let value else { return "—" }
    return String(format: "%.1f", value)
}

@MainActor
final class Monitor: ObservableObject {
    @Published var mode = Mode.web
    @Published var host = "www.apple.com" {
        didSet {
            if mode == .path && !running && oldValue != host && routeIP != nil {
                routeIP = nil
                refreshRoute()
            }
        }
    }
    @Published var port = "443"
    @Published var count = 10
    @Published var geo = false
    @Published var routeState = RouteSnapshot(reference:nil,destination:nil,scopedTunnel:false)
    @Published var routeNote = ""
    private var routeIP:String?
    private var initialRoute:RouteSnapshot?
    private var initialNetwork:String?
    private var probeActive = false

    func refreshRoute() {
        guard mode == .path else { return }
        let snapshot = RouteSnapshot.current(target:routeIP)
        if snapshot != routeState { routeState = snapshot }
        guard probeActive, let initialRoute, running else { return }
        if snapshot != initialRoute || network != initialNetwork {
            routeNote = "探测期间网络或隧道发生变化，已中止。请在连接稳定后重测。"
            probeActive = false
            stop()
            status = "路由已变化"
        }
    }
    @Published var network = "检测中"
    @Published var status = ""
    @Published var samples: [Sample] = []
    @Published var hops: [Hop] = []
    @Published var target = ""
    @Published var running = false
    private var job: Task<Void, Never>?
    private var generation = UUID()
    private let monitor = NWPathMonitor()

    init(_ mode: Mode = .web) {
        self.mode = mode
        monitor.pathUpdateHandler = { [weak self] path in
            let type = path.status != .satisfied ? "离线" :
                path.usesInterfaceType(.wifi) ? "Wi-Fi" :
                path.usesInterfaceType(.cellular) ? "蜂窝网络" : "其他网络"
            Task { @MainActor in
                self?.network = type
                self?.refreshRoute()
            }
        }
        monitor.start(queue: DispatchQueue(label: "pulse.path"))
    }
    deinit { monitor.cancel() }

    var times: [Double] { samples.compactMap(\.ms) }
    var mean: Double? { times.isEmpty ? nil : times.reduce(0,+) / Double(times.count) }
    var jitter: Double? {
        let diffs = zip(samples,samples.dropFirst()).compactMap { a,b -> Double? in
            guard let x = a.ms, let y = b.ms else { return nil }
            return abs(x-y)
        }
        return diffs.isEmpty ? nil : diffs.reduce(0,+) / Double(diffs.count)
    }
    var failed: String {
        samples.isEmpty ? "—" : String(format: "%.0f%%", 100 * Double(samples.count-times.count) / Double(samples.count))
    }
    var report: String {
        var lines = [target, status]
        if mode == .path {
            if let initialRoute { lines.append(initialRoute.title + " · " + initialRoute.detail) }
            if !routeNote.isEmpty { lines.append(routeNote) }
            lines += hops.map { h in
                let network=Insights.carrier(h.place?.connection?.asn) ?? h.place?.operatorName ?? ""
                return "#\(h.id) \(h.ip) \(h.label) \(h.kind == 0 ? "*" : millis(h.ms) + " ms") \(network)"
            }
        } else {
            lines.append("平均 \(millis(mean)) ms · 抖动 \(millis(jitter)) ms · 失败率 \(failed)")
            lines += samples.map { "#\($0.id) \(millis($0.ms)) ms  \($0.detail)" }
        }
        return lines.joined(separator: "\n")
    }

    func reset() {
        stop()
        routeIP = nil
        initialRoute = nil
        initialNetwork = nil
        routeNote = ""
        refreshRoute()
        samples = []
        hops = []
        status = ""
        target = ""
    }
    func stop() {
        probeActive = false
        generation = UUID()
        job?.cancel()
        job = nil
        running = false
        status = "已停止"
    }

    func start() {
        reset()
        let address = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, address.utf8.count <= 253,
              address.allSatisfy({ $0.isLetter || $0.isNumber || ".-:".contains($0) }),
              !address.contains(":") || IPv6Address(address) != nil else {
            status = "请输入域名或 IP，无需协议、路径和端口"
            return
        }
        guard let number = UInt16(mode == .tcp ? port : "443"), number > 0 else {
            status = "端口范围为 1 至 65535"
            return
        }
        let name = address.contains(":") ? "[\(address)]" : address
        target = "\(mode.rawValue) · \(name)" + (mode == .tcp ? ":\(number)" : "") + " · \(network)"
        let id = generation
        running = true
        job = Task {
            if mode == .path {
                await route(address)
            } else {
                await measure(address, number, name)
            }
            if generation == id { running = false; job = nil }
        }
    }

    private func measure(_ address: String, _ number: UInt16, _ name: String) async {
        let token = UInt16.random(in:1...65535)
        var ip: String?
        if mode == .ping {
            ip = await Probe.lookup(address)
            if Task.isCancelled { return }
            guard ip != nil else { status = "没有 IPv4 地址"; return }
        }
        if Task.isCancelled { return }
        for index in 1...count {
            if Task.isCancelled { return }
            status = "正在测试  \(index) / \(count)"
            do {
                let result: (Double, String)
                if let ip {
                    let hop = await Probe.trace(ip,ttl:64,token:token &+ UInt16(index))
                    guard hop.kind == 2 else { throw URLError(hop.kind == 0 ? .timedOut : .cannotConnectToHost) }
                    result = (hop.ms,ip)
                } else if mode == .tcp {
                    result = (try await TCPCheck().run(address, number), "已连接")
                } else {
                    guard let url = URL(string: "https://\(name)/") else { throw URLError(.badURL) }
                    result = try await Probe.web(url)
                }
                if Task.isCancelled { return }
                samples.append(Sample(id: index, ms: result.0, detail: result.1))
            } catch {
                if Task.isCancelled { return }
                samples.append(Sample(id: index, ms: nil, detail: error.localizedDescription))
            }
            if index < count { try? await Task.sleep(nanoseconds: 500_000_000) }
        }
        if !Task.isCancelled { status = "已完成 · 收到 \(times.count) / \(count) 次响应" }
    }

    private func route(_ address: String) async {
        if Task.isCancelled { return }
        status = "正在解析 IPv4 地址…"
        let resolved = await Probe.lookup(address)
        if Task.isCancelled { return }
        guard let ip = resolved else { status = "无法解析 IPv4 地址，请检查网络或换一个目标"; return }
        routeIP = ip
        refreshRoute()
        initialRoute = routeState
        initialNetwork = network
        probeActive = true
        defer { if !Task.isCancelled { probeActive = false } }
        target += " · \(ip)"
        let token = UInt16.random(in: 1...65535)
        var outcome = "已探测 30 跳，未确认到达"
        for ttl in 1...30 {
            status = "正在探测第 \(ttl) 跳"
            let hop = await Probe.trace(ip, ttl: ttl, token: token)
            if Task.isCancelled { return }
            refreshRoute()
            if Task.isCancelled { return }
            if hop.kind < 0 { outcome = "无法进行 ICMP 探测，请检查网络和权限"; break }
            hops.append(hop)
            if hop.kind == 2 { outcome = "已到达目标 · \(ttl) 跳"; break }
            if hop.kind == 3 { outcome = "第 \(ttl) 跳报告目标不可达"; break }
        }
        probeActive = false
        if geo {
            var seen = Set<String>()
            for hop in hops where hop.publicIP && seen.insert(hop.ip).inserted {
                status = "正在查询第 \(hop.id) 跳的地区…"
                let place = await Probe.locate(hop.ip)
                if Task.isCancelled { return }
                for i in hops.indices where hops[i].ip == hop.ip { hops[i].place = place }
            }
            if !seen.isEmpty && !hops.contains(where: { $0.place != nil }) {
                outcome += " · 地区查询失败"
            }
        }
        status = outcome
    }
}
