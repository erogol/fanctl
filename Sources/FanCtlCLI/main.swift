import Foundation
import FanCtlCore

func main() -> Int32 {
    do {
        let command = try CommandParser.parse(Array(CommandLine.arguments.dropFirst()))

        switch command {
        case .help:
            print(CommandRunner.usage)
            return 0

        case .status:
            if let req = command.asDaemonRequest, let daemonStatus = try? DaemonClient().send(req.wireString) {
                print(daemonStatus)
                return 0
            }
            let backend = try AppleSMCBackend()
            let runner = CommandRunner(controller: FanController(backend: backend))
            print(try runner.run(.status))
            return 0

        default:
            // All write commands require the daemon (SMC writes need root).
            guard let req = command.asDaemonRequest else {
                print(CommandRunner.usage)
                return 0
            }
            return sendToDaemon(req.wireString)
        }
    } catch {
        fputs("fanctl: \(error)\n", stderr)
        return 1
    }
}

private func sendToDaemon(_ wireCommand: String) -> Int32 {
    do {
        let response = try DaemonClient().send(wireCommand)
        print(response)
        return 0
    } catch let e as DaemonClientError {
        fputs("fanctl: \(e)\n", stderr)
        return 1
    } catch {
        fputs("fanctl: \(error)\n", stderr)
        return 1
    }
}

exit(main())
