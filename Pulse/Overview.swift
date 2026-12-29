import SwiftUI

extension Color {
    static let pulseBlue = Color(red: 0.08, green: 0.36, blue: 0.95)
    static let pulseGreen = Color(red: 0, green: 0.53, blue: 0.42)
}

private struct PulseWideKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var pulseWide: Bool {
        get { self[PulseWideKey.self] }
        set { self[PulseWideKey.self] = newValue }
    }
}

// Keep both subtrees alive when a window is resized or the iPad rotates.
struct PulseColumns<Primary: View, Secondary: View>: View {
    @Environment(\.pulseWide) private var wide
    @ViewBuilder var primary: () -> Primary
    @ViewBuilder var secondary: () -> Secondary

    var body: some View {
        let layout = wide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 22))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        layout {
            VStack(alignment: .leading, spacing: 16) { primary() }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 16) { secondary() }
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

struct PulsePage<Content: View>: View {
    @Environment(\.pulseWide) private var wide
    var readingWidth: Bool = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content() }
                .padding(.horizontal, wide ? 24 : 18).padding(.vertical, wide ? 22 : 12)
                .frame(maxWidth: wide ? (readingWidth ? 820 : 1200) : 690, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(LinearGradient(colors: [Color.pulseBlue.opacity(0.10), .clear],
                                   startPoint: .top, endPoint: .center)
            .background(Color(uiColor: .systemGroupedBackground)).ignoresSafeArea())
    }
}

struct Glyph: View {
    let symbol: String
    let color: Color
    var body: some View {
        Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
            .foregroundStyle(color).frame(width: 43, height: 43)
            .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: 15))
            .accessibilityHidden(true)
    }
}

extension View {
    func pulseCircle() -> some View {
        font(.system(size: 19, weight: .medium)).foregroundStyle(Color.primary)
            .frame(width: 44, height: 44)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
    }
}

struct Home: View {
    @Environment(\.pulseWide) private var wide
    @EnvironmentObject private var lab: Lab
    @Environment(\.busyTesting) private var busy
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage("pulse.animate") private var animate = true
    @AppStorage("pulse.mask") private var mask = true
    @State private var settings = false
    @State private var revealed = false
    @Environment(\.scenePhase) private var scene
    let network: String
    let open: (Tool) -> Void
    @Binding var page: Int

