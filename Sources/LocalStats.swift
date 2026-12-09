import Foundation

struct DayStat: Identifiable, Equatable {
    var id: Date { day }
    let day: Date
    var input = 0, output = 0, cacheRead = 0, cacheWrite = 0, messages = 0
    var total: Int { input + output + cacheRead + cacheWrite }
}

struct LocalStats: Equatable {
    var days: [DayStat] = []           // last 7 days, oldest first
    var modelsToday: [(String, Int)] = []
    var sessionsToday = 0
    var today: DayStat { days.last ?? DayStat(day: Calendar.current.startOfDay(for: Date())) }

    static func == (a: LocalStats, b: LocalStats) -> Bool {
        a.days == b.days && a.sessionsToday == b.sessionsToday && a.modelsToday.map(\.0) == b.modelsToday.map(\.0)
    }
}

/// Token activity from the local Claude Code transcripts (~/.claude/projects/**/*.jsonl).
/// This counts what ran on this Mac only; the plan limits above are account-wide.
enum LocalStatsReader {
    static func read() -> LocalStats {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        let since = cal.date(byAdding: .day, value: -6, to: todayStart)!
        var days: [Date: DayStat] = [:]
        for i in 0..<7 {
            let d = cal.date(byAdding: .day, value: i, to: since)!
            days[d] = DayStat(day: d)
        }
        var models: [String: Int] = [:]
        var sessions = Set<String>()
        var seen = Set<String>()

        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]) else {
            return LocalStats()
        }
        for case let url as URL in en where url.pathExtension == "jsonl" {
            guard let mod = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  mod >= since,
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
            data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
                var start = 0
                let bytes = buf.bindMemory(to: UInt8.self)
                for i in 0...bytes.count {
                    guard i == bytes.count || bytes[i] == 0x0A else { continue }
                    defer { start = i + 1 }
                    guard i > start else { continue }
                    let line = Data(bytes: buf.baseAddress! + start, count: i - start)
                    // cheap pre-filter before JSON parsing
                    guard line.range(of: Data("\"usage\"".utf8)) != nil,
                          let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                          obj["type"] as? String == "assistant",
                          let msg = obj["message"] as? [String: Any],
                          let usage = msg["usage"] as? [String: Any],
                          let ts = obj["timestamp"] as? String,
                          let when = iso.date(from: ts), when >= since else { continue }
                    let key = "\(msg["id"] as? String ?? "")|\(obj["requestId"] as? String ?? UUID().uuidString)"
                    guard seen.insert(key).inserted else { continue }
                    let day = cal.startOfDay(for: when)
                    var s = days[day] ?? DayStat(day: day)
                    let inp = usage["input_tokens"] as? Int ?? 0
                    let out = usage["output_tokens"] as? Int ?? 0
                    s.input += inp
                    s.output += out
                    s.cacheRead += usage["cache_read_input_tokens"] as? Int ?? 0
                    s.cacheWrite += usage["cache_creation_input_tokens"] as? Int ?? 0
                    s.messages += 1
                    days[day] = s
                    if day == todayStart {
                        let model = (msg["model"] as? String ?? "?")
                        if model != "<synthetic>" { models[model, default: 0] += inp + out }
                        if let sid = obj["sessionId"] as? String { sessions.insert(sid) }
                    }
                }
            }
        }
        var stats = LocalStats()
        stats.days = days.values.sorted { $0.day < $1.day }
        stats.modelsToday = models.sorted { $0.value > $1.value }
        stats.sessionsToday = sessions.count
        return stats
    }
}
