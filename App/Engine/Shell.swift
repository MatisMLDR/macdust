import Foundation

nonisolated struct ShellResult: Sendable {
    var status: Int32
    var stdout: String
    var stderr: String
    var timedOut = false
    /// The calling task was cancelled while the tool ran: it was interrupted like Ctrl-C.
    var interrupted = false

    var ok: Bool { status == 0 && !timedOut && !interrupted }

    /// stderr then stdout, cut for the log.
    var summary: String {
        let text = [stderr, stdout].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
        return text.count > 4000 ? String(text.prefix(4000)) + "…" : text
    }
}

/// Runs a tool with an argument list: never through a shell.
nonisolated enum Shell {
    static func run(_ command: Command, onLine: (@Sendable (String) -> Void)? = nil) async -> ShellResult {
        await run(command.tool, command.arguments, timeout: command.timeout, onLine: onLine)
    }

    /// `onLine` gets each line the tool prints (stdout and stderr) as it comes. Cancelling the calling task sends
    /// SIGINT, as Ctrl-C would, then SIGTERM 5 s later if the tool is still running.
    /// `environment` adds to, or replaces, the variables every tool gets.
    static func run(_ tool: String, _ arguments: [String], timeout: TimeInterval = 60, environment: [String: String] = [:],
                    onLine: (@Sendable (String) -> Void)? = nil) async -> ShellResult {
        guard let executable = ToolLocator.path(of: tool) else {
            return ShellResult(status: -1, stdout: "", stderr: "\(tool): not found")
        }
        let job = Job(executable: executable, arguments: arguments, timeout: timeout, environment: environment, onLine: onLine)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: job.run()) }
            }
        } onCancel: {
            job.interrupt()
        }
    }
}

/// One run of a tool, which another thread can interrupt.
private nonisolated final class Job: @unchecked Sendable {
    private struct State {
        var launched = false
        /// Interruption asked: a job not launched yet never starts.
        var stopAsked = false
        /// SIGINT reached the running tool.
        var signaled = false
        var timedOut = false
    }

    private let process = Process()
    private let timeout: TimeInterval
    private let onLine: (@Sendable (String) -> Void)?
    private let state = LockedBox(State())

    init(executable: String, arguments: [String], timeout: TimeInterval, environment: [String: String],
         onLine: (@Sendable (String) -> Void)?) {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ToolLocator.environment.merging(environment) { _, added in added }
        process.currentDirectoryURL = URL(fileURLWithPath: ToolLocator.home)
        self.timeout = timeout
        self.onLine = onLine
    }

    func interrupt() {
        var running = false
        state.mutate { state in
            state.stopAsked = true
            running = state.launched && process.isRunning
            if running { state.signaled = true }
        }
        guard running else { return }
        process.interrupt()
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { [self] in
            if process.isRunning { process.terminate() }
        }
    }

    func run() -> ShellResult {
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        // Launched under the lock: an interruption comes either before (nothing runs) or after (it finds the process).
        var launchError: String?
        var stoppedEarly = false
        state.mutate { state in
            if state.stopAsked { stoppedEarly = true; return }
            do {
                try process.run()
                state.launched = true
            } catch {
                launchError = error.localizedDescription
            }
        }
        if stoppedEarly { return ShellResult(status: -1, stdout: "", stderr: "", interrupted: true) }
        if let launchError { return ShellResult(status: -1, stdout: "", stderr: launchError) }
        let timer = DispatchWorkItem { [self] in
            guard process.isRunning else { return }
            state.mutate { $0.timedOut = true }
            process.terminate()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        // Both pipes drain at once: a full stderr buffer would otherwise block the tool.
        let errData = LockedBox(Data())
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { [self] in
            errData.value = drain(err.fileHandleForReading)
            group.leave()
        }
        let outData = drain(out.fileHandleForReading)
        process.waitUntilExit()
        group.wait()
        timer.cancel()
        let final = state.value
        return ShellResult(status: process.terminationStatus,
                           stdout: String(decoding: outData, as: UTF8.self),
                           stderr: String(decoding: errData.value, as: UTF8.self),
                           timedOut: final.timedOut, interrupted: final.signaled)
    }

    /// Reads a pipe to its end, handing out each line on the way.
    private func drain(_ handle: FileHandle) -> Data {
        var all = Data()
        var pending: [UInt8] = []
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            all.append(chunk)
            guard let onLine else { continue }
            pending.append(contentsOf: chunk)
            // \r too: progress bars redraw their line with it. Neither byte occurs inside a UTF-8 sequence.
            while let end = pending.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                emit(pending[..<end], to: onLine)
                pending.removeSubrange(...end)
            }
        }
        if let onLine { emit(pending[...], to: onLine) }
        return all
    }

    private func emit(_ bytes: ArraySlice<UInt8>, to onLine: @Sendable (String) -> Void) {
        let line = String(decoding: bytes, as: UTF8.self)
        if !line.allSatisfy(\.isWhitespace) { onLine(line) }
    }
}

/// A value shared between threads behind a lock.
nonisolated final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    func mutate(_ body: (inout Value) -> Void) { lock.withLock { body(&stored) } }
}

nonisolated enum Parallel {
    /// Maps on GCD threads, off the Swift concurrency pool: the transforms block on disk reads.
    static func map<T: Sendable, R: Sendable>(_ items: [T], _ transform: @escaping @Sendable (T) -> R) async -> [R] {
        guard !items.isEmpty else { return [] }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let results = LockedBox([R?](repeating: nil, count: items.count))
                DispatchQueue.concurrentPerform(iterations: items.count) { index in
                    let result = transform(items[index])
                    results.mutate { $0[index] = result }
                }
                continuation.resume(returning: results.value.map { $0! })
            }
        }
    }

    /// Runs blocking work on a GCD thread.
    static func run<R: Sendable>(_ body: @escaping @Sendable () -> R) async -> R {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: body()) }
        }
    }
}
