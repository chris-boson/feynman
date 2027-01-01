import Foundation
import Network

/// Opens a connection and closes it again. Nothing is sent, so no device has to do or know anything.
public enum Probe {
    public struct Target: Equatable, Sendable {
        let host: String
        let port: UInt16

        /// - Parameter address: with or without a port.
        public init?(_ address: String, port: UInt16 = 80) {
            let parts = address.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
            guard let host = parts.first, !host.isEmpty, parts.count <= 2 else { return nil }
            guard let port = parts.count == 2 ? UInt16(parts[1]) : port, port > 0 else { return nil }
            self.host = String(host)
            self.port = port
        }
    }

    /// The seconds until the device answered, or nil.
    /// - Parameters:
    ///   - countsRefusal: a device that turns the connection down is there as well.
    ///   - onlyWiFi: otherwise the phone may use its own mobile data.
    public static func time(_ target: Target, countsRefusal: Bool = false, onlyWiFi: Bool = false, timeout: Double = 2) async -> Double? {
        let parameters = NWParameters.tcp
        parameters.preferNoProxies = true
        if onlyWiFi { parameters.requiredInterfaceType = .wifi }
        let connection = NWConnection(host: NWEndpoint.Host(target.host), port: NWEndpoint.Port(rawValue: target.port)!, using: parameters)
        return await withCheckedContinuation { continuation in
            Attempt(connection, countsRefusal: countsRefusal, continuation).start(timeout: timeout)
        }
    }

    public static func hasWiFi() async -> Bool {
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        return await withCheckedContinuation { continuation in
            monitor.pathUpdateHandler = { path in
                // It would be called again with every change.
                monitor.pathUpdateHandler = nil
                monitor.cancel()
                continuation.resume(returning: path.status == .satisfied)
            }
            monitor.start(queue: DispatchQueue(label: "feynman.path"))
        }
    }

    /// Everything after the start happens on its queue.
    private final class Attempt: @unchecked Sendable {
        private let connection: NWConnection
        private let countsRefusal: Bool
        private let queue = DispatchQueue(label: "feynman.probe")
        private let started = DispatchTime.now()
        private var continuation: CheckedContinuation<Double?, Never>?

        init(_ connection: NWConnection, countsRefusal: Bool, _ continuation: CheckedContinuation<Double?, Never>) {
            self.connection = connection
            self.countsRefusal = countsRefusal
            self.continuation = continuation
        }

        func start(timeout: Double) {
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: self.finish(isThere: true)
                // Without a way to the device it waits for one, until the time is up.
                case .waiting(.posix(.ECONNREFUSED)), .failed(.posix(.ECONNREFUSED)): self.finish(isThere: self.countsRefusal)
                case .failed: self.finish(isThere: false)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { self.finish(isThere: false) }
        }

        private func finish(isThere: Bool) {
            guard let continuation else { return }
            self.continuation = nil
            connection.stateUpdateHandler = nil
            connection.cancel()
            continuation.resume(returning: isThere ? Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1e9 : nil)
        }
    }
}

/// The latest attempts to reach something.
public struct ProbeSamples: Equatable, Sendable {
    private var times: [Double?] = []

    public init() {}

    public mutating func add(_ time: Double?) { times = Array((times + [time]).suffix(5)) }

    /// Nil until it is clear. A single miss happens on any Wi-Fi.
    public var isAnswering: Bool? {
        if times.suffix(3).contains(where: { $0 != nil }) { return true }
        return times.count >= 3 ? false : nil
    }

    public var median: Double? {
        let known = times.compactMap { $0 }.sorted()
        return known.isEmpty ? nil : known[known.count / 2]
    }
}
