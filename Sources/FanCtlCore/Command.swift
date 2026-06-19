import Foundation

public enum Command: Equatable {
    case status
    case set(Int)
    case auto
    case max
    case profile(FanProfile)
    case sensors
    case help
}

public enum CommandParser {
    public static func parse(_ args: [String]) throws -> Command {
        guard let first = args.first else { return .help }
        switch first {
        case "status": return args.count == 1 ? .status : try extra(first)
        case "auto": return args.count == 1 ? .auto : try extra(first)
        case "max": return args.count == 1 ? .max : try extra(first)
        case "sensors": return args.count == 1 ? .sensors : try extra(first)
        case "help", "-h", "--help": return .help
        case "set":
            guard args.count == 2 else { throw FanCtlError.invalidArguments("Usage: fanctl set <rpm>") }
            guard let rpm = Int(args[1]), rpm > 0 else { throw FanCtlError.invalidRPM("RPM must be a positive integer") }
            return .set(rpm)
        case "profile":
            guard args.count == 2 else { throw FanCtlError.invalidArguments("Usage: fanctl profile quiet|balanced|cool") }
            guard let profile = FanProfile(rawValue: args[1]) else { throw FanCtlError.invalidArguments("Unknown profile: \(args[1])") }
            return .profile(profile)
        default:
            throw FanCtlError.invalidArguments("Unknown command: \(first)")
        }
    }

    private static func extra(_ command: String) throws -> Command {
        throw FanCtlError.invalidArguments("Command '\(command)' does not take arguments")
    }
}

public struct CommandRunner {
    private let controller: FanController

    public init(controller: FanController) { self.controller = controller }

    public func run(_ command: Command) throws -> String {
        switch command {
        case .help: return Self.usage
        case .status: return try renderStatus(controller.status())
        case .set(let rpm):
            try controller.setAll(rpm: rpm)
            return "Set all fans to \(rpm) RPM. Use 'fanctl auto' to return to macOS control."
        case .auto:
            try controller.autoAll()
            return "Returned fans to macOS automatic control."
        case .max:
            try controller.setMax()
            return "Set all fans to detected max RPM. Use 'fanctl auto' to return to macOS control."
        case .profile(let profile):
            try controller.setProfile(profile)
            return "Applied fixed \(profile.rawValue) profile. Use 'fanctl auto' to return to macOS control."
        case .sensors:
            return "The sensors command is served by fanctld."
        }
    }

    public static let usage = """
    Usage: fanctl <command>

    Commands:
      status                         Show fan RPMs and bounds
      set <rpm>                      Set all fans to absolute RPM
      auto                           Return all fans to macOS automatic control
      max                            Set all fans to detected max RPM
      profile quiet|balanced|cool    Start temperature-driven profile via daemon
      sensors                        Show valid temperature sensors via daemon
      help                           Show this help
    """

    private func renderStatus(_ fans: [FanInfo]) -> String {
        fans.map { fan in
            "Fan \(fan.index): \(fan.actualRPM) RPM (target \(fan.targetRPM), min \(fan.minRPM), max \(fan.maxRPM), mode \(fan.manualMode ? "manual" : "auto"))"
        }.joined(separator: "\n")
    }
}