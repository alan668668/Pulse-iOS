import Foundation

@main
struct NodeTests {
    static func testReportHistory() {
        let suite = "pulse.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = "2026年12月1日  带宽与负载\n下载  18 Mbps"
        defaults.set([old], forKey: "reports2")
        var rows = SavedReport.load(defaults: defaults)
        precondition(rows.first?.text == old && rows.first?.date == nil)
        rows = SavedReport.add("网络体检  86 分\nIPv4  192.0.2.1", to: rows, defaults: defaults)
        let restored = SavedReport.load(defaults: defaults)
        precondition(restored.count == 2 && restored.last?.text == old)
        precondition(restored[0].title == "网络体检" && restored[0].date != nil)
        precondition(restored[0].id == rows[0].id)
        for i in 1...32 {
            rows = SavedReport.add("节点 TCP\n\(i)", to: rows, defaults: defaults)
        }
        precondition(rows.count == 30 && rows.first?.category == "节点")
        precondition(defaults.stringArray(forKey: "reports2") == rows.map(\.text))
        SavedReport.clear(defaults: defaults)
        precondition(SavedReport.load(defaults: defaults).isEmpty)
    }

    static func testLocalNetwork() throws {
        let services: [WiFiDevice.Advertisement] = [
            .init(name: "TV", service: "_airplay._tcp", host: "TV.local.", addresses: ["192.0.2.2"]),
            .init(name: "Audio", service: "_raop._tcp", host: "tv.local", addresses: ["2001:db8::2"]),
            .init(name: "TV", service: "_http._tcp", host: "tv2.local.", addresses: ["192.0.2.3"]),
            .init(name: "Self", service: "_http._tcp", host: "phone.local.", addresses: ["192.0.2.4"])
        ]
        let found = WiFiDevice.group(services, excluding: ["192.0.2.4"])
        precondition(found.count == 2 && found[0].id == "tv.local")
        precondition(found[0].name == "TV" && found[0].services.count == 2 && found[0].addresses.count == 2)
        precondition(WiFiDevice.group([], excluding: []).isEmpty)

        let csv = "\u{feff}时间,设备,域名\r\n1700000000,\"A,B\",Example.org.\r\n" +
            "1700000001000,\"A,B\",example.org\r\n2026-12-28 20:00:00,TV,example.net\r\n" +
            "invalid,TV,example.net\r\n1700000000,TV,https://example.org/private\r\n"
        let log = try DNSLog.parse(Data(csv.utf8))
        precondition(log.count == 3 && log.skipped == 2 && log.clients.count == 2)
        let first = log.clients[0]
        precondition(first.id == "A,B" && first.domains == 1 && first.queries.count == 2)
        precondition(first.queries[0].time.timeIntervalSince1970 == 1700000001)
        let api = #"{"data":[{"time":"2026-12-28T12:00:00Z","client":"TV","question":{"name":"Example.org"}}]}"#
        let apiLog = try DNSLog.parse(Data(api.utf8))
        precondition(apiLog.clients.first?.queries.first?.domain == "example.org")
        let raw = """
        {"T":"2026-12-28T20:00:00.123456789+08:00","IP":"192.0.2.2","QH":"example.org"}
        {"time":1700000000,"client":"192.0.2.2","domain":"example.net"}
        """
        let lines = try DNSLog.parse(Data(raw.utf8))
        precondition(lines.clients.count == 1 && lines.clients[0].domains == 2)
        precondition((try? DNSLog.parse(Data("bad input".utf8))) == nil)
        precondition((try? DNSLog.parse(Data(count: 5 * 1024 * 1024 + 1))) == nil)
    }

