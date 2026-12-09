import Foundation
import Network

enum PermissionAnswer {
    case allow
    case deny
    case askInClaude                 // no decision → Claude shows its normal prompt
    case answers([String: String])   // AskUserQuestion: question text → chosen label(s)
}

/// One question from Claude's AskUserQuestion tool.
struct Question: Identifiable {
    struct Option: Identifiable { let id: Int; let label: String; let description: String? }
    let id: Int
    let question: String
    let header: String?
    let options: [Option]
    let multiSelect: Bool
}

struct PermissionRequest: Identifiable {
    let id = UUID()
    let toolName: String
    let summary: String
    let detail: String?
    let cwd: String?
    let received = Date()
    let deadline: Date
    var questions: [Question] = []
    var rawInput: [String: Any] = [:]
    fileprivate var connection: NWConnection? = nil

    var isQuestion: Bool { !questions.isEmpty }

    var project: String? { cwd.map { URL(fileURLWithPath: $0).lastPathComponent } }

    static func sample() -> PermissionRequest {
        PermissionRequest(toolName: "Bash", summary: "npm run build && npm test -- --watch=false",
                          detail: "Builds the project and runs the tests", cwd: "/Users/me/my-app",
                          deadline: Date().addingTimeInterval(74))
    }

    static func sampleQuestion() -> PermissionRequest {
        PermissionRequest(toolName: "AskUserQuestion", summary: "", detail: nil, cwd: "/Users/me/my-app",
                          deadline: Date().addingTimeInterval(160),
                          questions: [Question(id: 0, question: "Which database should I use for the project?", header: "Database",
                                               options: [.init(id: 0, label: "PostgreSQL", description: "Relational, good for structured data"),
                                                         .init(id: 1, label: "SQLite", description: "Local file, zero setup"),
                                                         .init(id: 2, label: "MongoDB", description: "Flexible JSON documents")],
                                               multiSelect: false)])
    }
}

/// Tiny HTTP server on 127.0.0.1 that the Claude Code `PermissionRequest` hook posts to.
/// The hook's curl call stays open until you answer in the menu bar (or the timeout passes).
/// There is no endpoint that approves anything: the answer only travels back on the hook's own connection.
final class PermissionServer {
    static let port: UInt16 = 47823
    var timeout: TimeInterval = 90
    var onChange: (([PermissionRequest]) -> Void)?
    /// Fire-and-forget hook events (Stop, Notification): answered at once, shown as a short pill message.
    var onEvent: (([String: Any]) -> Void)?

    private var listener: NWListener?
    private var pending: [PermissionRequest] = []
    private let queue = DispatchQueue(label: "claudebar.permission")

