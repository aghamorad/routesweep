import Darwin
import Foundation

struct ProcessOutput: Sendable {
    var stdout: String
    var stderr: String
    var exitCode: Int32
    var timedOut: Bool
    var cancelled: Bool = false
    var childPID: Int32 = 0

    var combined: String {
        [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    var firstMeaningfulLine: String {
        for raw in combined.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("{") { continue }
            return line
        }
        return combined.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum ProcessError: Error, LocalizedError, Equatable {
    case launchFailed(String)
    case timedOut(Double)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .launchFailed(let m): return m
        case .timedOut(let s): return "Timed out after \(Int(s))s"
        case .cancelled: return "Cancelled"
        }
    }
}

/// Runs short-lived CLI helpers with hard timeouts, prompt cancellation, and zero orphan leaks.
enum ProcessRunner {

    static let augmentedPATH: String = {
        let extras = [
            "/usr/local/bin",
            "/opt/homebrew/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ]
        let inherited = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return (extras + inherited.split(separator: ":").map(String.init))
            .reduce(into: [String]()) { acc, p in
                if !acc.contains(p) { acc.append(p) }
            }
            .joined(separator: ":")
    }()

    private static func makeEnvironment(_ extra: [String: String]?) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = augmentedPATH
        env["TERM"] = "dumb"
        env["NO_COLOR"] = "1"
        if let extra {
            for (k, v) in extra { env[k] = v }
        }
        return env
    }

    private final class ProcessBox: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false

        var isCancelled: Bool {
            lock.lock(); defer { lock.unlock() }
            return cancelled
        }

        func attach(_ process: Process) -> Bool {
            lock.lock(); defer { lock.unlock() }
            if cancelled { return false }
            self.process = process
            return true
        }

        func cancel() {
            let target: Process?
            lock.lock()
            cancelled = true
            target = process
            lock.unlock()

            guard let target else { return }
            terminateProcess(target)
        }

        func terminateProcess(_ target: Process) {
            guard target.isRunning else { return }
            let pid = target.processIdentifier
            target.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) {
                if target.isRunning && pid > 0 {
                    kill(pid, SIGKILL)
                }
            }
        }
    }

    static func run(
        _ launchPath: String,
        _ arguments: [String] = [],
        timeout: Double = 30,
        environment: [String: String]? = nil,
        onSpawn: (@Sendable (Int32) -> Void)? = nil
    ) async throws -> ProcessOutput {
        if Task.isCancelled {
            throw CancellationError()
        }
        let box = ProcessBox()
        let result: ProcessOutput = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    if box.isCancelled {
                        continuation.resume(returning: ProcessOutput(stdout: "", stderr: "", exitCode: -15, timedOut: false, cancelled: true))
                        return
                    }

                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: launchPath)
                    process.arguments = arguments
                    process.environment = makeEnvironment(environment)

                    let outPipe = Pipe()
                    let errPipe = Pipe()
                    process.standardOutput = outPipe
                    process.standardError = errPipe
                    process.standardInput = FileHandle.nullDevice

                    guard box.attach(process) else {
                        try? outPipe.fileHandleForReading.close()
                        try? outPipe.fileHandleForWriting.close()
                        try? errPipe.fileHandleForReading.close()
                        try? errPipe.fileHandleForWriting.close()
                        continuation.resume(returning: ProcessOutput(stdout: "", stderr: "", exitCode: -15, timedOut: false, cancelled: true))
                        return
                    }

                    do {
                        try process.run()
                    } catch {
                        try? outPipe.fileHandleForReading.close()
                        try? outPipe.fileHandleForWriting.close()
                        try? errPipe.fileHandleForReading.close()
                        try? errPipe.fileHandleForWriting.close()
                        continuation.resume(throwing: ProcessError.launchFailed(error.localizedDescription))
                        return
                    }

                    let spawnedPID = process.processIdentifier
                    onSpawn?(spawnedPID)

                    // Close parent's write ends immediately so EOF arrives cleanly when child exits.
                    try? outPipe.fileHandleForWriting.close()
                    try? errPipe.fileHandleForWriting.close()

                    // Start pipe drainers AFTER process.run() succeeds so no thread ever blocks on an unstarted pipe.
                    let group = DispatchGroup()
                    var outData = Data()
                    var errData = Data()
                    let dataLock = NSLock()

                    group.enter()
                    DispatchQueue.global(qos: .utility).async {
                        let d = outPipe.fileHandleForReading.readDataToEndOfFile()
                        dataLock.lock(); outData = d; dataLock.unlock()
                        group.leave()
                    }
                    group.enter()
                    DispatchQueue.global(qos: .utility).async {
                        let d = errPipe.fileHandleForReading.readDataToEndOfFile()
                        dataLock.lock(); errData = d; dataLock.unlock()
                        group.leave()
                    }

                    // If cancelled right around process.run(), terminate immediately.
                    if box.isCancelled {
                        box.terminateProcess(process)
                    }

                    let exitSem = DispatchSemaphore(value: 0)
                    process.terminationHandler = { _ in exitSem.signal() }
                    if !process.isRunning { exitSem.signal() }

                    let deadline = Date().addingTimeInterval(max(0.2, timeout))
                    var timedOut = false
                    var wasCancelled = false

                    while process.isRunning {
                        if box.isCancelled {
                            wasCancelled = true
                            process.terminate()
                            if exitSem.wait(timeout: .now() + 0.2) == .timedOut && process.isRunning {
                                kill(process.processIdentifier, SIGKILL)
                            }
                            break
                        }
                        if Date() >= deadline {
                            timedOut = true
                            process.terminate()
                            if exitSem.wait(timeout: .now() + 0.35) == .timedOut && process.isRunning {
                                kill(process.processIdentifier, SIGKILL)
                            }
                            break
                        }
                        _ = exitSem.wait(timeout: .now() + 0.04)
                    }

                    process.waitUntilExit()
                    if box.isCancelled { wasCancelled = true }

                    if group.wait(timeout: .now() + 0.5) == .timedOut {
                        try? outPipe.fileHandleForReading.close()
                        try? errPipe.fileHandleForReading.close()
                    }

                    dataLock.lock()
                    let out = outData
                    let err = errData
                    dataLock.unlock()

                    let output = ProcessOutput(
                        stdout: String(decoding: out, as: UTF8.self),
                        stderr: String(decoding: err, as: UTF8.self),
                        exitCode: process.terminationStatus,
                        timedOut: timedOut,
                        cancelled: wasCancelled,
                        childPID: spawnedPID
                    )
                    continuation.resume(returning: output)
                }
            }
        } onCancel: {
            box.cancel()
        }

        if result.cancelled || Task.isCancelled {
            throw CancellationError()
        }
        return result
    }

    /// Returns true if `pid` still exists in the OS process table (`kill(pid, 0)` succeeds or returns EPERM).
    static func isProcessAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    static func which(_ name: String) -> String? {
        if name.hasPrefix("/") {
            return FileManager.default.isExecutableFile(atPath: name) ? name : nil
        }
        for dir in augmentedPATH.split(separator: ":") {
            let candidate = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }
}
