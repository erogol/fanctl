import SwiftUI
import FanCtlUILib
import FanCtlCore

struct ManualControlsSheet: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var targetRPM: Int = 0
    @State private var showMaxConfirmation = false

    private var rpmRange: RPMRange {
        model.fanStatus?.commonRPMRange ?? .unavailable
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            sheetHeader
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    fixedRPMSection
                    Divider()
                    maximumSection
                }
                .padding()
            }
            .scrollIndicators(.visible)
        }
        .frame(width: 470, height: 520)
        .onAppear { initRPM() }
        .confirmationDialog(
            "Set every fan to its detected maximum?",
            isPresented: $showMaxConfirmation,
            titleVisibility: .visible
        ) {
            Button("Set Maximum", role: .destructive) {
                Task {
                    await model.sendCommand(.max)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Cooling will increase and the Mac may become loud. This mode persists after fanctl quits.")
        }
    }

    // MARK: - Header

    private var sheetHeader: some View {
        HStack {
            Text("Manual Controls")
                .font(.headline)
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .adaptiveSecondary()
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close")
        }
        .padding()
    }

    // MARK: - Fixed RPM

    @ViewBuilder
    private var fixedRPMSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Fixed RPM")
                .font(.headline)

            switch rpmRange {
            case .unavailable:
                Text("Fixed RPM is unavailable because these fans have no shared supported RPM.")
                    .font(.subheadline)
                    .adaptiveSecondary()

            case .single(let value):
                Text("Shared supported range: \(formatted(value)) RPM (exact)")
                    .font(.caption)
                    .adaptiveSecondary()
                singleRPMControls(exact: value)

            case .range(let range):
                Text("Shared supported range: \(formatted(range.lowerBound))–\(formatted(range.upperBound)) RPM")
                    .font(.caption)
                    .adaptiveSecondary()
                rpmRangeControls(range: range)
            }

            Text("Sets every fan to the same target. fanctld keeps it active after fanctl quits.")
                .font(.caption)
                .adaptiveSecondary()

            if rpmRange.isAvailable {
                HStack {
                    Spacer()
                    Button("Cancel") {
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)

                    Button {
                        Task {
                            await model.sendCommand(.set(targetRPM))
                            dismiss()
                        }
                    } label: {
                        if model.pendingCommand == .set(targetRPM) {
                            HStack(spacing: 6) {
                                PendingIndicator(scale: 0.8)
                                Text("Applying…")
                            }
                        } else {
                            Text("Set All Fans")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.isWritable)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private func singleRPMControls(exact: Int) -> some View {
        HStack {
            Text(formatted(exact) + " RPM")
                .font(.system(.body, design: .monospaced))
                .adaptiveSecondary()
            Spacer()
        }
        .onAppear { targetRPM = exact }
    }

    @ViewBuilder
    private func rpmRangeControls(range: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("RPM", value: $targetRPM, format: .number)
                    .multilineTextAlignment(.center)
                    .frame(width: 90)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Target RPM")

                Stepper("", value: $targetRPM, in: range, step: 50)
                    .labelsHidden()
                    .accessibilityLabel("Target RPM")
                    .accessibilityValue("\(targetRPM) RPM")
            }

            // Percentage shortcuts
            HStack(spacing: 6) {
                Text("Quick set:")
                    .font(.caption)
                    .adaptiveSecondary()
                ForEach([25, 50, 75], id: \.self) { pct in
                    let rpm = quickSetRPM(pct, range: range)
                    Button("\(pct)%") { targetRPM = rpm }
                        .buttonStyle(.bordered)
                        .font(.caption)
                        .controlSize(.small)
                }
            }
        }
        .onChange(of: targetRPM) { newVal in
            targetRPM = min(max(newVal, range.lowerBound), range.upperBound)
        }
    }

    // MARK: - Maximum

    private var maximumSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Maximum")
                .font(.headline)
            Text("Increases cooling and may be loud.")
                .font(.subheadline)
                .adaptiveSecondary()
            HStack {
                Spacer()
                Button("Set Maximum…") {
                    showMaxConfirmation = true
                }
                .buttonStyle(.bordered)
                .disabled(!model.isWritable)
                .accessibilityHint("Sets every fan to its detected maximum speed")
            }
        }
    }

    // MARK: - Helpers

    private func initRPM() {
        switch rpmRange {
        case .unavailable: break
        case .single(let v): targetRPM = v
        case .range(let r):
            // Use current target if we're already in manual and it's in range
            if let existing = model.fanStatus?.fans.first?.targetRPM,
               r.contains(existing) {
                targetRPM = existing
            } else {
                targetRPM = (r.lowerBound + r.upperBound) / 2
            }
        }
    }

    private func quickSetRPM(_ pct: Int, range: ClosedRange<Int>) -> Int {
        let span = range.upperBound - range.lowerBound
        return range.lowerBound + Int((Double(span) * Double(pct) / 100).rounded())
    }

    private func formatted(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}
