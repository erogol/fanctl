import XCTest
@testable import FanCtlUILib
@testable import FanCtlCore

// Tests for the spec requirements audited on 2026-08-03: writability on status
// failure, confirmed-vs-unknown sensor absence, the backoff schedule, request
// serialization, and the obsolete-poll race.

private func makeAuditDefaults() -> UserDefaults {
    let suite = "fanctl.audit.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

private let autoStatusBody = """
Fan 0: 2148 RPM (target 2148, min 1200, max 5500, mode auto)
Fan 1: 2203 RPM (target 2203, min 1200, max 5500, mode auto)
"""

private let manualStatusBody = """
Fan 0: 3150 RPM (target 3200, min 1200, max 5500, mode manual)
Fan 1: 3180 RPM (target 3200, min 1200, max 5500, mode manual)
"""

// MARK: - Test transports

/// Records the maximum number of simultaneously in-flight requests.
final class ConcurrencyProbeTransport: FanTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var current = 0
    private var peak = 0
    private var log: [String] = []

    var maxConcurrent: Int {
        lock.lock(); defer { lock.unlock() }
        return peak
    }

    var requestLog: [String] {
        lock.lock(); defer { lock.unlock() }
        return log
    }

    func send(_ request: DaemonRequest) async throws -> String {
        lock.lock()
        current += 1
        peak = max(peak, current)
        log.append(String(describing: request))
        lock.unlock()

        try? await Task.sleep(nanoseconds: 20_000_000)

        lock.lock()
        current -= 1
        lock.unlock()

        switch request {
        case .status: return autoStatusBody
        case .sensors: return "TC0P: 63°C"
        case .auto, .max, .set, .profile: return "OK"
        }
    }
}

/// Async gate used to hold a request inside the transport.
actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume() }
    }
}

/// Holds the SECOND status request inside the transport until the gate opens,
/// then answers it with `gatedBody`. All later status requests use `laterBody`.
final class GatedStatusTransport: FanTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var statusCalls = 0
    private let gate = AsyncGate()

    let firstBody: String
    let gatedBody: String
    let laterBody: String

    init(firstBody: String, gatedBody: String, laterBody: String) {
        self.firstBody = firstBody
        self.gatedBody = gatedBody
        self.laterBody = laterBody
    }

    func openGate() async {
        await gate.open()
    }

    private func nextStatusCall() -> Int {
        lock.lock(); defer { lock.unlock() }
        statusCalls += 1
        return statusCalls
    }

    func send(_ request: DaemonRequest) async throws -> String {
        switch request {
        case .status:
            let call = nextStatusCall()
            if call == 1 { return firstBody }
            if call == 2 {
                await gate.wait()
                return gatedBody
            }
            return laterBody
        case .sensors:
            return "TC0P: 63°C"
        case .auto, .max, .set, .profile:
            return "OK"
        }
    }
}

// MARK: - Backoff schedule

final class BackoffScheduleTests: XCTestCase {

    func testBackoffScheduleMatchesSpec() {
        XCTAssertEqual(AppModel.backoffInterval(failureCount: 0), 0)
        XCTAssertEqual(AppModel.backoffInterval(failureCount: 1), 2)
        XCTAssertEqual(AppModel.backoffInterval(failureCount: 2), 4)
        XCTAssertEqual(AppModel.backoffInterval(failureCount: 3), 8)
        XCTAssertEqual(AppModel.backoffInterval(failureCount: 4), 16)
        XCTAssertEqual(AppModel.backoffInterval(failureCount: 5), 30)
        XCTAssertEqual(AppModel.backoffInterval(failureCount: 9), 30, "Backoff saturates at 30s")
    }

