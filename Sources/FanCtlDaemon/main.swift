import Foundation
import FanCtlCore

let socketPath = ProcessInfo.processInfo.environment["FANCTLD_SOCKET"] ?? DaemonClient.defaultSocketPath

func daemonLog(_ message: String) {
    fputs("fanctld: \(message)\n", stderr)
}

func runDaemon() {
    let backend: AppleSMCBackend
    do {
        backend = try AppleSMCBackend()
    } catch {
        daemonLog("SMC init failed: \(error)")
        exit(1)
    }

    let controller = FanController(backend: backend, log: daemonLog)
    let profileManager = ProfileManager(
        controller: controller,
        reader: TemperatureReader(backend: backend),
        log: daemonLog
    )
    let daemonController = DaemonController(
        runner: CommandRunner(controller: controller),
        profileManager: profileManager
    )

    let serverFd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard serverFd >= 0 else {
        daemonLog("socket() failed (errno \(errno))")
        exit(1)
    }

    unlink(socketPath)

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    fillSunPath(&addr, socketPath)

    let bound = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(serverFd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard bound == 0 else {
        daemonLog("bind() failed on \(socketPath) (errno \(errno))")
        exit(1)
    }

    chmod(socketPath, 0o666)

    guard listen(serverFd, 8) == 0 else {
        daemonLog("listen() failed (errno \(errno))")
        exit(1)
    }

    daemonLog("listening on \(socketPath)")

    while true {
        let clientFd = accept(serverFd, nil, nil)
        guard clientFd >= 0 else { continue }
        handleClient(clientFd, daemonController: daemonController)
        close(clientFd)
    }
}

func handleClient(_ fd: Int32, daemonController: DaemonController) {
    var buffer = [UInt8](repeating: 0, count: 1024)
    let n = read(fd, &buffer, buffer.count - 1)
    guard n > 0 else { return }

    let line = String(bytes: buffer.prefix(n), encoding: .utf8) ?? ""
    let response: DaemonResponse
    do {
        let request = try DaemonRequest.parse(line)
        daemonLog("request \(request.wireString)")
        let result = try daemonController.handle(request)
        response = .success(result)
    } catch {
        daemonLog("request failed: \(error)")
        response = .failure("\(error)")
    }

    let wireBytes = Array((response.wire + "\n").utf8)
    wireBytes.withUnsafeBytes { buf in _ = write(fd, buf.baseAddress!, buf.count) }
}

private func fillSunPath(_ addr: inout sockaddr_un, _ path: String) {
    let bytes = Array(path.utf8)
    withUnsafeMutableBytes(of: &addr.sun_path) { buf in
        for i in 0..<min(bytes.count, buf.count - 1) {
            buf[i] = bytes[i]
        }
    }
}

runDaemon()