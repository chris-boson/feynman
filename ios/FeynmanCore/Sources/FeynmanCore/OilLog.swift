import Foundation

/// Something that the owner noted about the heating oil.
public struct OilEntry: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// What the burner's meter says. It only counts up.
        case reading
        /// What was filled into the tank.
        case delivery
        /// What was in the tank, for example by a dipstick.
        case level
    }

    public let id: String
    public var day: LocalDay
    public var kind: Kind
    public var litres: Double
    public var note: String
    /// Seconds since 1970, if it was entered on the same day. It matters while the burner runs.
    public var time: Double?

    public init(id: String = UUID().uuidString, day: LocalDay, kind: Kind, litres: Double, note: String = "", time: Double? = nil) {
        self.id = id
        self.day = day
        self.kind = kind
        self.litres = litres
        self.note = note
        self.time = time
    }
}

extension OilEntry {
    /// Without a time, the whole day counts as after it.
    var moment: Double { time.flatMap { LocalDay(seconds: $0) == day ? $0 : nil } ?? day.start }
}

/// Everything the owner entered. There is no other copy until the backup has it.
public struct OilLog: Codable, Equatable, Sendable {
    /// New with each installation, so that the backup can tell a fresh start from the log it knows.
    public let install: String
    /// Counts the changes, so that an older copy can't replace a newer one.
    public private(set) var revision: Int
    /// Oldest first.
    public private(set) var entries: [OilEntry]

    public init(install: String = UUID().uuidString, revision: Int = 0, entries: [OilEntry] = []) {
        self.install = install
        self.revision = revision
        self.entries = Self.sorted(entries)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            // The bundled readings have none.
            install: try values.decodeIfPresent(String.self, forKey: .install) ?? UUID().uuidString,
            revision: try values.decode(Int.self, forKey: .revision), entries: try values.decode([OilEntry].self, forKey: .entries)
        )
    }

    /// Replaces the entry of the same id, if there is one.
    public mutating func save(_ entry: OilEntry) {
        entries = Self.sorted(entries.filter { $0.id != entry.id } + [entry])
        revision += 1
    }

    public mutating func delete(_ id: String) {
        guard entries.contains(where: { $0.id == id }) else { return }
        entries.removeAll { $0.id == id }
        revision += 1
    }

    private static func sorted(_ entries: [OilEntry]) -> [OilEntry] {
        entries.sorted { ($0.day, $0.kind == .reading ? $0.litres : 0, $0.id) < ($1.day, $1.kind == .reading ? $1.litres : 0, $1.id) }
    }

    /// The neighboring reading that a new one contradicts, because a meter never counts down.
    public func contradiction(to entry: OilEntry) -> OilEntry? {
        guard entry.kind == .reading else { return nil }
        let others = entries.filter { $0.kind == .reading && $0.id != entry.id }
        if let before = others.last(where: { $0.day < entry.day }), before.litres > entry.litres { return before }
        if let after = others.first(where: { $0.day > entry.day }), after.litres < entry.litres { return after }
        return nil
    }
}

/// The log on disk.
public struct OilFile: Sendable {
    private let file: URL

    public init(_ file: URL) { self.file = file }

    /// Nil if there is none yet. A file that can't be read is an error, or the next change would overwrite it.
    public func load() throws -> OilLog? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try JSONDecoder().decode(OilLog.self, from: Data(contentsOf: file))
    }

    public func save(_ log: OilLog) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(log).write(to: file, options: .atomic)
    }
}
