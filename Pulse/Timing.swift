import Foundation

private final class TransactionLog:NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot:URLSessionTaskMetrics?
    func urlSession(_ session:URLSession, task:URLSessionTask, didFinishCollecting metrics:URLSessionTaskMetrics) {
        lock.lock()
        snapshot=metrics
        lock.unlock()
    }
    var value:URLSessionTaskMetrics? {
        lock.lock()
        defer { lock.unlock() }
        return snapshot
    }
}

private struct IntervalSample:Sendable {
    let begin:Date
    let end:Date
    var time:Double { end.timeIntervalSince(begin)*1000 }
}
private struct Transfer:Sendable {
    let rate:Double
    let interval:IntervalSample?
}
private enum LoadEvent:Sendable {
    case finished(Transfer?)
    case measurements([IntervalSample])
}

private enum TimerProbe {
    static func session(_ seconds:Double=15) -> URLSession {
        let cfg=URLSessionConfiguration.ephemeral
        cfg.urlCache=nil
        cfg.httpShouldSetCookies=false
        cfg.timeoutIntervalForResource=seconds
        return URLSession(configuration:cfg)
    }
    static func phaseRows(_ host:String) async throws -> [Reading] {
        let client=session()
        defer { client.invalidateAndCancel() }
        let log=TransactionLog()
        guard let url=URL(string:"https://\(host)/") else { throw URLError(.badURL) }
        var request=URLRequest(url:url)
        request.httpMethod="HEAD"
        let (_,response)=try await client.data(for:request,delegate:log)
        guard let metrics=log.value,let final=metrics.transactionMetrics.last else { throw URLError(.cannotParseResponse) }
        let proto=final.networkProtocolName ?? "未知协议"
        let status=(response as? HTTPURLResponse)?.statusCode ?? 0
        var rows=[Reading(id:"总时间",value:millis(metrics.taskInterval.duration*1000)+" ms",
                          note:"\(final.request.url?.host ?? host) · \(proto) · HTTP \(status) · \(metrics.redirectCount) 次重定向")]
        func phase(_ label:String,_ start:Date?,_ end:Date?) {
            guard let start,let end,end>=start else { rows.append(Reading(id:label,value:"未提供"));return }
            rows.append(Reading(id:label,value:millis(end.timeIntervalSince(start)*1000)+" ms"))
        }
        phase("DNS",final.domainLookupStartDate,final.domainLookupEndDate)
        if proto.hasPrefix("h3") {
            phase("QUIC 连接",final.connectStartDate,final.connectEndDate)
        } else {
            phase("TCP",final.connectStartDate,final.secureConnectionStartDate ?? final.connectEndDate)
        }
        phase("TLS",final.secureConnectionStartDate,final.secureConnectionEndDate)
        phase("首字节 TTFB",final.requestStartDate,final.responseStartDate)
        phase("接收响应",final.responseStartDate,final.responseEndDate)
        if final.isReusedConnection { rows.append(Reading(id:"连接",value:"已复用")) }
        return rows
    }
    static func latency(_ client:URLSession) async -> IntervalSample? {
        let url=URL(string:"https://speed.cloudflare.com/__down?bytes=0")!
        let t=Date()
        guard let (_,r)=try? await client.data(for:URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:4)),
              (r as? HTTPURLResponse)?.statusCode==200,r.url?.host==url.host else { return nil }
        let result=IntervalSample(begin:t,end:Date())
        return result.time>0 ? result : nil
    }
    static func transfer(up:Bool,size:Int) async -> Transfer? {
        let client=session(35)
        defer { client.invalidateAndCancel() }
        let log=TransactionLog()
        let path=up ? "__up" : "__down?bytes=\(size)"
        var req=URLRequest(url:URL(string:"https://speed.cloudflare.com/"+path)!)
        req.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
        if up {
            req.httpMethod="POST"
            req.httpBody=Data(repeating:45,count:size)
            req.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
        }
        let start=ProcessInfo.processInfo.systemUptime
        guard let (data,response)=try? await client.data(for:req,delegate:log),
              let http=response as? HTTPURLResponse,(200...299).contains(http.statusCode),
              http.url?.host==req.url?.host,up || data.count==size else { return nil }
        let elapsed=ProcessInfo.processInfo.systemUptime-start
        let metrics=log.value?.transactionMetrics.last
        let begin=up ? metrics?.requestStartDate : metrics?.responseStartDate
        let end=up ? metrics?.requestEndDate : metrics?.responseEndDate
        var window:IntervalSample?
        if let begin,let end,end>begin { window=IntervalSample(begin:begin,end:end) }
        return Transfer(rate:Double(size)*8/1e6/max(0.001,elapsed),interval:window)
    }
    static func measure(_ client:URLSession,up:Bool,size:Int) async -> (Double?,[Double]) {
        await withTaskGroup(of:LoadEvent.self) { group in
            group.addTask { .finished(await transfer(up:up,size:size)) }
            group.addTask {
                var samples=[IntervalSample]()
                while !Task.isCancelled {
                    if let sample=await latency(client) { samples.append(sample) }
                    do { try await Task.sleep(for:.milliseconds(90)) } catch { break }
                }
                return .measurements(samples)
            }
            var load:Transfer?
            var samples=[IntervalSample]()
            for await event in group {
                switch event {
                case .finished(let value): load=value; group.cancelAll()
                case .measurements(let values): samples=values
                }
            }
            guard let window=load?.interval else { return (load?.rate,[]) }
            let overlap=samples.filter { $0.begin>=window.begin && $0.end<=window.end }
            return (load?.rate,overlap.map(\.time))
        }
    }
}

