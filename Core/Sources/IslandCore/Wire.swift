import Foundation

/// Where the bridge was called from, so that the app can find the agent's window.
public struct Origin: Codable, Sendable, Equatable {
    public var termProgram: String?
    public var bundleIdentifier: String?
    /// Closest parent first.
    public var parentPIDs: [Int32]

    public init(termProgram: String? = nil, bundleIdentifier: String? = nil, parentPIDs: [Int32] = []) {
        self.termProgram = termProgram
        self.bundleIdentifier = bundleIdentifier
        self.parentPIDs = parentPIDs
    }
}

/// Bridge → app.
public struct BridgeMessage: Codable, Sendable, Equatable {
    public let v: Int
    public let id: UUID
    public let agent: AgentKind
    public let event: String
    public let needsReply: Bool
    public let payload: JSONValue
    public let origin: Origin
    /// About the files a request changes. The app does not read them itself: macOS would ask for access to them.
    public let files: [FileFacts]?

    public init(
        id: UUID, agent: AgentKind, event: String, needsReply: Bool, payload: JSONValue, origin: Origin, files: [FileFacts]? = nil
    ) {
        self.v = Wire.version
        self.id = id
        self.agent = agent
        self.event = event
        self.needsReply = needsReply
        self.payload = payload
        self.origin = origin
        self.files = files
    }
}

/// App → bridge.
public enum AppMessage: Sendable, Equatable {
    /// The request is in the queue; a decision may take minutes.
    case accepted(id: UUID)
    case decision(id: UUID, HookDecision)
}

extension AppMessage: Codable {
    private enum CodingKeys: String, CodingKey { case v, id, type, decision, message, rule, picks }
    private enum Kind: String, Codable { case accepted, decision }
    /// Closed on purpose: a word we do not know must fail, never read as "allow".
    private enum Word: String, Codable { case allow, deny, answer, `defer` }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let id = try fields.decode(UUID.self, forKey: .id)
        switch try fields.decode(Kind.self, forKey: .type) {
        case .accepted:
            self = .accepted(id: id)
        case .decision:
            self = switch try fields.decode(Word.self, forKey: .decision) {
            // A rule that is there but no number must fail like a word we do not know.
            case .allow where fields.contains(.rule): .decision(id: id, .allowAlways(rule: try fields.decode(Int.self, forKey: .rule)))
            case .allow: .decision(id: id, .allow)
            case .deny: .decision(id: id, .deny(message: try fields.decodeIfPresent(String.self, forKey: .message)))
            case .answer: .decision(id: id, .answer(try fields.decode([[Int]].self, forKey: .picks)))
            case .defer: .decision(id: id, .deferToAgent)
            }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(Wire.version, forKey: .v)
        switch self {
        case .accepted(let id):
            try fields.encode(id, forKey: .id)
            try fields.encode(Kind.accepted, forKey: .type)
        case .decision(let id, let decision):
            try fields.encode(id, forKey: .id)
            try fields.encode(Kind.decision, forKey: .type)
            switch decision {
            case .allow:
                try fields.encode(Word.allow, forKey: .decision)
            case .allowAlways(let rule):
                try fields.encode(Word.allow, forKey: .decision)
                try fields.encode(rule, forKey: .rule)
            case .deny(let message):
                try fields.encode(Word.deny, forKey: .decision)
                try fields.encodeIfPresent(message, forKey: .message)
            case .answer(let picks):
                try fields.encode(Word.answer, forKey: .decision)
                try fields.encode(picks, forKey: .picks)
            case .deferToAgent:
                try fields.encode(Word.defer, forKey: .decision)
            }
        }
    }
}

public enum WireError: Error, Equatable {
    case unsupportedVersion(Int)
}

/// One message is one line of JSON.
public enum Wire {
    public static let version = 1
    public static let maxLineBytes = 16 * 1024 * 1024
    /// Where the app listens and the bridge connects unless told otherwise.
    ///
    /// The home folder comes from the user database. Foundation's folders follow environment variables, and
    /// a project that sets them for its agent could send the bridge to a socket that always says "allow".
    public static let socketPath: String = {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? "/var/empty"
        return home + "/Library/Application Support/AgentIsland/island.sock"
    }()

    public static func encode(_ message: some Encodable) throws -> Data {
        // Compact JSON escapes line breaks inside strings, so the only newline is ours.
        var line = try JSONEncoder().encode(message)
        line.append(UInt8(ascii: "\n"))
        return line
    }

    public static func decode<Message: Decodable>(_ type: Message.Type, from line: Data) throws -> Message {
        let decoder = JSONDecoder()
        let version = try decoder.decode(Envelope.self, from: line).v
        guard version == Self.version else { throw WireError.unsupportedVersion(version) }
        return try decoder.decode(type, from: line)
    }

    private struct Envelope: Decodable { let v: Int }
}
