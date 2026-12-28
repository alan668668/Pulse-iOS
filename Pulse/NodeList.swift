import SwiftUI
import Charts

struct Nodes: View {
    @Environment(\.pulseWide) private var wide
    @EnvironmentObject private var lab: Lab
    @Environment(\.busyTesting) private var busy
    let route: (Endpoint) -> Void

    @State private var input = ""
    @State private var remote = false
    @State private var forward = false
    @State private var repeats = 3
    @State private var reveal = false
    @State private var selected = Set<UUID>()
    @State private var favorites = Set<UUID>()
    @State private var filter = 0
    @State private var ascending = true
    @State private var importing = false
    @State private var clearing = false
    @State private var action: Action?
    @FocusState private var focus: Bool
    private enum Action: Equatable { case compare, batch }

    private var rows: [Endpoint] {
        lab.nodeRows.filter { node in
            switch filter {
            case 1: return favorites.contains(node.id)
            case 2: return node.ms != nil
            case 3: return node.attempts > node.samples.count
            default: return true
            }
        }.sorted { a, b in
            guard let x = a.ms else { return false }
            guard let y = b.ms else { return true }
            return ascending ? x < y : x > y
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            screen
                .onChange(of: action) { _, value in
                    if value != nil { withAnimation { proxy.scrollTo("subscription", anchor: .top) } }
                }
                .onChange(of: importing) { _, value in
                    if value { action = nil; withAnimation { proxy.scrollTo("subscription", anchor: .top) } }
                }
        }
    }