    func start() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.port)!)
        params.allowLocalEndpointReuse = true
        let l = try NWListener(using: params)
        l.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
        l.start(queue: queue)
        listener = l
    }

    func answer(_ id: UUID, _ answer: PermissionAnswer) {
        queue.async { self.finish(id, answer) }
    }

    // MARK: - connection handling

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        readRequest(conn, buffer: Data())
    }

    private func readRequest(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, err in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let (head, body) = Self.split(buf) {
                let len = Self.contentLength(head)
                if body.count >= len {
                    self.handle(conn, head: head, body: body.prefix(len))
                    return
                }
            }
            if done || err != nil || buf.count > 4 << 20 { conn.cancel(); return }
            self.readRequest(conn, buffer: buf)
        }
    }

    private func handle(_ conn: NWConnection, head: String, body: Data) {
        let firstLine = head.split(separator: "\r\n").first ?? ""
        if firstLine.hasPrefix("GET /health") {
            respond(conn, status: "200 OK", body: Data("{\"ok\":true}".utf8))
            return
        }
        if firstLine.hasPrefix("POST /event") {
            respond(conn, status: "200 OK", body: Data("{}".utf8))
            if let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                DispatchQueue.main.async { self.onEvent?(obj) }
            }
            return
        }
        guard firstLine.hasPrefix("POST /permission"),
              let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            respond(conn, status: "400 Bad Request", body: Data("{}".utf8))
            return
        }
        let tool = obj["tool_name"] as? String ?? "Ferramenta"
        let input = obj["tool_input"] as? [String: Any] ?? [:]
        let (summary, detail) = Self.describe(tool: tool, input: input)
        let questions = tool == "AskUserQuestion" ? Self.parseQuestions(input) : []
        // questions take longer to read than a yes/no, so they wait twice as long
        let wait = questions.isEmpty ? timeout : timeout * 2
        let req = PermissionRequest(toolName: tool, summary: summary, detail: detail,
                                    cwd: obj["cwd"] as? String,
                                    deadline: Date().addingTimeInterval(wait),
                                    questions: questions, rawInput: input, connection: conn)
        pending.append(req)
        publish()

        // If Claude cancels (hook process killed), the socket closes: drop the card.
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, done, err in
            if done || err != nil { self?.drop(req.id) }
        }
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in
            self?.finish(req.id, .askInClaude)
        }
    }

    private func finish(_ id: UUID, _ answer: PermissionAnswer) {
        guard let idx = pending.firstIndex(where: { $0.id == id }) else { return }
        let req = pending.remove(at: idx)
        let json: String
        switch answer {
        case .allow:
            json = #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#
        case .deny:
            json = #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied by the user in ClaudeBar (menu bar)."}}}"#
        case .askInClaude:
            json = ""
        case .answers(let a):
            // Allow the tool with the answers filled in, as Claude's own question card would
            var input = req.rawInput
            input["answers"] = a
            let out: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PermissionRequest",
                                                             "decision": ["behavior": "allow", "updatedInput": input]]]
            json = (try? JSONSerialization.data(withJSONObject: out)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
        if let c = req.connection { respond(c, status: "200 OK", body: Data(json.utf8)) }
        publish()
    }

    private func drop(_ id: UUID) {
        guard let idx = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[idx].connection?.cancel()
        pending.remove(at: idx)
        publish()
    }

    private func publish() {
        let snapshot = pending
        DispatchQueue.main.async { self.onChange?(snapshot) }
    }

    private func respond(_ conn: NWConnection, status: String, body: Data) {
        var head = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        if body.isEmpty { head = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" }
        conn.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in conn.cancel() })
    }

    // MARK: - parsing

    private static func split(_ d: Data) -> (String, Data)? {
        guard let r = d.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        return (String(decoding: d[..<r.lowerBound], as: UTF8.self), d[r.upperBound...])
    }

    private static func contentLength(_ head: String) -> Int {
        for line in head.split(separator: "\r\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].lowercased() == "content-length" {
                return Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        return 0
    }

    static func parseQuestions(_ input: [String: Any]) -> [Question] {
        guard let qs = input["questions"] as? [[String: Any]] else { return [] }
        return qs.enumerated().compactMap { i, q in
            guard let text = q["question"] as? String else { return nil }
            let opts = (q["options"] as? [[String: Any]] ?? []).enumerated().compactMap { j, o -> Question.Option? in
                guard let l = o["label"] as? String else { return nil }
                return .init(id: j, label: l, description: o["description"] as? String)
            }
            return Question(id: i, question: text, header: q["header"] as? String, options: opts,
                            multiSelect: q["multiSelect"] as? Bool ?? false)
        }
    }

    static func describe(tool: String, input: [String: Any]) -> (String, String?) {
        func s(_ k: String) -> String? { input[k] as? String }
        switch tool {
        case "Bash":
            return (s("command") ?? "comando", s("description"))
        case "Edit", "Write", "Read", "NotebookEdit", "MultiEdit":
            let path = s("file_path") ?? s("notebook_path") ?? "arquivo"
            return (path, nil)
        case "WebFetch":
            return (s("url") ?? "URL", s("prompt"))
        case "WebSearch":
            return (s("query") ?? "busca", nil)
        default:
            if let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]),
               let str = String(data: data, encoding: .utf8) {
                return (String(str.prefix(400)), nil)
            }
            return (tool, nil)
        }
    }
}
