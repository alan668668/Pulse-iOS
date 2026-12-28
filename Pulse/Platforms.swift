import Foundation

enum Platform {
    static let aiSites = [
        ("ChatGPT","chatgpt.com"), ("Gemini","gemini.google.com"), ("Claude","claude.ai"),
        ("Grok","grok.com"), ("Copilot","copilot.microsoft.com"),
        ("Perplexity","www.perplexity.ai"), ("DeepSeek","chat.deepseek.com")
    ]
    static let mediaSites = [
        ("YouTube","www.youtube.com"), ("Netflix","www.netflix.com"),
        ("Disney+","www.disneyplus.com"), ("TikTok","www.tiktok.com"),
        ("YouTube Premium","www.youtube.com"), ("HBO Max","www.hbomax.com"),
        ("Prime Video","www.primevideo.com"), ("巴哈姆特動畫瘋","anime.gamer.com.tw"),
        ("DMM TV","tv.dmm.com"), ("ABEMA","abema.tv"), ("Hami Video","hamivideo.hinet.net")
    ]
    static let ai = aiSites.map { $0.0 }
    static let media = mediaSites.map { $0.0 }
    static let probeURLs:[String:String] = {
        var urls=Dictionary(uniqueKeysWithValues:(aiSites+mediaSites).map { ($0.0,"https://"+$0.1+"/") })
        for (name,host) in aiSites where ["ChatGPT","Claude","Grok","Perplexity"].contains(name) {
            urls[name]="https://"+host+"/cdn-cgi/trace"
        }
        urls["YouTube Premium"]="https://www.youtube.com/premium"
        urls["Netflix"]="https://www.netflix.com/title/81280792"
        return urls
    }()
    static func restriction(_ text:String) -> String? {
        // Inspect visible headings only. Embedded translation dictionaries can contain every error.
        let pattern = #"(?is)<(title|h1|h2|p)\b[^>]*>([^<>]{1,300})</\1>"#
        guard let re=try? NSRegularExpression(pattern:pattern) else { return nil }
        for match in re.matches(in:text,range:NSRange(text.startIndex...,in:text)) {
            guard let range=Range(match.range(at:2),in:text) else { continue }
            let line=text[range].lowercased()
            if ["not available in your country","unavailable in your region","not available in your region",
                "not supported in your country","not available in your location","地区暂不支持","所在地區無法",
                "お住まいの地域では","日本国内でのみ"].contains(where:{ line.contains($0) }) { return "页面提示地区受限" }
            if ["verify you are human","just a moment...","access denied","请完成人机验证"].contains(where:{ line.contains($0) }) {
                return "访问验证或拦截"
            }
            if ["sign in to continue","log in to continue","请先登录","請先登入"].contains(where:{ line.contains($0) }) {
                return "页面要求登录"
            }
        }
        return nil
    }
    static let zoneURL = "https://api.bilibili.com/x/web-interface/zone"
    static let sampleURL = "https://api.bilibili.com/pgc/player/web/playurl?avid=18281381&cid=29892777&ep_id=183799&qn=0&fnval=16&fnver=0&module=bangumi&otype=json"