    func testRetryResetsBackoffCounterSynchronously() async throws {
        let model = await MainActor.run {
            AppModel(
                transport: FixtureTransport(state: .disconnected),
                settings: AppSettings(defaults: makeAuditDefaults())
            )
        }
        await model.start()

        // The disconnected fixture fails immediately, so a failure is recorded fast.
        var failures = 0
        for _ in 0..<50 {
            failures = await model.consecutivePollFailures
            if failures >= 1 { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertGreaterThanOrEqual(failures, 1, "A failing poll must increment the backoff counter")

        // retry() and the read happen in one MainActor turn, so the restarted
        // poll task cannot have incremented the counter again.
        let afterRetry = await MainActor.run { () -> Int in
            model.retry()
            return model.consecutivePollFailures
        }
        XCTAssertEqual(afterRetry, 0, "Retry must reset the backoff counter")
    }
}

// MARK: - Writability and sensor semantics

final class WritabilityAuditTests: XCTestCase {

    @MainActor
    private func makeModel(fixture: FixtureState) -> AppModel {
        AppModel(
            transport: FixtureTransport(state: fixture),
            settings: AppSettings(defaults: makeAuditDefaults())
        )
    }

    func testMalformedStatusDisablesWrites() async throws {
        let model = await makeModel(fixture: .malformed)
        await model.fetchAll()

        let parseError = await model.statusParseError
        XCTAssertNotNil(parseError, "A malformed fan line must produce a status parse error")

        let writable = await model.isWritable
        XCTAssertFalse(writable, "A status failure must disable every write")

        let connectionError = await model.connectionError
        XCTAssertNil(connectionError, "A malformed response is not a connection failure")
    }

    func testMalformedStatusErrorCarriesRawResponseForDisclosure() async throws {
        let model = await makeModel(fixture: .malformed)
        await model.fetchAll()
        let parseError = await model.statusParseError
        XCTAssertTrue(
            parseError?.contains("Raw: ") == true,
            "The parse error must carry the raw response so the UI can show it in a disclosure"
        )
    }

    func testSensorFailureKeepsFanControlsAndProfilesAvailable() async throws {
        let model = await makeModel(fixture: .sensorFailure)
        await model.fetchAll()

        let status = await model.fanStatus
        XCTAssertEqual(status?.fans.count, 2, "Status must still parse when only sensors fail")

        let readFailed = await model.sensorReadFailed
        XCTAssertTrue(readFailed, "A failed sensors request is a read failure")

        let confirmedAbsent = await model.sensorsConfirmedAbsent
        XCTAssertFalse(confirmedAbsent, "A read failure is not a confirmed absence of sensors")

        let writable = await model.isWritable
        XCTAssertTrue(writable, "Fan controls stay available when only sensors fail")

        let profilesEnabled = await model.profilesEnabled
        XCTAssertTrue(profilesEnabled, "Profiles are disabled only on a CONFIRMED lack of sensors")
    }

    func testConfirmedNoSensorsDisablesProfilesButNotFanControls() async throws {
        let model = await makeModel(fixture: .noSensors)
        await model.fetchAll()

        let confirmedAbsent = await model.sensorsConfirmedAbsent
        XCTAssertTrue(confirmedAbsent)

        let readFailed = await model.sensorReadFailed
        XCTAssertFalse(readFailed)

        let writable = await model.isWritable
        XCTAssertTrue(writable, "Auto/Max/fixed RPM remain available without sensors")

        let profilesEnabled = await model.profilesEnabled
        XCTAssertFalse(profilesEnabled, "Profiles require confirmed sensors")
    }

    func testNoFansDisablesEveryWrite() async throws {
        let model = await makeModel(fixture: .noFans)
        await model.fetchAll()

        let status = await model.fanStatus
        XCTAssertNotNil(status, "A no-fans response still parses")
        XCTAssertEqual(status?.fans.count, 0)
        XCTAssertEqual(status?.hasFans, false)

        let writable = await model.isWritable
        XCTAssertFalse(writable, "No controllable fans means no fan writes")

        let range = await model.fanStatus?.commonRPMRange
        XCTAssertEqual(range, .unavailable, "No fans means no shared RPM range")
    }

    func testDisjointFanRangesHaveNoSharedRPM() async throws {
        let model = await makeModel(fixture: .disjointRange)
        await model.fetchAll()

        let range = await model.fanStatus?.commonRPMRange
        XCTAssertEqual(range, .unavailable, "Non-intersecting fan ranges have no shared supported RPM")
        XCTAssertEqual(range?.lowerBound, nil)
        XCTAssertEqual(range?.upperBound, nil)
        XCTAssertEqual(range?.isAvailable, false)
        XCTAssertEqual(range?.displayString, "No shared supported RPM")

        // Auto and Maximum remain valid; only fixed-RPM input is impossible.
        let writable = await model.isWritable
        XCTAssertTrue(writable)
    }

    func testCriticalFixtureReportsCriticalDescriptor() async throws {
        let model = await makeModel(fixture: .critical)
        await model.fetchAll()

        let hottest = await model.sensorStatus?.hottest
        XCTAssertEqual(hottest?.celsius, 97)
        XCTAssertEqual(ThermalDescriptor.from(celsius: hottest?.celsius ?? 0), .critical)
    }
}

// MARK: - Fixture safety

final class FixtureSafetyAuditTests: XCTestCase {

    func testEveryFixtureStateRejectsEveryWrite() async throws {
        let writes: [DaemonRequest] = [.auto, .max, .set(3000), .profile(.quiet)]
        for state in FixtureState.allCases {
            let transport = FixtureTransport(state: state)
            for write in writes {
                do {
                    _ = try await transport.send(write)
                    XCTFail("Fixture \(state.rawValue) accepted write \(write)")
                } catch let error as FixtureError {
                    XCTAssertEqual(error, .writesRejected, "Fixture \(state.rawValue) must reject writes")
                } catch {
                    XCTFail("Fixture \(state.rawValue) threw unexpected error \(error)")
                }
            }
        }
    }

    func testStaleFixtureAnswersStatusOnceThenStopsResponding() async throws {
        let transport = FixtureTransport(state: .stale)
        let first = try await transport.send(.status)
        XCTAssertTrue(first.contains("Fan 0:"), "The stale fixture answers the first status request")

        do {
            _ = try await transport.send(.status)
            XCTFail("The stale fixture must stop answering after the first status request")
        } catch let error as FixtureError {
            XCTAssertEqual(error, .disconnected)
        }
    }
}

// MARK: - Serialization and the obsolete-poll race

final class RequestSerializationAuditTests: XCTestCase {

    func testOnlyOneTransportRequestIsEverInFlight() async throws {
        let transport = ConcurrencyProbeTransport()
        let model = await MainActor.run {
            AppModel(transport: transport, settings: AppSettings(defaults: makeAuditDefaults()))
        }

        await model.fetchAll()
        let writable = await model.isWritable
        XCTAssertTrue(writable)

        // Race a poll against a command.
        async let poll: Void = model.fetchAll()
        async let command: Void = model.sendCommand(.auto)
        _ = await (poll, command)

        XCTAssertEqual(
            transport.maxConcurrent, 1,
            "Requests must be serialized: only one may be in flight at a time"
        )
        XCTAssertGreaterThan(transport.requestLog.count, 2)
    }

    func testObsoletePollResultNeverOverwritesVerifiedState() async throws {
        let transport = GatedStatusTransport(
            firstBody: autoStatusBody,
            gatedBody: manualStatusBody,
            laterBody: autoStatusBody
        )
        let model = await MainActor.run {
            AppModel(transport: transport, settings: AppSettings(defaults: makeAuditDefaults()))
        }

        // First fetch succeeds immediately and makes the model writable.
        await model.fetchAll()
        let writable = await model.isWritable
        XCTAssertTrue(writable)

        // This poll blocks inside the transport on status call #2.
        let poll = Task { await model.fetchAll() }
        try await Task.sleep(nanoseconds: 120_000_000)

        // Release the gate shortly after the command supersedes the poll.
        let release = Task {
            try? await Task.sleep(nanoseconds: 50_000_000)
            await transport.openGate()
        }

        await model.sendCommand(.auto)
        _ = await poll.value
        _ = await release.value

        let mode = await model.fanStatus?.controlMode
        XCTAssertEqual(
            mode, .automatic,
            "The superseded poll's manual body must be discarded, not applied after verification"
        )

        let commandError = await model.commandError
        XCTAssertNil(commandError, "Verification saw automatic mode, so there is no error")
    }
}