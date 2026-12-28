import SwiftUI
import Charts
import MapKit

struct Shell: View {
    @StateObject private var lab = Lab()
    @StateObject private var speed = Monitor()
    @StateObject private var path = Monitor(.path)
    @State private var page = 0
    var body: some View {
        VStack(spacing:0) {
            if lab.active || speed.running || path.running {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(lab.active ? lab.step : (path.running ? path.status : speed.status)).font(.caption)
                    Spacer()
                    Button("停止") {
                        if lab.active { lab.stop() }
                        if speed.running { speed.stop() }
                        if path.running { path.stop() }
                    }.tint(.orange)
                }.padding(12).background(.thinMaterial)
            }
            TabView(selection:$page) {
                Home(network:speed.network,page:$page)
                    .tabItem { Label("首页",systemImage:"waveform.path.ecg") }.tag(0)
                Dashboard(model:speed).disabled(path.running)
                    .tabItem { Label("测速",systemImage:"speedometer") }.tag(1)
                Dashboard(model:path).disabled(speed.running)
                    .tabItem { Label("地图",systemImage:"map") }.tag(2)
                Checks().tabItem { Label("检测",systemImage:"shield.lefthalf.filled") }.tag(3)
                Nodes { endpoint in
                    path.reset()
                    path.host = endpoint.host
                    page = 2
                }.tabItem { Label("节点",systemImage:"point.3.connected.trianglepath.dotted") }.tag(4)
            }
        }.environmentObject(lab)
            .environment(\.busyTesting,speed.running || path.running)
            .onChange(of:speed.running) { _,running in if !running { archive(speed) } }
            .onChange(of:path.running) { _,running in if !running { archive(path) } }
    }
    private func archive(_ monitor:Monitor) {
        guard !monitor.target.isEmpty,monitor.status != "已停止",
              !monitor.hops.isEmpty || !monitor.samples.isEmpty else { return }
        lab.save(monitor.report)
        if monitor.mode != .path {
            lab.record(monitor.target,"均值",monitor.mean)
            lab.record(monitor.target,"抖动",monitor.jitter)
        }
    }
}

private struct BusyKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var busyTesting: Bool {
        get { self[BusyKey.self] }
        set { self[BusyKey.self] = newValue }
    }
}

struct CanvasPage<Content:View>: View {
    let title:String
    let subtitle:String
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                Text(subtitle).font(.caption.bold()).foregroundStyle(.mint).tracking(1.4)
                Text(title).font(.largeTitle.bold()).padding(.top,-10)
                content()
            }.padding(18).frame(maxWidth:650)
        }.scrollDismissesKeyboard(.immediately)
        .background(LinearGradient(colors:[Color(red:0.025,green:0.16,blue:0.19),
                                           Color(red:0.035,green:0.055,blue:0.10)],
                                   startPoint:.topLeading,endPoint:.center).ignoresSafeArea())
    }
}

struct Rows: View {
    let rows:[Reading]
    var body: some View {
        ForEach(rows) { row in
            VStack(alignment:.leading,spacing:4) {
                HStack(alignment:.firstTextBaseline) {
                    if let good = row.good {
                        Circle().fill(good ? Color.mint : Color.orange).frame(width:7,height:7)
                    }
                    Text(row.id).font(.subheadline)
                    Spacer(minLength:8)
                    Text(row.value).font(.subheadline.monospacedDigit().bold())
                        .multilineTextAlignment(.trailing).textSelection(.enabled)
                }
                if let location = row.location {
                    Label(location,systemImage:"mappin.and.ellipse")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(location.hasSuffix("未知") ? Color.secondary : Color.mint)
                }
                if !row.note.isEmpty { Text(row.note).font(.caption).foregroundStyle(.secondary) }
            }
            Divider()
        }
    }
}

struct Run: View {
    @EnvironmentObject var lab:Lab
    @Environment(\.busyTesting) private var busy
    let title:String
    let icon:String
    let action:@MainActor () async -> Void
    init(_ title:String,_ icon:String,_ action:@escaping @MainActor () async -> Void) {
        self.title=title; self.icon=icon; self.action=action
    }
    var body: some View {
        Button { lab.run(title,operation:action) } label: {
            Label(lab.taskName == title ? lab.step : title,systemImage:icon)
                .font(.headline).frame(maxWidth:.infinity).padding(.vertical,7)
        }.buttonStyle(.borderedProminent).foregroundStyle(.black).disabled(lab.active || busy)
    }
}

