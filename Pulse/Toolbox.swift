import SwiftUI

enum Tool: String, CaseIterable, Identifiable {
    case speed = "网络测速", ping = "Ping 测试", trace = "路由追踪"
    case tcp = "TCP 测试", dns = "DNS 查询", nat = "NAT 检测"
    case ip = "IP 查询", quality = "IP 纯净度", leak = "DNS 泄漏"
    case ipv6 = "IPv6 检测", exit = "出口对比", rtc = "WebRTC"
    case ai = "AI 服务", media = "流媒体", bili = "B 站港澳台"
    case region = "全球延迟", web = "网站检测", load = "负载延迟"
    case wifi = "Wi-Fi 设备", dnsLog = "DNS 日志"

    var id: String { rawValue }
    var icon: (String, Color) {
        switch self {
        case .speed: return ("speedometer", .pulseBlue)
        case .ping: return ("waveform.path.ecg", .pulseGreen)
        case .trace: return ("point.topleft.down.to.point.bottomright.curvepath", .purple)
        case .tcp: return ("cable.connector", .cyan)
        case .dns: return ("globe", .orange)
        case .nat: return ("network", .blue)
        case .ip: return ("mappin.and.ellipse", .pink)
        case .quality: return ("checkmark.shield", .pulseGreen)
        case .leak: return ("drop", .pulseBlue)
        case .ipv6: return ("globe.asia.australia", .purple)
        case .exit: return ("arrow.left.arrow.right", .orange)
        case .rtc: return ("antenna.radiowaves.left.and.right", .cyan)
        case .ai: return ("sparkles", .purple)
        case .media: return ("play", .red)
        case .bili: return ("play.tv", .cyan)
        case .region: return ("globe.europe.africa", .pulseBlue)
        case .web: return ("safari", .pulseGreen)
        case .load: return ("chart.line.uptrend.xyaxis", .orange)
        case .wifi: return ("wifi", .pulseBlue)
        case .dnsLog: return ("doc.text.magnifyingglass", .pulseGreen)
        }
    }
}

struct Toolbox: View {
    @Environment(\.pulseWide) private var wide
    @Environment(\.dynamicTypeSize) private var type
    @State private var searching = false
    @State private var query = ""
    let open: (Tool) -> Void

    var body: some View {
        PulsePage {
            HStack {
                Text("工具").font(.largeTitle.bold())
                Spacer()
                Button {
                    searching.toggle()
                    query = ""
                } label: { Image(systemName: searching ? "xmark" : "magnifyingglass").pulseCircle() }
                    .accessibilityLabel(searching ? "关闭搜索" : "搜索工具")
            }
            if searching {
                TextField("搜索工具", text: $query).textFieldStyle(.roundedBorder)
                if !Tool.allCases.contains(where: matches) { Text("没有匹配的工具").foregroundStyle(.secondary) }
            }
            group("局域网", [.wifi, .dnsLog])
            group("网络检测", [.speed, .ping, .trace, .tcp, .dns, .nat])
            group("IP 与隐私", [.ip, .quality, .leak, .ipv6, .exit, .rtc])
            group("服务检测", [.ai, .media, .bili, .region, .web, .load])
        }
    }

    private func matches(_ tool: Tool) -> Bool {
        let aliases: [Tool: String] = [.wifi: "wifi 局域网 连接设备", .dnsLog: "查询记录 域名 日志导入"]
        return query.isEmpty || tool.rawValue.localizedCaseInsensitiveContains(query)
            || aliases[tool]?.localizedCaseInsensitiveContains(query) == true
    }

    @ViewBuilder private func group(_ title: String, _ items: [Tool]) -> some View {
        let tools = items.filter(matches)
        if !tools.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.headline)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: wide ? 6 : (type.isAccessibilitySize ? 2 : 3)), spacing: 16) {
                    ForEach(tools) { tool in
                        Button { open(tool) } label: {
                            VStack(spacing: 6) {
                                Glyph(symbol: tool.icon.0, color: tool.icon.1)
                                Text(tool.rawValue).font(.subheadline).minimumScaleFactor(0.78)
                            }.frame(maxWidth: .infinity).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.panel()
            }
        }
    }
}

struct ToolDetail: View {
    let tool: Tool
    @ObservedObject var speed: Monitor
    @ObservedObject var path: Monitor
    @EnvironmentObject private var lab: Lab
    @State private var size = 8

    var body: some View {
        Group {
            switch tool {
            case .ping, .web, .tcp:
                Dashboard(model: speed).disabled(path.running)
            case .trace:
                Dashboard(model: path).disabled(speed.running)
            case .dnsLog:
                DNSLogView()
            default:
                PulsePage(readingWidth: true) { detail }
            }
        }.navigationTitle(tool.rawValue).navigationBarTitleDisplayMode(.inline)
    }
    @ViewBuilder private var detail: some View {
        switch tool {
        case .speed, .load:
            Bandwidth(size: $size, blocked: speed.running || path.running)
        case .ai, .media:
            PlatformCard(initial: tool == .ai ? 0 : 1)
        case .bili:
            BiliCard()
        case .dns:
            DNSCard()
            TimingCard()
        case .leak:
            DNSCard()
            ExitCard()
        case .exit:
            ExitCard()
        case .rtc:
            VStack(alignment: .leading, spacing: 12) {
                Text("将在浏览器打开第三方检测站，站点可见浏览器的网络信息和出口地址。")
                Link("在浏览器检查 WebRTC 暴露 ↗", destination: URL(string: "https://browserleaks.com/webrtc")!)
            }.panel()
        case .ip, .ipv6:
            VStack(alignment: .leading, spacing: 12) {
                Text("向 ipify、icanhazip 和 ipwho.is 查询出口。不同请求可能经过不同代理，IPv6 无响应不代表设备不支持 IPv6。")
                    .font(.footnote).foregroundStyle(.secondary)
                Run("出口地址查询", "globe") { await lab.lookupAddresses() }
                Rows(rows: lab.addresses.sorted { a, b in
                    tool == .ipv6 && a.id == "IPv6" && b.id != "IPv6"
                })
            }.panel()
        case .quality: QualityCard()
        case .nat: NATCard()
        case .region: RegionCard()
        case .wifi: WiFiDevices()
        case .ping, .web, .tcp, .trace, .dnsLog: EmptyView()
        }
    }
}
