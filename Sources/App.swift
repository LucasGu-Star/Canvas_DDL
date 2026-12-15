import AppKit
import Foundation
import ServiceManagement
import UserNotifications

// MARK: - 路径与日志

let supportDir = FileManager.default
    .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Canvas_DDL", isDirectory: true)
let logURL = supportDir.appendingPathComponent("log.txt")
let configURL = supportDir.appendingPathComponent("config.json")
let stateURL = supportDir.appendingPathComponent("state.json")

private let logQueue = DispatchQueue(label: "local.canvas.ddl.log")
private let logFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "MM-dd HH:mm:ss"
    return f
}()

func log(_ message: String) {
    let line = "[\(logFormatter.string(from: Date()))] \(message)\n"
    logQueue.async {
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        if let data = line.data(using: .utf8) {
            if let handle = try? FileHandle(forWritingTo: logURL) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: logURL)
            }
        }
        if let size = try? FileManager.default.attributesOfItem(atPath: logURL.path)[.size] as? Int,
           size > 256 * 1024,
           let content = try? String(contentsOf: logURL, encoding: .utf8) {
            let half = String(content.suffix(content.count / 2))
            try? half.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - 配置（不含任何机密）

struct Config: Codable {
    var digestHour: Int = 9
    var digestMinute: Int = 0
    var lookaheadDays: Int = 14
    var leadMinutes: [Int] = [1440, 120, 30]
    var sourceFile: String? = nil

    static func load() -> Config {
        guard let data = try? Data(contentsOf: configURL),
              let c = try? JSONDecoder().decode(Config.self, from: data) else { return Config() }
        return c
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        if let data = try? enc.encode(self) {
            try? data.write(to: configURL, options: .atomic)
        }
    }
}

enum Cfg {
    static var current: Config = Config.load()
}

// MARK: - 本地状态

struct AppState: Codable {
    var submitted: Set<String> = []
    var notified: Set<String> = []
    var lastSync: Date? = nil
    var lastDigestDay: String? = nil
    /// 已导入到系统「提醒事项」的条目：Canvas_DDL uid → EKReminder identifier（用于重复导入时更新而不是新建）
    var reminderIDs: [String: String]? = nil
    /// 是否已经自动弹出过首次使用引导（设置窗口 + 新手教程）
    var didShowOnboarding: Bool? = nil

    static func load() -> AppState {
        guard let data = try? Data(contentsOf: stateURL),
              let s = try? JSONDecoder().decode(AppState.self, from: data) else { return AppState() }
        return s
    }

    func save() {
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }
}

var state = AppState.load()

// MARK: - 钥匙串：只存订阅链接（只读凭据）

enum Vault {
    private static let service = "local.canvas.ddl.ics"
    private static let legacyService = "local.cityu.ddl.ics"
    private static let account = "calendarFeedURL"
    private static var cache: String??
    private static var didLoad = false
    private static var loading = false
    private static var waiters: [(String?) -> Void] = []
    private static var watchdogArmed = false

    static func load(_ done: @escaping (String?) -> Void) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { load(done) }
            return
        }
        // 首次读取若卡在系统授权弹窗，菜单会一直显示 "…"。6 秒后留一条线索，便于排查。
        if !watchdogArmed {
            watchdogArmed = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                if !didLoad {
                    log("钥匙串读取超时：若屏幕上有授权弹窗，请点「始终允许」"
                        + "（每次重新编译签名都会重问一次）")
                }
            }
        }
        if didLoad, let c = cache {
            done(c)
            return
        }
        if loading {
            waiters.append(done)
            return
        }
        loading = true
        waiters.append(done)
        DispatchQueue.global(qos: .userInitiated).async {
            let v = readRaw()
            DispatchQueue.main.async {
                loading = false
                didLoad = true
                cache = v
                let ws = waiters
                waiters = []
                ws.forEach { $0(v) }
            }
        }
    }

    static var cached: String? {
        if let c = cache { return c }
        return nil
    }

    private static func readRaw() -> String? {
        if let current = readSecret(service: service) { return current }
        // 改名前的旧钥匙串项（CityUDDL）读出来并迁移到新服务名
        guard let legacy = readSecret(service: legacyService) else { return nil }
        save(legacy)
        log("钥匙串：已从旧版 CityUDDL 迁移订阅链接")
        return legacy
    }

    private static func readSecret(service: String) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ url: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let data = url.data(using: .utf8) else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = "Canvas_DDL · Canvas 日历订阅"
        SecItemAdd(add as CFDictionary, nil)
        cache = url
        didLoad = true
    }

    static func clear() {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(q as CFDictionary)
        cache = String?.none
        didLoad = true
    }
}