    static func region(_ name:String, text:String) -> String? {
        let patterns:[String]
        switch name {
        case "ChatGPT","Claude","Grok","Perplexity":
            patterns = [#"(?m)^loc=([A-Z]{2})\r?$"#]
        case "YouTube","YouTube Premium":
            patterns = [#""GL"\s*:\s*"([A-Z]{2})""#, #""countryCode"\s*:\s*"([A-Z]{2})""#]
        case "Netflix":
            patterns = [#""(?:currentCountry|countryOfRequest)"\s*:\s*\{[^{}]{0,180}"id"\s*:\s*"([A-Z]{2})""#,
                        #""id"\s*:\s*"([A-Z]{2})"\s*,\s*"countryName"\s*:"#]
        case "Gemini":
            patterns = [#",2,1,200,"([A-Z]{3})""#, #""countryCode"\s*:\s*"([A-Z]{2})""#]
        case "Disney+":
            patterns = [#""(?:GeolocatedCountry|countryCode)"\s*:\s*"([A-Za-z]{2})""#]
        case "TikTok":
            patterns = [#""webapp\.app-context"\s*:\s*\{.{0,4000}?"region"\s*:\s*"([A-Z]{2})""#,
                        #""(?:regionCode|currentRegion)"\s*:\s*"([A-Z]{2})""#]
        case "Prime Video":
            patterns = [#""currentTerritory"\s*:\s*"([A-Z]{2})""#]
        case "巴哈姆特動畫瘋":
            patterns = [#"data-geo=["']([A-Za-z]{2})["']"#]
        case "Copilot","HBO Max","DeepSeek","ABEMA","Hami Video","DMM TV":
            patterns = [#""(?:userCountryCode|geoCountryCode|currentCountryCode|detectedCountry)"\s*:\s*"([A-Za-z]{2})""#]
        default: return nil
        }
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern:pattern) else { continue }
            let matches = re.matches(in:text,range:NSRange(text.startIndex...,in:text))
            let codes = Set(matches.compactMap { match -> String? in
                guard let range = Range(match.range(at:1),in:text) else { return nil }
                return String(text[range]).uppercased()
            })
            if codes.count > 1 { return nil }
            if let code = codes.first, !["XX","ZZ","T1"].contains(code) { return code }
        }
        return nil
    }

    static func label(_ code:String) -> String {
        let aliases = ["USA":"US","HKG":"HK","MAC":"MO","TWN":"TW","JPN":"JP","KOR":"KR",
                       "SGP":"SG","CHN":"CN","GBR":"GB","AUS":"AU","CAN":"CA","DEU":"DE",
                       "FRA":"FR","NLD":"NL","IND":"IN","MYS":"MY"]
        let region = aliases[code] ?? code
        let title = Locale(identifier:"zh_Hans").localizedString(forRegionCode:region)
        return title.map { $0 != code ? "\($0) · \(code)" : code } ?? code
    }

    static func biliZone(_ data:Data?) -> String {
        guard let data, let obj = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              obj["code"] as? Int == 0, let zone = obj["data"] as? [String:Any] else { return "未知" }
        let country = zone["country"] as? String
        let province = zone["province"] as? String
        var names:[String] = []
        for name in [country,province].compactMap({ $0 }) where !name.isEmpty && !names.contains(name) {
            names.append(name)
        }
        return names.isEmpty ? "未知" : names.joined(separator:" · ")
    }

    struct Playback {
        let title:String
        let detail:String
        let good:Bool?
    }
    static func playback(_ data:Data?) -> Playback {
        guard let data, let obj = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let code = obj["code"] as? Int else {
            return Playback(title:"无法判断",detail:"网络、接口或验证页异常",good:nil)
        }
        let message = (obj["message"] as? String) ?? (obj["msg"] as? String) ?? ""
        let codeInfo = "接口码 \(code)"
        if code == 0 {
            let result = (obj["result"] ?? obj["data"]) as? [String:Any]
            let dash = result?["dash"] as? [String:Any]
            let video = (dash?["video"] as? [[String:Any]]) ?? []
            let durl = (result?["durl"] as? [[String:Any]]) ?? []
            func isMediaURL(_ value:Any?) -> Bool {
                guard let text = value as? String, let url = URL(string:text), url.host != nil else { return false }
                return url.scheme == "https" || url.scheme == "http"
            }
            if video.contains(where:{ isMediaURL($0["baseUrl"] ?? $0["base_url"]) }) ||
                durl.contains(where:{ isMediaURL($0["url"]) }) {
                return Playback(title:"样本返回播放地址",detail:codeInfo,good:true)
            }
            return Playback(title:"未返回播放地址",detail:codeInfo,good:nil)
        }
        if code == -101 || ["登录","會員","会员","付费","大會員"].contains(where:{ message.contains($0) }) {
            return Playback(title:"需要登录或会员",detail:codeInfo,good:nil)
        }
        if ["地区限制","区域限制","所在地區","所在地区","地區限制","仅限港澳台","area limit"].contains(where:{ message.contains($0) }) {
            return Playback(title:"样本受地区限制",detail:codeInfo,good:false)
        }
        if [-352,-412,-509].contains(code) { return Playback(title:"触发风控或限流",detail:codeInfo,good:nil) }
        return Playback(title:code == -10403 ? "样本访问受限" : "无法判断",detail:codeInfo+" · 可能为版权、权限或样本变更",good:nil)
    }
}

#if !IMPORT_TESTS
extension Platform {
    // Read only a bounded prefix. Never store response bodies, IP traces or media URLs.
    static func read(_ raw:String, limit:Int) async -> Data? {
        guard let (body,status)=await fetch(raw,limit:limit),(200...299).contains(status) else { return nil }
        return body
    }
    static func fetch(_ raw:String, limit:Int) async -> (Data,Int)? {
        guard !Task.isCancelled, let url = URL(string:raw) else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForResource = 8
        let session = URLSession(configuration:config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:6)
        if url.host == "api.bilibili.com" {
            request.setValue("https://www.bilibili.com/",forHTTPHeaderField:"Referer")
        }
        do {
            let (bytes,response) = try await session.bytes(for:request)
            guard let http = response as? HTTPURLResponse,
                  http.url?.scheme == "https", http.url?.host == url.host else { return nil }
            if !(200...299).contains(http.statusCode) { return (Data(),http.statusCode) }
            var result = Data()
            for try await byte in bytes {
                if Task.isCancelled { return nil }
                result.append(byte)
                if result.count >= limit { break }
            }
            return (result,http.statusCode)
        } catch { return nil }
    }
    static func evidence(_ name:String) async -> (String?,String?) {
        guard let url = probeURLs[name] else { return (nil,nil) }
        let edge = url.hasSuffix("/cdn-cgi/trace")
        guard let (data,status) = await fetch(url,limit:edge ? 4096 : 524288) else { return (nil,nil) }
        if !(200...299).contains(status) {
            let code="HTTP \(status)"
            return (nil,(edge ? "边缘回显 " : "页面探测 ")+code+" · "+message(code,nil))
        }
        let text=String(decoding:data,as:UTF8.self)
        let location=region(name,text:text).map { (edge ? "站点边缘识别 " : "站点页面识别 ") + label($0) }
        return (location,restriction(text))
    }
    static func message(_ code:String,_ restriction:String?) -> String {
        if let restriction { return restriction }
        switch code {
        case "HTTP 451": return "请求因法律限制不可用"
        case "HTTP 429": return "请求限流"
        case "HTTP 403": return "被拒绝，原因未知"
        case "HTTP 401": return "需要认证"
        default: return code.hasPrefix("HTTP 2") ? "网页可达，权限未知" : "权限未知"
        }
    }

}

extension Lab {
    func bilibili() async {
        bili = []
        step = "B 站港澳台样本"
        async let zone = Platform.read(Platform.zoneURL,limit:16384)
        async let playback = Platform.read(Platform.sampleURL,limit:262144)
        let (z,p) = await (zone,playback)
        guard !Task.isCancelled else { return }
        let result = Platform.playback(p)
        bili = [Reading(id:"B 站识别地区",value:Platform.biliZone(z)),
                Reading(id:"港澳台样本",value:result.title,note:result.detail,good:result.good)]
        if taskName == "B 站港澳台检测" { save("B 站港澳台检测\n"+report(bili)) }
    }
}
#endif
