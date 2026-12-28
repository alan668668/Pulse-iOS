import SwiftUI
import Charts

private struct InputLine:View {
    let hint:String
    @Binding var value:String
    @EnvironmentObject var lab:Lab
    var body:some View {
        TextField(hint,text:$value)
            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            .textFieldStyle(.roundedBorder).disabled(lab.active)
    }
}

struct TimingCard:View {
    @State private var host="www.apple.com"
    @EnvironmentObject var lab:Lab
    var body:some View {
        DisclosureGroup {
            VStack(alignment:.leading,spacing:12) {
                InputLine(hint:"公开域名",value:$host)
                Text("HTTPS HEAD · 总时间包含重定向，分段取最后一次请求。TTFB 从发出请求计时。缓存或连接复用可能省略部分阶段。")
                    .font(.caption).foregroundStyle(.secondary)
                Run("分段计时","stopwatch") { await lab.timeline(host) }
                Rows(rows:lab.phases)
            }.padding(.top,10)
        } label: { Label("解析与握手 · DNS / TCP / TLS",systemImage:"timer").font(.headline) }.panel()
    }
}

struct DNSCard:View {
    @State private var host="www.apple.com"
    @EnvironmentObject var lab:Lab
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Label("DNS 污染与泄漏线索",systemImage:"shield.lefthalf.filled").font(.headline)
            InputLine(hint:"公开域名",value:$host)
            Text("向系统、Google 与 Cloudflare 查询此域名的 IPv4 地址，并向 Akamai、ipify 和 ipwho.is 核对出口。请勿输入内部域名。DNS 查询可能绕过代理。")
                .font(.caption).foregroundStyle(.secondary)
            Run("DNS 对照","arrow.left.arrow.right") { await lab.dnsCheck(host) }
            Rows(rows:lab.dnsRows)
        }.panel()
    }
}

struct DeepCard:View {
    @EnvironmentObject var lab:Lab
    @State private var server="stun.gmx.net:3478"
    var body:some View {
        DisclosureGroup("深度检测 · 映射与入站过滤") {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    InputLine(hint:"STUN 域名或 IPv4:端口",value:$server)
                    Menu("选择") {
                        ForEach(["stun.gmx.net:3478","stun.1-voip.com:3478","stun.voipbuster.com:3478"],id:\.self) { name in
                            Button(name) { server=name }
                        }
                    }.disabled(lab.active)
                }
                Text("填写可用的 RFC 5780 双地址服务器。向主地址及其备用地址发 UDP 请求，可能暴露真实出口。若服务不支持换源或存在丢包，过滤结果只能作为参考。")
                    .font(.caption).foregroundStyle(.secondary)
                Run("NAT 深度检测","point.3.connected.trianglepath.dotted") { await lab.deepNAT(server) }
                Rows(rows:lab.deepRows)
            }.padding(.top,10)
        }.font(.subheadline.bold())
    }
}

