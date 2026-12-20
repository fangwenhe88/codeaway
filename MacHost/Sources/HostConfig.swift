import Foundation

/// 主机端运行配置：引擎、工作目录、API Key，持久化到 UserDefaults
final class HostConfig: @unchecked Sendable {
    static let shared = HostConfig()

    private let lock = NSLock()
    private let defaults = UserDefaults.standard

    private var _engine: AgentEngine
    private var _workingDirectory: String
    private var _apiKey: String

    var engine: AgentEngine {
        get { lock.withLock { _engine } }
        set {
            lock.withLock { _engine = newValue }
            defaults.set(newValue.rawValue, forKey: "host.engine")
        }
    }

    var workingDirectory: String {
        get { lock.withLock { _workingDirectory } }
        set {
            lock.withLock { _workingDirectory = newValue }
            defaults.set(newValue, forKey: "host.cwd")
        }
    }

    var apiKey: String {
        get { lock.withLock { _apiKey } }
        set {
            lock.withLock { _apiKey = newValue }
            defaults.set(newValue, forKey: "apiKey")
        }
    }

    private init() {
        let raw = defaults.string(forKey: "host.engine") ?? AgentEngine.codex.rawValue
        _engine = AgentEngine(rawValue: raw) ?? .codex
        _workingDirectory = defaults.string(forKey: "host.cwd") ?? NSHomeDirectory()
        _apiKey = defaults.string(forKey: "apiKey") ?? ""
    }
}
