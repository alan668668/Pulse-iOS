import SwiftUI
import Network
import CFNetwork

struct Reading: Identifiable {
    let id: String
    let value: String
    var note = ""
    var good: Bool? = nil
    var location: String? = nil
}

enum Service {
    static let sites = Platform.aiSites + Platform.mediaSites + [
        ("Google","www.google.com"), ("GitHub","github.com"),
        ("Telegram","web.telegram.org"), ("Cloudflare","www.cloudflare.com")
    ]
    static let regions = [("东京","ap-northeast-1"),("新加坡","ap-southeast-1"),("悉尼","ap-southeast-2"),
                          ("法兰克福","eu-central-1"),("伦敦","eu-west-2"),("俄勒冈","us-west-2"),
                          ("弗吉尼亚","us-east-1"),("圣保罗","sa-east-1")].map { ($0.0,"s3.\($0.1).amazonaws.com") }
    static func bytes(_ url: String, via: ProxyConfiguration? = nil) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        if let via { config.proxyConfigurations = [via] }
        config.timeoutIntervalForResource = url.contains("speed.cloudflare") ? 25 : 7
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        guard let endpoint = URL(string: url) else { throw URLError(.badURL) }
        var req = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (data,response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              http.url?.host == endpoint.host else { throw URLError(.badServerResponse) }
        return data
    }

    static func ip(_ source: String, v6: Bool = false) async -> String? {
        guard let d = try? await bytes(source), let text = String(data:d,encoding:.utf8) else { return nil }
        let s = text.trimmingCharacters(in:.whitespacesAndNewlines)
        if v6 { return IPv6Address(s) == nil ? nil : s }
        return IPv4Address(s) == nil ? nil : s
    }
    static func attempt(_ host: String) async -> (Double,String)? {
        guard let url = URL(string:"https://\(host)/") else { return nil }
        return try? await Probe.web(url)
    }
    static func udp() async -> String? {
        await Task.detached { () -> String? in
            var buf = [CChar](repeating:0,count:16)
            guard stun4(&buf) == 1 else { return nil }
            return String(cString:buf)
        }.value
    }
    static var systemProxy: String {
        guard let dict = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String:Any] else { return "未知" }
        let flags = ["HTTPEnable","HTTPSEnable","SOCKSEnable","ProxyAutoConfigEnable","ProxyAutoDiscoveryEnable"]
        let proxy = flags.contains { (dict[$0] as? NSNumber)?.boolValue == true }
        let keys = (dict["__SCOPED__"] as? [String:Any])?.keys.map { $0 } ?? []
        let tunnel = keys.contains { $0.hasPrefix("utun") || $0.hasPrefix("ipsec") || $0.hasPrefix("ppp") }
        return (proxy ? "已配置代理" : "未见代理设置") + (tunnel ? " · 有隧道接口" : " · 未见隧道")
    }
}

@MainActor
final class Lab: ObservableObject {
    @Published var taskName = ""
    @Published var step = ""
    @Published var result = ""
    @Published var exitPlace: Place?
    @Published var addresses: [Reading] = []
    @Published var deepRows:[Reading]=[]
    @Published var dnsRows:[Reading]=[]
    @Published var phases:[Reading]=[]
    @Published var relayRows:[Reading]=[]
    @Published var contestants:[Contestant]=[]
    @Published var trends:[TrendPoint] = (try? JSONDecoder().decode([TrendPoint].self,from:UserDefaults.standard.data(forKey:"pulse.trends") ?? Data())) ?? []
    @Published var nat: [Reading] = []
    @Published var privacy: [Reading] = []
    @Published var services: [Reading] = []
    @Published var checkAddresses: [Reading] = []
    @Published var checkPrivacy: [Reading] = []
    @Published var checkServices: [Reading] = []
    @Published var checkBili: [Reading] = []
    @Published var bili: [Reading] = []
    @Published var regionReference = ""
    @Published var regions: [Reading] = []
    @Published var speeds: [Reading] = []
    @Published var timings: [Double] = []
    @Published var score: Int?
    @Published var history = SavedReport.load()
    @Published var lastPing: String?
    @Published var nodeRows: [Endpoint] = []
    @Published var nodeInfo = ""
    @Published var watch: [Reading] = []
    @Published var previousIP: String?
    private var job: Task<Void,Never>?
    var active: Bool { !taskName.isEmpty }