struct Home: View {
    @EnvironmentObject var lab:Lab
    let network:String
    @Binding var page:Int
    @State private var confirmClear = false
    var body: some View {
        CanvasPage(title:"网络体检",subtitle:"P U L S E    /    02     ·     "+network) {
            VStack(alignment:.leading,spacing:16) {
                HStack(spacing:20) {
                    ZStack {
                        Circle().stroke(.white.opacity(0.09),lineWidth:10)
                        Circle().trim(from:0,to:CGFloat(lab.score ?? 0)/100)
                            .stroke(AngularGradient(colors:[.cyan,.mint],center:.center),style:StrokeStyle(lineWidth:10,lineCap:.round))
                            .rotationEffect(.degrees(-90)).animation(.easeOut,value:lab.score)
                        VStack {
                            Text(lab.score.map { String($0) } ?? "—").font(.system(size:43,weight:.semibold,design:.rounded))
                            Text("连接评分").font(.caption2).foregroundStyle(.secondary)
                        }
                    }.frame(width:116,height:116).padding(5)
                    VStack(alignment:.leading,spacing:8) {
                        Text("网页平均响应").font(.caption).foregroundStyle(.secondary)
                        Text(lab.timings.isEmpty ? "— ms" : millis(lab.timings.reduce(0,+)/Double(lab.timings.count))+" ms")
                            .font(.title3.bold().monospacedDigit()).foregroundStyle(.mint)
                        Text("Apple · \(lab.timings.count)/5").font(.caption)
                        Text("服务响应 \(lab.checkServices.filter { $0.good == true }.count)/\(lab.checkServices.count)").font(.caption)
                    }
                }
                if !lab.timings.isEmpty {
                    Chart(Array(lab.timings.enumerated()),id:\.offset) { item in
                        LineMark(x:.value("响应",item.offset),y:.value("ms",item.element)).foregroundStyle(.mint)
                        PointMark(x:.value("响应",item.offset),y:.value("ms",item.element)).foregroundStyle(.cyan)
                    }.chartXAxis(.hidden).frame(height:80)
                }
                Run("网络体检","bolt.fill") { await lab.check() }
                Text("沿用当前网络，访问出口与信誉查询服务（含 IPQuery）、Apple、检测页所列站点及 B 站港澳台样本接口。不会自动切换代理。").font(.caption).foregroundStyle(.secondary)
                if let score = lab.score {
                    Text(score >= 85 ? "本次网页响应较好，可进一步测速评估视频体验。" :
                         (score >= 60 ? "部分指标有波动，建议检查服务响应和 Ping。" :
                          "连接或访问受限，请对比直连与代理结果。"))
                        .font(.footnote).foregroundStyle(.mint)
                }
                DisclosureGroup("如何评分") {
                    Text("网页均值 30 分，极差 15 分，响应成功率 25 分，服务 HTTP 2xx/3xx 比例 30 分。均值到 1500 ms、极差到 1000 ms 分别线性降到零。仅作本次连接参考。").font(.caption)
                }.font(.footnote)
            }.panel()
            if !lab.result.isEmpty { Text(lab.result).font(.caption).foregroundStyle(.mint) }
            if !lab.addresses.isEmpty {
                VStack(alignment:.leading,spacing:12) {
                    HStack {
                        Text("出口详情").font(.headline)
                        Spacer()
                        ShareLink(item:lab.report(lab.addresses + lab.privacy + lab.checkServices + lab.checkBili)) { Image(systemName:"square.and.arrow.up") }
                    }
                    Rows(rows:lab.addresses)
                    Button("查看信誉与服务响应") { page = 3 }
                }.panel()
            }
            TrendPanel()
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Label("本机记录",systemImage:"clock").font(.headline)
                    Spacer()
                    if !lab.history.isEmpty || !lab.trends.isEmpty {
                        Button("清空",role:.destructive) { confirmClear = true }.font(.footnote)
                    }
                }
                Text("仅保留最近 30 份报告和 600 次指标，可能包含 IP 和端点。").font(.caption).foregroundStyle(.secondary)
                if let latest=lab.history.first { ReportButton(text:latest,title:"生成最近一次报告图片") }
                ForEach(Array(lab.history.enumerated()),id:\.offset) { pair in
                    DisclosureGroup(String(pair.element.prefix(while:{ !$0.isNewline }))) {
                        Text(pair.element).textSelection(.enabled).font(.caption.monospaced())
                        ReportButton(text:pair.element)
                        ShareLink(item:pair.element) { Label("分享原始文本",systemImage:"square.and.arrow.up") }
                    }.font(.footnote)
                }
            }.panel()
            .confirmationDialog("清空本机记录？",isPresented:$confirmClear) {
                Button("清空全部记录",role:.destructive) { lab.clearHistory() }
            }
        }
    }
}

