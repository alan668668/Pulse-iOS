import Foundation
import Network
import Darwin

enum ChecksAPI {
    static func domain(_ text:String) -> String? {
        let name=text.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        let labels=name.split(separator:".",omittingEmptySubsequences:false)
        guard name.utf8.count<=253, labels.count>=2, IPv4Address(name)==nil,
              !["local","localhost","internal","home","lan","arpa"].contains(String(labels.last ?? "")),
              labels.allSatisfy({ part in
                  (1...63).contains(part.count) && part.first != "-" && part.last != "-" &&
                  part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0=="-") }
              }) else { return nil }
        return name
    }
    static func system(_ host:String) async -> Set<String> {
        await Task.detached {
            var buffer=[CChar](repeating:0,count:2048)
            if systemAnswers4(host,&buffer,2048)<=0 { return Set<String>() }
            return Set(String(cString:buffer).split(separator:",").map(String.init))
        }.value
    }
    private struct Answer:Decodable {
        struct Record:Decodable { let type:Int; let data:String }
        let Status:Int
        let Answer:[Record]?
    }
    static func doh(_ host:String, google:Bool) async -> Set<String>? {
        let root=google ? "https://dns.google/resolve" : "https://cloudflare-dns.com/dns-query"
        guard let url=URL(string:root + "?name=" + host + "&type=A") else { return nil }
        var req=URLRequest(url:url, cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:7)
        req.setValue("application/dns-json",forHTTPHeaderField:"Accept")
        guard let (data,response)=try? await URLSession.shared.data(for:req),
              (response as? HTTPURLResponse)?.statusCode==200,
              let obj=try? JSONDecoder().decode(Answer.self,from:data), obj.Status==0 || obj.Status==3 else { return nil }
        return Set((obj.Answer ?? []).filter { $0.type==1 && IPv4Address($0.data) != nil }.map(\.data))
    }
    static func isPublic(_ ip:String) -> Bool {
        IPv4Address(ip) != nil && Hop(id:0,ip:ip,ms:0,kind:1).publicIP
    }
    static func risk(_ ip:String = "") async -> RiskSignal? {
        guard ip.isEmpty || isPublic(ip),
              let data=try? await Service.bytes("https://api.ipquery.io/\(ip)?format=json"),
              let value=try? JSONDecoder().decode(RiskSignal.self,from:data),
              ip.isEmpty || value.ip==ip else { return nil }
        return value
    }

    static func reputation(_ ip:String = "") async -> Reputation? {
        guard ip.isEmpty || isPublic(ip),
              let raw=try? await Service.bytes("https://api.ipapi.is/"+(ip.isEmpty ? "" : "?q="+ip)),
              let info=try? JSONDecoder().decode(Reputation.self,from:raw),
              ip.isEmpty || info.ip==ip else { return nil }
        return info
    }

    static func deep(_ ip:String,port:UInt16) async -> [Reading] {
        var local:UInt16=0
        let fd=natSocket4(&local)
        guard fd>=0 else { return [Reading(id:"行为发现",value:"UDP 不可用")] }
        defer { natClose4(fd) }
        var state=Discovery4()
        func query(_ phase:Int32,_ previous:Discovery4) async -> (Int32,Discovery4) {
            if Task.isCancelled { return (-1,previous) }
            return await Task.detached {
                var copy=previous
                let code=natStep4(fd,ip,port,phase,&copy)
                return (code,copy)
            }.value
        }
        func address(_ sample:Discovery4) -> String {
            let ip=UInt32(bigEndian:sample.mappedIP)
            let parts:[UInt32]=[ip >> 24,(ip >> 16) & 255,(ip >> 8) & 255,ip & 255]
            return parts.map { String($0) }.joined(separator:".")+":\(sample.mappedPort)"
        }
        let start=await query(0,state)
        state=start.1
        guard start.0==1, state.otherIP != 0, state.otherIP != inet_addr(ip), state.otherPort != port else {
            return [Reading(id:"行为发现",value:start.0==1 ? "缺少有效备用地址" : "未获得有效回复",note:"请换用支持 RFC 5780 的双地址 STUN 服务。")]
        }
        // Test filtering on a fresh socket before opening a mapping to IP2.
        let both=await query(1,state)
        var portOnly:Int32 = -1
        if both.0==0 { portOnly = await query(2,state).0 }
        let control=await query(3,state)
        let stable = control.0==1 && address(control.1)==address(state)
        let second=await query(4,state)
        var third:String?
        if second.0==1 && address(second.1) != address(state) {
            let final=await query(5,state)
            if final.0==1 { third=address(final.1) }
        }
        let repeatTest=await query(3,state)
        let verified=stable && repeatTest.0==1 && address(repeatTest.1)==address(state)
        let mapping=Insights.mapping(first:address(state),second:second.0==1 ? address(second.1) : nil,
                                     third:third,verified:verified)
        let filtering=Insights.filtering(changeBoth:both.0,changePort:portOnly,verified:verified && (both.0==1 || second.0==1))
        var result=[Reading(id:"映射行为",value:mapping),Reading(id:"入站过滤",value:filtering)]
        if verified && state.mappedIP==state.sourceIP && state.mappedPort==local {
            result.append(Reading(id:"参考类型",value:"本次未见地址或端口转换"))
        } else if mapping=="端点无关映射" {
            let labels=["端点无关过滤":"全锥型特征","可能为地址相关过滤":"受限锥型特征","可能为地址及端口相关过滤":"端口受限锥型特征"]
            if let hint=labels[filtering] { result.append(Reading(id:"参考类型",value:hint)) }
        } else if mapping=="地址及端口相关映射" || mapping=="地址相关映射" {
            result.append(Reading(id:"参考类型",value:"对称型映射特征"))
        }
        func reply(_ code:Int32) -> String {
            code==1 ? "收到预期回包" : (code==0 ? "超时" : "未确认支持")
        }
        result.append(Reading(id:"原始映射",value:address(state),note:"本地端口 \(local) · "+(verified ? "两次复核一致" : "复核未通过")))
        result.append(Reading(id:"备用 IP 映射",value:second.0==1 ? address(second.1) : reply(second.0)))
        if let third { result.append(Reading(id:"备用 IP 和端口映射",value:third)) }
        result.append(Reading(id:"换 IP 与端口回包",value:reply(both.0)))
        if both.0==0 { result.append(Reading(id:"仅换端口回包",value:reply(portOnly))) }
        return result
    }
}