    func run(_ name: String, operation: @escaping @MainActor () async -> Void) {
        guard job == nil else { return }
        taskName = name
        result = ""
        step = "准备中"
        job = Task {
            await operation()
            result = Task.isCancelled ? "\(name)已停止" : "\(name)已完成"
            job = nil
            taskName = ""
            step = ""
        }
    }
    func stop() { job?.cancel(); step = "正在停止" }
    func save(_ text: String) {
        guard !Task.isCancelled else { return }
        history = SavedReport.add(text, to: history)
    }
    func clearHistory() {
        history = []; trends = []; lastPing = nil
        SavedReport.clear()
        UserDefaults.standard.removeObject(forKey:"pulse.trends")
    }
    func record(_ key:String,_ metric:String,_ value:Double?,unit:String="ms") {
        guard !Task.isCancelled, let value, value.isFinite else { return }
        trends.append(TrendPoint(key:key,metric:metric,unit:unit,value:value))
        if trends.count > 600 { trends.removeFirst(trends.count-600) }
        if let data = try? JSONEncoder().encode(trends) { UserDefaults.standard.set(data,forKey:"pulse.trends") }
    }
    func report(_ rows: [Reading]) -> String {
        rows.map { "\($0.id)  \($0.value)  \($0.note)" + ($0.location.map { " · " + $0 } ?? "") }.joined(separator:"\n")
    }
    func lookupAddresses() async {
        step = "核对出口"
        async let addr4 = Service.ip("https://api.ipify.org")
        async let addr6 = Service.ip("https://api6.ipify.org",v6:true)
        async let second = Service.ip("https://ipv4.icanhazip.com/")
        async let geo = Probe.locate("")
        let (a,b,c,p) = await (addr4,addr6,second,geo)
        if Task.isCancelled { return }
        previousIP = a
        exitPlace = p
        let match: Bool? = a != nil && c != nil ? a == c : nil
        addresses = [
            Reading(id:"IPv4",value:a ?? "未获取",note:"ipify"),
            Reading(id:"IPv4 复核",value:c ?? "未获取",note:"icanhazip"),
            Reading(id:"出口一致性",value:match.map { $0 ? "两次一致" : "存在差异" } ?? "样本不足",good:match),
            Reading(id:"IPv6",value:b ?? "未获取",note:"ipify · 仅说明该请求的出口"),
            Reading(id:"系统配置",value:Service.systemProxy,note:"接口仅供参考，不能确认流量走向")
        ]
        if let p {
            addresses.append(Reading(id:"定位出口",value:p.ip ?? "未知",note:p.title + "  " + p.operatorName))
        }
        if taskName != "网络体检" { save("IP 查询\n" + report(addresses)) }
    }
    func check() async {
        previousIP = nil
        score = nil
        timings = []
        addresses = []
        privacy = []
        exitPlace = nil
        services = []
        checkAddresses = []
        checkPrivacy = []
        checkServices = []
        checkBili = []
        bili = []
        regionReference = ""
        watch = []
        await lookupAddresses()
        guard !Task.isCancelled else { return }
        await reputation()
        guard !Task.isCancelled else { return }
        for i in 1...5 {
            step = "网页响应 \(i)/5"
            if let response = await Service.attempt("www.apple.com") { timings.append(response.0) }
            if Task.isCancelled { return }
        }
        await testSites(false)
        guard !Task.isCancelled else { return }
        let avg = timings.reduce(0,+)/Double(max(timings.count,1))
        let spread = (timings.max() ?? 0) - (timings.min() ?? 0)
        let speedPoints = timings.isEmpty ? 0 : max(0,1-avg/1500)*30
        let stability = timings.count < 2 ? 0 : max(0,1-spread/1000)*15
        checkAddresses = addresses
        checkPrivacy = privacy
        checkServices = services
        checkBili = bili
        let reached = Double(services.filter { $0.good == true }.count)
        record("当前网络","体检网页均值",timings.isEmpty ? nil : avg)
        score = Int((speedPoints + stability + Double(timings.count)*5 + reached*30/Double(Service.sites.count)).rounded())
        save("网络体检  \(score ?? 0) 分\n" + report(addresses + privacy + services + bili))
    }
    func testSites(_ regional: Bool, only names:[String]? = nil) async {
        let list = regional ? Service.regions : Service.sites.filter { names?.contains($0.0) ?? true }
        if regional { regions = [] } else {
            if let names { services.removeAll { names.contains($0.id) } }
            else { services = []; bili = [] }
            regionReference = ""
            step = "查询参考出口地区"
            let place:Place?
            if taskName == "网络体检" { place = exitPlace }
            else { place = await Probe.locate("") }
            if Task.isCancelled { return }
            regionReference = place?.title ?? "未知"
        }
        for base in stride(from:0,to:list.count,by:3) {
            guard !Task.isCancelled else { return }
            let end = min(base+3,list.count)
            step = "\(regional ? "区域" : "服务")响应 \(end)/\(list.count)"
            let batch = await withTaskGroup(of:(Int,Reading).self) { group in
                for i in base..<end {
                    let (name,host) = list[i]
                    group.addTask {
                        async let evidence = Platform.evidence(name)
                        let hit = await Service.attempt(name=="YouTube Premium" ? host+"/premium" : host)
                        let code = hit?.1 ?? "无响应"
                        let good = code.hasPrefix("HTTP 2") || code.hasPrefix("HTTP 3")
                        let value = hit.map { millis($0.0) + " ms" } ?? "失败"
                        let (identified,hint) = await evidence
                        let country = Platform.probeURLs[name] == nil ? nil : (identified ?? "站点地区未知")
                        let note=code+" · "+host+(country == nil ? "" : " · "+Platform.message(code,hint))
                        return (i,Reading(id:name,value:value,note:note,good:good,location:country))
                    }
                }
                var rows:[(Int,Reading)] = []
                for await row in group { rows.append(row) }
                return rows.sorted { $0.0 < $1.0 }.map { $0.1 }
            }
            if Task.isCancelled { return }
            if regional { regions += batch } else { services += batch }
        }
        if regional { save("区域响应\n"+report(regions)) }
        else {
            if Task.isCancelled { return }
            if let names {
                let current = services.filter { names.contains($0.id) }
                save(taskName + " · 参考出口 " + regionReference + "\n" + report(current))
                return
            }
            await bilibili()
            if taskName != "网络体检" { save("服务检测 · 参考出口 " + regionReference + "\n" + report(services + bili)) }
        }
    }