extension Lab {
    func timeline(_ input:String) async {
        guard let name=ChecksAPI.domain(input) else { phases=[Reading(id:"目标",value:"请输入公开域名")];return }
        phases=[]
        step="采集 HTTPS 请求时间"
        do {
            let result=try await TimerProbe.phaseRows(name)
            if Task.isCancelled { return }
            phases=result
            save("连接分段 · \(name)\n"+report(result))
        } catch {
            if !Task.isCancelled { phases=[Reading(id:"请求未完成",value:error.localizedDescription)] }
        }
    }
    func bandwidth(_ mb:Int) async {
        speeds=[]
        step="空闲延迟采样"
        let client=TimerProbe.session(5)
        defer { client.invalidateAndCancel() }
        _ = await TimerProbe.latency(client)
        var baseline=[Double]()
        for _ in 0..<5 {
            if Task.isCancelled { return }
            if let sample=await TimerProbe.latency(client) { baseline.append(sample.time) }
            try? await Task.sleep(for:.milliseconds(100))
        }
        let idle=baseline.count>=3 ? Insights.median(baseline) : nil
        speeds.append(Reading(id:"空闲中位数",value:idle.map { millis($0)+" ms" } ?? "样本不足",note:"\(baseline.count) / 5 次有效"))
        var deltas=[Double]()
        for up in [false,true] {
            if Task.isCancelled { return }
            let name=up ? "上传" : "下载"
            step=name+"负载测试"
            let (rate,samples)=await TimerProbe.measure(client,up:up,size:mb*(up ? 250000 : 1000000))
            if Task.isCancelled { return }
            speeds.append(Reading(id:name,value:rate.map { millis($0)+" Mbps" } ?? "传输失败"))
            record("当前网络",name,rate,unit:"Mbps")
            if samples.count>=3,let med=Insights.median(samples),let idle {
                let delta=med-idle
                deltas.append(delta)
                speeds.append(Reading(id:name+"延迟增量",value:String(format:"%+.1f ms",delta),
                                      note:"负载中位数 \(millis(med)) ms · \(samples.count) 个重叠样本"))
                record("当前网络",name+"负载",med)
            } else {
                speeds.append(Reading(id:name+"延迟增量",value:"样本不足",note:"\(samples.count) 个完整重叠样本，至少需 3 个。可增大下载量。"))
            }
        }
        if deltas.count==2,let peak=deltas.max() {
            speeds.insert(Reading(id:"Bufferbloat",value:Insights.bloat(peak),note:"按较大增量评价 · 自定义等级，非线路认证"),at:0)
        }
        save("带宽与负载\n"+report(speeds))
    }
}