struct ComparisonPanel:View {
    @Binding var selected:Set<UUID>
    @EnvironmentObject var lab:Lab
    @State private var extended=false
    private var nodes:[Endpoint] { lab.nodeRows.filter { selected.contains($0.id) } }
    private var hasUDP:Bool { nodes.contains(where:\.udpOnly) }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label("节点 PK · \(nodes.count) / 4",systemImage:"chart.bar.xaxis").font(.headline)
                Spacer()
                Button("取消选择") { selected.removeAll() }.font(.caption).disabled(lab.active || nodes.isEmpty)
            }
            if nodes.isEmpty {
                Text("在下方列表勾选 1 个节点查出入口，或选 2–4 个节点进行对比。").font(.subheadline)
            } else {
                ForEach(nodes) { n in Text(n.trendKey).font(.caption.monospaced()) }
            }
            if nodes.count==1,let first=nodes.first {
                Text("解析入口，向 ipwho.is 查询地区，将返回的公网出口发给 ipapi.is 与 IPQuery 检查网络类型及信誉。HTTP(S)、SOCKS5 和 AnyTLS 可通过节点查询 ipify 出口。AnyTLS 在隧道内使用明文 HTTP 回显。")
                    .font(.caption).foregroundStyle(.secondary)
                Run("识别出入口与中转","arrow.triangle.branch") { await lab.relayCheck(first) }
            } else if nodes.count>1 {
                Toggle("加测代理转发与出口",isOn:$extended).disabled(lab.active)
                if extended {
                    Text("HTTP(S) 和 SOCKS5 通过节点访问 Apple、ChatGPT、Netflix、YouTube、ipify 和 Cloudflare，每节点下载 4 MB。AnyTLS 仅测 Apple 和 ipify 的 HTTP 回应。向 ipwho.is 与 IPQuery 查询出口。仅对可信代理开启，部分认证可能明文传输。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if hasUDP { Text("请取消选择 Hysteria 2 或 TUIC，UDP 节点无法参与 TCP 对比。").font(.caption).foregroundStyle(.orange) }
                Run("开始 PK","play.fill") { await lab.compare(nodes,extended:extended) }.disabled(hasUDP)
            }
            if !lab.relayRows.isEmpty {
                Text("最近一次出入口检测").font(.headline)
                Rows(rows:lab.relayRows)
            }
            if !lab.contestants.isEmpty {
                Divider()
                HStack {
                    Text("最近一次 PK").font(.headline)
                    Spacer()
                    ShareLink(item:lab.comparisonText) { Image(systemName:"square.and.arrow.up") }
                }
                Text("交替测试 3 轮。TCP 中位数占 45 分，平均相邻时差占 20 分，成功率占 35 分。前两项分别在 500 和 150 ms 降至零。至少 2 次成功才评分。")
                    .font(.caption).foregroundStyle(.secondary)
                if lab.contestants.compactMap(\.download).count>=2,
                   let best=lab.contestants.max(by:{ ($0.download ?? -1)<($1.download ?? -1) }) {
                    Text("短下载最快 · "+best.name).font(.subheadline).foregroundStyle(.cyan)
                }
                ForEach(lab.contestants) { row in
                    HStack {
                        Text(row.name).font(.subheadline.bold())
                        Spacer()
                        Text(row.grade).font(.headline).foregroundStyle(.mint)
                    }
                    if let value=row.rating { ProgressView(value:value,total:100) }
                    Rows(rows:row.readings)
                }
            }
        }.panel()
    }
}

struct TrendPanel:View {
    @EnvironmentObject var lab:Lab
    @State private var selection=""
    private var series:[String] {
        var seen=Set<String>()
        return lab.trends.reversed().compactMap { seen.insert($0.series).inserted ? $0.series : nil }
    }
    private var active:String { series.contains(selection) ? selection : series.first ?? "" }
    var body:some View {
        if !lab.trends.isEmpty {
            VStack(alignment:.leading,spacing:12) {
                Label("测速趋势",systemImage:"chart.xyaxis.line").font(.headline)
                let key=active
                let points=lab.trends.filter { $0.series==key }
                Picker("选择节点和指标",selection:Binding(get:{key},set:{selection=$0})) {
                    ForEach(series,id:\.self) { Text($0).tag($0) }
                }.pickerStyle(.menu).labelsHidden()
                if let last=points.last {
                    HStack(alignment:.lastTextBaseline) {
                        Text(millis(last.value)+" "+last.unit).font(.title2.bold().monospacedDigit()).foregroundStyle(.mint)
                        Spacer()
                        Text("最近 · 共 \(points.count) 次").font(.caption).foregroundStyle(.secondary)
                    }
                    Chart(points) { p in
                        LineMark(x:.value("日期",p.date),y:.value("测量值",p.value)).foregroundStyle(.mint)
                        PointMark(x:.value("日期",p.date),y:.value("测量值",p.value)).foregroundStyle(.cyan)
                    }.frame(height:150)
                    let values=points.map(\.value)
                    Text("最低 \(millis(values.min())) · 中位 \(millis(Insights.median(values))) · 最高 \(millis(values.max())) \(last.unit)").font(.caption)
                    Text("最近一次 \(last.date.formatted())。按协议、端点和指标归组，仅记录有效值。同端点的不同账号合并统计。")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }.panel()
        }
    }
}
