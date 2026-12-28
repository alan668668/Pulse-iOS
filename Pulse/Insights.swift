import Foundation

enum Insights {
    static let carriers:[Int:String] = [
        4134:"电信 163",4809:"电信 CN2",4837:"联通 169",9929:"联通 9929",
        10099:"联通国际",9808:"移动 CMNET",58453:"移动国际 CMI",58807:"移动 CMIN2",
        2914:"NTT",3491:"PCCW Global",174:"Cogent",6939:"Hurricane Electric",
        1299:"Arelion",2497:"IIJ",17676:"SoftBank",4766:"KT",4637:"Telstra"
    ]
    static func carrier(_ number:Int?) -> String? {
        guard let number, let name=carriers[number] else { return nil }
        return name + " · AS\(number)"
    }
    static func median(_ values:[Double]) -> Double? {
        let v=values.sorted()
        guard !v.isEmpty else { return nil }
        return (v[(v.count-1)/2]+v[v.count/2])/2
    }
    static func jitter(_ values:[Double]) -> Double? {
        guard values.count>1 else { return nil }
        return zip(values,values.dropFirst()).reduce(0.0) { $0+abs($1.0-$1.1) } / Double(values.count-1)
    }
    static func bloat(_ ms:Double) -> String {
        switch ms {
        case ..<5: return "A+"
        case ..<30: return "A"
        case ..<60: return "B"
        case ..<200: return "C"
        case ..<400: return "D"
        default: return "F"
        }
    }
    static func filtering(changeBoth:Int32, changePort:Int32, verified:Bool) -> String {
        guard verified else { return "复测不稳定，无法判断" }
        if changeBoth==1 { return "端点无关过滤" }
        if changeBoth==0 && changePort==1 { return "可能为地址相关过滤" }
        if changeBoth==0 && changePort==0 { return "可能为地址及端口相关过滤" }
        return "服务器未支持或未按要求换源"
    }
    static func mapping(first:String, second:String?, third:String?,verified:Bool) -> String {
        guard verified, let second else { return "样本不足或路径变化" }
        if first==second { return "端点无关映射" }
        guard let third else { return "随目标变化，缺少第三组样本" }
        return second==third ? "地址相关映射" : "地址及端口相关映射"
    }
    static func dns(local:Set<String>, google:Set<String>?, cloud:Set<String>?, wildcard:Bool, privateAnswer:Bool) -> String {
        if wildcard { return "保留域名被解析，疑似改写" }
        guard let google,let cloud,!google.isEmpty,!cloud.isEmpty else { return "加密对照不足" }
        if local.isEmpty { return "系统未解析，公共 DNS 有结果" }
        if privateAnswer && local.isDisjoint(with:google.union(cloud)) { return "出现内网或代理合成地址" }
        if !local.isDisjoint(with:google.union(cloud)) { return "与至少一组对照重合" }
        return google.isDisjoint(with:cloud) ? "三组不同，可能为 CDN 调度" : "系统结果独立，建议复核"
    }
    static func relay(entry:Set<String>, exit:String?, firstAS:Int?, lastAS:Int?) -> String {
        guard !entry.isEmpty,let exit else { return "入口或出口未知" }
        if entry.contains(exit) { return "出口命中入口地址" }
        if let firstAS,let lastAS,firstAS != lastAS { return "跨 ASN，可能存在中转" }
        return "地址不同，可能为多出口或中转"
    }
}

struct RiskSignal:Decodable {
    struct Flags:Decodable {
        let risk_score:Int?
        let is_mobile,is_datacenter,is_vpn,is_proxy,is_tor:Bool?
    }
    let ip:String
    let risk:Flags?
}

struct Reputation: Decodable {
    struct Company: Decodable { let type: String?; let abuser_score: String? }
    let ip: String
    let company: Company?
    let asn: Company?
    let is_datacenter, is_mobile, is_proxy, is_vpn, is_tor, is_abuser: Bool?

    func classification(_ other:RiskSignal?) -> String {
        let f = other?.ip == ip ? other?.risk : nil
        let type = (company?.type ?? asn?.type ?? "").lowercased()
        let hosting = is_datacenter==true || f?.is_datacenter==true || type=="hosting"
        let mobile = is_mobile==true || f?.is_mobile==true
        if hosting && mobile { return "移动与机房信号冲突" }
        if hosting { return "机房 / 托管网络" }
        if mobile { return "移动网络" }
        if ["isp","residential"].contains(type), is_datacenter==false, is_mobile==false {
            return "疑似住宅宽带或 ISP 接入"
        }
        if type=="business" { return "企业网络" }
        return "证据不足"
    }
}

