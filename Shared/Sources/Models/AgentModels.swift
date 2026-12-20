import Foundation

// MARK: - 引擎类型（支持的 AI 编程引擎）

public enum AgentEngine: String, Codable, CaseIterable, Sendable {
    case codex       // OpenAI Codex CLI
    case claudeCode  // Anthropic Claude Code
    case deepseek    // DeepSeek Harness / CLI
    case gemini      // Google Gemini CLI
    case opencode    // OpenCode

    public var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .claudeCode: return "Claude Code"
        case .deepseek: return "DeepSeek"
        case .gemini: return "Gemini"
        case .opencode: return "OpenCode"
        }
    }

    public var binaryName: String {
        switch self {
        case .codex: return "codex"
        case .claudeCode: return "claude"
        case .deepseek: return "dsh"
        case .gemini: return "gemini"
        case .opencode: return "opencode"
        }
    }

    /// 非交互模式下把 prompt 传给 CLI 的参数
    public func promptArguments(_ prompt: String) -> [String] {
        switch self {
        case .codex: return ["exec", prompt]
        case .claudeCode: return ["-p", prompt]
        case .deepseek: return ["-p", prompt]
        case .gemini: return ["-p", prompt]
        case .opencode: return ["run", prompt]
        }
    }

    /// 各引擎读取 API Key 的环境变量名
    public var apiKeyEnvName: String {
        switch self {
        case .codex: return "OPENAI_API_KEY"
        case .claudeCode: return "ANTHROPIC_API_KEY"
        case .deepseek: return "DEEPSEEK_API_KEY"
        case .gemini: return "GEMINI_API_KEY"
        case .opencode: return "OPENCODE_API_KEY"
        }
    }
}

// MARK: - 远程主机（用户的电脑）

public struct RemoteHost: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var name: String          // 例如 "MacBook Pro"
    public var engine: AgentEngine
    public var host: String          // 局域网 IP 或 Relay 地址
    public var port: Int
    public var pairingToken: String  // 配对时生成的 token
    public var lastSeen: Date?
    public var isOnline: Bool

    public init(id: UUID = UUID(), name: String, engine: AgentEngine, host: String, port: Int, pairingToken: String, lastSeen: Date? = nil, isOnline: Bool = false) {
        self.id = id
        self.name = name
        self.engine = engine
        self.host = host
        self.port = port
        self.pairingToken = pairingToken
        self.lastSeen = lastSeen
        self.isOnline = isOnline
    }
}

// MARK: - 会话（一次 AI 编程对话）

public struct Session: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var hostID: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    public var status: SessionStatus

    public init(id: UUID = UUID(), hostID: UUID, title: String, createdAt: Date = Date(), updatedAt: Date = Date(), status: SessionStatus = .active) {
        self.id = id
        self.hostID = hostID
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.status = status
    }
}

public enum SessionStatus: String, Codable, Sendable {
    case active       // 正在运行
    case waiting      // 等待用户审批
    case paused
    case completed
    case failed
}

// MARK: - 消息（会话中的一条记录）

public struct ChatMessage: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var sessionID: UUID
    public var role: MessageRole
    public var content: String       // Markdown 内容
    public var attachments: [Attachment]
    public var toolCalls: [ToolCall]
    public var timestamp: Date

    public init(id: UUID = UUID(), sessionID: UUID, role: MessageRole, content: String, attachments: [Attachment] = [], toolCalls: [ToolCall] = [], timestamp: Date = Date()) {
        self.id = id
        self.sessionID = sessionID
        self.role = role
        self.content = content
        self.attachments = attachments
        self.toolCalls = toolCalls
        self.timestamp = timestamp
    }
}

public enum MessageRole: String, Codable, Sendable {
    case user
    case assistant
    case system
    case tool
}

public struct Attachment: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var kind: AttachmentKind
    public var path: String?         // 远程文件路径
    public var data: Data?          // 图片等内联数据

    public init(id: UUID = UUID(), kind: AttachmentKind, path: String? = nil, data: Data? = nil) {
        self.id = id
        self.kind = kind
        self.path = path
        self.data = data
    }
}

public enum AttachmentKind: String, Codable, Sendable {
    case file
    case image
    case diff
}

// MARK: - 工具调用审批

public struct ToolCall: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var toolName: String     // 例如 "shell"、"edit_file"、"read_file"
    public var arguments: [String: String]
    public var approval: ApprovalState

    public init(id: UUID = UUID(), toolName: String, arguments: [String: String], approval: ApprovalState = .pending) {
        self.id = id
        self.toolName = toolName
        self.arguments = arguments
        self.approval = approval
    }
}

public enum ApprovalState: String, Codable, Sendable {
    case pending     // 等待用户审批
    case approvedOnce
    case approvedTurn
    case rejected
    case executed
}

// MARK: - 远程文件预览

public struct RemoteFile: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var path: String
    public var name: String
    public var isDirectory: Bool
    public var size: Int64?
    public var children: [RemoteFile]?

    public init(id: UUID = UUID(), path: String, name: String, isDirectory: Bool, size: Int64? = nil, children: [RemoteFile]? = nil) {
        self.id = id
        self.path = path
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.children = children
    }
}
