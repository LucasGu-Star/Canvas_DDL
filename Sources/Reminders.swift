import AppKit
import EventKit
import Foundation

// MARK: - 导入到系统「提醒事项」

/// 写进提醒备注里的归属标记：重复导入时按它找回自己创建的条目，避免越导越多
private let reminderMarkerPrefix = "Canvas_DDL-ID: "
/// 旧版 CityUDDL 时期的标记，保留识别，确保改名后还能去重和清理已经导入的提醒
private let legacyIDMarkerPrefixes = ["CityUDDL-ID: "]
private let legacyReminderMarker = "由 Canvas_DDL 导入"
private let legacyImportMarkers = ["由 Canvas_DDL 导入", "由 CityUDDL 导入"]

extension AppDelegate {

    /// 当前菜单直接展示的条目：显示范围内未提交 + 最近 3 天内已过期（与菜单一致）
    func displayedDeadlines(now: Date) -> [Deadline] {
        let upcoming = visibleUpcoming(now: now)
        let overdue = deadlines.filter { d in
            !state.submitted.contains(d.uid) && d.due <= now && now.timeIntervalSince(d.due) < 3 * 86400
        }
        return (upcoming + overdue).sorted { $0.due < $1.due }
    }

    @objc func exportToReminders() {
        let items = displayedDeadlines(now: Date())
        guard !items.isEmpty else {
            showAlert(title: "没有可导入的 DDL", text: "当前显示范围内没有未提交的截止项。")
            return
        }
        log("导入提醒事项：开始，共 \(items.count) 条")
        Task { @MainActor in
            await performRemindersImport(items)
        }
    }

