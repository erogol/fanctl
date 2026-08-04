import SwiftUI
import FanCtlUILib
import FanCtlCore

// MARK: - Design tokens

enum Theme {
    static let radius: CGFloat = 10
    static let cardPadding: CGFloat = 14
    static let gap: CGFloat = 12
    static let inset: CGFloat = 16

    static var cardFill: Color { Color.primary.opacity(0.045) }
    static var cardStroke: Color { Color.primary.opacity(0.07) }
    static var trackFill: Color { Color.primary.opacity(0.09) }
}

// MARK: - Shared formatters

/// "3,767" — digits only, so callers control the unit styling.
func rpmDigits(_ rpm: Int) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    return f.string(from: NSNumber(value: rpm)) ?? "\(rpm)"
}

func formattedRPM(_ rpm: Int) -> String { rpmDigits(rpm) + " RPM" }

func ageLabel(_ age: TimeInterval?) -> String {
    guard let age else { return "–" }
    if age < 2 { return "updated now" }
    return "updated \(Int(age))s ago"
}

func thermalColor(_ d: ThermalDescriptor) -> Color {
    switch d {
    case .normal, .warm, .hot: return .secondary
    case .critical: return .red
    }
}

func openInstallInstructions() {
    if let url = URL(string: "https://github.com/egolge/fanctl#installation") {
        NSWorkspace.shared.open(url)
    }
}

// MARK: - Card container

/// Flat, lightweight surface. Replaces GroupBox so nested content does not
/// inherit the heavy titled-border look.
struct Card<Content: View>: View {
    var title: String?
    var padding: CGFloat = Theme.cardPadding
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title.uppercased())
                    .font(.caption2.weight(.semibold))
                    .tracking(0.6)
                    .adaptiveSecondary()
            }
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .fill(Theme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .strokeBorder(Theme.cardStroke, lineWidth: 1)
        )
    }
}

// MARK: - Small tag

/// Small-caps letterspaced label. Monochrome: no fill, no tint.
struct ModeTag: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .bold))
            .tracking(0.5)
            .adaptiveSecondary()
    }
}

// MARK: - Fan gauge

/// Horizontal speed bar showing where the fan sits between its min and max,
/// with a tick marking the requested target when it differs from actual.
struct FanGauge: View {
    let fan: FanInfo
    var compact: Bool = false

    private var span: Double { Double(max(1, fan.maxRPM - fan.minRPM)) }

    private var fraction: Double {
        guard fan.maxRPM > fan.minRPM else { return 0 }
        return min(1, max(0, Double(fan.actualRPM - fan.minRPM) / span))
    }

    private var targetFraction: Double {
        guard fan.maxRPM > fan.minRPM else { return 0 }
        return min(1, max(0, Double(fan.targetRPM - fan.minRPM) / span))
    }

    private var barColor: Color { Color.primary.opacity(0.28) }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("Fan \(fan.index + 1)")
                    .font(.subheadline.weight(.medium))

                ModeTag(text: fan.manualMode ? "Manual" : "Auto")

                Spacer(minLength: 6)

                Text(rpmDigits(fan.actualRPM))
                    .font(.system(compact ? .subheadline : .body, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                Text("RPM")
                    .font(.caption2)
                    .adaptiveSecondary()
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))

                    Capsule()
                        .fill(barColor)
                        .frame(width: max(fraction > 0 ? 4 : 0, geo.size.width * fraction))

                    if fan.manualMode, fan.targetRPM != fan.actualRPM {
                        Capsule()
                            .fill(Color.primary.opacity(0.5))
                            .frame(width: 2)
                            .offset(x: max(0, min(geo.size.width - 2, geo.size.width * targetFraction)))
                    }
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)

            if !compact {
                HStack {
                    Text(rpmDigits(fan.minRPM))
                    Spacer()
                    if fan.manualMode, fan.targetRPM != fan.actualRPM {
                        Text("target \(rpmDigits(fan.targetRPM))")
                    }
                    Spacer()
                    Text(rpmDigits(fan.maxRPM))
                }
                .font(.caption2)
                .monospacedDigit()
                .adaptiveSecondary()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Fan \(fan.index + 1): \(fan.actualRPM) RPM, target \(fan.targetRPM), range \(fan.minRPM) to \(fan.maxRPM), \(fan.manualMode ? "manual" : "automatic")"
        )
    }
}

