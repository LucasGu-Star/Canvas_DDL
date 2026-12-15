import AppKit
import Foundation

// MARK: - 本地任务（手动添加）

let tasksURL = supportDir.appendingPathComponent("tasks.json")

struct LocalTask: Codable, Hashable {
    var uid: String
    var title: String
    var course: String?
    var due: Date

    var deadline: Deadline {
        Deadline(uid: uid, title: title, course: course, due: due, url: nil, allDay: false)
    }
}

enum TaskStore {
    static func load() -> [LocalTask] {
        guard let data = try? Data(contentsOf: tasksURL) else { return [] }
        return decode(data)
    }

    static func save(_ list: [LocalTask]) {
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(list) {
            try? data.write(to: tasksURL, options: .atomic)
        }
    }

    /// 解码时也按 ISO8601 读，保证重启后时间不跑偏
    static func decode(_ data: Data) -> [LocalTask] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([LocalTask].self, from: data)) ?? []
    }
}

// MARK: - 合并 / 增删

extension AppDelegate {

    /// Canvas 抓到的 + 本地任务合并，统一排序
    func rebuildDeadlines() {
        let local = localTasks.map(\.deadline)
        deadlines = (canvasDeadlines + local).sorted { $0.due < $1.due }
        updateStatusTitle()
    }

    /// 首次启动（还没有 tasks.json）时保持空清单，之后由用户自行添加
    func loadLocalTasks() {
        localTasks = TaskStore.load()
    }

    func isLocalTask(_ uid: String) -> Bool { uid.hasPrefix("task:") }

    @objc func deleteLocalTask(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String else { return }
        let before = localTasks.count
        localTasks.removeAll { $0.uid == uid }
        guard localTasks.count != before else { return }
        TaskStore.save(localTasks)
        state.submitted.remove(uid)
        state.notified = state.notified.filter { !$0.hasPrefix(uid + "|") }
        state.save()
        rebuildDeadlines()
        log("删除任务：\(uid)")
        // 顺手清理这条任务之前导入到「提醒事项」的条目（只删带 Canvas_DDL 标记的）
        Task { @MainActor in
            _ = await self.removeOwnedReminder(for: uid)
        }
    }

    // MARK: 添加任务窗口

    @objc func openAddTask() {
        if let w = addTaskWindow {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 326),
                           styleMask: [.titled, .closable],
                           backing: .buffered, defer: false)
        win.title = "添加任务"
        win.isReleasedWhenClosed = false
        win.level = .floating
        addTaskWindow = win

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        stack.addArrangedSubview(makeLabel("任务标题", size: 12, color: .secondaryLabelColor))
        taskTitleField = NSTextField()
        taskTitleField.placeholderString = "例如：CA1 编程作业 1"
        taskTitleField.translatesAutoresizingMaskIntoConstraints = false
        taskTitleField.widthAnchor.constraint(equalToConstant: 392).isActive = true
        stack.addArrangedSubview(taskTitleField)

        stack.addArrangedSubview(makeLabel("课程", size: 12, color: .secondaryLabelColor))
        taskCourseBox = NSComboBox()
        taskCourseBox.completes = true
        taskCourseBox.translatesAutoresizingMaskIntoConstraints = false
        taskCourseBox.widthAnchor.constraint(equalToConstant: 392).isActive = true
        stack.addArrangedSubview(taskCourseBox)

        stack.addArrangedSubview(makeLabel("截止日期与时间", size: 12, color: .secondaryLabelColor))
        taskDatePicker = NSDatePicker()
        taskDatePicker.datePickerStyle = .textFieldAndStepper
        taskDatePicker.datePickerElements = [.yearMonthDay, .hourMinute]
        taskDatePicker.dateValue = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: Date()) ?? Date()
        taskDatePicker.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(taskDatePicker)

        // 快捷预设：今晚 23:59 / 明天 23:59 / 3 天后 / 7 天后
        let quick = NSStackView()
        quick.orientation = .horizontal
        quick.spacing = 6
        for (title, days) in [("今晚 23:59", 0), ("明天 23:59", 1), ("3 天后", 3), ("7 天后", 7)] {
            let b = NSButton(title: title, target: self, action: #selector(taskQuickDate(_:)))
            b.bezelStyle = .rounded
            b.tag = days
            b.controlSize = .small
            b.font = NSFont.systemFont(ofSize: 11)
            quick.addArrangedSubview(b)
        }
        stack.addArrangedSubview(quick)

        taskErrorLabel = makeLabel("", size: 11, color: .systemRed)
        stack.addArrangedSubview(taskErrorLabel)

        let save = NSButton(title: "保存任务", target: self, action: #selector(saveNewTask(_:)))
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        let cancel = NSButton(title: "取消", target: self, action: #selector(closeAddTask(_:)))
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        stack.addArrangedSubview(row([save, cancel]))

        win.contentView?.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: win.contentView!.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: win.contentView!.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: win.contentView!.topAnchor, constant: 20),
        ])

        win.center()
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(taskTitleField)
        log("添加任务窗口已打开")
    }

    @objc func taskQuickDate(_ sender: NSButton) {
        let cal = Calendar.current
        let day = cal.date(byAdding: .day, value: sender.tag, to: cal.startOfDay(for: Date())) ?? Date()
        taskDatePicker?.dateValue = cal.date(bySettingHour: 23, minute: 59, second: 0, of: day) ?? day
    }

    @objc func closeAddTask(_ sender: Any) {
        addTaskWindow?.orderOut(nil)
    }

    @objc func saveNewTask(_ sender: Any) {
        let title = (taskTitleField?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            taskErrorLabel?.stringValue = "请填写任务标题"
            return
        }
        let rawCourse = (taskCourseBox?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let course = rawCourse.isEmpty ? nil : rawCourse
        let due = taskDatePicker?.dateValue ?? Date()
        let task = LocalTask(uid: "task:" + UUID().uuidString.lowercased(),
                             title: title, course: course, due: due)
        localTasks.append(task)
        TaskStore.save(localTasks)
        rebuildDeadlines()
        let u = Display.urgency(for: due, now: Date())
        log("添加任务：\(title) · \(course ?? "未分类") · \(Display.fullDateLong(due, allDay: false)) · \(u.label)")
        addTaskWindow?.orderOut(nil)
        taskErrorLabel?.stringValue = ""
    }
}
