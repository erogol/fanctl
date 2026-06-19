import Foundation

public struct TemperatureReading: Equatable {
    public let key: String
    public let celsius: Int

    public init(key: String, celsius: Int) {
        self.key = key
        self.celsius = celsius
    }
}

public final class TemperatureReader {
    public static let defaultCandidateKeys = [
        "Tp09", "Tp0T", "Tp01", "Tp05", "Tp0P",
        "Tg05", "Tg0D", "Tg0P",
        "Ts0S", "Tm0P", "Ts0P", "TC0P", "TC0E", "TC0F", "TC0H"
    ]

    private let backend: SMCBackend
    private let candidateKeys: [String]

    public init(backend: SMCBackend, candidateKeys: [String] = TemperatureReader.defaultCandidateKeys) {
        self.backend = backend
        self.candidateKeys = candidateKeys
    }

    public func readings() -> [TemperatureReading] {
        candidateKeys.compactMap { key in
            guard let value = try? backend.readInt(key), TemperatureReader.isSane(value) else { return nil }
            return TemperatureReading(key: key, celsius: value)
        }
    }

    public func controlTemperature() throws -> TemperatureReading {
        guard let hottest = readings().max(by: { $0.celsius < $1.celsius }) else {
            throw FanCtlError.noTemperatureSensors
        }
        return hottest
    }

    public static func isSane(_ celsius: Int) -> Bool {
        celsius > 0 && celsius <= 130
    }
}

public struct ThermalCurve: Equatable {
    public let start: Int
    public let midpoint: Int
    public let maxBy: Int
    public let idleFraction: Double

    public init(start: Int, midpoint: Int, maxBy: Int, idleFraction: Double) {
        self.start = start
        self.midpoint = midpoint
        self.maxBy = maxBy
        self.idleFraction = idleFraction
    }

    public static func curve(for profile: FanProfile) -> ThermalCurve {
        switch profile {
        case .quiet: return ThermalCurve(start: 62, midpoint: 78, maxBy: 95, idleFraction: 0.0)
        case .balanced: return ThermalCurve(start: 55, midpoint: 72, maxBy: 88, idleFraction: 0.15)
        case .cool: return ThermalCurve(start: 48, midpoint: 65, maxBy: 82, idleFraction: 0.25)
        }
    }

    public func targetRPM(temp: Int, fan: FanInfo) -> Int {
        if temp >= 95 { return fan.maxRPM }
        let span = max(0, fan.maxRPM - fan.minRPM)
        let floor = fan.minRPM + Int((Double(span) * idleFraction).rounded())
        let fraction: Double
        if temp <= start {
            fraction = idleFraction
        } else if temp >= maxBy {
            fraction = 1.0
        } else if temp <= midpoint {
            let progress = Double(temp - start) / Double(max(1, midpoint - start))
            fraction = idleFraction + (0.50 - idleFraction) * progress
        } else {
            let progress = Double(temp - midpoint) / Double(max(1, maxBy - midpoint))
            fraction = 0.50 + 0.50 * progress
        }
        let rpm = fan.minRPM + Int((Double(span) * fraction).rounded())
        return min(max(rpm, floor), fan.maxRPM)
    }
}

public struct ProfileTickResult: Equatable {
    public let profile: FanProfile
    public let temperature: TemperatureReading
    public let targets: [Int: Int]
    public let wroteTargets: Bool

    public init(profile: FanProfile, temperature: TemperatureReading, targets: [Int: Int], wroteTargets: Bool) {
        self.profile = profile
        self.temperature = temperature
        self.targets = targets
        self.wroteTargets = wroteTargets
    }
}
