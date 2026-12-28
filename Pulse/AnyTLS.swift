import Foundation
import CryptoKit
import Network
import Security

// A single diagnostic stream, scoped to an anonymous HTTP diagnostic request.
// No device traffic is intercepted, and there is no direct fallback.
enum AnyTLSFailure: Error {
    case credentials, tls, refused, invalidReply, deadline, disconnected
    var title: String {
        switch self {
        case .credentials: return "缺少 AnyTLS 密码"
        case .tls: return "TLS 验证或握手失败"
        case .refused: return "服务端拒绝会话或目标"
        case .invalidReply: return "非预期转发响应"
        case .deadline: return "AnyTLS 超时"
        case .disconnected: return "未收到转发响应"
        }
    }
}

struct AnyTLSWire {
    static let domain = "www.apple.com"
    var exitProbe = false
    private(set) var reportedIP:String?
    init(exitProbe:Bool = false) { self.exitProbe=exitProbe }
    static let stream:UInt32 = 1
    private var buffered = Data()
    private var head = Data()
    private var received = 0
    private static let scheme = """
    stop=8
    0=30-30
    1=100-400
    2=400-500,c,500-1000,c,500-1000,c,500-1000,c,500-1000
    3=9-9,500-1000
    4=500-1000
    5=500-1000
    6=500-1000
    7=500-1000
    """

    static func auth(_ password:String) -> Data {
        var data = Data(SHA256.hash(data:Data(password.utf8)))
        data.append(contentsOf:[0,30])
        data.append(Data(repeating:0,count:30))
        return data
    }
    static func frame(_ command:UInt8, _ id:UInt32, _ payload:Data = Data()) -> Data {
        precondition(payload.count <= 65535)
        var data = Data([command])
        withUnsafeBytes(of:id.bigEndian) { data.append(contentsOf:$0) }
        withUnsafeBytes(of:UInt16(payload.count).bigEndian) { data.append(contentsOf:$0) }
        data.append(payload)
        return data
    }
    static func open(exitProbe:Bool=false) -> Data {
        let domain = exitProbe ? "api.ipify.org" : Self.domain
        // MD5 here identifies the protocol's default padding settings only.
        let hash = Insecure.MD5.hash(data:Data(scheme.utf8)).map { String(format:"%02x",$0) }.joined()
        let settings = Data("v=2\nclient=Pulse/2.2\npadding-md5=\(hash)".utf8)
        var address = Data([3,UInt8(domain.utf8.count)])
        address.append(contentsOf:domain.utf8)
        address.append(contentsOf:[0,80])
        return frame(4,0,settings) + frame(1,stream) + frame(2,stream,address)
    }
    static func request(exitProbe:Bool=false) -> Data {
        if exitProbe {
            return frame(2,stream,Data("GET / HTTP/1.0\r\nHost: api.ipify.org\r\nConnection: close\r\n\r\n".utf8))
        }
        let request = Data("HEAD / HTTP/1.1\r\nHost: \(domain)\r\nConnection: close\r\n\r\n".utf8)
        return frame(2,stream,request)
    }

