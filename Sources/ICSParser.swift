import Foundation

// MARK: - 数据模型

public struct Deadline: Codable, Hashable, Identifiable {
    public var uid: String
    public var title: String
    public var course: String?
    public var due: Date
    public var url: String?
    public var allDay: Bool
    public var id: String { uid }

    public init(uid: String, title: String, course: String?, due: Date, url: String?, allDay: Bool) {
        self.uid = uid
        self.title = title
        self.course = course
        self.due = due
        self.url = url
        self.allDay = allDay
    }
}

public enum Urgency: Int {
    case overdue = 0
    case today = 1
    case tomorrow = 2
    case soon = 3      // 3 天内
    case week = 4      // 7 天内
    case later = 5

    public var dot: String {
        switch self {
        case .overdue: return "🔴"
        case .today: return "🔴"
        case .tomorrow: return "🟠"
        case .soon: return "🟡"
        case .week: return "🟢"
        case .later: return "⚪️"
        }
    }

    public var label: String {
        switch self {
        case .overdue: return "已过截止"
        case .today: return "今天"
        case .tomorrow: return "明天"
        case .soon: return "3 天内"
        case .week: return "7 天内"
        case .later: return "以后"
        }
    }
}

// MARK: - 解析器

public enum ICSParser {

    /// 解析整个 iCalendar 文本，返回所有可展示的截止事件。
    /// 容错优先：任何单个事件解析失败都跳过，不影响其余。
    public static func parse(_ text: String, defaultTimeZone: TimeZone = .current) -> [Deadline] {
        let lines = unfold(text)
        var events: [Deadline] = []
        var current: [String: (params: [String: String], value: String)]?
        var currentRaw: [String: String] = [:]

        for line in lines {
            let upper = line.uppercased()
            if upper == "BEGIN:VEVENT" {
                current = [:]
                currentRaw = [:]
                continue
            }
            if upper == "END:VEVENT" {
                if let props = current {
                    if let d = buildDeadline(props, raw: currentRaw, tz: defaultTimeZone) {
                        events.append(d)
                    }
                }
                current = nil
                currentRaw = [:]
                continue
            }
            guard current != nil, let parsed = splitContentLine(line) else { continue }
            current?[parsed.name] = (parsed.params, parsed.value)
            currentRaw[parsed.name] = parsed.value
            // 同一属性可能出现多次（如多个 CATEGORIES），保留首尾拼接
            if parsed.name == "CATEGORIES", let existing = currentRaw["CATEGORIES__MULTI"] {
                currentRaw["CATEGORIES__MULTI"] = existing + "," + parsed.value
            } else if parsed.name == "CATEGORIES" {
                currentRaw["CATEGORIES__MULTI"] = parsed.value
            }
        }

        // 按 UID 去重，保留最早出现的一条
        var seen = Set<String>()
        var unique: [Deadline] = []
        for e in events where !seen.contains(e.uid) {
            seen.insert(e.uid)
            unique.append(e)
        }
        return unique
    }

