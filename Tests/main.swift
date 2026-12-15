import Foundation

// 极简断言框架：失败即退出非零，便于 build/test 脚本串起来

var passed = 0
var failed = 0

func check(_ condition: Bool, _ name: String, _ detail: String = "") {
    if condition {
        passed += 1
        print("  ok   \(name)")
    } else {
        failed += 1
        print("  FAIL \(name)\(detail.isEmpty ? "" : " — \(detail)")")
    }
}

func section(_ s: String) { print("\n[\(s)]") }

// MARK: - 加载样本

let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let candidates = [
    here.appendingPathComponent("sample-canvas.ics"),
    here.deletingLastPathComponent().appendingPathComponent("Tests/sample-canvas.ics"),
    URL(fileURLWithPath: "Tests/sample-canvas.ics"),
]
guard let sampleURL = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
      let raw = try? String(contentsOf: sampleURL, encoding: .utf8) else {
    print("找不到 sample-canvas.ics")
    exit(2)
}

let hk = TimeZone(identifier: "Asia/Hong_Kong")!
let events = ICSParser.parse(raw, defaultTimeZone: hk)

// MARK: - 基础解析

section("基础解析")
// 样本含 9 个 VEVENT：去掉 1 个 CANCELLED、1 个无日期、1 个重复 UID → 应剩 6 条
check(events.count == 6, "事件数量为 6（跳过取消/无日期/重复）", "实际 \(events.count)")

let byTitle = Dictionary(grouping: events, by: { $0.title })
check(byTitle["Essay 1"]?.count == 1, "同一 UID 去重后 Essay 1 只有 1 条")
check(byTitle.keys.contains { $0.contains("Cancelled") } == false, "STATUS:CANCELLED 的事件被跳过")
check(byTitle.keys.contains { $0.contains("No Date") } == false, "缺少 DTSTART 的事件被跳过")

// MARK: - 时间解析

section("时间解析")
let essay = events.first { $0.title == "Essay 1" }
if let essay {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = hk
    let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: essay.due)
    check(c.year == 2026 && c.month == 11 && c.day == 24, "TZID 时间解析为 2026-11-24", "\(c)")
    check(c.hour == 23 && c.minute == 59, "TZID 时间解析为 23:59", "\(c.hour ?? -1):\(c.minute ?? -1)")
    check(essay.allDay == false, "非全天事件标记正确")
    check(essay.url == "https://canvas.cityu.edu.hk/courses/1234/assignments/5678", "URL 完整保留（含冒号与斜杠）")
}

// UTC 时间应换算成同一时刻
let lab = events.first { $0.title == "Lab Report 3" }
if let lab {
    var utcCal = Calendar(identifier: .gregorian)
    utcCal.timeZone = TimeZone(identifier: "UTC")!
    let uc = utcCal.dateComponents([.hour, .minute], from: lab.due)
    check(uc.hour == 15 && uc.minute == 59, "UTC 的 15:59Z 解析正确", "\(uc)")
    var hkCal = Calendar(identifier: .gregorian)
    hkCal.timeZone = hk
    let hc = hkCal.dateComponents([.hour, .minute], from: lab.due)
    check(hc.hour == 23 && hc.minute == 59, "同一时刻换算到 HKT 为 23:59", "\(hc)")
}

let proposal = events.first { $0.title == "Project Proposal" }
if let proposal {
    check(proposal.allDay == true, "VALUE=DATE 识别为全天")
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = hk
    let c = cal.dateComponents([.day, .hour, .minute], from: proposal.due)
    // Canvas 全天事件 = 当天结束前截止，DTEND 是排他的次日
    check(c.day == 27 && c.hour == 23 && c.minute == 59, "全天事件截止在当日 23:59（不是 00:00）", "\(c)")
}

// MARK: - 文本处理

section("文本处理")
let quiz = events.first { $0.title.contains("Midterm Quiz") }
if let quiz {
    check(quiz.title.contains("weeks 1, 2, and 3"), "转义逗号 \\, 被还原", quiz.title)
    check(quiz.title.contains("multiple physical lines"), "折行被正确拼接", quiz.title)
    check(!quiz.title.contains("\\n"), "标题里没有残留转义符")
}

let reading = events.first { $0.title == "Reading Response" }
check(reading != nil, "无课程信息的事件仍能解析")
check(reading?.url == nil, "无 URL 时 url 为 nil")

// MARK: - 课程识别

section("课程识别")
check(essay?.course == "ABC101 (L01)", "从描述 Course: 提取课程", essay?.course ?? "nil")
check(quiz?.course == "CS2300", "从描述提取第二门课程", quiz?.course ?? "nil")
let presentation = events.first { $0.title.contains("Group Presentation") }
check(presentation?.course == "GE2402", "从标题括号提取课程", presentation?.course ?? "nil")
check(reading?.course == nil, "无课程信息时 course 为 nil")
check(presentation?.title == "Group Presentation (GE2402)", "标题保留原文，不被裁剪")

// MARK: - 展示辅助

section("展示辅助")
let now = Date()
check(Display.shortCountdown(to: now.addingTimeInterval(45 * 60), now: now) == "45m", "45 分钟 → 45m")
check(Display.shortCountdown(to: now.addingTimeInterval(5 * 3600), now: now) == "5h", "5 小时 → 5h")
check(Display.shortCountdown(to: now.addingTimeInterval(3 * 86400), now: now) == "3d", "3 天 → 3d")
check(Display.shortCountdown(to: now.addingTimeInterval(-60), now: now) == "!!", "已过期 → !!")