    static func main() throws {
        try testLocalNetwork()
        testReportHistory()
        let named = Importer.parse("https://example.org:443#Tokyo%2001")
        precondition(named.first?.displayName == "Tokyo 01")
        precondition(named.first?.address == "example.org:443")
        let a = "socks5://user:p%40ss@example.com:1080"
        let sample = [a,a,"ss://xxx@example.com:8080","hy2://test@example.com:4040","[2001:db8::1]:443"].joined(separator:"\n")
        let nodes = Importer.parse(Data(sample.utf8).base64EncodedString())
        precondition(nodes.count == 4 && nodes.first?.password == "p@ss")
        precondition(nodes[1].password == nil && nodes[2].udpOnly)
        precondition(nodes[3].address == "[2001:db8::1]:443")
        var test = nodes[0]
        test.attempts = 3
        test.samples = [12,27]
        precondition(test.summary.contains("2/3") && test.summary.contains("15.0"))
        let clash = """
        proxies:
          - {name: edge, type: trojan, server: edge.example.com, port: 443, password: abc}
          - name: public
            type: http
            server: www.example.org
            port: 8080
            tls: true
        """
        let list = Importer.parse(clash)
        precondition(list.first?.displayName == "edge")
        precondition(list.count == 2 && list[1].kind == "https" && list[0].password == nil)
        let vm = Data(#"{"add":"example.org","port":8080}"#.utf8).base64EncodedString()
        precondition(Importer.parse("vmess://"+vm).first?.address == "example.org:8080")
        precondition(Importer.parse("invalid\nexample.com:0\nbad.test:65536").isEmpty)
        let any = "anytls://sec%40ret@edge.example.org:8443?sni=cert.example.org&alpn=h2%2Chttp%2F1.1#demo"
        let anyNodes = Importer.parse(any + "\n" + any + "\n" + any.replacingOccurrences(of:"sec%40ret",with:"different"))
        precondition(anyNodes.count == 2 && anyNodes[0].password == "sec@ret")
        precondition(anyNodes[0].serverName == "cert.example.org" && anyNodes[0].alpn == ["h2","http/1.1"])
        precondition(anyNodes[0].forwarding && anyNodes[0].address == "edge.example.org:8443")
        precondition(!anyNodes[0].summary.contains("sec@ret"))
        precondition(Importer.parse("anytls://:test@[2001:db8::2]?sni=example.com").first?.port == 443)
        precondition(Importer.parse("anytls://p@host:0").isEmpty)
        let yaml = """
        proxies:
          - {name: a, type: anytls, server: edge.example.org, port: 443, password: 'test,one', sni: cert.example.org, alpn: [h2, http/1.1]}
        """
        let imported = Importer.parse(yaml)
        precondition(imported.count == 1 && imported[0].password == "test,one")
        precondition(imported[0].alpn == ["h2","http/1.1"])
        let sing = #"{"outbounds":[{"type":"anytls","server":"example.net","server_port":9443,"password":"sample","tls":{"enabled":true,"server_name":"edge.example.net","alpn":["h2"]}}]}"#
        let jsonNode = Importer.parse(sing).first
        precondition(jsonNode?.port == 9443 && jsonNode?.serverName == "edge.example.net")
        precondition(jsonNode?.alpn == ["h2"])
        precondition(Importer.parse("password:1234").isEmpty)
        try testStream()
        testPlatforms()
        testNetwork()
        try testInsights()
        print("Node, stream, region and mapping tests passed")
    }

    static func testInsights() throws {
        precondition(Insights.carrier(4809)?.contains("CN2")==true)
        precondition(Insights.carrier(999999)==nil)
        precondition(Insights.median([])==nil && Insights.median([7,3,9,5])==6)
        precondition(Insights.jitter([4,3,6])==2 && Insights.jitter([4])==nil)
        precondition(Insights.bloat(-1)=="A+" && Insights.bloat(5)=="A" && Insights.bloat(400)=="F")
        precondition(Insights.filtering(changeBoth:1,changePort:0,verified:false).contains("无法判断"))
        precondition(Insights.filtering(changeBoth:0,changePort:1,verified:true)=="可能为地址相关过滤")
        precondition(Insights.filtering(changeBoth:-1,changePort:-1,verified:true).contains("未支持"))
        precondition(Insights.mapping(first:"a",second:"b",third:"b",verified:true)=="地址相关映射")
        precondition(Insights.mapping(first:"a",second:"b",third:nil,verified:true).contains("缺少"))
        precondition(Insights.mapping(first:"a",second:"b",third:"c",verified:true)=="地址及端口相关映射")
        precondition(Insights.relay(entry:["a"],exit:"a",firstAS:1,lastAS:1).contains("命中"))
        precondition(Insights.relay(entry:["a"],exit:"b",firstAS:1,lastAS:2).contains("跨 ASN"))
        precondition(Insights.relay(entry:[],exit:"b",firstAS:nil,lastAS:2).contains("未知"))
        precondition(Insights.dns(local:["1"],google:["2"],cloud:["3"],wildcard:false,privateAnswer:false).contains("CDN"))
        precondition(Insights.dns(local:["1"],google:nil,cloud:["3"],wildcard:false,privateAnswer:false).contains("不足"))
        precondition(Insights.dns(local:["1"],google:["1"],cloud:["3"],wildcard:true,privateAnswer:false).contains("改写"))
        let a=try JSONDecoder().decode(Reputation.self,from:Data(#"{"ip":"192.0.2.1","company":{"type":"isp"},"is_mobile":false,"is_datacenter":false}"#.utf8))
        let b=try JSONDecoder().decode(RiskSignal.self,from:Data(#"{"ip":"192.0.2.1","risk":{"risk_score":30,"is_datacenter":true}}"#.utf8))
        precondition(a.classification(nil).contains("疑似住宅"))
        precondition(a.classification(b).contains("机房"))
        precondition(a.classification(RiskSignal(ip:"192.0.2.2",risk:b.risk)).contains("疑似住宅"))
        precondition(Contestant(id:UUID(),name:"a",times:[110],attempts:3).rating==nil)
        precondition(Contestant(id:UUID(),name:"a",times:[0,0,0],attempts:3).rating==100)
        let text=ReportLayout.masked("17:32:11 [2001:db8::1]:80 192.0.2.1:33 node.example.org:443 ::1 76.5 ms")
        precondition(!text.contains("192.") && !text.contains("example") && !text.contains("::") && text.contains("76.5 ms") && text.contains("17:32:11"))
        let long=(1...120).map { "line \($0)" }
        let pages=ReportLayout.pages(long)
        precondition(pages.count>1 && Array(pages.joined())==long)
        let record=TrendPoint(key:"x",metric:"TCP",unit:"ms",value:22)
        let data=try JSONEncoder().encode(record)
        let decoded=try JSONDecoder().decode(TrendPoint.self,from:data)
        precondition(record.series==decoded.series && decoded.value==22)
    }

    static func testStream() throws {
        precondition(AnyTLSWire.auth("test").count == 64)
        precondition(Array(AnyTLSWire.auth("test")[32...33]) == [0,30])
        precondition(AnyTLSWire.open().first == 4)
        var exit=AnyTLSWire(exitProbe:true)
        let segment=AnyTLSWire.frame(2,1,Data("HTTP/1.0 200 OK\r\nContent-Length: 10\r\n\r\n192.0.2.1".utf8))
        let partial=try exit.consume(segment){ _ in }
        precondition(partial==nil && exit.reportedIP==nil)
        let done=try exit.consume(AnyTLSWire.frame(2,1,Data("2".utf8))){ _ in }
        precondition(done==200 && exit.reportedIP=="192.0.2.12")
        var invalid=AnyTLSWire(exitProbe:true)
        do {
            _=try invalid.consume(AnyTLSWire.frame(2,1,Data("HTTP/1.0 403 Forbidden\r\n\r\n192.0.2.1".utf8))) { _ in }
            preconditionFailure("Rejected exits must not be reported")
        } catch AnyTLSFailure.invalidReply {}
        var parser = AnyTLSWire()
        var responses:[Data] = []
        let ping = AnyTLSWire.frame(8,4)
        let ack = AnyTLSWire.frame(7,1)
        let first = AnyTLSWire.frame(2,1,Data("HTTP/1.".utf8))
        let second = AnyTLSWire.frame(2,1,Data("1 301 Redirect\r\n".utf8))
        let blob = ping + ack + first + second
        var status:Int?
        for byte in blob {
            let code = try parser.consume(Data([byte])) { responses.append($0) }
            if let code { status = code }
        }
        precondition(status == 301 && responses == [AnyTLSWire.frame(9,4)])
        do {
            _ = try parser.consume(AnyTLSWire.frame(7,1,Data([1]))) { _ in }
            preconditionFailure("Rejection must not count as success")
        } catch AnyTLSFailure.refused {}
        do {
            var wrong = AnyTLSWire()
            _ = try wrong.consume(AnyTLSWire.frame(2,1,Data("not http\r\n".utf8))) { _ in }
            preconditionFailure("Must require an actual HTTP status")
        } catch AnyTLSFailure.invalidReply {}
    }

    static func testPlatforms() {
        precondition(Platform.ai.count==7 && Platform.media.count==11 && Platform.probeURLs.count==18)
        precondition(Platform.region("Prime Video",text:#"{"currentTerritory":"DE"}"#)=="DE")
        precondition(Platform.region("YouTube Premium",text:#"{"GL":"KR"}"#)=="KR")
        precondition(Platform.region("巴哈姆特動畫瘋",text:#"data-geo="TW""#)=="TW")
        precondition(Platform.restriction("<script>not available in your country</script>")==nil)
        precondition(Platform.restriction("<h1>Not available in your region</h1>")=="页面提示地区受限")
        precondition(Platform.restriction("<title>Just a moment...</title>")=="访问验证或拦截")
        precondition(Platform.region("ChatGPT",text:"ip=192.0.2.1\nloc=HK\n") == "HK")
        precondition(Platform.region("Claude",text:"loc=ZZ") == nil)
        precondition(Platform.region("YouTube",text:#"{"GL":"TW"}"#) == "TW")
        precondition(Platform.region("Netflix",text:#"{"id":"SG","countryName":"Singapore"}"#) == "SG")
        precondition(Platform.region("Gemini",text:#"[,2,1,200,"JPN"]"#) == "JPN")
        precondition(Platform.region("Disney+",text:#"{"countryCode":"JP","countryCode":"HK"}"#) == nil)
        precondition(Platform.region("TikTok",text:#"{"webapp.app-context":{"region":"US"}}"#) == "US")
        precondition(Platform.biliZone(Data(#"{"code":0,"data":{"country":"中国","province":"香港"}}"#.utf8)).contains("香港"))
        precondition(Platform.playback(Data(#"{"code":0,"result":{"dash":{"video":[{"baseUrl":"https://example.org/"}]}}}"#.utf8)).good == true)
        precondition(Platform.playback(Data(#"{"code":0,"result":{}}"#.utf8)).good == nil)
        precondition(Platform.playback(Data(#"{"code":-10403,"message":"所在地区不可观看"}"#.utf8)).good == false)
        precondition(Platform.playback(Data(#"{"code":-10403,"message":"需要大会员"}"#.utf8)).good == nil)
        precondition(Platform.playback(Data("<html>captcha</html>".utf8)).good == nil)
    }

    static func testNetwork() {
        func sample(_ server:String,_ port:Int,_ local:String="10.0.0.1") -> Mapping {
            Mapping(name:"test",server:server,local:local,external:"192.0.2.1",port:port)
        }
        let a = sample("a",3010), b = sample("b",3010)
        precondition(Mapping.translation([a],localPort:3010) == "检测到地址转换")
        precondition(Mapping.behavior([a,b,a]) == "两个目标的映射一致")
        precondition(Mapping.behavior([a,sample("b",3011),a]) == "映射端口随目标变化")
        precondition(Mapping.behavior([a,b,sample("a",3020)]) == "同一目标的映射发生变化")
        precondition(Mapping.behavior([a,sample("b",3010,"10.0.0.2"),a]) == "本机出口不同，无法比较")
        precondition(Mapping.behavior([a,sample("b",0),a]) == "缺少不同服务器样本")
        precondition(RouteSnapshot(reference:"en0",destination:"utun2",scopedTunnel:false).hasTunnel)
        precondition(!RouteSnapshot(reference:"pdp_ip0",destination:"en0",scopedTunnel:false).hasTunnel)
        precondition(RouteSnapshot(reference:nil,destination:nil,scopedTunnel:false).title.contains("未知"))
    }
}
