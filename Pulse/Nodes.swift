import Foundation
import Network

struct Endpoint: Identifiable {
    let id = UUID()
    let host: String
    let port: UInt16
    let kind: String
    var user: String?
    var password: String?
    var serverName: String?
    var alpn: [String] = []
    // Presentation only. Never use a subscription label as a network destination.
    var displayName: String?
    func labeled(_ source: String?) -> Endpoint {
        guard let source else { return self }
        let name = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80,
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return self }
        var copy = self
        copy.displayName = name
        return copy
    }
    var ms: Double?
    var detail = "待测"
    var samples: [Double] = []
    var attempts = 0
    var summary: String {
        guard attempts > 0 else { return detail }
        var info = "\(detail) · \(samples.count)/\(attempts) 次响应"
        if samples.count > 1 {
            let range = (samples.max() ?? 0) - (samples.min() ?? 0)
            info += String(format:" · 极差 %.1f ms",range)
        }
        return info
    }
    var trendKey:String { kind.uppercased()+" "+address }
    var forwarding: Bool { ["anytls","http","https","socks","socks5"].contains(kind) }
    var udpOnly: Bool { ["hy2","hysteria2","tuic"].contains(kind) }
    var address: String { (host.contains(":") ? "[\(host)]" : host) + ":\(port)" }
    @available(macOS 14.0, *)
    var proxy: ProxyConfiguration {
        let ep = NWEndpoint.hostPort(host:NWEndpoint.Host(host),port:NWEndpoint.Port(rawValue:port)!)
        var config = kind.hasPrefix("socks") ? ProxyConfiguration(socksv5Proxy:ep) :
            ProxyConfiguration(httpCONNECTProxy:ep,tlsOptions:kind == "https" ? NWProtocolTLS.Options() : nil)
        config.allowFailover = false
        if let user { config.applyCredential(username:user,password:password ?? "") }
        return config
    }
}

