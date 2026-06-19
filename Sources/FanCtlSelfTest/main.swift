import Foundation
import FanCtlCore

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

final class FakeSMCBackend: SMCBackend {
    var values: [String: Int]
    var writes: [String] = []
    var failingWrites: Set<String> = []
    init(values: [String: Int]) { self.values = values }
    func readInt(_ key: String) throws -> Int {
        guard let value = values[key] else { throw FanCtlError.smc("missing key \(key)") }
        return value
    }
    func writeInt(_ key: String, _ value: Int) throws {
        if failingWrites.contains(key) { throw FanCtlError.smc("write failed \(key)") }
        writes.append("\(key)=\(value)")
        values[key] = value
    }
}

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func checkThrows(_ message: String, _ body: () throws -> Void) {
    do {
        try body()
        fputs("FAIL: expected throw — \(message)\n", stderr)
        exit(1)
    } catch {}
}

func twoFanBackend() -> FakeSMCBackend {
    FakeSMCBackend(values: [
        "FNum": 2,
        "F0Ac": 2100, "F0Tg": 2200, "F0Mn": 1200, "F0Mx": 6200, "F0Md": 0,
        "F1Ac": 2300, "F1Tg": 2400, "F1Mn": 1300, "F1Mx": 6300, "F1Md": 1,
    ])
}

// ---------------------------------------------------------------------------
// §1  Existing command-parser and FanController tests (unchanged)
// ---------------------------------------------------------------------------

let parsedEmpty = try CommandParser.parse([])
check(parsedEmpty == .help, "empty args -> help")
let parsedStatus = try CommandParser.parse(["status"])
check(parsedStatus == .status, "status parse")
let parsedSet = try CommandParser.parse(["set", "3500"])
check(parsedSet == .set(3500), "set parse")
let parsedProfile = try CommandParser.parse(["profile", "cool"])
check(parsedProfile == .profile(.cool), "profile parse")
checkThrows("bad rpm") { _ = try CommandParser.parse(["set", "bad"]) }

let fake1 = twoFanBackend()
let ctrl1 = FanController(backend: fake1, sleep: { _ in })
let fans1 = try ctrl1.status()
check(fans1.count == 2, "fan count")
check(fans1[0].actualRPM == 2100 && fans1[1].manualMode, "status fields")

checkThrows("range validation") { try ctrl1.setAll(rpm: 1000) }
check(fake1.writes.isEmpty, "invalid RPM wrote nothing")

try ctrl1.setAll(rpm: 3500)
check(fake1.writes == ["Ftst=1", "F0Md=1", "F0Tg=3500", "Ftst=1", "F1Md=1", "F1Tg=3500"], "set writes")

let fake2 = twoFanBackend()
fake2.failingWrites = ["F0Md", "F1Md"]
try FanController(backend: fake2, sleep: { _ in }).setAll(rpm: 3500)
check(fake2.writes.contains("Ftst=1"), "Ftst fallback")
check(fake2.writes.contains("F0md=1") && fake2.writes.contains("F1md=1"), "lowercase mode fallback")

let fake3 = twoFanBackend()
try FanController(backend: fake3, sleep: { _ in }).setMax()
check(fake3.writes.contains("F0Tg=6200") && fake3.writes.contains("F1Tg=6300"), "max writes")

let fake4 = twoFanBackend()
let c4 = FanController(backend: fake4, sleep: { _ in })
let f4 = try c4.status()
check(c4.targetRPM(for: .quiet,    fan: f4[0]) == 2950, "quiet profile")
check(c4.targetRPM(for: .balanced, fan: f4[0]) == 3950, "balanced profile")
check(c4.targetRPM(for: .cool,     fan: f4[0]) == 4950, "cool profile")
try c4.setProfile(.balanced)
check(fake4.writes.contains("F0Tg=3950") && fake4.writes.contains("F1Tg=4050"), "profile writes")

let fake5 = twoFanBackend()
try FanController(backend: fake5, sleep: { _ in }).autoAll()
check(fake5.writes == ["F0Md=0", "F1Md=0", "Ftst=0"], "auto writes")

