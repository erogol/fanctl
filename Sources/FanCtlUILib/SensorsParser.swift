import Foundation
import FanCtlCore

public enum SensorsParser {
    public static func parse(_ body: String, at timestamp: Date = Date()) -> Result<ParsedSensorStatus, ParseError> {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed == "No valid temperature sensors found" {
            return .success(ParsedSensorStatus(readings: [], rawResponse: body, timestamp: timestamp))
        }

        let lines = trimmed.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        var readings: [TemperatureReading] = []
        var parseErrors: [String] = []

        for line in lines where !line.isEmpty {
            switch parseSensorLine(line) {
            case .success(let r): readings.append(r)
            case .failure(let err): parseErrors.append(err.description)
            }
        }

        if readings.isEmpty && !parseErrors.isEmpty {
            return .failure(ParseError("No valid sensor readings; errors: \(parseErrors.joined(separator: "; "))\n\nRaw: \(body)"))
        }

        return .success(ParsedSensorStatus(readings: readings, rawResponse: body, timestamp: timestamp))
    }

    // Parse: "TC0P: 63°C"
    static func parseSensorLine(_ line: String) -> Result<TemperatureReading, ParseError> {
        let pattern = #"^(\S+):\s*(-?\d+)°C$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return .failure(ParseError("internal regex error"))
        }
        let nsRange = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: nsRange),
              match.numberOfRanges == 3,
              let keyRange = Range(match.range(at: 1), in: line),
              let valRange = Range(match.range(at: 2), in: line),
              let celsius = Int(line[valRange])
        else {
            return .failure(ParseError(line))
        }
        let key = String(line[keyRange])
        return .success(TemperatureReading(key: key, celsius: celsius))
    }
}
