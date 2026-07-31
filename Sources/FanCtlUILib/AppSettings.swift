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
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var menuBarDisplay: MenuBarDisplayMode {
        get { MenuBarDisplayMode(rawValue: defaults.string(forKey: Keys.menuBarDisplay) ?? "") ?? .iconOnly }
        set { defaults.set(newValue.rawValue, forKey: Keys.menuBarDisplay); objectWillChange.send() }
    }

    public var refreshInterval: TimeInterval {
        get {
            let v = defaults.double(forKey: Keys.refreshInterval)
            return v > 0 ? v : 2.0
        }
        set { defaults.set(newValue, forKey: Keys.refreshInterval); objectWillChange.send() }
    }

    public var temperatureUnit: TemperatureUnit {
        get { TemperatureUnit(rawValue: defaults.string(forKey: Keys.temperatureUnit) ?? "") ?? .celsius }
        set { defaults.set(newValue.rawValue, forKey: Keys.temperatureUnit); objectWillChange.send() }
    }

    // "system", "light", "dark"
    public var appearanceScheme: String {
        get { defaults.string(forKey: Keys.appearance) ?? "system" }
        set { defaults.set(newValue, forKey: Keys.appearance); objectWillChange.send() }
    }

    public var showDashboardAtLaunch: Bool {
        get { defaults.bool(forKey: Keys.showDashboard) }
        set { defaults.set(newValue, forKey: Keys.showDashboard); objectWillChange.send() }
    }

    private enum Keys {
        static let menuBarDisplay = "fanctl.menuBarDisplay"
        static let refreshInterval = "fanctl.refreshInterval"
        static let temperatureUnit = "fanctl.temperatureUnit"
        static let appearance = "fanctl.appearance"
        static let showDashboard = "fanctl.showDashboardAtLaunch"
    }
}
