import Foundation

struct RouteSnapshot: Equatable {
    let reference: String?
    let destination: String?
    let scopedTunnel: Bool

    private static func tunnel(_ name: String?) -> Bool {
        guard let name else { return false }
        return ["utun","ipsec","ppp","tun","tap"].contains { name.hasPrefix($0) }
    }
    var hasTunnel: Bool { Self.tunnel(reference) || Self.tunnel(destination) }
    var title: String {
        if Self.tunnel(destination) { return "目标可能经过 VPN" }
        if Self.tunnel(reference) { return "检测到 VPN 隧道" }
        if scopedTunnel { return "有隧道接口，开关状态未知" }
        guard let reference, reference.hasPrefix("en") || reference.hasPrefix("pdp_ip") else {
            return "VPN 状态未知"
        }
        return "未检测到 VPN，可能已关闭"
    }
    var detail: String {
        var fields = ["参考路由 " + (reference ?? "未知")]
        if let destination { fields.append("目标路由 " + destination) }
        return fields.joined(separator:" · ")
    }
}

struct Mapping {
    let name: String
    let server: String
    let local: String
    let external: String
    let port: Int
    var address: String { "\(external):\(port)" }
    var valid: Bool { port > 0 && !external.isEmpty }

    static func translation(_ samples:[Mapping], localPort:Int) -> String {
        let live = samples.filter { $0.valid && !$0.local.isEmpty }
        guard !live.isEmpty else { return "无法判断" }
        if live.contains(where:{ $0.local != $0.external }) { return "检测到地址转换" }
        if live.contains(where:{ $0.port != localPort }) { return "检测到端口转换" }
        return "未见地址或端口转换"
    }

    static func behavior(_ samples:[Mapping]) -> String {
        guard samples.count == 3 else { return "样本不足" }
        let a = samples[0], b = samples[1], c = samples[2]
        guard a.valid && c.valid && a.server == c.server else { return "复测样本不足" }
        guard !a.local.isEmpty && a.local == c.local else { return "本机路径未知或已变化" }
        guard a.address == c.address else { return "同一目标的映射发生变化" }
        guard b.valid && a.server != b.server else { return "缺少不同服务器样本" }
        guard a.local == b.local else { return "本机出口不同，无法比较" }
        if a.external != b.external { return "不同目标使用不同出口 IP" }
        return a.port == b.port ? "两个目标的映射一致" : "映射端口随目标变化"
    }
}

#if !IMPORT_TESTS
import CFNetwork

extension RouteSnapshot {
    private static func interface(to ip: String) -> String? {
        var name = [CChar](repeating:0,count:16)
        guard routeInterface4(ip,&name) == 1 else { return nil }
        return String(cString:name)
    }

    static func current(target:String? = nil) -> RouteSnapshot {
        let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String:Any]
        let scoped = settings?["__SCOPED__"] as? [String:Any]
        let hint = scoped?.keys.contains { tunnel($0) } ?? false
        return RouteSnapshot(reference:interface(to:"1.1.1.1"),
                             destination:target.flatMap { interface(to:$0) }, scopedTunnel:hint)
    }
}

extension Lab {
    func testNAT() async {
        nat = []
        step = "解析 STUN 服务器"
        async let cloud = Probe.lookup("stun.cloudflare.com")
        async let google = Probe.lookup("stun.l.google.com")
        let (ipA,ipB) = await (cloud,google)
        if Task.isCancelled { return }
        var port:UInt16 = 0
        let fd = natSocket4(&port)
        guard fd >= 0 else {
            nat = [Reading(id:"UDP",value:"无法创建测试端口")]
            return
        }
        defer { natClose4(fd) }
        let targets:[(String,String?,UInt16)] = [
            ("Cloudflare",ipA,3478),("Google",ipB,19302),("Cloudflare 复测",ipA,3478)
        ]
        var samples:[Mapping] = []
        for (name,ip,serverPort) in targets {
            if Task.isCancelled { return }
            step = "NAT · \(name)"
            let sample = await Task.detached {
                var local = [CChar](repeating:0,count:16)
                var mapped = [CChar](repeating:0,count:16)
                let value = ip.map { natSample4(fd,$0,serverPort,&local,&mapped) } ?? 0
                return Mapping(name:name,server:ip ?? "",local:String(cString:local),
                               external:String(cString:mapped),port:Int(value))
            }.value
            if Task.isCancelled { return }
            samples.append(sample)
            let missing = ip == nil ? "解析失败" : "未响应"
            nat.append(Reading(id:name,value:sample.valid ? sample.address : missing,good:sample.valid ? true : nil))
        }
        let count = samples.filter(\.valid).count
        let summary = [
            Reading(id:"IPv4 NAT",value:Mapping.translation(samples,localPort:Int(port))),
            Reading(id:"映射对比",value:Mapping.behavior(samples)),
            Reading(id:"本机 UDP 端口",value:String(port),note:"收到 \(count) / 3 次有效 STUN 回复")
        ]
        nat = summary + nat
        save("NAT 检测\n"+report(nat))
    }
}
#endif