enum Importer {
    static func decode(_ text:String) -> String? {
        var s = text.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
        s += String(repeating:"=",count:(4-s.count%4)%4)
        guard let bytes = Data(base64Encoded:s) else { return nil }
        return String(data:bytes,encoding:.utf8)
    }
    static func endpoint(_ host:String?,_ port:String?,_ type:String?,_ user:String?=nil,_ password:String?=nil,_ serverName:String?=nil,_ alpn:String?=nil) -> Endpoint? {
        let kind = type?.lowercased() ?? "tcp"
        guard ["tcp","anytls","ss","vmess","vless","trojan","hysteria2","hy2","tuic","http","https","socks","socks5"].contains(kind),
              let raw = host, let n = UInt16(port ?? ""), n>0 else { return nil }
        let h = raw.trimmingCharacters(in:CharacterSet(charactersIn:"[]"))
        guard !h.isEmpty, h.utf8.count<=253,
              h.allSatisfy({ $0.isLetter || $0.isNumber || ".-:".contains($0) }),
              !h.contains(":") || IPv6Address(h) != nil else { return nil }
        if kind == "anytls" {
            let sni = serverName?.trimmingCharacters(in:.whitespacesAndNewlines)
            if let sni, sni.utf8.count > 253 || !sni.allSatisfy({ $0.isLetter || $0.isNumber || ".-:".contains($0) }) { return nil }
            let protocols = (alpn ?? "").split(separator:",").map { $0.trimmingCharacters(in:.whitespaces) }
            guard protocols.count <= 8, protocols.allSatisfy({ !$0.isEmpty && $0.utf8.count < 256 && !$0.contains("\0") }) else { return nil }
            return Endpoint(host:h,port:n,kind:kind,password:password,serverName:sni == "" ? nil : sni,alpn:protocols)
        }
        let auth = ["socks","socks5","http","https"].contains(kind)
        return Endpoint(host:h,port:n,kind:kind,user:auth ? user : nil,password:auth ? password : nil)
    }
    static func uri(_ line:String) -> Endpoint? {
        if !line.contains("://") && line.contains(where: { $0.isWhitespace }) { return nil }
        if !line.contains("://") && ["port","password","username","sni","server","servername","type"].contains(String(line.prefix(while:{ $0 != ":" }))) { return nil }
        var s = line.contains("://") ? line : "tcp://" + line
        if s.hasPrefix("vmess://"), let decoded = decode(String(s.dropFirst(8))),
           let obj = try? JSONSerialization.jsonObject(with:Data(decoded.utf8)) as? [String:Any] {
            return endpoint(obj["add"] as? String,obj["port"].map { String(describing:$0) },"vmess")?.labeled(obj["ps"] as? String)
        }
        let alias = URLComponents(string: s)?.fragment
        if s.hasPrefix("ss://") && !s.contains("@"),
           let payload = s.dropFirst(5).split(separator:"#").first,
           let decoded = decode(String(payload)), let server = decoded.split(separator:"@").last {
            s = "ss://" + server
        }
        guard let u = URLComponents(string:s) else { return nil }
        if u.scheme?.lowercased() == "anytls" {
            func item(_ names:[String]) -> String? {
                u.queryItems?.first { names.contains($0.name.lowercased()) }?.value
            }
            let secret = u.password ?? u.user ?? item(["password"])
            let sni = item(["sni","peer","servername","server_name","host"])
            return endpoint(u.host,String(u.port ?? 443),"anytls",nil,secret,sni,item(["alpn"]))?.labeled(alias)
        }
        guard let port = u.port else { return nil }
        let credential = ["socks","socks5","http","https"].contains(u.scheme?.lowercased() ?? "")
        return endpoint(u.host,String(port),u.scheme,credential ? u.user : nil,credential ? u.password : nil)?.labeled(alias)
    }
    static func parse(_ text:String) -> [Endpoint] {
        let input = text.trimmingCharacters(in:.whitespacesAndNewlines)
        let body = input.contains(":") ? input : (decode(input.filter { !$0.isWhitespace }) ?? input)
        var nodes:[Endpoint] = []
        var fields:[String:String] = [:]
        var seen = Set<[String]>()
        func add(_ node:Endpoint?) {
            if let node, nodes.count < 100, seen.insert([node.kind,node.address,node.user ?? "",node.password ?? "",node.serverName ?? "",node.alpn.joined(separator:",")]).inserted {
                nodes.append(node)
            }
        }
        if let json = try? JSONSerialization.jsonObject(with:Data(body.utf8)) {
            let objects:[[String:Any]]
            if let config = json as? [String:Any] {
                objects = config["outbounds"] as? [[String:Any]] ?? [config]
            } else {
                objects = json as? [[String:Any]] ?? []
            }
            for obj in objects where (obj["type"] as? String)?.lowercased() == "anytls" {
                guard let rawPort = obj["server_port"] else { continue }
                let tls = obj["tls"] as? [String:Any]
                let alpns = (tls?["alpn"] as? [String])?.joined(separator:",") ?? (tls?["alpn"] as? String)
                add(endpoint(obj["server"] as? String,String(describing:rawPort),"anytls",
                             nil,obj["password"] as? String,tls?["server_name"] as? String,alpns)?.labeled(obj["tag"] as? String))
                if nodes.count >= 100 { break }
            }
            if !nodes.isEmpty { return nodes }
        }
        func flush() {
            var type = fields["type"]
            if type == "http" && fields["tls"] == "true" { type = "https" }
            if type != nil { add(endpoint(fields["server"],fields["port"],type,fields["username"],fields["password"],fields["sni"] ?? fields["servername"],fields["alpn"])?.labeled(fields["name"])) }
            fields = [:]
        }
        // Preserve commas inside quoted passwords and inline ALPN arrays.
        func parts(_ line:String) -> [String] {
            var result:[String] = []
            var current = ""
            var quote:Character?
            var array = false
            for ch in line {
                if ch == quote { quote = nil }
                else if quote == nil {
                    if ch == "'" || ch == "\"" { quote = ch }
                    else if ch == "[" { array = true }
                    else if ch == "]" { array = false }
                    else if ch == "," && !array { result.append(current); current = ""; continue }
                    else if ch == "#" && current.last?.isWhitespace == true { break }
                }
                current.append(ch)
            }
            result.append(current)
            return result
        }
        let trim = CharacterSet(charactersIn:" \t{}\"'")
        var alpnIndent:Int?
        for raw in body.split(whereSeparator:\.isNewline) {
            let line = raw.trimmingCharacters(in:.whitespaces)
            if line.hasPrefix("#") { continue }
            let indent = raw.prefix(while:{ $0.isWhitespace }).count
            if let base = alpnIndent, indent > base && line.hasPrefix("- ") && !line.contains(":") {
                let next = String(line.dropFirst(2)).trimmingCharacters(in:trim)
                fields["alpn"] = [fields["alpn"],next].compactMap { $0 }.joined(separator:",")
                continue
            }
            alpnIndent = line == "alpn:" ? indent : nil
            if line.hasPrefix("-") || line == "proxies:" { flush() }
            let entry = line.hasPrefix("- ") ? String(line.dropFirst(2)) : line
            if let node = uri(entry) { add(node); continue }
            for kv in parts(entry) {
                let pair = kv.split(separator:":",maxSplits:1)
                guard pair.count == 2 else { continue }
                let key = pair[0].trimmingCharacters(in:trim)
                if ["name","server","type","port","username","password","tls","sni","servername","alpn"].contains(key) {
                    let value = pair[1].trimmingCharacters(in:trim)
                    fields[key] = key == "alpn" ? value.filter { !"[]\"'".contains($0) } : value
                }
            }
            if nodes.count >= 100 { break }
        }
        flush()
        return nodes
    }
}

