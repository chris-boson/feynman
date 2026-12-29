import Foundation

/// A script in the owner's Google account that merges what it gets into files on their Drive.
public struct BackupTarget: Equatable, Sendable {
    public var address: String
    public var key: String

    public init(address: String = "", key: String = "") {
        self.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isConfigured: Bool { !address.isEmpty && !key.isEmpty }
}

public enum BackupError: Error, Equatable, LocalizedError {
    case invalidAddress, unreachable, refused(String), unexpectedAnswer

    public var errorDescription: String? {
        switch self {
        case .invalidAddress: "The backup address has to start with https://."
        case .unreachable: "The backup can't be reached. Are you online?"
        case .refused(let reason): "The backup was refused: \(reason)"
        case .unexpectedAnswer: "The backup address gave an unexpected answer. Check it in the settings."
        }
    }
}

/// Sends finished days, and remembers which ones have arrived. Sending a day twice is harmless.
public actor Backup {
    private struct State: Codable {
        var address = ""
        var sent: Set<LocalDay> = []
        var last: Date?
    }

    // The script takes about a month at a time.
    private static let batch = 28

    private let file: URL
    private let send: HTTPSend
    private var state: State

    /// When the last days arrived.
    public var last: Date? { state.last }

    public init(directory: URL, send: @escaping HTTPSend = HTTP.live) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appending(path: "backup.json")
        self.send = send
        state = (try? JSONDecoder().decode(State.self, from: Data(contentsOf: file))) ?? State()
    }

    /// - Parameter rows: a day's log, or nil if only its totals are known.
    public func run(_ days: [EnergyDay], to target: BackupTarget, rows: @Sendable (LocalDay) async -> [LogRow]?) async throws {
        guard let url = URL(string: target.address), url.scheme == "https", url.host != nil else { throw BackupError.invalidAddress }
        if state.address != target.address { state = State(address: target.address) }
        let missing = days.filter { !state.sent.contains($0.day) }.sorted { $0.day < $1.day }
        for start in stride(from: 0, to: missing.count, by: Self.batch) {
            try Task.checkCancellation()
            let batch = missing[start..<min(start + Self.batch, missing.count)]
            var log: [[Double?]] = []
            for day in batch { log += (await rows(day.day) ?? []).map(\.packed) }
            if !log.isEmpty { try await post(log, "energy", url, target.key) }
            try await post(batch.map(DayRow.init), "days", url, target.key)
            state.sent.formUnion(batch.map(\.day))
            state.last = .now
            try JSONEncoder().encode(state).write(to: file, options: .atomic)
        }
    }

    /// The day's name, then its watt-hours.
    private struct DayRow: Encodable {
        let day: EnergyDay

        init(_ day: EnergyDay) { self.day = day }

        func encode(to encoder: Encoder) throws {
            var row = encoder.unkeyedContainer()
            try row.encode(day.day)
            let amounts = day.amounts
            // Of the totals, these two only cover what the house used.
            let bought = day.isTotal ? nil : amounts.bought, batteryOut = day.isTotal ? nil : amounts.batteryOut
            let values: [Double?] = [
                amounts.solar, amounts.house, amounts.houseFromSolar, amounts.houseFromBattery, amounts.houseFromGrid,
                bought, amounts.fedIn, amounts.batteryIn, batteryOut,
            ]
            for value in values { try row.encode(value.map { $0.rounded() }) }
        }
    }

    private func post<Row: Encodable>(_ rows: [Row], _ kind: String, _ url: URL, _ key: String) async throws {
        struct Body: Encodable {
            let key: String
            let kind: String
            let rows: [Row]
        }
        struct Answer: Decodable {
            let ok: Bool
            let error: String?
        }
        // Google's script needs a while to merge a month.
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Body(key: key, kind: kind, rows: rows))
        let answer: Answer
        do {
            answer = try HTTP.decode(Answer.self, from: await HTTP.load(request, using: send))
        } catch DeviceError.unreachable {
            throw BackupError.unreachable
        } catch is DeviceError {
            throw BackupError.unexpectedAnswer
        }
        if !answer.ok { throw BackupError.refused(answer.error ?? "no reason given") }
    }
}