    var body: some View {
        PulsePage {
            HStack {
                Image(systemName: "waveform.path.ecg").font(.title3.bold())
                    .foregroundStyle(.white).frame(width: 35, height: 35)
                    .background(Color.pulseBlue.gradient, in: RoundedRectangle(cornerRadius: 11))
                Text("Pulse").font(.largeTitle.bold()).minimumScaleFactor(0.72)
                Spacer()
                if network == "Wi-Fi" {
                    Button { open(.wifi) } label: {
                        Label("Wi-Fi", systemImage: "wifi").font(.caption.bold())
                    }.accessibilityLabel("查看 Wi-Fi 设备")
                } else {
                    Text(network).font(.caption).foregroundStyle(.secondary)
                }
                Button { settings = true } label: { Image(systemName: "gearshape").pulseCircle() }
                    .accessibilityLabel("设置")
            }
            PulseColumns {
                hero
                Button { lab.run("网络体检") { await lab.check() } } label: {
                    Label(lab.taskName == "网络体检" ? lab.step : "一键网络体检", systemImage: "viewfinder")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 15)
                        .foregroundStyle(.white).background(Color.pulseBlue.gradient, in: RoundedRectangle(cornerRadius: 19))
                }.disabled(lab.active || busy).opacity(lab.active || busy ? 0.6 : 1)
                Text("体检会访问 IP 查询服务、Apple、服务列表及 B 站。带宽和 Ping 需单独测试。")
                    .font(.caption).foregroundStyle(.secondary)
                if wide && lab.score != nil {
                    CheckSummary().panel()
                }
            } secondary: {
                Text("常用功能").font(.headline)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: type.isAccessibilitySize ? 1 : 2), spacing: 10) {
                    shortcut("IP 质量", "checkmark.shield", .pulseBlue) { open(.quality) }
                    shortcut("网络测速", "speedometer", .pulseGreen) { open(.speed) }
                    shortcut("节点检测", "point.3.connected.trianglepath.dotted", .purple) { page = 1 }
                    shortcut("泄漏检测", "eye", .orange) { open(.leak) }
                }
                section("服务可用性") { open(.ai) }
                services
                section("最近检测") { page = 3 }
                if let latest = lab.history.first {
                    Button { page = 3 } label: { ReportRow(entry: latest).panel() }.buttonStyle(.plain)
                } else {
                    Text("完成检测后，这里会显示最近的报告。").font(.subheadline).foregroundStyle(.secondary)
                }
                if !wide && lab.score != nil {
                    DisclosureGroup("体检详情与评分依据") { CheckSummary() }.panel()
                }
            }
        }
        .onChange(of: scene) { _, phase in if phase != .active { revealed = false } }
        .onDisappear { revealed = false }
        .onChange(of: mask) { _, _ in revealed = false }
        .onChange(of: displayIP) { _, _ in revealed = false }
        .sheet(isPresented: $settings) {
            NavigationStack {
                Form {
                    Toggle("首页隐藏 IP 地址", isOn: $mask)
                    Toggle("地球动画", isOn: $animate)
                    Section("本机数据") {
                        Text("保留最近 30 份报告及 600 次指标，可在历史页清空。订阅、节点和收藏仅保留在本次会话。")
                        Button("管理历史记录") { settings = false; page = 3 }
                    }
                }.navigationTitle("设置").toolbar { Button("完成") { settings = false } }
            }.presentationDetents([.medium, .large])
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Label(quality, systemImage: "waveform.path.ecg").font(.caption.bold())
                    .padding(.horizontal, 10).padding(.vertical, 6).background(.white.opacity(0.16), in: Capsule())
                Text(lab.exitPlace?.city ?? lab.exitPlace?.country ?? (lab.addresses.isEmpty ? "等待体检" : "地区未知"))
                    .font(.title.bold()).lineLimit(2).minimumScaleFactor(0.7)
                Button { revealed.toggle() } label: {
                    HStack {
                        Text(address).font(.subheadline.monospacedDigit()).lineLimit(2).minimumScaleFactor(0.7)
                        if mask && displayIP != nil { Image(systemName: revealed ? "eye" : "eye.slash") }
                    }
                }.disabled(!mask || displayIP == nil)
            }.padding(20).frame(maxWidth: .infinity, minHeight: wide ? 204 : 149, alignment: .leading)
                .background(alignment: .trailing) {
                    OverviewGlobe(place: lab.exitPlace, animated: animate && page == 0 && scene == .active)
                        .frame(width: wide ? 229 : 182, height: wide ? 229 : 182).offset(x: 14, y: 17)
                        .mask(LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: .center))
                }
            HStack(spacing: 0) {
                metric("网页响应", lab.timings.isEmpty ? "—" : millis(lab.timings.reduce(0,+) / Double(lab.timings.count)) + " ms", .web)
                metric("最近下载", lab.speeds.first { $0.id == "下载" }?.value ?? "—", .speed)
                metric("Ping 未回包", lab.lastPing ?? "—", .ping)
            }.padding(.vertical, 13).background(.black.opacity(0.17))
        }.foregroundStyle(.white).background(LinearGradient(colors: [Color(red: 0.03, green: 0.18, blue: 0.49), .pulseBlue],
                                                             startPoint: .leading, endPoint: .trailing))
            .clipShape(RoundedRectangle(cornerRadius: 28))
    }
    private var quality: String {
        guard let score = lab.score else { return lab.taskName == "网络体检" ? "正在检测" : "尚未评分" }
        return (score >= 85 ? "网络优秀" : (score >= 60 ? "网络有波动" : "连接受限")) + " · \(score) 分"
    }
    private var displayIP: String? {
        // Match the label to the same lookup that provided its region.
        if let ip = lab.exitPlace?.ip { return ip }
        return lab.addresses.first { $0.id == "IPv4" && $0.value != "未获取" }?.value
    }
    private var address: String {
        guard let ip = displayIP else { return "IPv4  —" }
        guard mask && !revealed else { return ip }
        if ip.contains(":") { return "IPv6 · ••••" }
        return ip.split(separator: ".").prefix(2).joined(separator: ".") + ".••.••"
    }
    private func metric(_ name: String, _ value: String, _ tool: Tool) -> some View {
        Button { open(tool) } label: {
            VStack(spacing: 4) {
                Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.55)
                Text(name).font(.caption)
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
    }
    private func shortcut(_ text: String, _ icon: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack { Glyph(symbol: icon, color: color); Text(text).font(.subheadline.bold()); Spacer(minLength: 0) }
                .padding(11).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 21))
        }.buttonStyle(.plain)
    }
    private func section(_ title: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            Button(action: action) { HStack { Text("更多"); Image(systemName: "chevron.right") }.font(.footnote) }
        }
    }
    private var services: some View {
        HStack {
            service("ChatGPT", "bubble.left.and.text.bubble.right", .primary)
            service("Gemini", "sparkles", .indigo)
            service("Netflix", "play.rectangle.fill", .red)
        }.panel()
    }
    private func service(_ name: String, _ symbol: String, _ color: Color) -> some View {
        let good = lab.services.first { $0.id == name }?.good
        return Button { open(name == "Netflix" ? .media : .ai) } label: {
            VStack {
                Image(systemName: symbol).font(.title2).foregroundStyle(color)
                Label(name, systemImage: good == nil ? "minus.circle" : (good == true ? "checkmark.circle.fill" : "exclamationmark.circle.fill"))
                    .font(.caption.bold()).foregroundStyle(good == nil ? Color.secondary : (good == true ? .pulseGreen : .red))
                    .accessibilityValue(good == nil ? "未测" : (good == true ? "有响应" : "异常"))
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
    }
}