    func inspect() async {
        watch = []
        step = "比较 UDP 与 HTTPS 出口"
        async let stun = Service.udp()
        async let web = Service.ip("https://api.ipify.org")
        async let dns = Probe.lookup("whoami.akamai.net")
        let (u,w,d) = await (stun,web,dns)
        if Task.isCancelled { return }
        watch = [Reading(id:"HTTPS 出口",value:w ?? "未知"),
                 Reading(id:"UDP · STUN",value:u ?? "未收到回复",note:"Cloudflare · IPv4",good:u == nil ? nil : true),
                 Reading(id:"DNS 递归出口",value:d ?? "未知",note:"Akamai 观测值，可能受缓存或合成地址影响")]
        if let w,let u {
            watch.append(Reading(id:"UDP 对比",value:w == u ? "一致" : "出口不同",note:"不同可能来自分流或多出口",good:w==u))
        }
        for (name,ip) in [("DNS 地区",d),("网页地区",w)] {
            if Task.isCancelled { return }
            if let ip, Hop(id:0,ip:ip,ms:0,kind:1).publicIP, let p = await Probe.locate(ip) {
                watch.append(Reading(id:name,value:p.title,note:p.operatorName))
            }
        }
        save("出口对比\n"+report(watch))
    }

    func track() async {
        watch = []
        var last = previousIP
        for i in 1...12 {
            if Task.isCancelled { return }
            step = "出口监测 \(i)/12"
            let ip = await Service.ip("https://api.ipify.org")
            if Task.isCancelled { return }
            let changed = last != nil && ip != nil && ip != last
            watch.insert(Reading(id:"第 \(i) 次",value:ip ?? "失败",note:changed ? "较上次成功结果变化" : "",good:ip != nil && !changed),at:0)
            if let ip { last = ip }
            if i < 12 { try? await Task.sleep(for:.seconds(5)) }
        }
        previousIP = last
        save("出口监测\n"+report(watch))
    }

}