// MARK: - 订阅地址规范化

enum Source {
    static func normalize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.replacingOccurrences(of: "\n", with: "")
        s = s.replacingOccurrences(of: "\r", with: "")
        s = s.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        let lower = s.lowercased()
        if lower.hasPrefix("webcal://") {
            s = "https://" + s.dropFirst("webcal://".count)
        } else if lower.hasPrefix("webcals://") {
            s = "https://" + s.dropFirst("webcals://".count)
        } else if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            log("订阅链接格式不合适：缺少 http/https 前缀")
            return nil
        }
        return s
    }

    static func readableHost(_ s: String) -> String {
        URL(string: s)?.host ?? "—"
    }
}

// MARK: - 菜单文案

func menuItemTitle(_ d: Deadline, now: Date) -> String {
    let u = Display.urgency(for: d.due, now: now)
    let when = Display.fullDate(d.due, allDay: d.allDay)
    var title = d.title
    if title.count > 32 { title = String(title.prefix(31)) + "…" }
    // 今天/明天/已过期 直接写进文字：只看颜色圆点太容易看错一天
    let tag: String
    switch u {
    case .overdue: tag = "已过期 "
    case .today: tag = "今天 "
    case .tomorrow: tag = "明天 "
    default: tag = ""
    }
    return "\(u.dot) \(tag)\(when)  \(title)"
}

func summarize(_ d: Deadline) -> String {
    var parts: [String] = []
    if let c = d.course { parts.append(c) }
    parts.append(Display.fullDateLong(d.due, allDay: d.allDay) + (d.allDay ? "（全天）" : ""))
    if let url = d.url, let host = URL(string: url)?.host {
        parts.append(host)
    }
    return parts.joined(separator: " · ")
}