    /// RFC 5545 折行还原：以空格或制表符开头的行是上一行的延续。
    public static func unfold(_ text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var out: [String] = []
        for sub in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(sub)
            if line.hasPrefix(" ") || line.hasPrefix("\t") {
                if !out.isEmpty {
                    out[out.count - 1] += String(line.dropFirst())
                }
            } else {
                out.append(line)
            }
        }
        return out
    }

    /// 拆分 "NAME;PARAM=VALUE:值"，值里允许含冒号（如 URL）。
    public static func splitContentLine(_ line: String) -> (name: String, params: [String: String], value: String)? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let head = String(line[line.startIndex..<colon])
        let value = String(line[line.index(after: colon)...])
        var parts = head.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        guard let name = parts.first, !name.isEmpty else { return nil }
        parts.removeFirst()
        var params: [String: String] = [:]
        for p in parts where !p.isEmpty {
            if let eq = p.firstIndex(of: "=") {
                let k = String(p[p.startIndex..<eq]).uppercased()
                var v = String(p[p.index(after: eq)...])
                if v.count >= 2, v.hasPrefix("\""), v.hasSuffix("\"") {
                    v = String(v.dropFirst().dropLast())
                }
                params[k] = v
            } else {
                params[p.uppercased()] = ""
            }
        }
        return (name.uppercased(), params, value)
    }

    static func buildDeadline(_ props: [String: (params: [String: String], value: String)],
                              raw: [String: String],
                              tz: TimeZone) -> Deadline? {
        // 已取消的事件不展示
        if let status = raw["STATUS"], status.uppercased() == "CANCELLED" { return nil }

        // 截止时间：Canvas 把 due 放在 DTSTART；DTEND 作为后备
        var due: Date?
        var allDay = false
        if let start = props["DTSTART"], let r = parseDate(start.value, params: start.params, defaultTZ: tz) {
            due = r.date
            allDay = r.isDateOnly
        } else if let end = props["DTEND"], let r = parseDate(end.value, params: end.params, defaultTZ: tz) {
            due = r.date
            allDay = r.isDateOnly
        }
        guard let rawDue = due else { return nil }

        // Canvas 的全天事件（VALUE=DATE）语义是「当天结束前截止」：
        // DTSTART 只是日期，DTEND 是排他的次日。若直接取当日 00:00，
        // 「明天 23:59 截止」会被提前成「今天 00:00」，进而被判成"今天"甚至"已过期"。
        var dueDate = rawDue
        if allDay {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = tz
            let dayStart = cal.startOfDay(for: rawDue)
            if let endOfDay = cal.date(byAdding: DateComponents(day: 1, second: -1), to: dayStart) {
                dueDate = endOfDay
            }
        }

        let summary = unescape(raw["SUMMARY"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let description = unescape(raw["DESCRIPTION"] ?? "")
        let categories = raw["CATEGORIES__MULTI"] ?? raw["CATEGORIES"]

        // 标题：没有 SUMMARY 就用描述首行，再不行跳过
        var title = summary
        if title.isEmpty {
            title = description.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        }
        guard !title.isEmpty else { return nil }

        let course = extractCourse(summary: summary, description: description, categories: categories)

        var urlString = raw["URL"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        if urlString?.isEmpty == true { urlString = nil }

        var uid = raw["UID"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if uid.isEmpty {
            uid = "\(title)|\(Int(dueDate.timeIntervalSince1970))"
        }

        return Deadline(uid: uid, title: title, course: course, due: dueDate, url: urlString, allDay: allDay)
    }

    static func parseDate(_ value: String, params: [String: String], defaultTZ: TimeZone) -> (date: Date, isDateOnly: Bool)? {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return nil }

        let isDateOnly = params["VALUE"]?.uppercased() == "DATE" || (v.count == 8 && !v.contains("T"))
        if isDateOnly {
            guard v.count >= 8 else { return nil }
            let y = Int(v.prefix(4)) ?? 0
            let m = Int(v.dropFirst(4).prefix(2)) ?? 0
            let d = Int(v.dropFirst(6).prefix(2)) ?? 0
            guard y > 1900, (1...12).contains(m), (1...31).contains(d) else { return nil }
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = defaultTZ
            var c = DateComponents()
            c.year = y; c.month = m; c.day = d
            guard let date = cal.date(from: c) else { return nil }
            return (date, true)
        }

        let isUTC = v.hasSuffix("Z") || v.hasSuffix("z")
        let core = isUTC ? String(v.dropLast()) : v
        guard core.count >= 15, let tIndex = core.firstIndex(of: "T") else { return nil }
        let datePart = String(core[core.startIndex..<tIndex])
        let timePart = String(core[core.index(after: tIndex)...])
        guard datePart.count == 8, timePart.count >= 6 else { return nil }

        let y = Int(datePart.prefix(4)) ?? 0
        let mo = Int(datePart.dropFirst(4).prefix(2)) ?? 0
        let d = Int(datePart.dropFirst(6).prefix(2)) ?? 0
        let h = Int(timePart.prefix(2)) ?? 0
        let mi = Int(timePart.dropFirst(2).prefix(2)) ?? 0
        let s = Int(timePart.dropFirst(4).prefix(2)) ?? 0
        guard y > 1900, (1...12).contains(mo), (1...31).contains(d),
              (0...23).contains(h), (0...59).contains(mi), (0...60).contains(s) else { return nil }

        var zone = defaultTZ
        if isUTC {
            zone = TimeZone(identifier: "UTC") ?? defaultTZ
        } else if let tzid = params["TZID"], let parsed = TimeZone(identifier: tzid) {
            zone = parsed
        }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        var c = DateComponents()
        c.year = y; c.month = mo; c.day = d
        c.hour = h; c.minute = mi; c.second = s
        guard let date = cal.date(from: c) else { return nil }
        return (date, false)
    }

    /// 反转义 RFC 5545 的 TEXT 转义序列。
    public static func unescape(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        var out = ""
        out.reserveCapacity(s.count)
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == "\\" {
                let n = s.index(after: i)
                if n < s.endIndex {
                    switch s[n] {
                    case "n", "N": out.append("\n")
                    case ",": out.append(",")
                    case ";": out.append(";")
                    case "\\": out.append("\\")
                    default: out.append(s[n])
                    }
                    i = s.index(after: n)
                    continue
                }
            }
            out.append(c)
            i = s.index(after: i)
        }
        return out
    }

    /// 尽力从事件里识别课程名。识别不到就返回 nil，UI 会归到「未分类」。
    public static func extractCourse(summary: String, description: String, categories: String?) -> String? {
        // 1) 描述里显式的 "Course: XXX"
        for line in description.split(separator: "\n") {
            var l = line.trimmingCharacters(in: .whitespaces)
            guard !l.isEmpty else { continue }
            let lower = l.lowercased()
            for prefix in ["course:", "course :", "class:", "課程:", "课程:", "科目:"] {
                if lower.hasPrefix(prefix) {
                    l = String(l.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                    l = l.trimmingCharacters(in: CharacterSet(charactersIn: "-–—: ·"))
                    if !l.isEmpty { return l }
                    break
                }
            }
        }
        // 2) CATEGORIES 第一个
        if let c = categories {
            let first = c.split(separator: ",").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            if !first.isEmpty { return first }
        }
        // 3) 标题尾部括号，如 "Essay 1 (ABC101)"
        if summary.hasSuffix(")"), let open = summary.range(of: "(", options: .backwards) {
            let inner = String(summary[summary.index(after: open.lowerBound)..<summary.index(before: summary.endIndex)])
                .trimmingCharacters(in: .whitespaces)
            if !inner.isEmpty, inner.count <= 40 { return inner }
        }
        return nil
    }
}

// MARK: - 展示辅助

public enum Display {
    /// 菜单栏用的极简倒计时："3d" / "5h" / "12m" / "now"
    public static func shortCountdown(to date: Date, now: Date = Date()) -> String {
        let interval = date.timeIntervalSince(now)
        if interval <= 0 { return "!!" }
        let minutes = Int(interval / 60)
        if minutes < 60 { return "\(max(1, minutes))m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        let days = hours / 24
        if days < 100 { return "\(days)d" }
        return "99+"
    }

    public static func fullDate(_ date: Date, allDay: Bool) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hans_CN")
        df.dateFormat = allDay ? "MM-dd" : "MM-dd HH:mm"
        return df.string(from: date)
    }

    /// 带星期，用于通知正文/悬浮提示，便于一眼核对是不是"明天"
    public static func fullDateLong(_ date: Date, allDay: Bool) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hans_CN")
        df.dateFormat = allDay ? "MM-dd EEE" : "MM-dd EEE HH:mm"
        return df.string(from: date)
    }

    public static func weekday(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hans_CN")
        df.dateFormat = "EEE"
        return df.string(from: date)
    }

    /// 按「自然日」判定紧急度，而不是「从现在起滚动 24 小时」。
    /// 旧实现用滚动窗口：今天 22:41 看明天 20:00 的作业（只差 21 小时）会被错判成"今天"。
    public static func urgency(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> Urgency {
        if date < now { return .overdue }
        // 正好 00:00 的截止（= 前一天 24:00）归属前一天，符合"今晚 12 点截止"的直觉，
        // 否则 12-01 00:00 会被算成"后天"，比实际松了整整一天。
        var target = date
        let t = calendar.dateComponents([.hour, .minute, .second], from: date)
        if t.hour == 0 && t.minute == 0 && t.second == 0 {
            target = calendar.date(byAdding: .second, value: -1, to: date) ?? date
        }
        let from = calendar.startOfDay(for: now)
        let to = calendar.startOfDay(for: target)
        let days = calendar.dateComponents([.day], from: from, to: to).day ?? 0
        switch days {
        case ..<0: return .overdue
        case 0: return .today
        case 1: return .tomorrow
        case 2, 3: return .soon
        case 4...7: return .week
        default: return .later
        }
    }
}

// MARK: - 时钟校准

/// 用服务器响应头里的 Date 反查本机时钟是否跑偏。
/// 只做「检测 + 提示」，不去改系统时间——改系统时间需要管理员权限，也不该由常驻程序偷偷做。
public enum Clock {

    /// 超过这个秒数才认为需要提示用户（HTTP Date 只精确到秒，留足余量）
    public static let warningThreshold: TimeInterval = 120

    private static let rfc1123: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return f
    }()

    /// 返回「本机 − 服务器」的秒数，正数表示本机快。取不到/解析失败返回 nil。
    public static func skew(serverDateHeader: String?, now: Date = Date()) -> TimeInterval? {
        guard let raw = serverDateHeader?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let server = rfc1123.date(from: raw) else { return nil }
        return now.timeIntervalSince(server).rounded()
    }

    public static func describe(_ skew: TimeInterval) -> String {
        let s = Int(abs(skew).rounded())
        let human: String
        if s >= 3600 { human = "\(s / 3600) 小时 \((s % 3600) / 60) 分钟" }
        else if s >= 60 { human = "\(s / 60) 分钟" }
        else { human = "\(s) 秒" }
        return "本机时间比服务器\(skew > 0 ? "快" : "慢") \(human)"
    }
}