struct TrendPoint: Codable, Identifiable {
    var id=UUID()
    var date=Date()
    let key:String
    let metric:String
    let unit:String
    let value:Double
    var series:String { key+" · "+metric }
}

struct Contestant:Identifiable {
    let id:UUID
    let name:String
    let times:[Double]
    let attempts:Int
    var failure:Double { Double(attempts-times.count)/Double(max(1,attempts))*100 }
    var median:Double? { Insights.median(times) }
    var jitter:Double? { Insights.jitter(times) }
    var download:Double?
    var forward:Double?
    var status = "仅 TCP"
    var region:String?
    var exitStatus:String?
    var risk:Int?
    var services:Int?
    var rating:Double? {
        guard let median,let jitter,attempts>=3 else { return nil }
        return max(0,1-median/500)*45 + max(0,1-jitter/150)*20 + (1-failure/100)*35
    }
}

enum ReportLayout {
    static func masked(_ source:String) -> String {
        var text=source
        let patterns=[
            #"\[[0-9a-fA-F:%.]+\](?::\d+)?"#,
            #"(?<![\da-fA-F:])(?:[\da-fA-F]{0,4}:){3,}[\da-fA-F:.%]*"#,
            #"(?<![\da-fA-F:])(?:[\da-fA-F]{0,4})::[\da-fA-F:.%]*"#,
            #"(?:[0-9]{1,3}\.){3}[0-9]{1,3}(?::\d+)?"#,
            #"(?:[\p{L}\p{N}_-]+\.)+[\p{L}][\p{L}\p{N}-]*(?::\d+)?"#,
            #"(?<![:\w])[a-zA-Z0-9_-]+:\d{2,5}(?![:\d])"#
        ]
        for pattern in patterns {
            text=text.replacingOccurrences(of:pattern,with:"〔已隐藏〕",options:.regularExpression)
        }
        return text
    }
    static func pages(_ lines:[String]) -> [[String]] {
        var result=[[String]](), page=[String]()
        var weight=0
        for line in lines {
            var remaining=line[...]
            while !remaining.isEmpty {
                let segment=String(remaining.prefix(100))
                remaining=remaining.dropFirst(segment.count)
                let cost=1+(segment.count+21)/22
                if weight+cost>38 { result.append(page);page=[];weight=0 }
                page.append(segment)
                weight+=cost
            }
        }
        if !page.isEmpty || result.isEmpty { result.append(page) }
        return result
    }
}

struct SavedReport: Codable, Identifiable {
    let id: UUID
    let date: Date?
    let title: String
    let text: String

    init(_ body: String, date: Date?) {
        self.id = UUID()
        self.date = date
        let line = String(body.prefix { !$0.isNewline })
        title = date == nil ? "旧版报告" : line.components(separatedBy: "  ").first ?? "检测报告"
        text = (date.map { $0.formatted(date: .abbreviated, time: .standard) + "  " } ?? "") + body
    }

    static func load(defaults: UserDefaults = .standard) -> [SavedReport] {
        if let data = defaults.data(forKey: "pulse.reports3"),
           let records = try? JSONDecoder().decode([SavedReport].self, from: data) {
            let raw = defaults.stringArray(forKey: "reports2")
            if raw == nil || raw == records.map(\.text) { return records }
        }
        // Earlier versions embedded a localized timestamp in the report text.
        return (defaults.stringArray(forKey: "reports2") ?? []).map { SavedReport($0, date: nil) }
    }

    static func add(_ body: String, to existing: [SavedReport], defaults: UserDefaults = .standard) -> [SavedReport] {
        let updated = [SavedReport(body, date: Date())] + Array(existing.prefix(29))
        if let encoded = try? JSONEncoder().encode(updated) {
            defaults.set(encoded, forKey: "pulse.reports3")
            // Keep the original export format readable by a previous build.
            defaults.set(updated.map(\.text), forKey: "reports2")
        }
        return updated
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: "pulse.reports3")
        defaults.removeObject(forKey: "reports2")
    }

    var group: String {
        guard let date else { return "旧版记录" }
        if Calendar.current.isDateInToday(date) { return "今天" }
        if Calendar.current.isDateInYesterday(date) { return "昨天" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    var category: String {
        if date == nil { return "旧版" }
        if title.contains("节点") || title.contains("代理") { return "节点" }
        if title.contains("IP") || title.contains("出口") || title.contains("DNS") { return "隐私" }
        if title.contains("带宽") || title.contains("Ping") || title.contains("网页") { return "测速" }
        return "其他"
    }

    var symbol: String {
        switch category {
        case "节点": return "point.3.connected.trianglepath.dotted"
        case "测速": return "speedometer"
        case "隐私": return "checkmark.shield"
        default: return "waveform.path.ecg"
        }
    }
}
