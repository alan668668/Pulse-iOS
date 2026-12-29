import Foundation

struct DNSLog: Sendable {
    struct Query: Identifiable, Sendable {
        let id: Int
        let time: Date
        let domain: String
    }
    struct Client: Identifiable, Sendable {
        let id: String
        let queries: [Query]
        let domains: Int
    }

    let clients: [Client]
    let count: Int
    let skipped: Int

    enum Problem: LocalizedError {
        case tooLarge, unsupported, noQueries
        var errorDescription: String? {
            switch self {
            case .tooLarge: return "请分批导入，每份最多 5 MB、20,000 条记录。"
            case .unsupported: return "请使用 UTF-8 编码的 CSV、JSON 或 JSONL，并包含时间、设备和域名。"
            case .noQueries: return "没有可读取的查询，请检查日期格式和字段。"
            }
        }
    }

    private static let limit = 5 * 1024 * 1024

    static func read(_ url: URL) async throws -> DNSLog {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let part = try handle.read(upToCount: 65536), !part.isEmpty {
            try Task.checkCancellation()
            data.append(part)
            guard data.count <= limit else { throw Problem.tooLarge }
        }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> DNSLog {
        guard data.count <= limit else { throw Problem.tooLarge }
        guard var text = String(data: data, encoding: .utf8) else { throw Problem.unsupported }
        if text.first == "\u{feff}" { text.removeFirst() }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let iso = ISO8601DateFormatter()
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.dateFormat = "yyyy-MM-dd HH:mm:ss"

        func date(_ value: String) -> Date? {
            if let number = Double(value), number.isFinite {
                let seconds = number >= 1e11 ? number / 1000 : number
                guard (0..<32503680000).contains(seconds) else { return nil }
                return Date(timeIntervalSince1970: seconds)
            }
            return precise.date(from: value) ?? iso.date(from: value) ?? local.date(from: value)
        }

        var grouped: [String: [Query]] = [:]
        var total = 0
        var accepted = 0
        func add(_ time: String, _ device: String, _ query: String) throws {
            try Task.checkCancellation()
            total += 1
            guard total <= 20000 else { throw Problem.tooLarge }
            let client = device.trimmingCharacters(in: .whitespacesAndNewlines)
            var domain = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if domain.hasSuffix(".") { domain.removeLast() }
            guard !client.isEmpty, client.utf8.count <= 255, !domain.isEmpty, domain.utf8.count <= 253,
                  !domain.contains(".."), !domain.hasPrefix("."),
                  domain.allSatisfy({ $0.isLetter || $0.isNumber || "-._".contains($0) }),
                  time.count <= 64, let stamp = date(time) else { return }
            grouped[client, default: []].append(Query(id: total, time: stamp, domain: domain))
            accepted += 1
        }

        if text.first == "[" || text.first == "{" {
            typealias Row = [String: Any]
            func accept(_ value: Any?) throws {
                let row = value as? Row ?? [:]
                let question = row["question"] as? Row
                let time = row["time"] ?? row["timestamp"] ?? row["T"]
                let client = row["client"] ?? row["ip"] ?? row["IP"] ?? row["device"]
                let domain = row["domain"] ?? row["QH"] ?? question?["name"]
                let stamp = time as? String ?? (time as? NSNumber)?.stringValue ?? ""
                try add(stamp, client as? String ?? "", domain as? String ?? "")
            }
            if let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) {
                let nested = (root as? Row)?["data"] as? [Any]
                if let rows = (root as? [Any]) ?? nested {
                    for row in rows { try accept(row) }
                } else { try accept(root) }
            } else if text.first == "{" {
                for line in text.split(maxSplits: 20000, whereSeparator: \.isNewline) {
                    try accept(try? JSONSerialization.jsonObject(with: Data(line.utf8)))
                }
            } else { throw Problem.unsupported }
        } else {
            let lines = text.split(maxSplits: 20001, whereSeparator: \.isNewline)
            guard let first = lines.first else { throw Problem.noQueries }
            let separator: Character = first.contains("\t") ? "\t" : (first.contains(",") ? "," : ";")
            let headers = fields(first, separator).map { $0.lowercased() }
            guard let t = headers.firstIndex(where: { ["time","timestamp","时间","查询时间"].contains($0) }),
                  let c = headers.firstIndex(where: { ["client","ip","device","client_ip","设备","客户端","客户端ip"].contains($0) }),
                  let d = headers.firstIndex(where: { ["domain","query","qname","域名","查询域名"].contains($0) })
            else { throw Problem.unsupported }
            for line in lines.dropFirst() {
                let values = fields(line, separator)
                if values.count == headers.count { try add(values[t], values[c], values[d]) }
                else { try add("", "", "") }
            }
        }
        guard accepted > 0 else { throw Problem.noQueries }
        let clients = grouped.map { key, queries in
            Client(id: key, queries: queries.sorted { $0.time > $1.time },
                   domains: Set(queries.map(\.domain)).count)
        }.sorted { a, b in
            a.queries.count == b.queries.count ? a.id < b.id : a.queries.count > b.queries.count
        }
        return DNSLog(clients: clients, count: accepted, skipped: total - accepted)
    }

    // One record per line. Quoted fields may contain separators and doubled quotes.
    private static func fields(_ line: Substring, _ separator: Character) -> [String] {
        var parts: [String] = []
        var quoted = false
        var field = ""
        var i = line.startIndex
        while i < line.endIndex {
            let char = line[i]
            line.formIndex(after: &i)
            if char == "\"" {
                if quoted && i < line.endIndex && line[i] == "\"" {
                    field.append(char)
                    line.formIndex(after: &i)
                } else { quoted.toggle() }
            } else if !quoted && char == separator {
                guard parts.count < 256 else { return [] }
                parts.append(field.trimmingCharacters(in: .whitespaces))
                field = ""
            } else { field.append(char) }
        }
        guard !quoted else { return [] }
        parts.append(field.trimmingCharacters(in: .whitespaces))
        return parts
    }
}
