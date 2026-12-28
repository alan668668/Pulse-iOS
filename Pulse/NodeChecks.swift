import Foundation
import Network

private enum NodeProbe {
    static func exit(_ node:Endpoint) async -> String? {
        guard !Task.isCancelled,node.forwarding else { return nil }
        let text:String
        if node.kind=="anytls" {
            guard let hit=try? await AnyTLSCheck().run(node,exitProbe:true) else { return nil }
            text=hit.1
        } else {
            guard let raw=try? await Service.bytes("https://api.ipify.org/",via:node.proxy) else { return nil }
            text=String(decoding:raw,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        }
        return ChecksAPI.isPublic(text) ? text : nil
    }

    static func download(_ node:Endpoint) async -> Double? {
        guard node.forwarding,node.kind != "anytls",!Task.isCancelled else { return nil }
        let start=ProcessInfo.processInfo.systemUptime
        guard let data=try? await Service.bytes("https://speed.cloudflare.com/__down?bytes=4000000",via:node.proxy),
              data.count==4_000_000 else { return nil }
        return 32/max(0.001,ProcessInfo.processInfo.systemUptime-start)
    }

    static func extended(_ n:Endpoint,_ initial:Contestant) async -> Contestant {
        var c=initial
        guard n.forwarding else { c.status="仅测 TCP，转发需对应客户端";return c }
        if n.kind=="anytls" {
            let hit=try? await AnyTLSCheck().run(n)
            c.forward=hit?.0
            c.status=hit?.1 ?? "AnyTLS 转发未完成"
        } else {
            let hit=try? await Probe.web(URL(string:"https://www.apple.com/")!,via:n.proxy)
            c.forward=hit?.0
            c.status=hit?.1 ?? "Apple 转发未完成"
            var hits=0
            for host in ["chatgpt.com","www.netflix.com","www.youtube.com"] {
                if Task.isCancelled { return c }
                if let url=URL(string:"https://\(host)/"),
                   let (_,code)=try? await Probe.web(url,via:n.proxy),
                   code.hasPrefix("HTTP 2") || code.hasPrefix("HTTP 3") { hits+=1 }
            }
            c.services=hits
            c.download=await download(n)
        }
        c.exitStatus="未测得，未采用本机出口"
        if let ip=await exit(n),!Task.isCancelled {
            c.exitStatus=ip
            c.region=await Probe.locate(ip)?.title
            if let risk=await ChecksAPI.risk(ip)?.risk?.risk_score,(0...100).contains(risk) { c.risk=risk }
        }
        return c
    }
}

extension Contestant {
    var readings:[Reading] {
        var rows=[Reading(id:"TCP 中位数",value:millis(median)+" ms",note:"抖动 \(millis(jitter)) ms · 失败 \(attempts-times.count)/\(attempts) · \(millis(failure))%"),
                  Reading(id:"转发",value:status,note:forward.map { "Apple · \(millis($0)) ms" } ?? "")]
        if let services {
            rows.append(Reading(id:"网站响应",value:"\(services) / 3",note:"ChatGPT、Netflix、YouTube · HTTP 2xx / 3xx"))
            rows.append(Reading(id:"短下载",value:download.map { millis($0)+" Mbps" } ?? "未测得"))
        }
        if let exitStatus {
            rows.append(Reading(id:"节点出口",value:exitStatus,note:region ?? "地区未知"))
        }
        if let risk { rows.append(Reading(id:"纯净度参考",value:"\(100-risk) / 100",note:"IPQuery")) }
        return rows
    }
    var grade:String { rating.map { "\(Int($0.rounded())) 分" } ?? "样本不足" }
}

extension Lab {
    func relayCheck(_ n:Endpoint) async {
        relayRows=[]
        step="解析节点入口"
        let values=await ChecksAPI.system(n.host)
        let candidates=values.filter { ChecksAPI.isPublic($0) }.sorted()
        if Task.isCancelled { return }
        step="查询代理出口"
        let ip=await NodeProbe.exit(n)
        if Task.isCancelled { return }
        var entry:Place?
        var exit:Place?
        if let first=candidates.first { entry=await Probe.locate(first) }
        if let ip { exit=await Probe.locate(ip) }
        if Task.isCancelled { return }
        func detail(_ place:Place?) -> String {
            guard let place else { return "地区未知" }
            return place.title+" · "+place.operatorName
        }
        let hint=Insights.relay(entry:Set(candidates),exit:ip,firstAS:candidates.count==1 ? entry?.connection?.asn : nil,lastAS:exit?.connection?.asn)
        var rows=[Reading(id:"所选节点",value:n.trendKey),
                  Reading(id:"入口候选",value:candidates.isEmpty ? "未获取公网 IPv4" : candidates.prefix(4).joined(separator:" · "),
                          note:"共 \(candidates.count) 个 · 首个地址 "+detail(entry)),
                  Reading(id:"节点出口",value:ip ?? (n.forwarding ? "未测得" : "需对应客户端"),
                          note:detail(exit)+(n.kind=="anytls" ? " · 隧道内 HTTP 回显，未经端到端验证" : "")),
                  Reading(id:"中转线索",value:hint,note:"入口来自 DNS 或节点地址，实际连接可能选择其他 IP。无法推断中间跳数。")]
        if let carrier=Insights.carrier(entry?.connection?.asn) { rows.append(Reading(id:"首个入口网络",value:carrier)) }
        if let carrier=Insights.carrier(exit?.connection?.asn) { rows.append(Reading(id:"出口网络",value:carrier)) }
        if let ip {
            step="核对出口信誉"
            async let api=ChecksAPI.reputation(ip)
            async let signal=ChecksAPI.risk(ip)
            let (a,b)=await (api,signal)
            if Task.isCancelled { return }
            rows.append(Reading(id:"出口网络类型",value:a?.classification(b) ?? "证据不足",note:"ipapi.is · "+ip))
            if let score=b?.risk?.risk_score,(0...100).contains(score) {
                rows.append(Reading(id:"纯净度参考",value:"\(100-score) / 100",note:"IPQuery · 非封禁概率"))
            }
        }
        relayRows=rows
        save("节点出入口\n"+report(rows))
    }

