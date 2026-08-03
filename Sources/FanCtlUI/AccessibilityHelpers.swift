import SwiftUI

// Shared accessibility-aware helpers: Increase Contrast and Reduce Motion.

/// Secondary text styling that becomes full-contrast primary when the system
/// "Increase Contrast" setting is enabled.
struct AdaptiveSecondary: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.foregroundStyle(
            contrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
        )
    }
}

extension View {
    /// Applies secondary styling that respects "Increase Contrast".
    func adaptiveSecondary() -> some View {
        modifier(AdaptiveSecondary())
    }
}

/// Suppresses implicit animation when "Reduce Motion" is enabled.
struct MotionSafeAnimation<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: V

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : .default, value: value)
    }
}

extension View {
    /// Animates changes to `value` unless "Reduce Motion" is enabled.
    func motionSafeAnimation<V: Equatable>(value: V) -> some View {
        modifier(MotionSafeAnimation(value: value))
    }
}

/// In-flight indicator. Uses a static glyph instead of a spinner when
/// "Reduce Motion" is enabled.
struct PendingIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var scale: CGFloat = 0.7

    var body: some View {
        Group {
            if reduceMotion {
                Image(systemName: "ellipsis.circle")
                    .imageScale(.small)
            } else {
                ProgressView()
                    .scaleEffect(scale)
            }
        }
        .accessibilityLabel("Working")
    }
}