let runnerOut = try CommandRunner(controller: FanController(backend: twoFanBackend(), sleep: { _ in })).run(.status)
check(runnerOut.contains("Fan 0: 2100 RPM") && runnerOut.contains("mode manual"), "runner status output")

// ---------------------------------------------------------------------------
// §2  DaemonRequest parsing
// ---------------------------------------------------------------------------

let drStatus = try DaemonRequest.parse("status")
check(drStatus == .status, "parse: status")
let drAuto = try DaemonRequest.parse("auto")
check(drAuto == .auto, "parse: auto")
let drMax = try DaemonRequest.parse("max")
check(drMax == .max, "parse: max")
let drSet3500 = try DaemonRequest.parse("set 3500")
check(drSet3500 == .set(3500), "parse: set 3500")
let drSet1200 = try DaemonRequest.parse("set 1200\n")
check(drSet1200 == .set(1200), "parse: set with trailing newline")
let drProfileQuiet = try DaemonRequest.parse("profile quiet")
check(drProfileQuiet == .profile(.quiet), "parse: profile quiet")
let drProfileBalanced = try DaemonRequest.parse("profile balanced")
check(drProfileBalanced == .profile(.balanced), "parse: profile balanced")
let drProfileCool = try DaemonRequest.parse("profile cool")
check(drProfileCool == .profile(.cool), "parse: profile cool")

checkThrows("parse: set missing rpm")      { _ = try DaemonRequest.parse("set") }
checkThrows("parse: set negative rpm")     { _ = try DaemonRequest.parse("set -1") }
checkThrows("parse: set zero rpm")         { _ = try DaemonRequest.parse("set 0") }
checkThrows("parse: unknown command")      { _ = try DaemonRequest.parse("turbo") }
checkThrows("parse: empty line")           { _ = try DaemonRequest.parse("") }
checkThrows("parse: unknown profile")      { _ = try DaemonRequest.parse("profile loud") }

// ---------------------------------------------------------------------------
// §3  DaemonRequest.wireString round-trip
// ---------------------------------------------------------------------------

let requests: [DaemonRequest] = [.status, .auto, .max, .set(4000), .profile(.cool)]
for req in requests {
    let reparsed = try DaemonRequest.parse(req.wireString)
    check(reparsed == req, "wireString round-trip: \(req.wireString)")
}

// ---------------------------------------------------------------------------
// §4  DaemonResponse formatting and parsing
// ---------------------------------------------------------------------------

let okResp = DaemonResponse.success("Fan 0: 2100 RPM")
check(okResp.wire == "OK Fan 0: 2100 RPM", "response wire OK")
check(okResp.ok, "response ok flag")

let errResp = DaemonResponse.failure("RPM out of range")
check(errResp.wire == "ERR RPM out of range", "response wire ERR")
check(!errResp.ok, "response err flag")

let parsedOK = DaemonResponse.parse("OK Fan 0: 2100 RPM")
check(parsedOK.ok && parsedOK.body == "Fan 0: 2100 RPM", "parse OK response")

let parsedERR = DaemonResponse.parse("ERR something went wrong")
check(!parsedERR.ok && parsedERR.body == "something went wrong", "parse ERR response")

let parsedMalformed = DaemonResponse.parse("BOGUS data")
check(!parsedMalformed.ok, "malformed response is not ok")
check(parsedMalformed.body.contains("malformed"), "malformed response body")

// ---------------------------------------------------------------------------
// §5  Command.asDaemonRequest
// ---------------------------------------------------------------------------

check(Command.status.asDaemonRequest   == .some(.status),       "status -> daemon request")
check(Command.auto.asDaemonRequest     == .some(.auto),         "auto -> daemon request")
check(Command.max.asDaemonRequest      == .some(.max),          "max -> daemon request")
check(Command.set(3000).asDaemonRequest == .some(.set(3000)),   "set -> daemon request")
check(Command.help.asDaemonRequest     == nil,                  "help -> nil daemon request")

// ---------------------------------------------------------------------------
// §6  Dispatch: DaemonRequest -> CommandRunner -> response body
// ---------------------------------------------------------------------------

let dispatchRunner = CommandRunner(controller: FanController(backend: twoFanBackend(), sleep: { _ in }))