struct Bandwidth: View {
    @EnvironmentObject var lab:Lab
    @Binding var size:Int
    let blocked:Bool
    var body: some View {
        DisclosureGroup {
            VStack(alignment:.leading,spacing:12) {
                Picker("下载量",selection:$size) {
                    ForEach([4,8,20,64],id:\.self) { Text("\($0) MB").tag($0) }
                }.pickerStyle(.segmented).disabled(lab.active)
                Text("Cloudflare 单次下载 \(size) MB，上传 \(size/4) MB 合成数据，另有协议开销。短传输结果包含连接时间。Bufferbloat 按上下行中较大的延迟增量评级，样本不足可增大下载量。").font(.caption).foregroundStyle(.secondary)
                Run("带宽测速","arrow.up.arrow.down") { await lab.bandwidth(size) }.disabled(blocked)
                Rows(rows:lab.speeds)
            }.padding(.top,10)
        } label: { Label("带宽与负载延迟 · Bufferbloat",systemImage:"gauge.with.dots.needle.67percent").font(.headline) }.panel()
    }
}

struct PlatformCard: View {
    @EnvironmentObject var lab:Lab
    @State private var selected = 0
    private var names:[String] {
        switch selected {
        case 0: return Platform.ai
        case 1: return Platform.media
        default: return Service.sites.map { $0.0 }.filter { !Platform.ai.contains($0) && !Platform.media.contains($0) }
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Label("服务与解锁线索",systemImage:"globe").font(.headline)
                Spacer()
                if !lab.services.isEmpty || !lab.bili.isEmpty {
                    ShareLink(item:"参考出口 " + lab.regionReference + "\n" + lab.report(lab.services + lab.bili)) {
                        Image(systemName:"square.and.arrow.up")
                    }
                }
            }
            Text("7 个 AI 站点、11 个流媒体入口。本组只测所选站点和 ipwho.is。全部检测另含 B 站港澳台。各站分流可能不同，页面地区和 HTTP 状态不能证明账号权限。")
                .font(.caption).foregroundStyle(.secondary)
            if !lab.regionReference.isEmpty {
                Text("最近一次参考出口 · " + lab.regionReference).font(.subheadline.bold())
            }
            Picker("服务分类",selection:$selected) {
                Text("AI 服务").tag(0)
                Text("流媒体").tag(1)
                Text("常用服务").tag(2)
            }.pickerStyle(.segmented)
            HStack {
                Run("检测本组","play.fill") { await lab.testSites(false,only:names) }
                Run("全部检测","globe") { await lab.testSites(false) }
            }
            Rows(rows:names.map { name in
                lab.services.first { $0.id == name } ?? Reading(id:name,value:"待测")
            })
            Text("绿色表示 HTTP 2xx / 3xx，橙色表示其他响应或失败。地区缺失时不会套用参考出口。其他组保留各自上次结果。")
                .font(.caption).foregroundStyle(.secondary)
        }.panel()
        VStack(alignment:.leading,spacing:12) {
            Label("哔哩哔哩 · 港澳台",systemImage:"play.tv").font(.headline)
            Text("分别查询 B 站识别的地区和限定样本 EP183799。只检查匿名播放接口，不下载视频。样本版权和会员要求可能变化。")
                .font(.caption).foregroundStyle(.secondary)
            Run("B 站港澳台检测","play.rectangle") { await lab.bilibili() }
            Rows(rows:lab.bili)
        }.panel()
    }
}