#if !IMPORT_TESTS
extension Lab {
    func loadNodes(_ input:String, remote:Bool) async {
        var text = input
        if remote {
            step = "读取 HTTPS 订阅"
            guard let url = URL(string:input),url.scheme == "https",url.host != nil,
                  let data = try? await Service.bytes(input),data.count <= 2_000_000,
                  let body = String(data:data,encoding:.utf8) else {
                nodeInfo = "订阅读取失败，请检查 HTTPS 地址或粘贴订阅内容"
                return
            }
            text = body
        }
        if Task.isCancelled { return }
        guard text.utf8.count <= 2_000_000 else { nodeInfo = "内容超过 2 MB"; return }
        let nodes = await Task.detached { Importer.parse(text) }.value
        guard !Task.isCancelled else { return }
        if !nodes.isEmpty { nodeRows = nodes; contestants=[]; relayRows=[] }
        nodeInfo = nodes.isEmpty ? "未识别出有效节点，已保留原列表" : "本次导入 \(nodes.count) 个端点，已去重"
    }
    func benchmark(forward:Bool,repeatCount:Int) async {
        for i in nodeRows.indices {
            nodeRows[i].ms = nil
            nodeRows[i].samples = []
            nodeRows[i].attempts = 0
            nodeRows[i].detail = "待测"
        }
        for i in nodeRows.indices {
            if Task.isCancelled { return }
            let n = nodeRows[i]
            step = "节点 \(i+1)/\(nodeRows.count)"
            if n.udpOnly || (forward && !n.forwarding) {
                nodeRows[i].detail = "需对应客户端"
                continue
            }
            for j in 1...repeatCount {
                if Task.isCancelled { return }
                step = "节点 \(i+1)/\(nodeRows.count) · 采样 \(j)/\(repeatCount)"
                do {
                    let time:Double
                    let label:String
                    if forward && n.kind == "anytls" {
                        let hit = try await AnyTLSCheck().run(n)
                        time = hit.0
                        label = hit.1
                    } else if forward {
                        let hit = try await Probe.web(URL(string:"https://www.apple.com/")!,via:n.proxy)
                        time = hit.0
                        label = "转发 " + hit.1
                    } else {
                        time = try await TCPCheck().run(n.host,n.port)
                        label = "TCP 连通"
                    }
                    if Task.isCancelled { return }
                    nodeRows[i].samples.append(time)
                    let series = nodeRows[i].samples
                    nodeRows[i].ms = series.reduce(0,+)/Double(series.count)
                    nodeRows[i].detail = label
                } catch {
                    if Task.isCancelled { return }
                    if nodeRows[i].samples.isEmpty {
                        nodeRows[i].detail = (error as? AnyTLSFailure)?.title ?? (forward ? "转发失败" : "TCP 失败")
                    }
                }
                nodeRows[i].attempts = j
                if j < repeatCount { try? await Task.sleep(for:.milliseconds(300)) }
            }
            record(n.trendKey,forward ? "转发均值" : "TCP 均值",nodeRows[i].ms)
        }
        save((forward ? "代理网页响应" : "节点 TCP") + "\n" + nodeReport)
    }
    var nodeReport:String {
        nodeRows.map { "\($0.kind) \($0.address) \($0.summary) · 均值 \(millis($0.ms)) ms" }.joined(separator:"\n")
    }
}

#endif
