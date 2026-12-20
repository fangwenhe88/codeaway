import Foundation

/// AI 引擎子进程管理器：在 Mac 上启动 Codex / Claude Code / DeepSeek / Gemini / OpenCode CLI，
/// 以非交互模式执行 prompt，并把 stdout 逐块流式回传。
final class AgentProcessManager: @unchecked Sendable {
    static let shared = AgentProcessManager()

    private let lock = NSLock()
    private var processes: [UUID: Process] = [:]

    private init() {}

    // MARK: - 流式执行 prompt

    /// 启动一次引擎调用，返回 stdout 文本块流。流结束即进程退出。
    func streamPrompt(
        engine: AgentEngine,
        prompt: String,
        workingDirectory: String,
        apiKey: String?
    ) -> AsyncStream<String> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) { [weak self] in
                guard let executable = EngineProbe.locate(engine.binaryName) else {
                    continuation.yield("[\(engine.displayName) CLI not found on this Mac. Install `\(engine.binaryName)` and make sure it is on your PATH.]")
                    continuation.finish()
                    return
                }

                let process = Process()
                let processID = UUID()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = engine.promptArguments(prompt)

                let cwd = (workingDirectory as NSString).expandingTildeInPath
                if FileManager.default.fileExists(atPath: cwd) {
                    process.currentDirectoryURL = URL(fileURLWithPath: cwd)
                }

                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                if let key = apiKey, !key.isEmpty {
                    env[engine.apiKeyEnvName] = key
                }
                process.environment = env

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe
                process.standardInput = FileHandle.nullDevice

                let stderrBox = StderrBox()

                outPipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    if data.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }
                    if let text = String(data: data, encoding: .utf8), !text.isEmpty {
                        continuation.yield(text)
                    }
                }
                errPipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    if data.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }
                    stderrBox.append(data)
                }

                process.terminationHandler = { [weak self] proc in
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    self?.lock.withLock { _ = self?.processes.removeValue(forKey: processID) }

                    let remainingOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                    if let text = String(data: remainingOut, encoding: .utf8), !text.isEmpty {
                        continuation.yield(text)
                    }
                    let stderrText = stderrBox.string()
                    if proc.terminationStatus != 0, !stderrText.isEmpty {
                        continuation.yield("\n[\(engine.displayName) exited with code \(proc.terminationStatus)]\n\(stderrText)")
                    }
                    continuation.finish()
                }

                do {
                    try process.run()
                    self?.lock.withLock { self?.processes[processID] = process }
                } catch {
                    continuation.yield("[Failed to launch \(engine.displayName): \(error.localizedDescription)]")
                    continuation.finish()
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: - 停止

    func stop(sessionID: UUID) {
        let process = lock.withLock { processes.removeValue(forKey: sessionID) }
        process?.terminate()
    }

    func stopAll() {
        let all = lock.withLock { () -> [Process] in
            let values = Array(processes.values)
            processes.removeAll()
            return values
        }
        all.forEach { $0.terminate() }
    }

    var runningCount: Int {
        lock.withLock { processes.count }
    }
}

/// 线程安全的 stderr 累积缓冲
private final class StderrBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.withLock {
            if data.count < 16_384 { data.append(chunk) }
        }
    }

    func string() -> String {
        lock.withLock {
            String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
    }
}