    private mutating func exitReply(complete:Bool) throws -> Int? {
        guard head.count<=8192 else { throw AnyTLSFailure.invalidReply }
        guard let split=head.range(of:Data("\r\n\r\n".utf8)) else {
            if complete { throw AnyTLSFailure.invalidReply }
            return nil
        }
        let lines=String(decoding:head[..<split.lowerBound],as:UTF8.self).lowercased().components(separatedBy:"\r\n")
        guard let status=lines.first, status.hasPrefix("http/1."),status.split(separator:" ").dropFirst().first=="200",
              !lines.contains(where: { $0.hasPrefix("transfer-encoding:") }) else { throw AnyTLSFailure.invalidReply }
        let body=head[split.upperBound...]
        if let line=lines.first(where: { $0.hasPrefix("content-length:") }) {
            guard let n=Int(line.dropFirst(15).trimmingCharacters(in:.whitespaces)),(7...32).contains(n),body.count<=n else {
                throw AnyTLSFailure.invalidReply
            }
            if body.count<n {
                if complete { throw AnyTLSFailure.invalidReply }
                return nil
            }
        } else if !complete { return nil }
        let ip=String(decoding:body,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        guard IPv4Address(ip) != nil else { throw AnyTLSFailure.invalidReply }
        reportedIP=ip
        return 200
    }

    // The transport may split a frame at any byte or deliver several at once.
    mutating func consume(_ data:Data, respond:(Data)->Void) throws -> Int? {
        received += data.count
        guard received <= 262144 else { throw AnyTLSFailure.invalidReply }
        buffered.append(data)
        while buffered.count >= 7 {
            let header = Array(buffered.prefix(7))
            let id = header[1...4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            let length = Int(header[5])*256+Int(header[6])
            guard buffered.count >= length+7 else { break }
            let body = Data(buffered.dropFirst(7).prefix(length))
            buffered.removeFirst(7+length)
            switch header[0] {
            case 0,6,9,10: continue
            case 8: respond(Self.frame(9,id))
            case 5: throw AnyTLSFailure.refused
            case 7 where id == Self.stream:
                if !body.isEmpty { throw AnyTLSFailure.refused }
            case 3 where id == Self.stream:
                if exitProbe { return try exitReply(complete:true) }
                throw AnyTLSFailure.disconnected
            case 2 where id == Self.stream:
                head.append(body)
                if exitProbe {
                    if let code=try exitReply(complete:false) { return code }
                    continue
                }
                if let end = head.firstIndex(of:10) {
                    let parts = String(decoding:head[..<end],as:UTF8.self).split(whereSeparator:\.isWhitespace)
                    guard parts.count >= 2, ["HTTP/1.0","HTTP/1.1"].contains(String(parts[0])),
                          let status = Int(parts[1]), (200...599).contains(status) else {
                        throw AnyTLSFailure.invalidReply
                    }
                    return status
                }
                if head.count > 4096 { throw AnyTLSFailure.invalidReply }
            default: throw AnyTLSFailure.invalidReply
            }
        }
        return nil
    }
}

#if !IMPORT_TESTS
final class AnyTLSCheck: @unchecked Sendable {
    private let queue = DispatchQueue(label:"pulse.anytls")
    private var connection:NWConnection?
    private var pending:CheckedContinuation<(Double,String),Error>?
    private var started = 0.0
    private var cancelled = false
    private var sent = false
    private var parser = AnyTLSWire()

    func run(_ node:Endpoint,exitProbe:Bool=false) async throws -> (Double,String) {
        guard let password = node.password, !password.isEmpty else { throw AnyTLSFailure.credentials }
        return try await withTaskCancellationHandler(operation:{
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    pending = continuation
                    parser = AnyTLSWire(exitProbe:exitProbe)
                    guard !cancelled else { finish(.failure(CancellationError())); return }
                    let tls = NWProtocolTLS.Options()
                    // Use the system trust store. Never honor insecure/skip-cert-verify.
                    if let name = node.serverName {
                        name.withCString { sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions,$0) }
                    }
                    for proto in node.alpn {
                        proto.withCString { sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions,$0) }
                    }
                    let link = NWConnection(host:NWEndpoint.Host(node.host),port:NWEndpoint.Port(rawValue:node.port)!,
                                            using:NWParameters(tls:tls,tcp:NWProtocolTCP.Options()))
                    connection = link
                    started = ProcessInfo.processInfo.systemUptime
                    link.stateUpdateHandler = { [weak self] state in
                        guard let self, self.pending != nil else { return }
                        switch state {
                        case .ready where !self.sent:
                            self.sent = true
                            self.send(AnyTLSWire.auth(password)) {
                                self.send(AnyTLSWire.open(exitProbe:exitProbe)) {
                                    self.send(AnyTLSWire.request(exitProbe:exitProbe)) { self.receive() }
                                }
                            }
                        case .failed(let error):
                            if case .tls = error { self.finish(.failure(AnyTLSFailure.tls)) }
                            else { self.finish(.failure(AnyTLSFailure.disconnected)) }
                        case .cancelled: self.finish(.failure(CancellationError()))
                        default: break
                        }
                    }
                    queue.asyncAfter(deadline:.now()+10) { [weak self] in self?.finish(.failure(AnyTLSFailure.deadline)) }
                    link.start(queue:queue)
                }
            }
        },onCancel:{
            self.queue.async {
                self.cancelled = true
                self.finish(.failure(CancellationError()))
            }
        })
    }
    private func send(_ bytes:Data, then:@escaping ()->Void) {
        connection?.send(content:bytes,completion:.contentProcessed { [weak self] error in
            guard let self, self.pending != nil else { return }
            if let error { self.finish(.failure(error)); return }
            then()
        })
    }
    private func receive() {
        connection?.receive(minimumIncompleteLength:1,maximumLength:16384) { [weak self] data,_,end,error in
            guard let self, self.pending != nil else { return }
            do {
                var replies:[Data] = []
                if let data, let code = try self.parser.consume(data,respond:{ replies.append($0) }) {
                    let ms = (ProcessInfo.processInfo.systemUptime-self.started)*1000
                    self.finish(.success((ms,self.parser.reportedIP ?? "AnyTLS · HTTP \(code)")))
                    return
                }
                if end || error != nil { throw AnyTLSFailure.disconnected }
                for reply in replies { self.send(reply) {} }
                self.receive()
            } catch { self.finish(.failure(error)) }
        }
    }
    private func finish(_ result:Result<(Double,String),Error>) {
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        pending?.resume(with:result)
        pending = nil
    }
}
#endif
