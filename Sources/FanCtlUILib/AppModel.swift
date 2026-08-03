import Foundation
import Combine
@preconcurrency import FanCtlCore

@MainActor
public final class AppModel: ObservableObject {
    // MARK: - Published state

    @Published public var fanStatus: ParsedFanStatus?
    @Published public var sensorStatus: ParsedSensorStatus?
    /// Non-nil when the last status fetch returned a parse error.
    @Published public var statusParseError: String?
    /// Non-nil when the sensors fetch returned a parse error (fan controls remain available).
    @Published public var sensorParseError: String?
    /// Non-nil when we cannot reach the daemon at all.
    @Published public var connectionError: String?
    /// The command currently in flight; controls that would conflict are disabled.
    @Published public var pendingCommand: DaemonRequest?
    /// Error from the most recent command (cleared on next command attempt).
    @Published public var commandError: String?
    /// Updated every second by a background timer to drive age labels.
    @Published public var now: Date

    // MARK: - Configuration

    public let transport: any FanTransport
    public let socketPath: String
    public let settings: AppSettings

    // MARK: - Private

    private let clock: () -> Date
    private var pollTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    /// Consecutive failed polls. Drives the backoff schedule; reset by success or Retry.
    public private(set) var consecutivePollFailures = 0
    private nonisolated static let backoffIntervals: [TimeInterval] = [2, 4, 8, 16, 30]

    /// Backoff schedule for consecutive poll failures: 2, 4, 8, 16, then 30s.
    public nonisolated static func backoffInterval(failureCount: Int) -> TimeInterval {
        guard failureCount > 0 else { return 0 }
        return backoffIntervals[min(failureCount - 1, backoffIntervals.count - 1)]
    }
    /// Serial chain: guarantees only one transport request is in flight at a time.
    private var serialTail: Task<Void, Never>?
    /// Incremented whenever a command supersedes in-flight poll work, so an
    /// obsolete poll response can never overwrite newer authoritative state.
    private var pollEpoch: UInt64 = 0

    // MARK: - Init

    public init(
        transport: any FanTransport,
        socketPath: String = DaemonClient.defaultSocketPath,
        settings: AppSettings = AppSettings(),
        clock: @escaping () -> Date = { Date() }
    ) {
        self.transport = transport
        self.socketPath = socketPath
        self.settings = settings
        self.clock = clock
        self.now = clock()
    }

    // MARK: - Computed state

    public var connectionState: ConnectionState {
        guard let ts = fanStatus?.timestamp else {
            if let err = connectionError { return .disconnected(err) }
            return .connecting
        }
        let age = now.timeIntervalSince(ts)
        let freshThreshold = settings.refreshInterval * 2
        if age <= freshThreshold { return .connected }
        if age <= 30 { return .stale }
        return .disconnected(connectionError ?? "No data for \(Int(age))s")
    }

    /// True when user-initiated writes should be accepted.
    public var isWritable: Bool {
        guard case .connected = connectionState else { return false }
        // A status failure (malformed/unparseable response) means we do not know
        // the authoritative state, so every write must be disabled.
        guard statusParseError == nil else { return false }
        return pendingCommand == nil && fanStatus?.hasFans == true
    }

    /// True ONLY when the daemon confirmed it has no valid temperature sensors
    /// (a successfully parsed sensors response containing zero readings).
    /// Profile commands are disabled only in this confirmed case.
    public var sensorsConfirmedAbsent: Bool {
        guard let s = sensorStatus else { return false }
        return s.readings.isEmpty
    }

    /// True when the sensors request failed or could not be parsed. This is an
    /// unknown, not a confirmed absence: fan controls stay available and we show
    /// a local sensor warning only.
    public var sensorReadFailed: Bool {
        sensorStatus == nil && sensorParseError != nil
    }

    /// Profiles require confirmed sensor availability plus a writable status.
    public var profilesEnabled: Bool {
        isWritable && !sensorsConfirmedAbsent
    }

    /// Age of status data for display (nil if never fetched).
    public var statusAge: TimeInterval? {
        fanStatus.map { now.timeIntervalSince($0.timestamp) }
    }

    // MARK: - Lifecycle

    public func start() {
        startTimer()
        startPolling()
    }

    public func stop() {
        pollTask?.cancel()
        timerTask?.cancel()
    }

    // MARK: - Polling