let statusResult = try dispatchRunner.run(DaemonRequest.status.asCommand)
check(statusResult.contains("Fan 0"), "dispatch: status contains fan")

let autoResult = try dispatchRunner.run(DaemonRequest.auto.asCommand)
check(autoResult.contains("auto"), "dispatch: auto result")

// set and profile dispatch through a fresh backend to avoid leftover write state
let setFake = twoFanBackend()
let setRunner = CommandRunner(controller: FanController(backend: setFake, sleep: { _ in }))
let setResult = try setRunner.run(DaemonRequest.set(3500).asCommand)
check(setResult.contains("3500"), "dispatch: set result")
check(setFake.writes.contains("F0Tg=3500"), "dispatch: set wrote fan 0")

checkThrows("dispatch: set out of range") {
    let r = CommandRunner(controller: FanController(backend: twoFanBackend(), sleep: { _ in }))
    _ = try r.run(DaemonRequest.set(500).asCommand)
}

// ---------------------------------------------------------------------------
// §7  DaemonResponse for error path (ERR on bad RPM from runner)
// ---------------------------------------------------------------------------

func daemonHandle(_ line: String, runner: CommandRunner) -> DaemonResponse {
    do {
        let req = try DaemonRequest.parse(line)
        return .success(try runner.run(req.asCommand))
    } catch {
        return .failure("\(error)")
    }
}

let errRunner = CommandRunner(controller: FanController(backend: twoFanBackend(), sleep: { _ in }))
let errDaemonResp = daemonHandle("set 100", runner: errRunner)
check(!errDaemonResp.ok, "daemon returns ERR for out-of-range RPM")
check(errDaemonResp.body.contains("100"), "ERR body contains the bad rpm")

let unknownResp = daemonHandle("turbo", runner: errRunner)
check(!unknownResp.ok, "daemon returns ERR for unknown command")

// ---------------------------------------------------------------------------
// §8  Socket round-trip via socketpair (in-memory, no path, no root)
// ---------------------------------------------------------------------------

var fds = [Int32(0), Int32(0)]
let pairResult = socketpair(AF_UNIX, SOCK_STREAM, 0, &fds)
check(pairResult == 0, "socketpair created")
let sFd = fds[0], cFd = fds[1]

let spRunner = CommandRunner(controller: FanController(backend: twoFanBackend(), sleep: { _ in }))
Thread.detachNewThread {
    var buf = [UInt8](repeating: 0, count: 1024)
    let n = read(sFd, &buf, 1023)
    defer { close(sFd) }
    guard n > 0 else { return }
    let resp = daemonHandle(String(bytes: buf.prefix(n), encoding: .utf8) ?? "", runner: spRunner)
    let wireBytes = Array((resp.wire + "\n").utf8)
    wireBytes.withUnsafeBytes { buf2 in _ = write(sFd, buf2.baseAddress!, buf2.count) }
}

let cmdBytes = Array("status\n".utf8)
cmdBytes.withUnsafeBytes { buf3 in _ = write(cFd, buf3.baseAddress!, buf3.count) }

var rbuf = [UInt8](repeating: 0, count: 1024)
let rn = read(cFd, &rbuf, 1023)
close(cFd)
check(rn > 0, "round-trip: received response bytes")
let rtResp = DaemonResponse.parse(String(bytes: rbuf.prefix(rn), encoding: .utf8) ?? "")
check(rtResp.ok, "round-trip: status response is OK")
check(rtResp.body.contains("Fan 0"), "round-trip: body contains fan info")

// ---------------------------------------------------------------------------
// §9  DaemonClient fallback on missing socket path
// ---------------------------------------------------------------------------

let badClient = DaemonClient(socketPath: "/tmp/fanctld_test_nonexistent_\(ProcessInfo.processInfo.processIdentifier).sock")
do {
    _ = try badClient.send("status")
    fputs("FAIL: DaemonClient should throw for missing socket\n", stderr)
    exit(1)
} catch is DaemonClientError {
    // Expected: daemon is not running at that path.
} catch {
    fputs("FAIL: wrong error type from DaemonClient: \(error)\n", stderr)
    exit(1)
}

