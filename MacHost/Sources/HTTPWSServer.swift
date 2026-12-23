import Foundation
import Network

/// 本地局域网服务器：既发布 Bonjour 服务，又处理 iPhone 的 HTTP API 请求。
/// 协议：POST /api/<endpoint>，JSON 信封 {ok, value, error}；prompt 走 SSE 流式返回。
final class HTTPWSServer: @unchecked Sendable {
    static let shared = HTTPWSServer()

    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private let port: UInt16 = 18417
    private let queue = DispatchQueue(label: "codeaway.host.http", attributes: .concurrent)
    private let decoder = JSONDecoder()
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private let maxRequestSize = 4 * 1024 * 1024
    private let maxPreviewFileSize = 1024 * 1024

    private init() {
        decoder.dateDecodingStrategy = .iso8601
    }

    // MARK: - 生命周期

    func start() throws {
        let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)

        // 发布 Bonjour 服务，iPhone 端可通过 _codeaway._tcp 自动发现
        listener.service = NWListener.Service(
            name: Host.current().localizedName ?? "CodeAway Mac",
            type: "_codeaway._tcp"
        )

        listener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }

        listener.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                print("[HTTPWSServer] Ready + Bonjour _codeaway._tcp on port \(self.port)")
            case .failed(let error):
                print("[HTTPWSServer] Failed: \(error)")
            default:
                break
            }
        }

        listener.start(queue: queue)
        self.listener = listener
    }

    func stop() {
        connections.forEach { $0.cancel() }
        connections.removeAll()
        listener?.cancel()
        listener = nil
    }

    // MARK: - 连接与请求解析

    private func handleConnection(_ connection: NWConnection) {
        connections.append(connection)
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }

            if let error = error {
                print("[HTTPWSServer] Receive error: \(error)")
                connection.cancel()
                return
            }

            var buffer = buffer
            if let data = data { buffer.append(data) }

            if buffer.count > self.maxRequestSize {
                self.respondJSON(["ok": false, "error": ["code": "too_large", "message": "Request too large"]], statusCode: 413, connection: connection)
                return
            }

            if let request = Self.parseRequest(buffer) {
                self.route(request: request, connection: connection)
                return
            }

            if isComplete {
                connection.cancel()
                return
            }

            self.receive(on: connection, buffer: buffer)
        }
    }

    private struct HTTPRequest {
        let method: String
        let path: String
        let body: Data?
    }

    /// 从缓冲区中解析出完整 HTTP 请求（支持 Content-Length 分包）
    private static func parseRequest(_ data: Data) -> HTTPRequest? {
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }

        let headerData = data[data.startIndex..<headerEnd.lowerBound]
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            return HTTPRequest(method: "INVALID", path: "/", body: nil)
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.components(separatedBy: " ")
        guard parts.count >= 2 else { return nil }

        var contentLength = 0
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1)
            if pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                contentLength = Int(pair[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }

        let bodyStart = headerEnd.upperBound
        let bodyData = data[bodyStart...]
        guard bodyData.count >= contentLength else { return nil }

        let body = contentLength > 0 ? Data(bodyData.prefix(contentLength)) : nil
        let path = parts[1].components(separatedBy: "?").first ?? parts[1]
        return HTTPRequest(method: parts[0], path: path, body: body)
    }

    // MARK: - 路由

    private func route(request: HTTPRequest, connection: NWConnection) {
        switch (request.method, request.path) {
        case ("GET", "/api/health"):
            respondRPC(ok: true, value: statusValue(), connection: connection)

        case ("GET", "/api/status"):
            handleStatus(connection: connection)

        case ("POST", "/api/settings"):
            handleSettings(body: request.body, connection: connection)

        case ("POST", "/api/session/prompt"):
            handlePrompt(body: request.body, connection: connection)

        case ("POST", "/api/session/cancel"):
            handleCancel(body: request.body, connection: connection)

        case ("POST", "/api/approval"):
            handleApproval(body: request.body, connection: connection)

        case ("POST", "/api/files/list"):
            handleListFiles(body: request.body, connection: connection)

        case ("POST", "/api/files/read"):
            handleReadFile(body: request.body, connection: connection)

        default:
            respondRPC(ok: false, error: ("not_found", "Endpoint not found"), connection: connection)
        }
    }

    // MARK: - Prompt（SSE 流式）

    private func handlePrompt(body: Data?, connection: NWConnection) {
        guard let body = body else {
            respondRPC(ok: false, error: ("bad_request", "Missing body"), connection: connection)
            return
        }

        do {
            let request = try decoder.decode(RPCRequest.self, from: body)
            guard let sessionIDStr = request.args["sessionID"]?.stringValue,
                  let sessionID = UUID(uuidString: sessionIDStr),
                  let text = request.args["text"]?.stringValue else {
                respondRPC(ok: false, error: ("bad_request", "Missing sessionID or text"), connection: connection)
                return
            }

            let engine = request.args["engine"]?.stringValue
                .flatMap { AgentEngine(rawValue: $0) } ?? HostConfig.shared.engine
            let workingDirectory = request.args["workingDirectory"]?.stringValue
                ?? HostConfig.shared.workingDirectory
            let apiKey = HostConfig.shared.apiKey

            sendSSEHeaders(connection: connection)

            Task {
                let messageID = UUID()
                let timestamp = Date()
                var producedOutput = false

                let stream = AgentProcessManager.shared.streamPrompt(
                    sessionID: sessionID,
                    engine: engine,
                    prompt: text,
                    workingDirectory: workingDirectory,
                    apiKey: apiKey
                )

                for await chunk in stream {
                    if !chunk.isEmpty { producedOutput = true }
                    let message = ChatMessage(
                        id: messageID,
                        sessionID: sessionID,
                        role: .assistant,
                        content: chunk,
                        timestamp: timestamp
                    )
                    self.sendSSE(message: message, connection: connection)
                }

                if !producedOutput {
                    let message = ChatMessage(
                        sessionID: sessionID,
                        role: .system,
                        content: "\(engine.displayName) returned no output."
                    )
                    self.sendSSE(message: message, connection: connection)
                }

                self.finishSSE(connection: connection)
            }
        } catch {
            respondRPC(ok: false, error: ("decode_error", "\(error)"), connection: connection)
        }
    }

    private func sendSSEHeaders(connection: NWConnection) {
        let header = "HTTP/1.1 200 OK\r\n"
            + "Content-Type: text/event-stream; charset=utf-8\r\n"
            + "Cache-Control: no-cache\r\n"
            + "Connection: close\r\n"
            + "X-Accel-Buffering: no\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { _ in })
    }

    private func sendSSE(message: ChatMessage, connection: NWConnection) {
        guard let json = try? encoder.encode(message),
              let jsonString = String(data: json, encoding: .utf8) else { return }
        let event = "data: \(jsonString)\n\n"
        connection.send(content: Data(event.utf8), completion: .contentProcessed { _ in })
    }

    private func finishSSE(connection: NWConnection) {
        connection.send(content: Data("data: [DONE]\n\n".utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - 状态与设置

    private func statusValue() -> [String: AnyCodable] {
        let config = HostConfig.shared
        let engines: [[String: AnyCodable]] = AgentEngine.allCases.map { engine in
            [
                "id": .string(engine.rawValue),
                "name": .string(engine.displayName),
                "available": .bool(EngineProbe.locate(engine.binaryName) != nil)
            ]
        }
        return [
            "status": .string("ok"),
            "hostName": .string(Host.current().localizedName ?? "Mac"),
            "engine": .string(config.engine.rawValue),
            "engineName": .string(config.engine.displayName),
            "workingDirectory": .string(config.workingDirectory),
            "apiKeyConfigured": .bool(!config.apiKey.isEmpty),
            "running": .int(AgentProcessManager.shared.runningCount),
            "engines": .array(engines.map { .object($0) }),
            "version": .string("1.2.0")
        ]
    }

    private func handleStatus(connection: NWConnection) {
        respondRPC(ok: true, value: statusValue(), connection: connection)
    }

    private func handleSettings(body: Data?, connection: NWConnection) {
        guard let body = body else {
            respondRPC(ok: false, error: ("bad_request", "Missing body"), connection: connection)
            return
        }

        do {
            let request = try decoder.decode(RPCRequest.self, from: body)
            if let rawEngine = request.args["engine"]?.stringValue,
               let engine = AgentEngine(rawValue: rawEngine) {
                HostConfig.shared.engine = engine
            }
            if let workingDirectory = request.args["workingDirectory"]?.stringValue {
                let trimmed = workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    HostConfig.shared.workingDirectory = trimmed
                }
            }
            respondRPC(ok: true, value: statusValue(), connection: connection)
        } catch {
            respondRPC(ok: false, error: ("decode_error", "\(error)"), connection: connection)
        }
    }

    private func handleCancel(body: Data?, connection: NWConnection) {
        guard let body = body else {
            respondRPC(ok: false, error: ("bad_request", "Missing body"), connection: connection)
            return
        }

        do {
            let request = try decoder.decode(RPCRequest.self, from: body)
            guard let sessionIDStr = request.args["sessionID"]?.stringValue,
                  let sessionID = UUID(uuidString: sessionIDStr) else {
                respondRPC(ok: false, error: ("bad_request", "Missing sessionID"), connection: connection)
                return
            }
            AgentProcessManager.shared.cancel(sessionID: sessionID)
            respondRPC(ok: true, value: ["cancelled": .bool(true)], connection: connection)
        } catch {
            respondRPC(ok: false, error: ("decode_error", "\(error)"), connection: connection)
        }
    }

    private func handleApproval(body: Data?, connection: NWConnection) {
        guard let body = body else {
            respondRPC(ok: false, error: ("bad_request", "Missing body"), connection: connection)
            return
        }

        do {
            let request = try decoder.decode(RPCRequest.self, from: body)
            guard let callIDStr = request.args["callID"]?.stringValue,
                  let decision = request.args["decision"]?.stringValue else {
                respondRPC(ok: false, error: ("bad_request", "Missing callID or decision"), connection: connection)
                return
            }

            print("[HTTPWSServer] Approval: \(callIDStr) -> \(decision)")
            respondRPC(ok: true, value: ["received": .bool(true)], connection: connection)
        } catch {
            respondRPC(ok: false, error: ("decode_error", "\(error)"), connection: connection)
        }
    }

    // MARK: - 文件 API

    private func handleListFiles(body: Data?, connection: NWConnection) {
        guard let body = body else {
            respondRPC(ok: false, error: ("bad_request", "Missing body"), connection: connection)
            return
        }

        do {
            let request = try decoder.decode(RPCRequest.self, from: body)
            let rawPath = request.args["path"]?.stringValue ?? "~"
            let path = rawPath.isEmpty ? "~" : (rawPath as NSString).expandingTildeInPath
            let fileManager = FileManager.default
            let url = URL(fileURLWithPath: path)

            let contents = try fileManager.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            )

            let files: [[String: AnyCodable]] = contents.map { item in
                var isDir: ObjCBool = false
                fileManager.fileExists(atPath: item.path, isDirectory: &isDir)

                var fileSize: AnyCodable = .null
                if !isDir.boolValue, let size = try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    fileSize = .int(size)
                }

                return [
                    "path": .string(item.path),
                    "name": .string(item.lastPathComponent),
                    "isDirectory": .bool(isDir.boolValue),
                    "size": fileSize
                ]
            }
            .sorted { lhs, rhs in
                let lhsDir = lhs["isDirectory"]?.boolValue ?? false
                let rhsDir = rhs["isDirectory"]?.boolValue ?? false
                if lhsDir != rhsDir { return lhsDir }
                let lhsName = lhs["name"]?.stringValue ?? ""
                let rhsName = rhs["name"]?.stringValue ?? ""
                return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
            }

            respondRPC(ok: true, value: [
                "path": .string(path),
                "files": .array(files.map { .object($0) })
            ], connection: connection)
        } catch {
            respondRPC(ok: false, error: ("fs_error", "\(error.localizedDescription)"), connection: connection)
        }
    }

    private func handleReadFile(body: Data?, connection: NWConnection) {
        guard let body = body else {
            respondRPC(ok: false, error: ("bad_request", "Missing body"), connection: connection)
            return
        }

        do {
            let request = try decoder.decode(RPCRequest.self, from: body)
            guard let rawPath = request.args["path"]?.stringValue else {
                respondRPC(ok: false, error: ("bad_request", "Missing path"), connection: connection)
                return
            }

            let path = (rawPath as NSString).expandingTildeInPath
            let attrs = try FileManager.default.attributesOfItem(atPath: path)
            let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
            if size > maxPreviewFileSize {
                respondRPC(ok: false, error: ("file_too_large", "File is larger than 1 MB"), connection: connection)
                return
            }

            let content = try String(contentsOfFile: path, encoding: .utf8)
            respondRPC(ok: true, value: ["content": .string(content)], connection: connection)
        } catch {
            respondRPC(ok: false, error: ("fs_error", "\(error.localizedDescription)"), connection: connection)
        }
    }

    // MARK: - 响应工具

    private func respondRPC(
        ok: Bool,
        value: [String: AnyCodable]? = nil,
        error: (code: String, message: String)? = nil,
        connection: NWConnection
    ) {
        let response: [String: AnyCodable] = [
            "ok": .bool(ok),
            "value": value != nil ? .object(value!) : .null,
            "error": error != nil ? .object([
                "code": .string(error!.code),
                "message": .string(error!.message)
            ]) : .null
        ]

        guard let body = try? JSONEncoder().encode(response) else { return }
        sendJSON(body: body, statusCode: 200, connection: connection)
    }

    private func respondJSON(_ object: [String: Any], statusCode: Int = 200, connection: NWConnection) {
        guard let body = try? JSONSerialization.data(withJSONObject: object) else { return }
        sendJSON(body: body, statusCode: statusCode, connection: connection)
    }

    private func sendJSON(body: Data, statusCode: Int, connection: NWConnection) {
        var responseString = "HTTP/1.1 \(statusCode) OK\r\n"
        responseString += "Content-Type: application/json; charset=utf-8\r\n"
        responseString += "Content-Length: \(body.count)\r\n"
        responseString += "Connection: close\r\n\r\n"

        var data = Data(responseString.utf8)
        data.append(body)

        connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { sendError in
            if let sendError = sendError {
                print("[HTTPWSServer] Send error: \(sendError)")
            }
            connection.cancel()
        })
    }
}
