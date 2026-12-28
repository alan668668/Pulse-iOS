import Foundation
import Network
import CoreLocation

struct Place: Decodable {
    struct Carrier: Decodable {
        let asn: Int?
        let isp: String?
        let org: String?
    }
    let connection: Carrier?
    let ip: String?
    var operatorName: String {
        [connection?.asn.map { "AS" + String($0) }, connection?.isp ?? connection?.org].compactMap { $0 }.joined(separator: " · ")
    }
    let latitude: Double
    let longitude: Double
    let country: String?
    let region: String?
    let city: String?
    var point: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
    var title: String {
        [country, city ?? region].compactMap { $0 }.joined(separator: " · ")
    }
}

struct Hop: Identifiable {
    let id: Int
    let ip: String
    let ms: Double
    let kind: Int32
    var place: Place?
    var publicIP: Bool {
        let a = ip.split(separator: ".").compactMap { Int($0) }
        guard a.count == 4 else { return false }
        switch (a[0], a[1], a[2]) {
        case (0,_,_), (10,_,_), (127,_,_), (100,64...127,_), (169,254,_),
             (172,16...31,_), (192,168,_), (192,0,0), (192,0,2), (192,88,99),
             (198,18...19,_), (198,51,100), (203,0,113), (224...255,_,_):
            return false
        default: return true
        }
    }
    var label: String {
        if kind == 0 { return "未响应" }
        if !publicIP { return "局域网或保留地址" }
        return place?.title ?? "位置未知"
    }
}

enum Probe {
    static func lookup(_ host: String) async -> String? {
        await Task.detached { () -> String? in
            var buf = [CChar](repeating: 0, count: 16)
            guard resolve4(host, &buf) == 0 else { return nil }
            return String(cString: buf)
        }.value
    }

    static func trace(_ ip: String, ttl: Int, token: UInt16) async -> Hop {
        await Task.detached {
            var buf = [CChar](repeating: 0, count: 16)
            var ms = 0.0
            let kind = trace4(ip, Int32(ttl), token, &buf, &ms)
            return Hop(id: ttl, ip: String(cString: buf), ms: ms, kind: kind)
        }.value
    }

    static func locate(_ ip: String) async -> Place? {
        guard let url = URL(string: "https://ipwho.is/\(ip)?lang=zh-CN") else { return nil }
        let req = URLRequest(url: url, timeoutInterval: 4)
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let place = try? JSONDecoder().decode(Place.self, from: data),
              CLLocationCoordinate2DIsValid(place.point) else { return nil }
        return place
    }

    static func web(_ url: URL, via: ProxyConfiguration? = nil) async throws -> (Double, String) {
        let config = URLSessionConfiguration.ephemeral
        if let via { config.proxyConfigurations = [via] }
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 8
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        req.httpMethod = "HEAD"
        let start = ProcessInfo.processInfo.systemUptime
        let (_, response) = try await session.data(for: req)
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (elapsed, "HTTP \(http.statusCode)")
    }
}

// All completion paths run on one queue, including the timeout.
final class TCPCheck: @unchecked Sendable {
    private let queue = DispatchQueue(label: "pulse.tcp")
    private var pending: CheckedContinuation<Double, Error>?
    private var connection: NWConnection?
    private var cancelled = false

    func run(_ host: String, _ port: UInt16) async throws -> Double {
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    pending = continuation
                    if cancelled { finish(.failure(CancellationError())); return }
                    let link = NWConnection(host: NWEndpoint.Host(host),
                                            port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
                    connection = link
                    let start = ProcessInfo.processInfo.systemUptime
                    link.stateUpdateHandler = { [weak self] state in
                        switch state {
                        case .ready:
                            self?.finish(.success((ProcessInfo.processInfo.systemUptime - start) * 1000))
                        case .failed(let error): self?.finish(.failure(error))
                        default: break
                        }
                    }
                    queue.asyncAfter(deadline: .now() + 5) { [weak self] in
                        self?.finish(.failure(URLError(.timedOut)))
                    }
                    link.start(queue: queue)
                }
            }
        }, onCancel: {
            self.queue.async {
                self.cancelled = true
                self.finish(.failure(CancellationError()))
            }
        })
    }

    private func finish(_ result: Result<Double, Error>) {
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        pending?.resume(with: result)
        pending = nil
    }
}