// ---------------------------------------------------------------------------
// §10  DaemonClient full round-trip via temporary UNIX socket
// ---------------------------------------------------------------------------

let tmpSock = "/tmp/fanctld_selftest_\(ProcessInfo.processInfo.processIdentifier).sock"
unlink(tmpSock)

let listenFd = socket(AF_UNIX, SOCK_STREAM, 0)
check(listenFd >= 0, "tmp socket created")

var lAddr = sockaddr_un()
lAddr.sun_family = sa_family_t(AF_UNIX)
let lBytes = Array(tmpSock.utf8)
withUnsafeMutableBytes(of: &lAddr.sun_path) { buf in
    for i in 0..<min(lBytes.count, buf.count - 1) { buf[i] = lBytes[i] }
}
let lBound = withUnsafePointer(to: &lAddr) { ptr in
    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(listenFd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
    }
}
check(lBound == 0, "tmp socket bound")
check(listen(listenFd, 4) == 0, "tmp socket listening")

let fullRoundTripRunner = CommandRunner(controller: FanController(backend: twoFanBackend(), sleep: { _ in }))
Thread.detachNewThread {
    let clientConn = accept(listenFd, nil, nil)
    defer { close(clientConn); close(listenFd); unlink(tmpSock) }
    guard clientConn >= 0 else { return }
    var buf2 = [UInt8](repeating: 0, count: 1024)
    let n2 = read(clientConn, &buf2, 1023)
    guard n2 > 0 else { return }
    let resp2 = daemonHandle(String(bytes: buf2.prefix(n2), encoding: .utf8) ?? "", runner: fullRoundTripRunner)
    let wb = Array((resp2.wire + "\n").utf8)
    wb.withUnsafeBytes { buf3 in _ = write(clientConn, buf3.baseAddress!, buf3.count) }
}

// Small sleep to let thread reach accept() before client connects.
Thread.sleep(forTimeInterval: 0.05)

let fullClient = DaemonClient(socketPath: tmpSock)
let fullResult = try fullClient.send("status")
check(fullResult.contains("Fan 0"), "DaemonClient full round-trip: body ok")

// ---------------------------------------------------------------------------
// §11  RPM validation propagates through daemon protocol as ERR
// ---------------------------------------------------------------------------

let rpmValidFd = socket(AF_UNIX, SOCK_STREAM, 0)
let rpmSock = "/tmp/fanctld_rpm_\(ProcessInfo.processInfo.processIdentifier).sock"
unlink(rpmSock)
var rAddr = sockaddr_un()
rAddr.sun_family = sa_family_t(AF_UNIX)
let rBytes = Array(rpmSock.utf8)
withUnsafeMutableBytes(of: &rAddr.sun_path) { buf in
    for i in 0..<min(rBytes.count, buf.count - 1) { buf[i] = rBytes[i] }
}
withUnsafePointer(to: &rAddr) { ptr in
    _ = ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(rpmValidFd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
    }
}
listen(rpmValidFd, 2)

let rpmRunner = CommandRunner(controller: FanController(backend: twoFanBackend(), sleep: { _ in }))
Thread.detachNewThread {
    let c = accept(rpmValidFd, nil, nil)
    defer { close(c); close(rpmValidFd); unlink(rpmSock) }
    guard c >= 0 else { return }
    var buf2 = [UInt8](repeating: 0, count: 512)
    let n2 = read(c, &buf2, 511)
    guard n2 > 0 else { return }
    let resp2 = daemonHandle(String(bytes: buf2.prefix(n2), encoding: .utf8) ?? "", runner: rpmRunner)
    let wb = Array((resp2.wire + "\n").utf8)
    wb.withUnsafeBytes { b in _ = write(c, b.baseAddress!, b.count) }
}
Thread.sleep(forTimeInterval: 0.05)

do {
    _ = try DaemonClient(socketPath: rpmSock).send("set 100")
    fputs("FAIL: out-of-range RPM via daemon should throw\n", stderr)
    exit(1)
} catch is FanCtlError {
    // Expected: daemon returns ERR which client converts to FanCtlError.smc.
} catch {
    fputs("FAIL: wrong error type for out-of-range RPM: \(error)\n", stderr)
    exit(1)
}

// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// §12  Temperature sensors, curve math, and daemon-owned profiles
// ---------------------------------------------------------------------------

func thermalBackend(temp: Int = 70) -> FakeSMCBackend {
    let fake = twoFanBackend()
    fake.values["Tp09"] = temp
    fake.values["Tp0T"] = 0
    fake.values["Tg05"] = 140
    return fake
}

let tempFake = thermalBackend(temp: 70)
let tempReader = TemperatureReader(backend: tempFake, candidateKeys: ["Tp09", "Tp0T", "Tg05", "missing"])
let readings = tempReader.readings()
check(readings == [TemperatureReading(key: "Tp09", celsius: 70)], "temperature reader filters invalid/missing sensors")
let controlTemp = try tempReader.controlTemperature()
check(controlTemp.key == "Tp09" && controlTemp.celsius == 70, "control temp picks hottest sane reading")

let curveFan = FanInfo(index: 0, actualRPM: 1200, targetRPM: 1200, minRPM: 1000, maxRPM: 5000, manualMode: false)
let quietTarget = ThermalCurve.curve(for: .quiet).targetRPM(temp: 70, fan: curveFan)
let balancedTarget = ThermalCurve.curve(for: .balanced).targetRPM(temp: 70, fan: curveFan)
let coolTarget = ThermalCurve.curve(for: .cool).targetRPM(temp: 70, fan: curveFan)
check(quietTarget < balancedTarget, "quiet curve lower than balanced at same temp")
check(coolTarget > balancedTarget, "cool curve higher than balanced at same temp")
check(ThermalCurve.curve(for: .balanced).targetRPM(temp: 96, fan: curveFan) == 5000, "emergency temp forces max")

let noSensorFake = twoFanBackend()
let noSensorReader = TemperatureReader(backend: noSensorFake, candidateKeys: ["missing"])
checkThrows("no sensors") { _ = try noSensorReader.controlTemperature() }

let profileFake = thermalBackend(temp: 70)
let profileController = FanController(backend: profileFake, sleep: { _ in })
let profileManager = ProfileManager(
    controller: profileController,
    reader: TemperatureReader(backend: profileFake, candidateKeys: ["Tp09"]),
    sleep: { _ in }
)
let tick1 = try profileManager.tick(profile: .balanced, forceWrite: true)
check(tick1.wroteTargets, "forced profile tick writes")
check(profileFake.writes.contains { $0.hasPrefix("F0Tg=") }, "profile tick writes fan 0 target")
check(profileFake.writes.contains { $0.hasPrefix("F1Tg=") }, "profile tick writes fan 1 target")
let writesAfterTick1 = profileFake.writes.count
let tick2 = try profileManager.tick(profile: .balanced, forceWrite: false)
check(!tick2.wroteTargets, "small unchanged profile tick skips writes")
check(profileFake.writes.count == writesAfterTick1, "skipped profile tick adds no writes")

profileFake.values["Tp09"] = 96
let tick3 = try profileManager.tick(profile: .balanced, forceWrite: false)
check(tick3.targets[0] == 6200 && tick3.targets[1] == 6300, "emergency profile tick targets max")

let daemonFake = thermalBackend(temp: 65)
let daemonController = DaemonController(
    runner: CommandRunner(controller: FanController(backend: daemonFake, sleep: { _ in })),
    profileManager: ProfileManager(
        controller: FanController(backend: daemonFake, sleep: { _ in }),
        reader: TemperatureReader(backend: daemonFake, candidateKeys: ["Tp09"]),
        sleep: { _ in }
    )
)
let sensorsText = try daemonController.handle(.sensors)
check(sensorsText.contains("Tp09: 65°C"), "daemon sensors output")
let startedText = try daemonController.handle(.profile(.quiet))
check(startedText.contains("temperature-driven quiet"), "daemon starts temp-driven profile")
let statusWithProfile = try daemonController.handle(.status)
check(statusWithProfile.contains("Active profile: quiet"), "daemon status includes active profile")
let autoText = try daemonController.handle(.auto)
check(autoText.contains("automatic"), "daemon auto still works")

print("selftest ok")
