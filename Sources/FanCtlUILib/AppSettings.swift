import Foundation
import Combine

public enum MenuBarDisplayMode: String, CaseIterable, Equatable {
    case iconOnly
    case temperature
    case temperatureAndMode

    public var label: String {
        switch self {
        case .iconOnly: return "Icon only"
        case .temperature: return "Temperature"
        case .temperatureAndMode: return "Temperature + Mode"
        }
    }
}

public enum TemperatureUnit: String, CaseIterable, Equatable {
    case celsius
    case fahrenheit

    public var label: String { rawValue.capitalized }

    public func display(_ celsius: Int) -> String {
        switch self {
        case .celsius: return "\(celsius)°C"
        case .fahrenheit: return "\(toFahrenheit(celsius))°F"
        }
    }

    public func toFahrenheit(_ celsius: Int) -> Int {
        Int((Double(celsius) * 9.0 / 5.0 + 32).rounded())
    }
}

public final class AppSettings: ObservableObject {
    private static let supportedRefreshIntervals: Set<TimeInterval> = [2.0, 5.0, 10.0]
    private static let supportedAppearanceSchemes: Set<String> = ["system", "light", "dark"]

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var menuBarDisplay: MenuBarDisplayMode {
        get { MenuBarDisplayMode(rawValue: defaults.string(forKey: Keys.menuBarDisplay) ?? "") ?? .iconOnly }
        set { objectWillChange.send(); defaults.set(newValue.rawValue, forKey: Keys.menuBarDisplay) }
    }

    public var refreshInterval: TimeInterval {
        get {
            let value = defaults.double(forKey: Keys.refreshInterval)
            return value.isFinite && Self.supportedRefreshIntervals.contains(value) ? value : 2.0
        }
        set {
            let value = newValue.isFinite && Self.supportedRefreshIntervals.contains(newValue) ? newValue : 2.0
            objectWillChange.send()
            defaults.set(value, forKey: Keys.refreshInterval)
        }
    }

    public var temperatureUnit: TemperatureUnit {
        get { TemperatureUnit(rawValue: defaults.string(forKey: Keys.temperatureUnit) ?? "") ?? .celsius }
        set { objectWillChange.send(); defaults.set(newValue.rawValue, forKey: Keys.temperatureUnit) }
    }

    // "system", "light", "dark"
    public var appearanceScheme: String {
        get {
            let value = defaults.string(forKey: Keys.appearance)
            return value.flatMap { Self.supportedAppearanceSchemes.contains($0) ? $0 : nil } ?? "system"
        }
        set {
            let value = Self.supportedAppearanceSchemes.contains(newValue) ? newValue : "system"
            objectWillChange.send()
            defaults.set(value, forKey: Keys.appearance)
        }
    }

    public var showDashboardAtLaunch: Bool {
        get { defaults.bool(forKey: Keys.showDashboard) }
        set { objectWillChange.send(); defaults.set(newValue, forKey: Keys.showDashboard) }
    }

    private enum Keys {
        static let menuBarDisplay = "fanctl.menuBarDisplay"
        static let refreshInterval = "fanctl.refreshInterval"
        static let temperatureUnit = "fanctl.temperatureUnit"
        static let appearance = "fanctl.appearance"
        static let showDashboard = "fanctl.showDashboardAtLaunch"
    }
}