struct Checks: View {
    @EnvironmentObject var lab:Lab
    var body: some View {
        CanvasPage(title:"网络检测",subtitle:"P U L S E    /    DIAGNOSTICS") {
            PlatformCard()
            DNSCard()
            VStack(alignment:.leading,spacing:12) {
                Label("出口与隐私",systemImage:"lock.shield").font(.headline)
                Text("出口对比将向 Cloudflare 发 UDP 请求，向 Akamai 查询 DNS，向 ipify 和 ipwho.is 查询 IP 与地区。它们可能绕过网页代理，暴露真实出口。结果仅供排查。").font(.caption).foregroundStyle(.secondary)
                Run("出口对比","arrow.left.arrow.right") { await lab.inspect() }
                Run("出口监测","timer") { await lab.track() }
                Text("前台每隔 5 秒查询一次，共 12 次。可在切换代理前后对比。").font(.caption).foregroundStyle(.secondary)
                Rows(rows:lab.watch)
                Link("在浏览器检查 WebRTC 暴露 ↗",destination:URL(string:"https://browserleaks.com/webrtc")!)
                Link("在浏览器复查 DNS ↗",destination:URL(string:"https://www.dnsleaktest.com/")!)
                Text("外部检测站会看到浏览器的网络信息。").font(.caption2)
            }.panel()
            VStack(alignment:.leading,spacing:12) {
                Run("NAT 检测","arrow.triangle.branch") { await lab.testNAT() }
                Text("通过同一 UDP 端口对比 Cloudflare 和 Google 的 IPv4 映射。服务可见 UDP 出口，可能不经过代理。此测试不判断入站过滤和游戏 NAT 等级。")
                    .font(.caption).foregroundStyle(.secondary)
                Rows(rows:lab.nat)
                DeepCard()
            }.panel()
            VStack(alignment:.leading,spacing:12) {
                Run("IP 信誉","shield.lefthalf.filled") { await lab.reputation() }
                Rows(rows:lab.privacy)
                Text("来源 ipapi.is 与 IPQuery。ISP 可能混用住宅和企业地址。分数仅供参考，不代表实际共享人数或封禁情况。").font(.caption).foregroundStyle(.secondary)
                Link("在 Spamhaus 手动核对黑名单 ↗",destination:URL(string:"https://check.spamhaus.org/")!)
            }.panel()
            VStack(alignment:.leading,spacing:12) {
                Run("区域响应","network") { await lab.testSites(true) }
                Text("访问 8 个 AWS S3 区域域名，记录 HTTPS 时间。重定向、缓存和分流可能影响实际落点。").font(.caption).foregroundStyle(.secondary)
                if !lab.regions.isEmpty { RegionMap(rows:lab.regions) }
                Rows(rows:lab.regions)
            }.panel()
        }
    }
}