    func compare(_ nodes:[Endpoint],extended:Bool) async {
        guard (2...4).contains(nodes.count), !nodes.contains(where:\.udpOnly) else { return }
        contestants=[]
        var values=[UUID:[Double]]()
        for round in 1...3 {
            for (i,node) in nodes.enumerated() {
                if Task.isCancelled { return }
                step="TCP 第 \(round) 轮 · \(i+1)/\(nodes.count)"
                if let time=try? await TCPCheck().run(node.host,node.port) {
                    values[node.id,default:[]].append(time)
                }
            }
        }
        for (i,node) in nodes.enumerated() {
            if Task.isCancelled { return }
            var row=Contestant(id:node.id,name:"\(i+1) · "+node.trendKey,times:values[node.id] ?? [],attempts:3)
            if extended {
                step="转发与出口 · \(i+1)/\(nodes.count)"
                row=await NodeProbe.extended(node,row)
            }
            if Task.isCancelled { return }
            contestants.append(row)
            record(node.trendKey,"TCP 中位数",row.median)
            record(node.trendKey,"TCP 抖动",row.jitter)
            record(node.trendKey,"短下载",row.download,unit:"Mbps")
            record(node.trendKey,"转发响应",row.forward)
        }
        contestants.sort { ($0.rating ?? -1)>($1.rating ?? -1) }
        save(comparisonText)
    }

    var comparisonText:String {
        "节点 PK · 按 TCP 评分\n"+contestants.map { "\($0.name)  \($0.grade)\n"+report($0.readings) }.joined(separator:"\n")
    }
}