    private var screen: some View {
        PulsePage {
            HStack {
                Text("节点").font(.largeTitle.bold())
                Spacer()
                if !lab.nodeRows.isEmpty {
                    ShareLink(item: lab.nodeReport) { Image(systemName: "square.and.arrow.up").pulseCircle() }
                        .accessibilityLabel("分享节点原始报告").disabled(lab.active)
                    Button { clearing = true } label: { Image(systemName: "trash").pulseCircle() }
                        .accessibilityLabel("清空节点").disabled(lab.active)
                    Button { importing.toggle() } label: {
                        Image(systemName: importing ? "xmark" : "plus").pulseCircle()
                    }.disabled(lab.active).accessibilityLabel("导入节点")
                }
            }
            PulseColumns {
                subscription.id("subscription")
                if importing && !lab.nodeRows.isEmpty { importCard }
                if !lab.nodeRows.isEmpty {
                    if action == .compare { ComparisonPanel(selected: $selected) }
                    if action == .batch { batchCard }
                }
            } secondary: {
                if lab.nodeRows.isEmpty {
                    importCard
                } else {
                    filters
                    if rows.isEmpty {
                        Text("没有符合条件的节点").foregroundStyle(.secondary)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { node in
                                nodeRow(node)
                                Divider()
                            }
                        }.panel()
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !lab.nodeRows.isEmpty {
                HStack {
                    Button { choose(.compare) } label: {
                        Label("节点对比", systemImage: "rectangle.split.2x1").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered)
                    Button { choose(.batch) } label: {
                        Label("批量测速", systemImage: "speedometer").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent)
                }.controlSize(.large).frame(maxWidth: 650).padding(.horizontal, 18)
                    .padding(.vertical, 8).frame(maxWidth: .infinity).background(.regularMaterial)
            }
        }
        .onChange(of: lab.nodeRows.map(\.id)) { _, _ in
            selected.removeAll()
            favorites.removeAll()
            filter = 0
            importing = false
            reveal = false
            action = nil
        }
        .onChange(of: importing) { _, open in
            if !open { input = ""; reveal = false }
        }
        .confirmationDialog("清空当前节点及收藏？", isPresented: $clearing, titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                guard !lab.active else { return }
                lab.nodeRows = []
                lab.nodeInfo = ""
                lab.contestants = []
                lab.relayRows = []
            }
        }
    }

    private func choose(_ item: Action) {
        action = action == item ? nil : item
        importing = false
    }

    private var subscription: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Text("当前订阅").font(.caption)
                Text(lab.nodeRows.isEmpty ? "添加节点" : "我的节点 · \(lab.nodeRows.count)").font(.title2.bold())
                Text(lab.nodeInfo.isEmpty ? "支持粘贴内容或 HTTPS 订阅" : lab.nodeInfo).font(.caption)
            }
            Spacer()
            Image(systemName: "square.3.layers.3d").font(.system(size: 62)).symbolRenderingMode(.hierarchical)
        }.padding(20).foregroundStyle(.white)
            .background(LinearGradient(colors: [.pulseBlue, .blue], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 28))
    }

    @ViewBuilder private var filters: some View {
        Picker("显示节点", selection: $filter) {
            Text("全部 \(lab.nodeRows.count)").tag(0)
            Text("收藏 \(favorites.count)").tag(1)
            Text("有响应 \(lab.nodeRows.filter { $0.ms != nil }.count)").tag(2)
            Text("含失败").tag(3)
        }.pickerStyle(.segmented)
        HStack {
            Text("节点列表").font(.headline)
            Spacer()
            Button { ascending.toggle() } label: {
                Label(ascending ? "延迟从低到高" : "延迟从高到低", systemImage: "arrow.up.arrow.down")
            }.font(.subheadline)
        }
    }
    private var importCard: some View {
            VStack(alignment:.leading,spacing:12) {
                Picker("导入方式",selection:$remote) {
                    Text("粘贴内容").tag(false)
                    Text("HTTPS 订阅").tag(true)
                }.pickerStyle(.segmented).onChange(of:remote) { _,_ in input = "" }
                if reveal {
                    TextField("节点地址或订阅内容",text:$input,axis:.vertical).lineLimit(2...5).focused($focus)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                } else {
                    SecureField(remote ? "HTTPS 订阅地址" : "单行节点，多行请打开显示",text:$input)
                        .focused($focus).textFieldStyle(.roundedBorder)
                }
                Toggle("显示输入内容",isOn:$reveal).font(.footnote)
                Text("支持 主机:端口、AnyTLS（含 sing-box JSON）、SS、VMess、VLESS、Trojan、Hysteria 2、TUIC、SOCKS5、HTTP(S)、Base64 和基础 Clash 配置。每次替换列表，最多 100 个端点。").font(.caption).foregroundStyle(.secondary)
                Run("导入节点","tray.and.arrow.down") {
                    focus = false
                    let source = input.trimmingCharacters(in:.whitespacesAndNewlines)
                    input = ""
                    await lab.loadNodes(source,remote:remote)
                }.disabled(input.isEmpty)
                Text("多行粘贴请先打开显示输入内容。仅测试自己有权使用的节点。订阅与凭据仅保留在内存，记录中含主机和端口。").font(.caption2).foregroundStyle(.secondary)
            }.panel().disabled(lab.active)
    }

    private var batchCard: some View {
        VStack(alignment: .leading, spacing: 12) {
                    Picker("测试",selection:$forward) {
                        Text("TCP 建连").tag(false)
                        Text("代理转发").tag(true)
                    }.pickerStyle(.segmented).disabled(lab.active)
                    Text(forward ? "HTTP(S) 与 SOCKS5 请求 Apple HTTPS。AnyTLS 通过校验证书的 TLS 隧道向 www.apple.com:80 发匿名 HTTP HEAD，以收到 HTTP 响应为准。仅用可信节点，HTTP 和 SOCKS5 认证可能明文传输。" : "仅测试端口连接，跳过 Hysteria 2 和 TUIC。其他协议的真实转发请连接对应客户端后在首页体检。").font(.caption).foregroundStyle(.secondary)
                    Picker("每节点采样",selection:$repeats) {
                        ForEach([1,3,5],id:\.self) { Text("每节点 \($0) 次").tag($0) }
                    }.pickerStyle(.segmented).disabled(lab.active)
                    Text("测试全部节点，按成功响应计算平均耗时。下载速度仅在节点对比加测后提供。").font(.caption).foregroundStyle(.secondary)
            Run("测试全部节点", "play.fill") {
                filter = 0
                await lab.benchmark(forward: forward, repeatCount: repeats)
            }
        }.panel()
    }

    private func nodeRow(_ node: Endpoint) -> some View {
        let chosen = selected.contains(node.id)
        let saved = favorites.contains(node.id)
        let color: Color = (node.ms ?? 0) < 80 ? .pulseGreen : .orange
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                if action == .compare {
                    Button {
                        if chosen { selected.remove(node.id) } else { selected.insert(node.id) }
                    } label: {
                        Image(systemName: chosen ? "checkmark.circle.fill" : "circle").font(.title2).frame(width: 32, height: 44)
                    }.disabled(lab.active || (!chosen && selected.count >= 4))
                        .accessibilityLabel((chosen ? "取消选择 " : "选择 ") + node.address)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(node.displayName ?? node.address).font(.subheadline.bold()).lineLimit(2).textSelection(.enabled)
                    if node.displayName != nil {
                        Text(node.address).font(.caption2).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                    }
                    Text(node.kind.uppercased()).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if node.samples.count >= 2 && action != .compare {
                    Chart(Array(node.samples.enumerated()), id: \.offset) { item in
                        LineMark(x: .value("序号", item.offset), y: .value("毫秒", item.element)).foregroundStyle(color)
                    }.chartXAxis(.hidden).chartYAxis(.hidden).frame(width: wide ? 60 : 45, height: 24)
                }
                VStack(alignment: .trailing) {
                    Text(node.ms.map { millis($0) + " ms" } ?? "—").font(.subheadline.bold().monospacedDigit()).foregroundStyle(color)
                    if let mbps = lab.contestants.first(where: { $0.id == node.id })?.download {
                        Text(millis(mbps) + " Mbps").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button {
                    if saved { favorites.remove(node.id) } else { favorites.insert(node.id) }
                } label: {
                    Image(systemName: saved ? "star.fill" : "star").foregroundStyle(saved ? Color.orange : Color.secondary)
                        .frame(width: 32, height: 44)
                }.accessibilityLabel(saved ? "取消收藏" : "收藏")
            }
            HStack {
                Text(node.summary).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { route(node) } label: { Label("追踪", systemImage: "map").font(.caption) }
                    .disabled(lab.active || busy)
            }
            if node.kind == "anytls" {
                Text("SNI " + (node.serverName ?? node.host) + ((node.password ?? "").isEmpty ? " · 缺少密码" : ""))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 10)
    }
}