struct Nodes: View {
    @EnvironmentObject var lab:Lab
    @Environment(\.busyTesting) private var busy
    let route:(Endpoint)->Void
    @State private var input = ""
    @State private var remote = false
    @State private var forward = false
    @State private var repeats = 3
    @State private var failedOnly = false
    @State private var reveal = false
    @State private var selected=Set<UUID>()
    @FocusState private var focus:Bool
    var rows:[Endpoint] {
        lab.nodeRows.filter { !failedOnly || $0.attempts > $0.samples.count }
            .sorted { ($0.ms ?? .infinity) < ($1.ms ?? .infinity) }
    }
    var body: some View {
        CanvasPage(title:"节点管理",subtitle:"P U L S E    /    ENDPOINTS") {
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
                if !lab.nodeInfo.isEmpty { Text(lab.nodeInfo).font(.caption).foregroundStyle(.mint) }
            }.panel().disabled(lab.active)
            if !lab.nodeRows.isEmpty {
                ComparisonPanel(selected:$selected)
                VStack(alignment:.leading,spacing:12) {
                    Picker("测试",selection:$forward) {
                        Text("TCP 建连").tag(false)
                        Text("代理转发").tag(true)
                    }.pickerStyle(.segmented).disabled(lab.active)
                    Text(forward ? "HTTP(S) 与 SOCKS5 请求 Apple HTTPS。AnyTLS 通过校验证书的 TLS 隧道向 www.apple.com:80 发匿名 HTTP HEAD，以收到 HTTP 响应为准。仅用可信节点，HTTP 和 SOCKS5 认证可能明文传输。" : "仅测试端口连接，跳过 Hysteria 2 和 TUIC。其他协议的真实转发请连接对应客户端后在首页体检。").font(.caption).foregroundStyle(.secondary)
                    Picker("每节点采样",selection:$repeats) {
                        ForEach([1,3,5],id:\.self) { Text("每节点 \($0) 次").tag($0) }
                    }.pickerStyle(.segmented).disabled(lab.active)
                    Text("按成功响应的平均耗时排序，极差越小表示本轮波动越小。筛选包含部分失败的节点。").font(.caption).foregroundStyle(.secondary)
                    Run("批量检测","play.fill") { failedOnly = false; await lab.benchmark(forward:forward,repeatCount:repeats) }
                    HStack {
                        Toggle("只看失败",isOn:$failedOnly).fixedSize()
                        Spacer()
                        ShareLink(item:lab.nodeReport) { Image(systemName:"square.and.arrow.up") }
                        Button("清除",role:.destructive) { lab.nodeRows = []; lab.nodeInfo = ""; lab.contestants=[]; lab.relayRows=[] }
                    }.font(.footnote).disabled(lab.active)
                    ForEach(rows) { n in
                        HStack {
                            Button {
                                if selected.contains(n.id) { selected.remove(n.id) }
                                else { selected.insert(n.id) }
                            } label: {
                                Image(systemName:selected.contains(n.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.title2).frame(width:32,height:44)
                            }.disabled(lab.active || (!selected.contains(n.id) && selected.count>=4))
                                .accessibilityLabel((selected.contains(n.id) ? "取消选择 " : "选择 ")+n.trendKey)
                            VStack(alignment:.leading,spacing:5) {
                                Text(n.address).font(.subheadline.monospaced()).textSelection(.enabled)
                                if n.kind == "anytls" {
                                    Text("SNI " + (n.serverName ?? n.host) + ((n.password ?? "").isEmpty ? " · 缺少密码" : "")).font(.caption2).foregroundStyle(.secondary)
                                }
                                Text(n.kind.uppercased()+" · "+n.summary).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let ms = n.ms { Text(millis(ms)+" ms").font(.caption.bold()).foregroundStyle(.mint) }
                            Button { route(n) } label: { Image(systemName:"map") }.disabled(lab.active || busy)
                        }
                        Divider()
                    }
                }.panel()
            }
        }
        .onChange(of:lab.nodeRows.map(\.id)) { _,_ in selected.removeAll(); failedOnly=false }
    }
}

struct RegionMap: View {
    let rows:[Reading]
    @State private var camera:MapCameraPosition = .rect(.world)
    @State private var picked:String?
    private let points:[String:CLLocationCoordinate2D] = [
        "东京": .init(latitude:35.68,longitude:139.69),
        "新加坡": .init(latitude:1.35,longitude:103.82),
        "悉尼": .init(latitude:-33.87,longitude:151.21),
        "法兰克福": .init(latitude:50.11,longitude:8.68),
        "伦敦": .init(latitude:51.51,longitude:-0.13),
        "俄勒冈": .init(latitude:45.84,longitude:-119.7),
        "弗吉尼亚": .init(latitude:39.04,longitude:-77.49),
        "圣保罗": .init(latitude:-23.55,longitude:-46.63)
    ]
    var body: some View {
        Map(position:$camera) {
            ForEach(rows) { row in
                if let point = points[row.id] {
                    Annotation(row.id,coordinate:point) {
                        Button {
                            picked = row.id
                            camera = .region(MKCoordinateRegion(center:point,span:.init(latitudeDelta:28,longitudeDelta:28)))
                        } label: {
                            Image(systemName:row.good == true ? "checkmark.circle.fill":"exclamationmark.circle.fill")
                                .font(.title2).foregroundStyle(row.good == true ? Color.mint : Color.orange)
                                .background(.black,in:Circle())
                        }
                    }
                }
            }
        }.frame(height:220).clipShape(RoundedRectangle(cornerRadius:14))
        HStack {
            if let row = rows.first(where:{ $0.id == picked }) {
                Text(row.id + " · " + row.value).font(.subheadline.bold())
            } else { Text("标记为区域参考位置").font(.caption) }
            Spacer()
            Button("全球") { picked = nil; camera = .rect(.world) }
        }
    }
}