// MARK: - Thermal hero readout

struct ThermalHero: View {
    let reading: TemperatureReading
    let unit: TemperatureUnit
    var age: TimeInterval?
    var size: CGFloat = 38

    private var descriptor: ThermalDescriptor { ThermalDescriptor.from(celsius: reading.celsius) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(unit.display(reading.celsius))
                    .font(.system(size: size, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(descriptor == .critical ? Color.red : .primary)

                ModeTag(text: descriptor.rawValue)

                Spacer(minLength: 4)
            }

            HStack(spacing: 6) {
                Text(reading.key)
                    .font(.system(.caption2, design: .monospaced))
                if let age {
                    Text("·")
                    Text(ageLabel(age))
                        .font(.caption2)
                }
            }
            .adaptiveSecondary()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hottest sensor \(reading.key) at \(unit.display(reading.celsius)), \(descriptor.rawValue)")
    }
}

// MARK: - Profile picker

/// Capsule segmented control. Unlike a SwiftUI Picker this supports a
/// "nothing selected" state, which is what automatic mode is.
struct ProfilePicker: View {
    let active: FanProfile?
    let isEnabled: Bool
    let pending: FanProfile?
    let onSelect: (FanProfile) -> Void

    var body: some View {
        HStack(spacing: 3) {
            ForEach(FanProfile.allCases, id: \.rawValue) { profile in
                ProfileSegment(
                    profile: profile,
                    isActive: active == profile,
                    isPending: pending == profile,
                    isEnabled: isEnabled,
                    action: { onSelect(profile) }
                )
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.trackFill)
        )
    }
}

private struct ProfileSegment: View {
    let profile: FanProfile
    let isActive: Bool
    let isPending: Bool
    let isEnabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isPending { PendingIndicator(scale: 0.55) }
                Text(profile.rawValue.capitalized)
                    .font(.subheadline.weight(isActive ? .semibold : .regular))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(segmentFill)
            )
            .foregroundStyle(isActive ? Color.primary : Color.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || isPending)
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(profile.rawValue.capitalized) profile\(isActive ? ", active" : "")")
    }

    private var segmentFill: Color {
        if isActive { return Color.primary.opacity(0.10) }
        if hovering && isEnabled { return Color.primary.opacity(0.05) }
        return .clear
    }
}

// MARK: - Section header (menu bar popover)

struct SectionHeader: View {
    let title: String
    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .adaptiveSecondary()
            .padding(.horizontal, Theme.inset)
            .padding(.top, 6)
            .padding(.bottom, 3)
    }
}

// MARK: - Inline notice

/// Consistent inline banner used for errors, stale data and warnings.
struct Notice: View {
    enum Kind {
        case error, warning, info

        var tint: Color {
            switch self {
            case .error: return .red
            case .warning, .info: return .secondary
            }
        }

        var background: Color {
            switch self {
            case .error: return Color.red.opacity(0.07)
            case .warning, .info: return Color.primary.opacity(0.05)
            }
        }

        var icon: String {
            switch self {
            case .error: return "exclamationmark.triangle.fill"
            case .warning: return "exclamationmark.triangle"
            case .info: return "info.circle"
            }
        }
    }

    let kind: Kind
    let text: String
    var icon: String?
    var actions: AnyView?

    init(_ kind: Kind, _ text: String, icon: String? = nil, @ViewBuilder actions: () -> AnyView? = { nil }) {
        self.kind = kind
        self.text = text
        self.icon = icon
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon ?? kind.icon)
                .foregroundStyle(kind.tint)
                .font(.caption)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 6) {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(kind == .info ? Color.secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let actions { actions }
            }

            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(kind.background)
        )
    }
}
