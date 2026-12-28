import SwiftUI
import Charts

struct ReportRow: View {
    let entry: SavedReport
    var body: some View {
        HStack(spacing: 12) {
            Glyph(symbol: entry.symbol, color: entry.category == "节点" ? .purple : (entry.category == "测速" ? .pulseGreen : .pulseBlue))
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title).font(.subheadline.bold()).lineLimit(2)
                if let date = entry.date {
                    Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(String(entry.text.prefix(18))).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if entry.title == "网络体检", let score = entry.text.components(separatedBy: "网络体检  ").dropFirst().first?.split(separator: "\n").first {
                Text(String(score)).font(.subheadline.bold()).foregroundStyle(Color.pulseBlue)
            }
        }
    }
}

struct Records: View {
    @EnvironmentObject private var lab: Lab
    @State private var days = 7
    @State private var category = "全部类型"
    @State private var confirmClear = false
    @State private var series = ""
    private var since: Date {
        Calendar.current.date(byAdding: .day, value: 1-days, to: Calendar.current.startOfDay(for: Date())) ?? .distantPast
    }
    private var entries: [SavedReport] {
        lab.history.filter { ($0.date ?? .distantFuture) >= since && (category == "全部类型" || $0.category == category) }
    }
    private var grouped: [String] {
        var seen = Set<String>()
        return entries.map(\.group).filter { seen.insert($0).inserted }
    }

    var body: some View {
        PulsePage {
            HStack {
                Text("历史").font(.largeTitle.bold())
                Spacer()
                if !entries.isEmpty {
                    let bundle = entries.map { ReportLayout.masked($0.text) }.joined(separator: "\n\n")
                    ShareLink(item: bundle) { Image(systemName: "square.and.arrow.up").pulseCircle() }
                        .accessibilityLabel("分享筛选后的脱敏文本")
                }
                Button(role: .destructive) { confirmClear = true } label: { Image(systemName: "trash").pulseCircle() }
                    .disabled(lab.history.isEmpty && lab.trends.isEmpty).accessibilityLabel("清空记录")
            }
            PulseColumns {
                Picker("时间范围", selection: $days) {
                    ForEach([7, 30, 90], id: \.self) { Text("近 \($0) 天").tag($0) }
                }.pickerStyle(.segmented)
                TrendChart(points: lab.trends.filter { $0.date >= since }, selection: $series)
            } secondary: {
                HStack {
                    Text("检测报告").font(.headline)
                    Spacer()
                    Picker("报告类别", selection: $category) {
                        ForEach(["全部类型", "节点", "测速", "隐私", "其他", "旧版"], id: \.self) { Text($0).tag($0) }
                    }.labelsHidden()
                }
                if entries.isEmpty {
                    Text("暂无符合条件的记录").foregroundStyle(.secondary)
                }
                ForEach(grouped, id: \.self) { day in
                    Text(day).font(.subheadline.bold())
                    VStack(spacing: 12) {
                        ForEach(entries.filter { $0.group == day }) { entry in
                            DisclosureGroup {
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(entry.text).font(.caption.monospaced()).textSelection(.enabled)
                                    ReportButton(text: entry.text)
                                    ShareLink(item: entry.text) { Label("分享原始文本", systemImage: "square.and.arrow.up") }
                                }.padding(.vertical, 10)
                            } label: { ReportRow(entry: entry).foregroundStyle(Color.primary) }
                            if entry.id != entries.last(where: { $0.group == day })?.id { Divider() }
                        }
                    }.panel()
                }
                Text("仅保留最近 30 份报告和 600 次指标。旧版记录单独列出，不参与日期筛选。右上角导出会尝试隐藏常见 IP 和域名，分享前请核对。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("清空所有本机报告和趋势？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空全部记录", role: .destructive) { lab.clearHistory() }
        }
    }
}

private struct TrendChart: View {
    @Environment(\.pulseWide) private var wide
    let points: [TrendPoint]
    @Binding var selection: String
    private var keys: [String] {
        var seen = Set<String>()
        return points.reversed().map(\.series).filter { seen.insert($0).inserted }
    }

    var body: some View {
        let key = keys.contains(selection) ? selection : keys.first ?? ""
        let values = points.filter { $0.series == key }
        VStack(alignment: .leading, spacing: 12) {
            if let last = values.last {
                Picker("指标", selection: Binding(get: { key }, set: { selection = $0 })) {
                    ForEach(keys, id: \.self) { Text($0).tag($0) }
                }.labelsHidden()
                let numbers = values.map(\.value)
                HStack(alignment: .firstTextBaseline) {
                    Text(millis(numbers.reduce(0,+) / Double(numbers.count)) + " " + last.unit)
                        .font(.title.bold().monospacedDigit())
                    Spacer()
                    Text("\(values.count) 次均值").font(.caption).foregroundStyle(.secondary)
                }
                Chart(values) { point in
                    AreaMark(x: .value("日期", point.date), y: .value("测量值", point.value))
                        .foregroundStyle(LinearGradient(colors: [Color.pulseBlue.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("日期", point.date), y: .value("测量值", point.value)).foregroundStyle(Color.pulseBlue)
                    PointMark(x: .value("日期", point.date), y: .value("测量值", point.value)).foregroundStyle(Color.pulseBlue)
                }.frame(height: wide ? 270 : 148)
                Text("最低 \(millis(numbers.min())) · 中位 \(millis(Insights.median(numbers))) · 最高 \(millis(numbers.max())) \(last.unit)").font(.caption)
                Text("最近 \(last.date.formatted())。同协议、同端点的不同账号合并统计。").font(.caption2).foregroundStyle(.secondary)
            } else {
                Label("暂无趋势数据", systemImage: "chart.xyaxis.line").font(.headline)
                Text("完成体检、测速或节点采样后显示有效指标。").font(.subheadline).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }
}