extension Lab {
    func deepNAT(_ input:String) async {
        let fields=input.trimmingCharacters(in:.whitespacesAndNewlines).split(separator:":",omittingEmptySubsequences:false)
        guard fields.count==2, let port=UInt16(fields[1]),port>=1024,
              let host=fields.first, ChecksAPI.domain(String(host)) != nil || ChecksAPI.isPublic(String(host)) else {
            deepRows=[Reading(id:"服务器",value:"请填写公网域名:端口")]; return
        }
        step="验证 STUN 服务"
        deepRows=[]
        guard let ip=await Probe.lookup(String(host)),ChecksAPI.isPublic(ip) else {
            deepRows=[Reading(id:"服务器",value:"未找到公网 IPv4")]; return
        }
        step="探测映射与过滤行为"
        let result=await ChecksAPI.deep(ip,port:port)
        if Task.isCancelled { return }
        deepRows=result
        save("NAT 深度检测 · \(input)\n"+report(result))
    }

    func dnsCheck(_ input:String) async {
        guard let name=ChecksAPI.domain(input) else {
            dnsRows=[Reading(id:"域名",value:"请填写公开域名，不含路径")]; return
        }
        step="对比系统和加密 DNS"
        dnsRows=[]
        async let system=ChecksAPI.system(name)
        async let google=ChecksAPI.doh(name,google:true)
        async let cloud=ChecksAPI.doh(name,google:false)
        async let fake=ChecksAPI.system(UUID().uuidString+".invalid")
        async let resolver=Probe.lookup("whoami.akamai.net")
        async let web=Service.ip("https://api.ipify.org")
        let (a,b,c,d,e,f)=await (system,google,cloud,fake,resolver,web)
        if Task.isCancelled { return }
        func result(_ set:Set<String>?) -> String {
            guard let set else { return "查询失败" }
            return set.isEmpty ? "未获取 A 记录" : set.sorted().prefix(6).joined(separator:" · ")
        }
        let judgement=Insights.dns(local:a,google:b,cloud:c,wildcard:!d.isEmpty,
                                  privateAnswer:a.contains { !ChecksAPI.isPublic($0) })
        dnsRows=[Reading(id:"解析对比",value:judgement,note:name),
                 Reading(id:"系统",value:result(a)),Reading(id:"Google DoH",value:result(b)),
                 Reading(id:"Cloudflare DoH",value:result(c)),
                 Reading(id:"无效域名对照",value:d.isEmpty ? "未返回地址" : result(d))]
        step="核对 DNS 与网页出口"
        var places:[Place]=[]
        for (label,address) in [("递归 DNS",e),("网页出口",f)] {
            if Task.isCancelled { return }
            var note=""
            if let address,ChecksAPI.isPublic(address),let p=await Probe.locate(address) {
                note=p.title+" "+p.operatorName
                places.append(p)
            }
            dnsRows.append(Reading(id:label,value:address ?? "未知",note:note))
        }
        if Task.isCancelled { return }
        var clue="资料不足"
        if places.count==2,let first=places[0].country,let last=places[1].country {
            if first != last { clue="地区不同，请复核分流" }
            else if let x=places[0].connection?.asn,let y=places[1].connection?.asn,x != y { clue="同地区，不同 ASN" }
            else { clue="未见跨地区差异" }
        }
        dnsRows.append(Reading(id:"泄漏线索",value:clue,note:"公共递归解析器、缓存和代理合成地址都可能造成差异。"))
        save("DNS 检测\n"+report(dnsRows))
    }