    public func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor in
            await self.pollLoop()
        }
    }

    private func pollLoop() async {
        while !Task.isCancelled {
            if pendingCommand != nil {
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }

            await fetchAll()

            // Any unreachable-daemon poll failure backs off 2, 4, 8, 16, 30s —
            // including when we still hold cached values from an earlier success.
            let interval: TimeInterval
            if connectionError != nil {
                consecutivePollFailures += 1
                interval = Self.backoffInterval(failureCount: consecutivePollFailures)
            } else {
                consecutivePollFailures = 0
                interval = settings.refreshInterval
            }

            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
        }
    }

    // MARK: - Fetch

    /// Enqueues `op` behind all previously enqueued transport work so exactly one
    /// request is ever in flight (poll or command).
    private func serialize(_ op: @escaping @MainActor () async -> Void) async {
        let previous = serialTail
        let task = Task { @MainActor in
            await previous?.value
            await op()
        }
        serialTail = task
        await task.value
    }

    public func fetchAll() async {
        let epoch = pollEpoch
        await serialize { [weak self] in
            guard let self else { return }
            await self.fetchStatus(epoch: epoch)
            // A command bumped the epoch while status was in flight: this poll is
            // obsolete, so skip the sensors leg entirely.
            guard epoch == self.pollEpoch else { return }
            await self.fetchSensors(epoch: epoch)
        }
    }

    /// Fetches status and applies the result only if `epoch` is still current.
    private func fetchStatus(epoch: UInt64) async {
        do {
            let body = try await sendWithTimeout(.status)
            guard epoch == pollEpoch else { return }
            switch StatusParser.parse(body, at: clock()) {
            case .success(let s):
                fanStatus = s
                statusParseError = nil
                connectionError = nil
            case .failure(let err):
                statusParseError = err.description
            }
        } catch {
            guard epoch == pollEpoch else { return }
            let msg = describe(error)
            connectionError = msg
            statusParseError = nil
        }
    }

    /// Fetches sensors and applies the result only if `epoch` is still current.
    private func fetchSensors(epoch: UInt64) async {
        do {
            let body = try await sendWithTimeout(.sensors)
            guard epoch == pollEpoch else { return }
            switch SensorsParser.parse(body, at: clock()) {
            case .success(let s):
                sensorStatus = s
                sensorParseError = nil
            case .failure(let err):
                sensorParseError = err.description
                sensorStatus = nil
            }
        } catch {
            guard epoch == pollEpoch else { return }
            sensorParseError = describe(error)
            sensorStatus = nil
        }
    }

    // MARK: - Commands

    /// Send a write command. Cancels the poll loop for its duration, then restarts it.
    /// Closing/quitting the UI while pendingCommand is nil performs no daemon write.
    public func sendCommand(_ request: DaemonRequest) async {
        guard isWritable else { return }
        // Supersede any in-flight poll: its response is now obsolete and must be
        // discarded rather than applied after our verification.
        pollEpoch += 1
        pollTask?.cancel()

        pendingCommand = request
        commandError = nil

        var sendFailure: String?
        await serialize { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.sendWithTimeout(request)
            } catch {
                sendFailure = self.describe(error)
            }
        }

        if let sendFailure {
            commandError = sendFailure
            pendingCommand = nil
            await fetchAll()
            startPolling()
            return
        }

        // Verify against authoritative daemon state before claiming success.
        await fetchAll()

        if let status = fanStatus, !verifyCommand(request, status: status) {
            commandError = verificationMessage(request, status: status)
        }

        pendingCommand = nil
        startPolling()
    }

    public func retry() {
        connectionError = nil
        consecutivePollFailures = 0
        startPolling()
    }

    // MARK: - Timer

    private func startTimer() {
        timerTask?.cancel()
        timerTask = Task { @MainActor in
            while !Task.isCancelled {
                self.now = self.clock()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    // MARK: - Helpers

    /// Wraps transport.send with a 2-second timeout. Both the send and timeout
    /// race; the loser is cancelled automatically by the task group.
    private func sendWithTimeout(_ request: DaemonRequest) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await self.transport.send(request) }
            group.addTask {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                throw TransportTimeoutError()
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }

    private func verifyCommand(_ request: DaemonRequest, status: ParsedFanStatus) -> Bool {
        switch request {
        case .auto:
            return status.controlMode.isAutomatic
        case .max:
            // We can't definitively confirm max without per-fan maxRPM comparison from
            // the same status that reports manual mode; accept manual mode as sufficient.
            return status.fans.allSatisfy { $0.manualMode }
        case .set(let rpm):
            return status.fans.allSatisfy { $0.manualMode && $0.targetRPM == rpm }
        case .profile(let p):
            return status.activeProfile == p
        case .status, .sensors:
            return true
        }
    }

    private func verificationMessage(_ request: DaemonRequest, status: ParsedFanStatus) -> String {
        switch request {
        case .auto: return "Expected automatic mode but daemon reports: \(status.controlMode.displayName)"
        case .max: return "Maximum command sent but fans may not be in manual mode"
        case .set(let rpm): return "Expected all fans at \(rpm) RPM but daemon reports: \(status.controlMode.displayName)"
        case .profile(let p): return "Expected \(p.rawValue) profile but daemon reports: \(status.controlMode.displayName)"
        case .status, .sensors: return ""
        }
    }

    private func describe(_ error: Error) -> String {
        switch error {
        case let e as DaemonClientError: return e.description
        case let e as FixtureError: return e.errorDescription ?? e.localizedDescription
        case is TransportTimeoutError: return "Request timed out"
        default: return error.localizedDescription
        }
    }
}