// MARK: - AppDelegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    static let refreshInterval: TimeInterval = 30 * 60
    static let tickInterval: TimeInterval = 30

    var statusItem: NSStatusItem!
    var settingsWindow: NSWindow?
    var timer: Timer?
    var deadlines: [Deadline] = []
    /// 仅来自 Canvas 订阅的事件；本地手动任务单独存，合并后放进 deadlines
    var canvasDeadlines: [Deadline] = []
    var localTasks: [LocalTask] = []
    var addTaskWindow: NSWindow?
    var taskTitleField: NSTextField!
    var taskCourseBox: NSComboBox!
    var taskDatePicker: NSDatePicker!
    var taskErrorLabel: NSTextField!
    var isRefreshing = false
    var lastError: String?
    var configured = false
    /// 本机与 Canvas 服务器的时间差（秒，正=本机快）。取不到为 nil。
    var clockSkew: TimeInterval?

    var urlField: NSSecureTextField!
    var fileLabel: NSTextField!
    var hourPopup: NSPopUpButton!
    var minutePopup: NSPopUpButton!
    var lead24: NSButton!
    var lead2h: NSButton!
    var lead30m: NSButton!
    var lookaheadPopup: NSPopUpButton!
    var loginCheckbox: NSButton!
    var statusLabel: NSTextField!

    /// 系统通知通道是否可用。ad-hoc 签名的本地构建常被 usernoted 拒绝，此时自动降级。
    var notificationsUsable = true

    // MARK: 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "…"
        statusItem.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

        // 菜单栏图标：日历（模板图，系统按浅色/深色菜单栏自动着色）；缺失则只显示文字
        if let icon = Bundle.main.image(forResource: "MenuBarIcon") {
            icon.size = NSSize(width: 18, height: 18)
            icon.isTemplate = true
            statusItem.button?.image = icon
            statusItem.button?.imagePosition = .imageLeading
            log("菜单栏图标: 已加载 18pt 日历模板图")
        } else {
            log("菜单栏图标: 资源缺失，仅显示倒计时文字")
        }

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu

        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            log("通知授权: granted=\(granted)\(error.map { " error=\($0.localizedDescription)" } ?? "")")
            if !granted {
                Task { @MainActor in
                    self.notificationsUsable = false
                    log("系统通知不可用（本地签名限制）→ 改用 osascript 通知通道")
                }
            }
        }

        log("Canvas_DDL 启动 v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")")
        log("数据目录: \(supportDir.path)")

        // 本地任务：读取 tasks.json（没有则保持空清单）
        loadLocalTasks()
        rebuildDeadlines()

        if ProcessInfo.processInfo.environment["CANVAS_DDL_SELFTEST_TASK"] == "1" {
            // 无界面验证「添加任务」链路（放在钥匙串之前，避免被授权弹窗卡住）
            openAddTask()
            taskTitleField.stringValue = "自检·手动添加任务"
            taskCourseBox.stringValue = "TEST101"
            taskDatePicker.dateValue = Date().addingTimeInterval(2 * 86400)
            saveNewTask(self)
            addTaskWindow?.orderOut(nil)
            log("自检｜添加任务后本地任务数=\(self.localTasks.count)｜总条目=\(self.deadlines.count)")
        }

        Vault.load { saved in
            Task { @MainActor in
                self.configured = (saved != nil) || (Cfg.current.sourceFile != nil)
                log("订阅链接: \(self.configured ? "已配置" : "未配置")")
                self.startTicker()
                await self.refresh(reason: "启动")
                // 首次启动：自动打开设置窗口，顶部是新手引导（如何找到 Canvas 日历订阅链接）
                if state.didShowOnboarding != true {
                    state.didShowOnboarding = true
                    state.save()
                    log("首次启动：弹出设置与新手引导")
                    self.openSettings()
                }
                if ProcessInfo.processInfo.environment["CANVAS_DDL_SELFTEST_SETTINGS"] == "1" {
                    self.openSettings()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        self.snapshotSettings(to: "/tmp/canvas_ddl-settings-doc.png")
                    }
                }
                if ProcessInfo.processInfo.environment["CANVAS_DDL_SELFTEST"] == "1" {
                    self.selfTestMenuDump()
                }
                if ProcessInfo.processInfo.environment["CANVAS_DDL_SELFTEST_REMINDERS"] == "1" {
                    // 自检：走一遍导入流程（会弹系统授权提示，并真实写入提醒事项）
                    self.exportToReminders()
                }
                let flag = supportDir.appendingPathComponent("selftest-reminders.flag")
                if FileManager.default.fileExists(atPath: flag.path) {
                    try? FileManager.default.removeItem(at: flag)
                    self.exportToReminders()
                }
                let completeFlag = supportDir.appendingPathComponent("selftest-complete.flag")
                if let uid = try? String(contentsOf: completeFlag, encoding: .utf8)
                    .trimmingCharacters(in: .whitespacesAndNewlines), !uid.isEmpty {
                    try? FileManager.default.removeItem(at: completeFlag)
                    self.completeDeadline(uid: uid)
                }
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(handleWake),
            name: NSWorkspace.didWakeNotification, object: nil)

        log("就绪")
    }

    func applicationWillTerminate(_ notification: Notification) {
        state.save()
        Cfg.current.save()
    }

    @objc func handleWake() {
        log("系统唤醒：补同步")
        Task { await refresh(reason: "唤醒") }
    }

    func startTicker() {
        timer?.invalidate()
        let t = Timer(timeInterval: Self.tickInterval, repeats: true) { _ in
            Task { @MainActor in self.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        updateStatusTitle()
    }

    func tick() {
        let now = Date()
        updateStatusTitle()
        checkDeadlineReminders(now: now)
        checkDigest(now: now)
        if let last = state.lastSync, now.timeIntervalSince(last) < Self.refreshInterval { return }
        if isRefreshing { return }
        Task { await refresh(reason: "定时") }
    }

    func updateStatusTitle() {
        guard let button = statusItem.button else { return }
        if !configured && deadlines.isEmpty {
            button.title = "设置"
            return
        }
        let now = Date()
        let upcoming = deadlines
            .filter { !state.submitted.contains($0.uid) && $0.due > now }
            .sorted { $0.due < $1.due }
        if let nearest = upcoming.first {
            button.title = Display.shortCountdown(to: nearest.due, now: now)
        } else if lastError != nil {
            button.title = "⚠︎"
        } else {
            button.title = "✓"
        }
    }

    // MARK: 同步

    func refresh(reason: String) async {
        if isRefreshing { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            updateStatusTitle()
        }
        log("刷新（\(reason)）")

        let text: String
        if let file = Cfg.current.sourceFile, FileManager.default.fileExists(atPath: file) {
            do {
                text = try String(contentsOfFile: file, encoding: .utf8)
                log("从本地文件读取")
            } catch {
                lastError = "读取本地文件失败"
                log("读取本地文件失败: \(error.localizedDescription)")
                return
            }
        } else {
            let feed: String? = await withCheckedContinuation { cont in
                Vault.load { cont.resume(returning: $0) }
            }
            guard let raw = feed,
                  let normalized = Source.normalize(raw),
                  let url = URL(string: normalized) else {
                configured = false
                lastError = "未配置订阅链接"
                log("刷新中止：未配置订阅链接")
                return
            }
            configured = true
            do {
                var req = URLRequest(url: url)
                req.timeoutInterval = 30
                // 只读 GET：本程序永远不会向 Canvas 发出写请求
                req.httpMethod = "GET"
                req.setValue("Canvas_DDL/1.0", forHTTPHeaderField: "User-Agent")
                req.cachePolicy = .reloadIgnoringLocalCacheData
                let (data, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? -1

                // 顺手校准时钟：拿服务器 Date 头反查本机是否跑偏，偏差大就提示
                let header = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Date")
                clockSkew = Clock.skew(serverDateHeader: header)
                if let s = clockSkew, abs(s) >= 60 {
                    log("时钟偏差：\(Clock.describe(s))")
                }
                guard code == 200 else {
                    lastError = "Canvas 返回 HTTP \(code)"
                    log("刷新失败：HTTP \(code)（订阅链接可能已被重置）")
                    return
                }
                guard let s = String(data: data, encoding: .utf8),
                      s.uppercased().contains("BEGIN:VCALENDAR") else {
                    lastError = "返回内容不是 iCalendar"
                    log("刷新失败：响应不是 iCalendar（链接可能填错）")
                    return
                }
                text = s
                log("下载成功 \(data.count) 字节")
            } catch {
                lastError = error.localizedDescription
                log("刷新失败：\(error.localizedDescription)")
                return
            }
        }

        let parsed = ICSParser.parse(text, defaultTimeZone: .current)
        if parsed.isEmpty {
            lastError = "解析到 0 条事件"
            log("刷新失败：解析到 0 条事件")
            canvasDeadlines = []
            rebuildDeadlines()
            return
        }
        canvasDeadlines = parsed
        rebuildDeadlines()
        // 只保留仍存在的作业的提醒/提交记录，避免半年后 key 越积越多
        let liveUIDs = Set(deadlines.map(\.uid))
        state.notified = state.notified.filter { key in
            guard let uid = key.split(separator: "|").first.map(String.init) else { return false }
            return liveUIDs.contains(uid) || key.hasPrefix("digest")
        }
        state.submitted = state.submitted.filter { liveUIDs.contains($0) }
        state.lastSync = Date()
        state.save()
        lastError = nil
        log("刷新完成：\(deadlines.count) 条事件")
        checkDeadlineReminders(now: Date())
        checkDigest(now: Date())
    }

    // MARK: 提醒

    func visibleUpcoming(now: Date) -> [Deadline] {
        let horizon = now.addingTimeInterval(Double(Cfg.current.lookaheadDays) * 86400)
        return deadlines.filter { d in
            guard d.due > now, d.due <= horizon else { return false }
            return !state.submitted.contains(d.uid)
        }
    }

    func checkDeadlineReminders(now: Date) {
        guard !deadlines.isEmpty else { return }
        for d in deadlines {
            let remaining = d.due.timeIntervalSince(now)
            guard remaining > 0, !state.submitted.contains(d.uid) else { continue }
            let dot = Display.urgency(for: d.due, now: now).dot
            for lead in Cfg.current.leadMinutes {
                let leadSeconds = Double(lead) * 60
                guard remaining <= leadSeconds, remaining > leadSeconds - 300 else { continue }
                let key = "\(d.uid)|\(lead)"
                if state.notified.contains(key) { continue }
                state.notified.insert(key)
                state.save()
                let human: String
                if lead >= 1440 { human = "\(lead / 1440) 天" }
                else if lead >= 60 { human = "\(lead / 60) 小时" }
                else { human = "\(lead) 分钟" }
                notify(title: "\(dot) \(d.title) 还有 \(human)",
                       body: [d.course, Display.fullDateLong(d.due, allDay: d.allDay)]
                        .compactMap { $0 }.joined(separator: " · "))
                log("提醒（提前 \(lead) 分钟，\(dot)）：\(d.title)")
            }
        }
    }

    func checkDigest(now: Date) {
        guard !deadlines.isEmpty else { return }
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        guard let hour = comps.hour, let minute = comps.minute,
              let year = comps.year, let month = comps.month, let day = comps.day else { return }
        let target = Cfg.current.digestHour * 60 + Cfg.current.digestMinute
        let current = hour * 60 + minute
        guard current >= target, current < target + 5 else { return }

        let dayKey = String(format: "%04d-%02d-%02d", year, month, day)
        if state.lastDigestDay == dayKey { return }
        state.lastDigestDay = dayKey
        state.save()

        let tomorrow = cal.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86400)
        let due = deadlines.filter { d in
            guard !state.submitted.contains(d.uid), d.due > now else { return false }
            return cal.isDate(d.due, inSameDayAs: now) || cal.isDate(d.due, inSameDayAs: tomorrow)
        }
        guard !due.isEmpty else {
            log("每日汇总：今明两天没有截止项，静默跳过")
            return
        }
        let lines = due.prefix(6).map { d -> String in
            let t = Display.fullDateLong(d.due, allDay: d.allDay)
            let c = d.course.map { " · " + $0 } ?? ""
            return "· \(d.title)（\(t)\(c)）"
        }
        notify(title: "今明 \(due.count) 项待交", body: lines.joined(separator: "\n"))
        log("每日汇总已发送：\(due.count) 项")
    }

    func notify(title: String, body: String) {
        guard notificationsUsable else {
            notifyViaScript(title: title, body: body)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { error in
            if let error {
                log("系统通知失败（\(error.localizedDescription)）→ 转 osascript")
                Task { @MainActor in
                    self.notificationsUsable = false
                    self.notifyViaScript(title: title, body: body)
                }
            }
        }
    }

    /// 降级通道：osascript display notification。
    /// 文本走 argv 传入而不是拼进脚本字符串，避免引号注入。
    func notifyViaScript(title: String, body: String) {
        let script = """
        on run argv
            display notification (item 2 of argv) with title (item 1 of argv) sound name "Ping"
        end run
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script, title, body]
        let pipe = Pipe()
        p.standardError = pipe
        do {
            try p.run()
            p.waitUntilExit()
            if p.terminationStatus == 0 {
                log("通知已通过 osascript 发送：\(title)")
            } else {
                let msg = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                log("osascript 通知失败 status=\(p.terminationStatus) \(msg.prefix(120))")
            }
        } catch {
            log("osascript 启动失败: \(error.localizedDescription)")
        }
    }

    // MARK: 菜单

    func infoItem(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    func actionItem(_ title: String, _ sel: Selector, _ key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        i.isEnabled = true
        return i
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let now = Date()

        if !configured && deadlines.isEmpty {
            menu.addItem(infoItem("尚未配置 Canvas 日历订阅"))
            menu.addItem(actionItem("打开设置…", #selector(openSettings), ","))
            menu.addItem(actionItem("添加任务…", #selector(openAddTask)))
            menu.addItem(.separator())
            menu.addItem(actionItem("退出", #selector(quit), "q"))
            return
        }

        let upcoming = visibleUpcoming(now: now)
        let submittedUpcoming = deadlines.filter { state.submitted.contains($0.uid) && $0.due > now }

        if let first = upcoming.first {
            let remain = first.due.timeIntervalSince(now)
            let days = Int(remain / 86400)
            let hours = Int(remain.truncatingRemainder(dividingBy: 86400) / 3600)
            var name = first.title
            if name.count > 22 { name = String(name.prefix(21)) + "…" }
            menu.addItem(infoItem(days > 0
                ? "最近：\(name) · \(days) 天 \(hours) 小时后"
                : "最近：\(name) · \(max(1, hours)) 小时后"))
        } else {
            menu.addItem(infoItem(latestStatusTitle()))
        }
        menu.addItem(.separator())

        if upcoming.isEmpty {
            menu.addItem(infoItem("显示范围内没有未提交的 DDL"))
        } else {
            // 直接平铺按截止时间排序，不按课程折叠
            addDeadlineItems(upcoming.sorted { $0.due < $1.due }, to: menu, now: now)
        }

        let overdue = deadlines.filter { d in
            !state.submitted.contains(d.uid) && d.due <= now && now.timeIntervalSince(d.due) < 3 * 86400
        }
        if !overdue.isEmpty {
            let sub = NSMenu()
            sub.autoenablesItems = false
            addDeadlineItems(overdue, to: sub, now: now)
            let item = NSMenuItem(title: "已过期  (\(overdue.count))", action: nil, keyEquivalent: "")
            item.submenu = sub
            menu.addItem(item)
        }

        if !submittedUpcoming.isEmpty {
            let sub = NSMenu()
            sub.autoenablesItems = false
            for d in submittedUpcoming.sorted(by: { $0.due < $1.due }) {
                let item = NSMenuItem(title: "↩︎ \(Display.fullDate(d.due, allDay: d.allDay))  \(d.title)",
                                      action: #selector(unmarkSubmitted(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = d.uid
                sub.addItem(item)
            }
            let item = NSMenuItem(title: "已提交  (\(submittedUpcoming.count))", action: nil, keyEquivalent: "")
            item.submenu = sub
            menu.addItem(item)
        }

        menu.addItem(.separator())
        if let s = clockSkew, abs(s) > Clock.warningThreshold {
            menu.addItem(infoItem("⚠︎ \(Clock.describe(s))"))
            menu.addItem(actionItem("去校准系统时间…", #selector(openTimeSettings)))
        }
        menu.addItem(infoItem(latestStatusTitle()))
        menu.addItem(actionItem("添加任务…", #selector(openAddTask), "n"))
        menu.addItem(actionItem("导入到提醒事项…", #selector(exportToReminders), "e"))
        menu.addItem(actionItem("立即刷新", #selector(manualRefresh), "r"))
        menu.addItem(actionItem("设置…", #selector(openSettings), ","))
        menu.addItem(actionItem("发送测试通知", #selector(testNotification)))
        menu.addItem(actionItem("打开日志", #selector(openLog)))
        menu.addItem(.separator())
        menu.addItem(actionItem("退出", #selector(quit), "q"))
    }

    func latestStatusTitle() -> String {
        var parts: [String] = []
        if let last = state.lastSync {
            parts.append("上次同步 \(Display.fullDate(last, allDay: false))")
        } else {
            parts.append("尚未同步")
        }
        if let err = lastError { parts.append("错误：\(err)") }
        parts.append("共 \(deadlines.count) 条")
        return parts.joined(separator: " · ")
    }

    func addDeadlineItems(_ items: [Deadline], to menu: NSMenu, now: Date) {
        for d in items {
            let item = NSMenuItem(title: menuItemTitle(d, now: now),
                                  action: #selector(openDeadline(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = d.uid
            item.toolTip = summarize(d)

            let sub = NSMenu()
            sub.autoenablesItems = false
            if d.url != nil {
                let open = NSMenuItem(title: "在 Canvas 打开", action: #selector(openDeadline(_:)), keyEquivalent: "")
                open.target = self
                open.representedObject = d.uid
                sub.addItem(open)
            }
            let mark = NSMenuItem(title: "标记为已提交（仅本机）", action: #selector(markSubmitted(_:)), keyEquivalent: "")
            mark.target = self
            mark.representedObject = d.uid
            sub.addItem(mark)
            let copy = NSMenuItem(title: "复制标题", action: #selector(copyTitle(_:)), keyEquivalent: "")
            copy.target = self
            copy.representedObject = d.uid
            sub.addItem(copy)
            if isLocalTask(d.uid) {
                let del = NSMenuItem(title: "删除任务", action: #selector(deleteLocalTask(_:)), keyEquivalent: "")
                del.target = self
                del.representedObject = d.uid
                sub.addItem(del)
            }
            if d.url != nil {
                let copyURL = NSMenuItem(title: "复制链接", action: #selector(copyURL(_:)), keyEquivalent: "")
                copyURL.target = self
                copyURL.representedObject = d.uid
                sub.addItem(copyURL)
            }
            item.submenu = sub
            menu.addItem(item)
        }
    }

    func deadline(for uid: String) -> Deadline? {
        deadlines.first { $0.uid == uid }
    }

    /// 自检：不弹菜单也构建一遍，把结构写进日志，便于无 GUI 交互时验证
    func selfTestMenuDump() {
        let probe = NSMenu()
        menuNeedsUpdate(probe)
        log("自检｜菜单栏标题=\(statusItem.button?.title ?? "nil")｜顶层 \(probe.items.count) 项")
        for item in probe.items {
            if let sub = item.submenu {
                log("   ├ \(item.title) ▸")
                for s in sub.items {
                    log("   │   · \(s.title)")
                }
            } else if item.isSeparatorItem {
                log("   ├ —")
            } else {
                log("   ├ \(item.title)")
            }
        }
        notify(title: "Canvas_DDL 自检", body: "通知通道测试")
    }

    // MARK: 菜单动作

    @objc func openDeadline(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String, let d = deadline(for: uid) else { return }
        if let s = d.url, let url = URL(string: s) {
            NSWorkspace.shared.open(url)
            log("打开：\(d.title)")
        } else {
            log("\(d.title) 没有可用链接")
        }
    }

    @objc func markSubmitted(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String else { return }
        completeDeadline(uid: uid)
    }

    /// 标记完成（仅本机）并同步清理提醒事项里由本程序导入的条目，随后弹窗告知
    func completeDeadline(uid: String) {
        state.submitted.insert(uid)
        state.save()
        if let d = deadline(for: uid) { log("标记已提交（本地）：\(d.title)") }
        updateStatusTitle()
        Task { @MainActor in
            let outcome = await self.removeOwnedReminder(for: uid)
            self.showCompletionAlert(for: uid, outcome: outcome)
        }
    }

    @objc func unmarkSubmitted(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String else { return }
        state.submitted.remove(uid)
        state.save()
        updateStatusTitle()
    }

    @objc func copyTitle(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String, let d = deadline(for: uid) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(d.title, forType: .string)
    }

    @objc func copyURL(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String,
              let d = deadline(for: uid), let s = d.url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    @objc func manualRefresh() {
        Task { await refresh(reason: "手动") }
    }

    @objc func openTimeSettings() {
        let pane = "x-apple.systempreferences:com.apple.Date-Time-Settings.extension"
        if let url = URL(string: pane), NSWorkspace.shared.open(url) { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }

    @objc func testNotification() {
        notify(title: "测试通知", body: "能看到这条说明通知链路是通的。")
    }

    @objc func openLog() {
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: logURL.path) {
            try? "".write(to: logURL, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(logURL)
    }

    @objc func quit() {
        NSApp.terminate(nil)
    }
}

// MARK: - 通知前台展示

extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                           willPresent notification: UNNotification,
                                           withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
