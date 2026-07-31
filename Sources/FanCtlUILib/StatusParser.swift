import Foundation
import FanCtlCore

public enum StatusParser {
    // Parse the body string returned by the daemon for a "status" request.
    // Expected format (one line per fan, optional profile line):
    //   Fan 0: 2148 RPM (target 2148, min 1200, max 5500, mode auto)
    //   Fan 1: 2203 RPM (target 2203, min 1200, max 5500, mode auto)
    //   Active profile: balanced
    public static func parse(_ body: String, at timestamp: Date = Date()) -> Result<ParsedFanStatus, ParseError> {
        let lines = body.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        var fans: [FanInfo] = []
        var activeProfile: FanProfile?

        for line in lines where !line.isEmpty {
            if line.hasPrefix("Active profile:") {
                let name = line.dropFirst("Active profile:".count).trimmingCharacters(in: .whitespaces)
                if let p = FanProfile(rawValue: name) {
                    activeProfile = p
                }
                // Unknown profile name is silently ignored (not an error)
                continue
            }
            if line.hasPrefix("Fan ") {
                switch parseFanLine(line) {
                case .success(let fan): fans.append(fan)
                case .failure(let err): return .failure(ParseError("Malformed fan line: \(err)\n\nRaw: \(body)"))
                }
            }
        }

        if lines.allSatisfy({ $0.isEmpty }) {
            return .failure(ParseError("Empty status response"))
        }

        return .success(ParsedFanStatus(
            fans: fans,
            activeProfile: activeProfile,
            rawResponse: body,
            timestamp: timestamp
        ))
    }

    // Parse: "Fan 0: 2148 RPM (target 2148, min 1200, max 5500, mode auto)"
    static func parseFanLine(_ line: String) -> Result<FanInfo, ParseError> {
        // Regex: Fan (\d+): (\d+) RPM \(target (\d+), min (\d+), max (\d+), mode (auto|manual)\)
        let pattern = #"^Fan (\d+): (\d+) RPM \(target (\d+), min (\d+), max (\d+), mode (auto|manual)\)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return .failure(ParseError("internal regex error"))
        }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              match.numberOfRanges == 7 else {
            return .failure(ParseError(line))
        }

        func capture(_ i: Int) -> String? {
            guard let r = Range(match.range(at: i), in: line) else { return nil }
            return String(line[r])
        }

        guard
            let idxStr = capture(1), let idx = Int(idxStr),
            let actualStr = capture(2), let actual = Int(actualStr),
            let targetStr = capture(3), let target = Int(targetStr),
            let minStr = capture(4), let minRPM = Int(minStr),
            let maxStr = capture(5), let maxRPM = Int(maxStr),
            let modeStr = capture(6)
        else {
            return .failure(ParseError("capture extraction failed: \(line)"))
        }

        return .success(FanInfo(
            index: idx,
            actualRPM: actual,
            targetRPM: target,
            minRPM: minRPM,
            maxRPM: maxRPM,
            manualMode: modeStr == "manual"
        ))
    }
}
