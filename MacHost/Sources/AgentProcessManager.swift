import Foundation

/// AI 引擎子进程管理器：在 Mac 上启动 Codex / Claude Code / DeepSeek / Gemini / OpenCode CLI，
/// 以非交互模式执行 prompt，并把 stdout 逐块流式回传。
/// 参考 DSH Go 的会话控制：每个会话可独立停止正在运行的回合。
final class AgentProcessManager: @unchecked Sendable {
    static let shared = AgentProcessManager()

    private let lock = NSLock()
    private var processes: [UUID: Process] = [:]
    private var cancelledSessions: Set<UUID> = []

    private init() {}

    // MARK: - 流式执行 prompt

    /// 启动一次引擎调用，返回 stdout 文本块流。流结束即进程退出。
    func streamPrompt(
        sessionID: UUID,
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

                // 同一会话重新开始时清理旧的取消标记
                self?.lock.withLock {
                    _ = self?.cancelledSessions.remove(sessionID)
                }

                let process = Process()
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
                    let wasCancelled = self?.lock.withLock { () -> Bool in
                        self?.processes.removeValue(forKey: sessionID)
                        return self?.cancelledSessions.remove(sessionID) != nil
                    } ?? false

                    let remainingOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                    if let text = String(data: remainingOut, encoding: .utf8), !text.isEmpty {
                        continuation.yield(text)
                    }
                    if !wasCancelled, proc.terminationStatus != 0 {
                        let stderrText = stderrBox.string()
                        if !stderrText.isEmpty {
                            continuation.yield("\n[\(engine.displayName) exited with code \(proc.terminationStatus)]\n\(stderrText)")
                        }
                    }
                    continuation.finish()
                }

                do {
                    try process.run()
                    self?.lock.withLock { self?.processes[sessionID] = process }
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

    /// 停止某个会话正在运行的回合（对应 DSH Go 的 session/cancel）
    func cancel(sessionID: UUID) {
        let process = lock.withLock { () -> Process? in
            cancelledSessions.insert(sessionID)
            return processes[sessionID]
        }
        if let process = process {
            process.terminate()
        }
    }

    func stop(sessionID: UUID) {
        cancel(sessionID: sessionID)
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