    private func remindersAllowed(_ status: EKAuthorizationStatus) -> Bool {
        if #available(macOS 14.0, *) {
            return status == .fullAccess
        }
        return status == .authorized
    }

    private func requestRemindersAccess(_ store: EKEventStore) async -> Bool {
        if #available(macOS 14.0, *) {
            do {
                return try await store.requestFullAccessToReminders()
            } catch {
                log("提醒事项授权失败：\(error.localizedDescription)")
                return false
            }
        } else {
            return await withCheckedContinuation { cont in
                store.requestAccess(to: .reminder) { granted, error in
                    if let error { log("提醒事项授权失败：\(error.localizedDescription)") }
                    cont.resume(returning: granted)
                }
            }
        }
    }

    func performRemindersImport(_ items: [Deadline]) async {
        var store = EKEventStore()
        let status = EKEventStore.authorizationStatus(for: .reminder)
        log("提醒事项：授权状态 raw=\(status.rawValue)")

        var allowed = remindersAllowed(status)
        if status == .notDetermined {
            allowed = await requestRemindersAccess(store)
            log("提醒事项：授权弹窗结果 granted=\(allowed)")
            // 授权状态变化后，旧的 store 实例看不到既有提醒（查询全空、identifier 查不到），必须换一个新的
            if allowed { store = EKEventStore() }
        }

        guard allowed else {
            log("提醒事项：未授权，无法导入")
            offerRemindersSettings()
            return
        }

        // 默认列表优先；系统里没有默认列表时退而选第一个可写的提醒列表
        let lists = store.calendars(for: .reminder)
        guard let list = store.defaultCalendarForNewReminders()
                ?? lists.first(where: { $0.allowsContentModifications }) else {
            log("提醒事项：没有可写入的列表（共 \(lists.count) 个）")
            showAlert(title: "提醒事项里没有可写入的列表",
                      text: "请先在「提醒事项」App 里新建或启用一个列表，再回来导入。")
            return
        }

        let cal = Calendar.current
        let now = Date()
        var map = state.reminderIDs ?? [:]
        var created = 0
        var updated = 0
        var removed = 0

        // 先取列表里已有提醒：按备注里的 Canvas_DDL-ID（含旧版 CityUDDL-ID）归组（旧版没有 ID 标记的按标题兜底迁移）
        let existing = await fetchAllReminders(store, in: [list])
        log("提醒事项：列表「\(list.title)」里读到 \(existing.count) 条提醒")
        var grouped: [String: [EKReminder]] = [:]
        var legacy: [EKReminder] = []
        let idPrefixes = [reminderMarkerPrefix] + legacyIDMarkerPrefixes
        for r in existing {
            let notes = r.notes ?? ""
            if legacyImportMarkers.contains(where: { notes.contains($0) }) { legacy.append(r) }
            for line in notes.split(separator: "\n") {
                let s = String(line)
                for prefix in idPrefixes where s.hasPrefix(prefix) {
                    grouped[String(s.dropFirst(prefix.count)), default: []].append(r)
                    break
                }
            }
        }

        do {
            for d in items {
                let targetTitle = [d.course, d.title].compactMap { $0 }.joined(separator: " · ")

                // 候选：备注标记命中的 + state 里记录的 identifier 命中的 + 旧版无标记但标题相同的
                var candidates = grouped[d.uid] ?? []
                func addCandidate(_ r: EKReminder) {
                    let id = r.calendarItemIdentifier
                    if !candidates.contains(where: { $0.calendarItemIdentifier == id }) {
                        candidates.append(r)
                    }
                }
                if let id = map[d.uid], let r = store.calendarItem(withIdentifier: id) as? EKReminder {
                    addCandidate(r)
                }
                for r in legacy where r.title == targetTitle {
                    addCandidate(r)
                }

                let reminder: EKReminder
                var isNew = false
                if let preferred = candidates.first(where: { $0.calendarItemIdentifier == map[d.uid] }) {
                    reminder = preferred
                } else if let first = candidates.first {
                    reminder = first
                } else {
                    reminder = EKReminder(eventStore: store)
                    reminder.calendar = list
                    isNew = true
                }

                // 同一个 uid 多出来的副本（比如旧版本重复导入留下的）顺手清掉
                for extra in candidates where extra.calendarItemIdentifier != reminder.calendarItemIdentifier {
                    try store.remove(extra, commit: false)
                    removed += 1
                }

                reminder.title = targetTitle
                reminder.dueDateComponents = cal.dateComponents(
                    [.year, .month, .day, .hour, .minute], from: d.due)
                // 先清掉旧的绝对闹钟，更新时不重复提醒
                reminder.alarms?.forEach { reminder.removeAlarm($0) }
                reminder.addAlarm(EKAlarm(absoluteDate: d.due))
                reminder.priority = reminderPriority(for: d, now: now)

                var notes: [String] = [reminderMarkerPrefix + d.uid]
                if let c = d.course { notes.append("课程：\(c)") }
                notes.append("截止：" + Display.fullDateLong(d.due, allDay: d.allDay))
                if let s = d.url { notes.append("链接：" + s) }
                notes.append(legacyReminderMarker)
                reminder.notes = notes.joined(separator: "\n")
                reminder.url = d.url.flatMap { URL(string: $0) }

                try store.save(reminder, commit: false)
                map[d.uid] = reminder.calendarItemIdentifier
                if isNew { created += 1 } else { updated += 1 }
            }
            try store.commit()
            state.reminderIDs = map
            state.save()
            log("导入提醒事项：新增 \(created)，更新 \(updated)，清理重复 \(removed)，列表=\(list.title)")
            var text = "共 \(created + updated) 条写入列表「\(list.title)」：新增 \(created) 条，更新 \(updated) 条。"
            if removed > 0 { text += "\n同时清理了 \(removed) 条重复项。" }
            showAlert(title: "已导入提醒事项", text: text)
        } catch {
            log("导入提醒事项失败：\(error.localizedDescription)")
            showAlert(title: "导入提醒事项失败", text: error.localizedDescription)
        }
    }

    private func fetchAllReminders(_ store: EKEventStore, in calendars: [EKCalendar]?) async -> [EKReminder] {
        await withCheckedContinuation { cont in
            let predicate = store.predicateForReminders(in: calendars)
            store.fetchReminders(matching: predicate) { reminders in
                cont.resume(returning: reminders ?? [])
            }
        }
    }

    // MARK: 完成 / 删除时同步清理提醒事项

    enum ReminderRemovalOutcome {
        case removed(Int)
        case notFound
        case noAccess
        case failed(String)
    }

    /// 只删除备注里带 `Canvas_DDL-ID: <uid>`（或旧版 `CityUDDL-ID: <uid>`）标记的条目（或 state 记录且带旧版归属标记的条目），
    /// 绝不碰用户自己建的提醒。
    @discardableResult
    func removeOwnedReminder(for uid: String) async -> ReminderRemovalOutcome {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        guard remindersAllowed(status) else {
            log("提醒事项清理：未授权（raw=\(status.rawValue)），跳过 uid=\(uid)")
            return .noAccess
        }

        let store = EKEventStore()
        let markers = Set(([reminderMarkerPrefix] + legacyIDMarkerPrefixes).map { $0 + uid })
        let all = await fetchAllReminders(store, in: nil)

        var matches: [EKReminder] = []
        for r in all {
            let lines = (r.notes ?? "").split(separator: "\n").map(String.init)
            if lines.contains(where: { markers.contains($0) }) {
                matches.append(r)
            }
        }
        // 兼容旧版本导入的无 ID 标记条目：只认 state 记录过 identifier、且备注带旧版标记的
        if matches.isEmpty, let id = (state.reminderIDs ?? [:])[uid],
           let r = store.calendarItem(withIdentifier: id) as? EKReminder,
           legacyImportMarkers.contains(where: { (r.notes ?? "").contains($0) }),
           !matches.contains(where: { $0.calendarItemIdentifier == id }) {
            matches.append(r)
        }

        guard !matches.isEmpty else {
            log("提醒事项清理：没有找到由 Canvas_DDL 导入的条目（uid=\(uid)）")
            return .notFound
        }

        do {
            for r in matches {
                try store.remove(r, commit: false)
            }
            try store.commit()
            var map = state.reminderIDs ?? [:]
            map.removeValue(forKey: uid)
            state.reminderIDs = map
            state.save()
            log("提醒事项清理：已移除 \(matches.count) 条（uid=\(uid)）")
            return .removed(matches.count)
        } catch {
            log("提醒事项清理失败：\(error.localizedDescription)")
            return .failed(error.localizedDescription)
        }
    }

    func showCompletionAlert(for uid: String, outcome: ReminderRemovalOutcome) {
        let name = deadline(for: uid)?.title ?? "该任务"
        let a = NSAlert()
        switch outcome {
        case .removed(let n):
            a.messageText = "已完成，并同步清理提醒事项"
            a.informativeText = "「\(name)」已标记为已提交，并从「提醒事项」移除了 \(n) 条由 Canvas_DDL 导入的对应条目。"
        case .notFound:
            a.messageText = "已标记为已提交"
            a.informativeText = "「\(name)」已完成。提醒事项里没有找到由 Canvas_DDL 导入的对应条目，因此未做改动。"
        case .noAccess:
            a.messageText = "已标记为已提交"
            a.informativeText = "「\(name)」已完成。没有「提醒事项」访问权限，无法自动清理；如果之前导入过，请在提醒事项里手动删除。"
        case .failed(let message):
            a.messageText = "已标记为已提交"
            a.informativeText = "「\(name)」已完成，但从提醒事项清理失败：\(message)"
        }
        a.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    private func reminderPriority(for d: Deadline, now: Date) -> Int {
        switch Display.urgency(for: d.due, now: now) {
        case .overdue, .today: return 1
        case .tomorrow, .soon: return 5
        case .week, .later: return 0
        }
    }

    private func showAlert(title: String, text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    private func offerRemindersSettings() {
        let a = NSAlert()
        a.messageText = "没有「提醒事项」写入权限"
        a.informativeText = "请在 系统设置 → 隐私与安全性 → 提醒事项 里允许 Canvas_DDL，然后再点一次「导入到提醒事项…」。"
        a.addButton(withTitle: "打开系统设置")
        a.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
            NSWorkspace.shared.open(url)
        }
    }
}
