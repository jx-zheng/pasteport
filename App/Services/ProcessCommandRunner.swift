import Darwin
import Foundation
import PasteportCore

private final class BoundedOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private let maxBytes: Int

    init(maxBytes: Int = 32_768) {
        self.maxBytes = maxBytes
    }

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        if data.isEmpty {
            data.reserveCapacity(min(maxBytes, max(1_024, chunk.count)))
        }
        if data.count < maxBytes {
            let remaining = maxBytes - data.count
            data.append(chunk.prefix(remaining))
        }
    }

    func stringValue() -> String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}

private final class RunControlState: @unchecked Sendable {
    private let lock = NSLock()
    private var didTimeout = false
    private var didCancel = false
    private var didResume = false
    private var didLaunch = false

    func markLaunched() {
        lock.lock()
        didLaunch = true
        lock.unlock()
    }

    func hasLaunched() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return didLaunch
    }

    func markTimeout() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !didTimeout && !didCancel else { return false }
        didTimeout = true
        return true
    }

    func markCancelled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !didCancel else { return false }
        didCancel = true
        return true
    }

    func snapshotFlags() -> (timedOut: Bool, cancelled: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (didTimeout, didCancel)
    }

    func claimResume() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !didResume else { return false }
        didResume = true
        return true
    }
}

/// Runs external executables directly via Foundation.Process argument arrays.
/// Never invokes a local shell string from user input and never logs payload contents.
public final class ProcessCommandRunner: CommandRunning, @unchecked Sendable {
    public init() {
        signal(SIGPIPE, SIG_IGN)
    }

    public func run(
        _ spec: CommandSpec,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: spec.executable)
        process.arguments = spec.arguments
        // Inherit the parent environment directly without copying the dictionary.

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let stdinPipe = spec.stdinData == nil ? nil : Pipe()

        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = stdinPipe ?? FileHandle.nullDevice

        let stdoutBuffer = BoundedOutputBuffer()
        let stderrBuffer = BoundedOutputBuffer()
        let control = RunControlState()
        let timeoutWorkRef = Box<DispatchWorkItem?>(nil)
        let killWorkRef = Box<DispatchWorkItem?>(nil)

        let terminateProcess: @Sendable () -> Void = {
            guard control.hasLaunched(), process.isRunning else { return }
            process.terminate()
            let pid = process.processIdentifier
            if pid > 0 {
                let killWork = DispatchWorkItem {
                    if process.isRunning {
                        kill(pid, SIGKILL)
                    }
                }
                killWorkRef.value?.cancel()
                killWorkRef.value = killWork
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.8, execute: killWork)
            }
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }
                    stdoutBuffer.append(chunk)
                    if let onProgress {
                        let text = String(decoding: chunk, as: UTF8.self)
                        if let fraction = SCPProgressParser.parseFraction(from: text) {
                            onProgress(fraction)
                        }
                    }
                }

                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }
                    stderrBuffer.append(chunk)
                    if let onProgress {
                        let text = String(decoding: chunk, as: UTF8.self)
                        if let fraction = SCPProgressParser.parseFraction(from: text) {
                            onProgress(fraction)
                        }
                    }
                }

                let finish: @Sendable (Result<CommandResult, Error>) -> Void = { outcome in
                    timeoutWorkRef.value?.cancel()
                    timeoutWorkRef.value = nil
                    killWorkRef.value?.cancel()
                    killWorkRef.value = nil
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    if control.hasLaunched() {
                        if let remainingOut = try? stdoutPipe.fileHandleForReading.readToEnd(), !remainingOut.isEmpty {
                            stdoutBuffer.append(remainingOut)
                        }
                        if let remainingErr = try? stderrPipe.fileHandleForReading.readToEnd(), !remainingErr.isEmpty {
                            stderrBuffer.append(remainingErr)
                        }
                    } else {
                        try? stdoutPipe.fileHandleForWriting.close()
                        try? stderrPipe.fileHandleForWriting.close()
                        try? stdinPipe?.fileHandleForReading.close()
                        try? stdinPipe?.fileHandleForWriting.close()
                    }
                    try? stdoutPipe.fileHandleForReading.close()
                    try? stderrPipe.fileHandleForReading.close()
                    guard control.claimResume() else { return }
                    switch outcome {
                    case .success(let result):
                        continuation.resume(returning: result)
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    }
                }

                process.terminationHandler = { proc in
                    let flags = control.snapshotFlags()
                    finish(.success(CommandResult(
                        exitCode: proc.terminationStatus,
                        stdout: stdoutBuffer.stringValue(),
                        stderr: stderrBuffer.stringValue(),
                        timedOut: flags.timedOut,
                        cancelled: flags.cancelled
                    )))
                }

                do {
                    if Task.isCancelled {
                        _ = control.markCancelled()
                        finish(.success(CommandResult(exitCode: -1, stdout: "", stderr: "", timedOut: false, cancelled: true)))
                        return
                    }
                    try process.run()
                    control.markLaunched()
                    // Immediately release parent's copies of child pipe ends to guarantee EOF and avoid FD leaks.
                    try? stdoutPipe.fileHandleForWriting.close()
                    try? stderrPipe.fileHandleForWriting.close()
                    try? stdinPipe?.fileHandleForReading.close()
                } catch {
                    finish(.failure(PasteportError(
                        stage: .sshConnection,
                        summary: "Could not launch subprocess",
                        detail: "Failed to run \(spec.executable): \(error.localizedDescription)"
                    )))
                    return
                }

                if let stdinData = spec.stdinData, let stdinPipe {
                    DispatchQueue.global(qos: .userInitiated).async {
                        let writer = stdinPipe.fileHandleForWriting
                        try? writer.write(contentsOf: stdinData)
                        try? writer.close()
                    }
                }

                if spec.timeout > 0 {
                    let work = DispatchWorkItem {
                        if control.markTimeout() {
                            terminateProcess()
                        }
                    }
                    timeoutWorkRef.value = work
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + spec.timeout, execute: work)
                }
            }
        } onCancel: {
            if control.markCancelled() {
                terminateProcess()
            }
        }
    }
}

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}