// 用固定时刻做基准：旧用例直接把 Date() 加小时数，跑测试的钟点会改变结果，无法锁定回归。
var rcal = Calendar(identifier: .gregorian)
rcal.timeZone = hk
func at(_ mo: Int, _ d: Int, _ h: Int, _ m: Int) -> Date {
    var c = DateComponents()
    c.year = 2026; c.month = mo; c.day = d; c.hour = h; c.minute = m
    return rcal.date(from: c)!
}
let ref = at(11, 29, 22, 41)   // 周日 22:41

section("紧急度（按自然日，不是滚动 24 小时）")
check(Display.urgency(for: at(11, 29, 22, 0), now: ref, calendar: rcal) == .overdue, "今晚 22:00 已过 → 过期")
check(Display.urgency(for: at(11, 29, 23, 59), now: ref, calendar: rcal) == .today, "今晚 23:59 → 今天")
check(Display.urgency(for: at(11, 30, 0, 0), now: ref, calendar: rcal) == .today, "11-30 00:00（= 今晚 12 点）→ 今天")
check(Display.urgency(for: at(11, 30, 20, 0), now: ref, calendar: rcal) == .tomorrow, "明天 20:00（仅 21 小时）→ 明天", "旧实现判成今天")
check(Display.urgency(for: at(11, 30, 23, 59), now: ref, calendar: rcal) == .tomorrow, "明天 23:59 → 明天")
check(Display.urgency(for: at(12, 1, 0, 0), now: ref, calendar: rcal) == .tomorrow, "12-01 00:00（即 11-30 24:00）→ 明天")
check(Display.urgency(for: at(12, 1, 9, 0), now: ref, calendar: rcal) == .soon, "后天 → 3 天内")
check(Display.urgency(for: at(12, 4, 9, 0), now: ref, calendar: rcal) == .week, "5 天后 → 7 天内")
check(Display.urgency(for: at(12, 10, 9, 0), now: ref, calendar: rcal) == .later, "11 天后 → 以后")

section("回归：明天截止被显示成今天")
func allDayEvent(_ date: String) -> [Deadline] {
    ICSParser.parse("""
    BEGIN:VCALENDAR
    BEGIN:VEVENT
    DTSTART;VALUE=DATE:\(date)
    DTEND;VALUE=DATE:\(date.prefix(6))\(String(format: "%02d", (Int(date.suffix(2)) ?? 1) + 1))
    SUMMARY:全天作业
    UID:reg-\(date)
    END:VEVENT
    END:VCALENDAR
    """, defaultTimeZone: hk)
}
if let d = allDayEvent("20261130").first {
    check(Display.urgency(for: d.due, now: ref, calendar: rcal) == .tomorrow,
          "11-30 全天作业，在 11-29 晚 → 明天", Display.urgency(for: d.due, now: ref, calendar: rcal).label)
}
if let d = allDayEvent("20261129").first {
    check(Display.urgency(for: d.due, now: ref, calendar: rcal) == .today,
          "11-29 全天作业，当天 22:41 → 今天（不是已过期）", Display.urgency(for: d.due, now: ref, calendar: rcal).label)
}
if let d = allDayEvent("20261128").first {
    check(Display.urgency(for: d.due, now: ref, calendar: rcal) == .overdue, "11-28 全天作业 → 已过期")
}

section("时钟校准")
check(Clock.skew(serverDateHeader: "Sun, 29 Nov 2026 14:41:00 GMT", now: ref) == 0, "与服务器一致 → 0 秒")
check(Clock.skew(serverDateHeader: "Sun, 29 Nov 2026 14:11:00 GMT", now: ref) == 1800, "本机快 30 分钟 → +1800")
check(Clock.skew(serverDateHeader: "Sun, 29 Nov 2026 15:41:00 GMT", now: ref) == -3600, "本机慢 1 小时 → -3600")
check(Clock.skew(serverDateHeader: nil, now: ref) == nil, "没有 Date 头 → nil")
check(Clock.skew(serverDateHeader: "not a date", now: ref) == nil, "解析不了 → nil")
check(Clock.describe(1800).contains("快 30 分钟"), "偏差描述可读", Clock.describe(1800))

// MARK: - 容错

section("容错")
check(ICSParser.parse("", defaultTimeZone: hk).isEmpty, "空文本返回空数组")
check(ICSParser.parse("BEGIN:VCALENDAR\nEND:VCALENDAR", defaultTimeZone: hk).isEmpty, "无事件返回空数组")
check(ICSParser.parse("完全不是 iCalendar 的乱码", defaultTimeZone: hk).isEmpty, "乱码不崩溃")
check(ICSParser.parse("BEGIN:VEVENT\r\nDTSTART;TZID=Asia/Hong_Kong:20261201T120000\r\nSUMMARY:CRLF Test\r\nUID:x\r\nEND:VEVENT",
                      defaultTimeZone: hk).count == 1, "CRLF 换行可解析")

// MARK: - 汇总

print("\n—" + String(repeating: "-", count: 40))
print("通过 \(passed) 项，失败 \(failed) 项")
if failed > 0 { exit(1) }
