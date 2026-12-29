import SwiftUI
import UniformTypeIdentifiers

struct DNSLogView: View {
    @State private var log: DNSLog?
    @State private var picking = false
    @State private var source: URL?
    @State private var message: String?
    @State private var filter = ""

    private var clients: [DNSLog.Client] {
        guard let log else { return [] }
        if filter.isEmpty { return log.clients }
        return log.clients.filter { $0.id.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        List {
            Section {
                HStack {
                    Glyph(symbol: "doc.text.magnifyingglass", color: .pulseBlue)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("DNS 查询记录").font(.headline)
                        if let log {
                            Text("\(log.clients.count) 个客户端 · \(log.count) 次查询")
                                .font(.subheadline.monospacedDigit())
                            if log.skipped > 0 {
                                Text("已跳过 \(log.skipped) 条无效记录").font(.caption).foregroundStyle(.orange)
                            }
                        } else {
                            Text("按设备查看域名和查询时间").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                if source != nil {
                    ProgressView("正在读取日志…")
                } else {
                    Button { picking = true } label: {
                        Label(log == nil ? "导入 DNS 日志" : "选择新日志替换", systemImage: "square.and.arrow.down")
                    }
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.orange) }
                if log != nil {
                    Button("清空本次记录", role: .destructive) {
                        log = nil
                        filter = ""
                        message = nil
                    }.disabled(source != nil)
                }
            } footer: {
                Text("仅导入已获授权的日志。记录按客户端标识分组，仅在本机内存中查看。查询可能来自后台应用，不能证明访问过网站，也不能判断设备现在是否在线。")
            }
            if log != nil {
                Section("客户端 · 按查询次数排序") {
                    TextField("搜索设备名称或 IP", text: $filter)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    let visible = clients
                    if visible.isEmpty { Text("未找到匹配的设备").foregroundStyle(.secondary) }
                    ForEach(visible) { client in
                        NavigationLink {
                            DNSClientView(client: client)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(client.id).font(.headline)
                                Text("\(client.queries.count) 次查询 · \(client.domains) 个域名")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                if let last = client.queries.first {
                                    Text("最近 \(last.time.formatted(date: .numeric, time: .standard))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }.privacySensitive()
                        }
                    }
                }
            } else {
                Section("文件格式") {
                    Text("UTF-8 编码，每份最多 5 MB、20,000 条。支持 CSV、JSON、JSONL 和常见的 AdGuard Home 查询日志。")
                    Text("CSV 示例").font(.headline)
                    Text("time,client,domain\n2026-12-28 20:00:00,192.168.1.8,example.org")
                        .font(.caption.monospaced()).textSelection(.enabled)
                    Text("支持 ISO 8601、Unix 秒或毫秒。未注明时区的日期按本机时间读取。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
            do {
                source = try result.get()
                message = nil
            } catch { message = "无法选择文件，请重试。" }
        }
        .task(id: source) {
            guard let url = source else { return }
            do {
                let imported = try await DNSLog.read(url)
                try Task.checkCancellation()
                filter = ""
                log = imported
            } catch is CancellationError { return }
            catch {
                message = (error as? DNSLog.Problem)?.errorDescription ?? "无法读取文件，请确认文件已下载且可访问。"
            }
            source = nil
        }
    }
}

private struct DNSClientView: View {
    let client: DNSLog.Client
    @State private var domain = ""

    var body: some View {
        let matches = domain.isEmpty ? client.queries : client.queries.filter {
            $0.domain.localizedCaseInsensitiveContains(domain)
        }
        List {
            Section("\(matches.count) 次查询 · 本机时间 · 最新在前") {
                ForEach(matches) { query in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(query.domain).font(.body.weight(.medium)).textSelection(.enabled)
                        Text(query.time.formatted(date: .numeric, time: .standard))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }.privacySensitive()
                }
                if matches.isEmpty { Text("未找到匹配的域名").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(client.id).navigationBarTitleDisplayMode(.inline)
        .searchable(text: $domain, prompt: "搜索域名")
        .textInputAutocapitalization(.never).autocorrectionDisabled()
    }
}
