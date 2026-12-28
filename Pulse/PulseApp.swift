import SwiftUI
import Charts
import MapKit

@main
struct PulseApp: App {
    var body: some Scene {
        WindowGroup { Shell().preferredColorScheme(.dark).tint(.mint) }
    }
}

extension View {
    func panel() -> some View {
        padding(16).background(Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 22))
    }
}

struct Dashboard: View {
    @ObservedObject var model: Monitor
    @EnvironmentObject var lab: Lab
    @State private var bandwidthMB = 8
    @FocusState private var editing: Bool
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.03, green: 0.16, blue: 0.19),
                                    Color(red: 0.035, green: 0.055, blue: 0.10)],
                           startPoint: .topLeading, endPoint: .center).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("P U L S E").font(.caption.bold()).foregroundStyle(.mint)
                            Text(model.mode == .path ? "路径地图" : "网络测速").font(.largeTitle.bold())
                        }
                        Spacer()
                        Label(model.network, systemImage: "network").font(.subheadline)
                            .padding(10).background(.thinMaterial, in: Capsule())
                    }
                    if model.mode != .path {
                    Bandwidth(size:$bandwidthMB,blocked:model.running)
                    TimingCard()
                    Picker("测试类型", selection: $model.mode) {
                        ForEach([Mode.web,.tcp,.ping], id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).disabled(model.running)
                        .onChange(of: model.mode) { _, _ in model.reset() }
                    }
                    if model.mode == .path { vpnPanel }
                    controls.disabled(lab.active)
                    if !model.target.isEmpty {
                        HStack {
                            Text(model.target).font(.caption.monospaced()).textSelection(.enabled)
                            Spacer()
                            if !model.running {
                                ShareLink(item: model.report) { Image(systemName: "square.and.arrow.up") }
                            }
                        }
                    }
                    if !model.status.isEmpty {
                        HStack {
                            if model.running { ProgressView().controlSize(.small) }
                            Text(model.status).font(.subheadline.bold()).foregroundStyle(.mint)
                        }
                    }
                    if model.mode == .path { RouteView(hops: model.hops) }
                    else { metrics }
                    Text(model.mode.note).font(.footnote).foregroundStyle(.secondary)
                }.padding(18)
            }.scrollDismissesKeyboard(.immediately)

        }
    }

    private var vpnPanel: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Label(model.routeState.title,systemImage:"shield.lefthalf.filled")
                    .font(.subheadline.bold())
                    .foregroundStyle(model.routeState.hasTunnel || model.routeState.scopedTunnel ? Color.orange : Color.primary)
                Spacer()
                Button { model.refreshRoute() } label: { Image(systemName:"arrow.clockwise") }
                    .accessibilityLabel("重新检查 VPN")
            }
            Text(model.routeState.detail).font(.caption.monospaced())
            if !model.routeNote.isEmpty {
                Text(model.routeNote).font(.footnote).foregroundStyle(.orange)
            }
            Text("依据本机 IPv4 路由推测，无法直接读取其他 App 的 VPN 开关。测直连时请先在系统设置关闭 VPN。分流可能让不同目标走不同路径。")
                .font(.caption).foregroundStyle(.secondary)
        }.panel()
        .task {
            while !Task.isCancelled {
                model.refreshRoute()
                do { try await Task.sleep(for:.seconds(2)) } catch { break }
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 14) {
            VStack(spacing: 14) {
                HStack {
                    Image(systemName: "scope").foregroundStyle(.mint)
                    TextField("域名或 IP", text: $model.host)
                        .keyboardType(.URL).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().focused($editing)
                    if model.mode == .tcp {
                        Divider().frame(height: 22)
                        TextField("端口", text: $model.port).keyboardType(.numberPad)
                            .frame(width: 62).focused($editing)
                    }
                }.padding(12).background(.black.opacity(0.23), in: RoundedRectangle(cornerRadius: 12))
                if model.mode == .path {
                    Toggle("在世界地图标注地区", isOn: $model.geo)
                    Text("开启后会将公网跳点 IP 发给 ipwho.is 查询大致地区。位置可能有误，不使用手机 GPS。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack {
                        Text("采样次数").font(.subheadline)
                        Spacer()
                        Picker("次数", selection: $model.count) {
                            ForEach([5,10,30,120], id: \.self) { Text("\($0)").tag($0) }
                        }.pickerStyle(.segmented).frame(width: 200)
                    }
                }
            }.disabled(model.running)
            Button {
                editing = false
                if model.running { model.stop() } else { model.start() }
            } label: {
                Label(model.running ? "停止测试" : (model.mode == .path ? "开始跟踪" : "开始测试"),
                      systemImage: model.running ? "stop.fill" : "play.fill")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }.buttonStyle(.borderedProminent).tint(model.running ? .orange : .mint).foregroundStyle(.black)
        }.panel()
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var metrics: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("平均耗时").font(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text(millis(model.mean)).font(.system(size: 48, weight: .semibold, design: .rounded))
                    .monospacedDigit().foregroundStyle(.mint)
                Text("ms").foregroundStyle(.secondary)
            }
            if model.times.isEmpty {
                Text(model.samples.isEmpty ? "开始测试后显示耗时曲线" : "暂无成功响应")
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 90)
            } else {
                Chart(model.samples) { s in
                    if let ms = s.ms {
                        BarMark(x: .value("序号", s.id), y: .value("毫秒", ms))
                            .foregroundStyle(LinearGradient(colors: [.mint, .cyan.opacity(0.3)],
                                                            startPoint: .top, endPoint: .bottom))
                            .cornerRadius(4)
                    }
                }.chartXScale(domain: 0...((model.samples.last?.id ?? 0) + 1))
                    .chartXAxis(.hidden).frame(height: 118)
            }
            Divider()
            HStack {
                stat("最低 ms", millis(model.times.min()))
                stat("最高 ms", millis(model.times.max()))
                stat("抖动 ms", millis(model.jitter))
                stat(model.mode == .ping ? "未回包率" : "失败率", model.failed)
            }
        }.panel()
        if !model.samples.isEmpty {
            DisclosureGroup("采样明细") {
                ForEach(model.samples) { s in
                    HStack {
                        Text("#\(s.id)")
                        Text(s.detail).foregroundStyle(.secondary)
                        Spacer()
                        Text(millis(s.ms) + " ms").monospacedDigit()
                    }.font(.footnote).padding(.top, 6)
                }
            }.panel()
        }
    }
}