    func reputation() async {
        step="检查 IP 信誉"
        async let secondary=ChecksAPI.risk()
        let r=await ChecksAPI.reputation()
        let other=await secondary
        if Task.isCancelled { return }
        var rows:[Reading]=[]
        if let r {
            rows.append(Reading(id:"网络类型",value:r.classification(other),note:"ipapi.is · "+r.ip+" · "+(r.company?.type ?? "类型缺失")))
            let labels:[(String,Bool?)]=[("数据中心",r.is_datacenter),("移动网络",r.is_mobile),("公开代理",r.is_proxy),("VPN",r.is_vpn),("Tor",r.is_tor),("滥用记录",r.is_abuser)]
            rows += labels.map { Reading(id:$0.0,value:$0.1.map { $0 ? "有标记" : "未标记" } ?? "无数据") }
            if let score=r.company?.abuser_score { rows.append(Reading(id:"机构滥用比例",value:score)) }
        } else { rows.append(Reading(id:"ipapi.is",value:"未获取网络类型")) }
        if let other,let risk=other.risk?.risk_score,(0...100).contains(risk) {
            rows.insert(Reading(id:"IP 纯净度参考",value:"\(100-risk) / 100",note:"IPQuery · \(other.ip) · 100 减风险分 \(risk)，不是概率"),at:0)
            if let r,r.ip != other.ip {
                rows.insert(Reading(id:"分流提示",value:"两个出口不同",note:"分数与网络类型各自对应不同 IP，未合并。"),at:0)
            }
        } else { rows.append(Reading(id:"IP 纯净度参考",value:"无风险评分")) }
        privacy=rows
        if taskName != "网络体检" { save("IP 信誉\n"+report(rows)) }
    }
}
