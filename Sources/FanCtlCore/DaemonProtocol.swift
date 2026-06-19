import Foundation

// Wire format: newline-delimited text.
// Requests: "status" | "auto" | "max" | "set <rpm>" | "profile <name>" | "sensors"
// Responses: "OK <body>" | "ERR <message>"

public enum DaemonRequest: Equatable {
    case status
    case auto
    case max
    case set(Int)
    case profile(FanProfile)
    case sensors

    public static func parse(_ line: String) throws -> DaemonRequest {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: " ", maxSplits: 1).map(String.init)
        guard let verb = parts.first else {
            throw FanCtlError.invalidArguments("empty daemon request")
        }
        switch verb {
        case "status": return .status
        case "auto":   return .auto
        case "max":    return .max
        case "set":
            guard parts.count == 2, let rpm = Int(parts[1]), rpm > 0 else {
                throw FanCtlError.invalidArguments("set requires a positive integer rpm")
            }
            return .set(rpm)
        case "profile":
            guard parts.count == 2, let p = FanProfile(rawValue: parts[1]) else {
                throw FanCtlError.invalidArguments("unknown profile: \(parts.dropFirst().joined(separator: " "))")
            }
            return .profile(p)
        case "sensors": return .sensors
        default:
            throw FanCtlError.invalidArguments("unknown daemon command: \(verb)")
        }
    }

    public var wireString: String {
        switch self {
        case .status:         return "status"
        case .auto:           return "auto"
        case .max:            return "max"
        case .set(let rpm):   return "set \(rpm)"
        case .profile(let p): return "profile \(p.rawValue)"
        case .sensors:        return "sensors"
        }
    }

    public var asCommand: Command {
        switch self {
        case .status:         return .status
        case .auto:           return .auto
        case .max:            return .max
        case .set(let rpm):   return .set(rpm)
        case .profile(let p): return .profile(p)
        case .sensors:        return .sensors
        }
    }
}

public extension Command {
    // Returns nil for .help, which the daemon never handles.
    var asDaemonRequest: DaemonRequest? {
        switch self {
        case .status:         return .status
        case .auto:           return .auto
        case .max:            return .max
        case .set(let rpm):   return .set(rpm)
        case .profile(let p): return .profile(p)
        case .sensors:        return .sensors
        case .help:           return nil
        }
    }
}

public struct DaemonResponse {
    public let ok: Bool
    public let body: String

    public init(ok: Bool, body: String) { self.ok = ok; self.body = body }

    public static func success(_ body: String) -> DaemonResponse { .init(ok: true, body: body) }
    public static func failure(_ body: String) -> DaemonResponse { .init(ok: false, body: body) }

    // Serialized form sent over the socket (without trailing newline).
    public var wire: String { (ok ? "OK " : "ERR ") + body }

    public static func parse(_ line: String) -> DaemonResponse {
        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("OK ")  { return .init(ok: true,  body: String(s.dropFirst(3))) }
        if s.hasPrefix("ERR ") { return .init(ok: false, body: String(s.dropFirst(4))) }
        return .init(ok: false, body: "malformed response: \(s)")
    }
}