struct RouteView: View {
    let hops: [Hop]
    @EnvironmentObject var lab: Lab
    private func tintFor(_ ms:Double) -> Color { ms < 80 ? .mint : (ms < 200 ? .yellow : .red) }
    private var distance: Double {
        zip(located,located.dropFirst()).reduce(0.0) { sum,pair in
            guard let a = pair.0.place, let b = pair.1.place else { return sum }
            return sum + CLLocation(latitude:a.latitude,longitude:a.longitude).distance(from:CLLocation(latitude:b.latitude,longitude:b.longitude))/1000
        }
    }
    @State private var camera: MapCameraPosition = .rect(.world)
    @State private var selected: Int?
    @State private var globe = false
    @State private var reset = 0
    private var paths:[String] {
        var list=[String]()
        for h in located {
            guard let name=Insights.carrier(h.place?.connection?.asn) else { continue }
            if list.last != name { list.append(name) }
        }
        return list
    }
    private var located: [Hop] { hops.filter { $0.place != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("路径地图").font(.headline)
                Spacer()
                Button("查看全球") { camera = .rect(.world); selected = nil; reset+=1 }
            }
            Picker("地图模式",selection:$globe) {
                Text("平面地图").tag(false)
                Text("3D 地球").tag(true)
            }.pickerStyle(.segmented)
            if globe {
                RouteGlobe(hops:located,exit:lab.exitPlace,selected:selected,reset:reset)
                Text("拖动旋转 · 双指缩放 · 相邻标记重叠时点选下方跳点。陆地数据来自 Natural Earth（公有领域）。")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
            Map(position: $camera) {
                if let e = lab.exitPlace {
                    Marker("体检出口",systemImage:"arrow.up.right",coordinate:e.point).tint(.purple)
                }
                ForEach(located) { hop in
                    if let place = hop.place {
                        Annotation("", coordinate: place.point) {
                            Text("\(hop.id)").font(.caption.bold()).foregroundStyle(.black)
                                .frame(width: 26, height: 26)
                                .background(selected == hop.id ? Color.white : tintFor(hop.ms), in: Circle())
                                .onTapGesture { selected = hop.id }
                        }
                    }
                }
                ForEach(Array(located.indices.dropFirst()), id: \.self) { i in
                    if let a = located[i-1].place, let b = located[i].place {
                        MapPolyline(coordinates: [a.point,b.point], contourStyle: .geodesic)
                            .stroke(tintFor(located[i].ms), style: StrokeStyle(lineWidth: 2, dash: [5,4]))
                    }
                }
            }.animation(.easeInOut(duration:0.4),value:located.count).mapStyle(.standard(pointsOfInterest: .excludingAll))
                .frame(height: 260).clipShape(RoundedRectangle(cornerRadius: 17))
            }
            if located.isEmpty {
                Text("开启跳点定位后，地图会标出可定位的公网跳点。").font(.caption).foregroundStyle(.secondary)
            }
            if located.count > 1 {
                Text("已知地区连线约 " + String(Int(distance)) + " km").font(.headline)
                Text(located.compactMap { $0.place?.title }.joined(separator:" → ")).font(.footnote)
            }
            if !located.isEmpty {
                Label("已识别的骨干网络",systemImage:"point.3.connected.trianglepath.dotted").font(.headline)
                Text(paths.isEmpty ? "暂无已知线路匹配" : paths.joined(separator:" → ")).font(.footnote).foregroundStyle(.mint)
                Text("根据已定位跳点的 ASN 匹配。经过 CN2 等网络无法证明套餐等级、回程或全程线路。").font(.caption).foregroundStyle(.secondary)
            }
            Text("绿色 <80 ms · 黄色 80–199 ms · 红色 ≥200 ms").font(.caption)
            if let e = lab.exitPlace { Text("紫色为上次体检出口 · " + e.title).font(.caption) }
            Text("已定位 \(located.count) / \(hops.count) 跳 · 按顺序连接已知地区，不代表实际线路。点按已定位的跳点可放大地图。")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(hops) { hop in
                HStack {
                    Text("\(hop.id)").font(.caption.bold()).frame(width: 28, height: 28)
                        .background(Color.mint.opacity(0.14), in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hop.ip.isEmpty ? "*" : hop.ip).font(.subheadline.monospaced())
                        if let p = hop.place { Text(p.operatorName).font(.caption2).foregroundStyle(.mint) }
                        if let carrier=Insights.carrier(hop.place?.connection?.asn) {
                            Text(carrier).font(.caption.bold()).foregroundStyle(.cyan)
                        }
                        Text(hop.label).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(hop.kind == 0 ? "超时" : millis(hop.ms) + " ms")
                        .font(.footnote.monospacedDigit())
                }.foregroundStyle(selected == hop.id ? Color.orange : Color.primary)
                    .contentShape(Rectangle()).onTapGesture {
                        if let place = hop.place {
                            selected = hop.id
                            camera = .region(MKCoordinateRegion(center: place.point,
                                span: MKCoordinateSpan(latitudeDelta: 6, longitudeDelta: 6)))
                        }
                    }
                Divider()
            }
        }.panel()
        .onChange(of:hops.count) { _,n in
            if n==0 { camera = .rect(.world); selected=nil; reset+=1 }
        }
    }
}
