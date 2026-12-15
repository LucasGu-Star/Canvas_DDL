import AppKit
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - 设置窗口

/// 让 NSScrollView 的文档视图从顶部开始排版
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

extension AppDelegate {

    func makeLabel(_ text: String, size: CGFloat = 12, color: NSColor = .labelColor, bold: Bool = false) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = bold ? NSFont.systemFont(ofSize: size, weight: .semibold) : NSFont.systemFont(ofSize: size)
        l.textColor = color
        l.lineBreakMode = .byTruncatingTail
        return l
    }

    func makeHint(_ text: String) -> NSTextField {
        let l = makeLabel(text, size: 11, color: .secondaryLabelColor)
        l.lineBreakMode = .byWordWrapping
        l.maximumNumberOfLines = 0
        l.translatesAutoresizingMaskIntoConstraints = false
        l.widthAnchor.constraint(equalToConstant: 452).isActive = true
        return l
    }

    func row(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.alignment = .centerY
        s.spacing = spacing
        return s
    }

    @objc func openSettings() {
        if let w = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }

        let screenMax = (NSScreen.main?.visibleFrame.height ?? 860) - 70
        let winH = max(520, min(870, screenMax))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: winH),
                           styleMask: [.titled, .closable, .resizable],
                           backing: .buffered, defer: false)
        win.title = "Canvas_DDL 设置"
        win.isReleasedWhenClosed = false
        win.level = .floating
        settingsWindow = win

        // 内容放进滚动视图：不动原有控件布局，只把高度交给滚动
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc
        win.contentView?.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: win.contentView!.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: win.contentView!.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: win.contentView!.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: win.contentView!.bottomAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        // —— 新手引导 ——
        stack.addArrangedSubview(makeLabel("新手引导 · 三步同步 Canvas 日历", size: 15, bold: true))
        stack.addArrangedSubview(makeWrapped(
            "1. 浏览器打开 canvas.cityu.edu.hk，点左侧菜单的 Calendar（日历）。", width: 500))
        stack.addArrangedSubview(makeWrapped(
            "2. 页面右下角找到「Calendar Feed」并点开，复制弹窗里以 webcal:// 开头的链接。", width: 500))
        stack.addArrangedSubview(makeWrapped(
            "3. 把链接粘贴到下方「Canvas 日历订阅链接」，点「保存并同步」。", width: 500))

        let guideRow = NSStackView(views: [
            guideColumn("guide-calendar-feed", caption: "① 页面右下角点击 Calendar Feed", width: 228),
            guideColumn("guide-copy-link", caption: "② 复制弹窗里的订阅链接", width: 228),
        ])
        guideRow.orientation = .horizontal
        guideRow.alignment = .top
        guideRow.spacing = 12
        stack.addArrangedSubview(guideRow)
        stack.addArrangedSubview(separatorLine())

        // —— 订阅链接 ——
        stack.addArrangedSubview(makeLabel("Canvas 日历订阅链接", size: 13, bold: true))
        stack.addArrangedSubview(makeHint(
            "Canvas → Calendar → 页面右下角「Calendar Feed」→ 复制链接（通常以 webcal:// 开头）。\n链接只保存在本机钥匙串，且只能读取日历，不能提交作业或修改成绩。"))

        urlField = NSSecureTextField()
        urlField.placeholderString = "webcal://canvas.cityu.edu.hk/feeds/calendars/user_xxxx.ics"
        urlField.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        urlField.translatesAutoresizingMaskIntoConstraints = false
        urlField.widthAnchor.constraint(equalToConstant: 360).isActive = true

        let pasteButton = NSButton(title: "粘贴", target: self, action: #selector(pasteFeed(_:)))
        pasteButton.bezelStyle = .rounded
        stack.addArrangedSubview(row([urlField, pasteButton]))

        // —— 本地文件 ——
        stack.addArrangedSubview(makeLabel("或使用本地 .ics 文件（一次性快照）", size: 13, bold: true))
        fileLabel = makeLabel("未选择", size: 11, color: .secondaryLabelColor)
        let pickButton = NSButton(title: "选择文件…", target: self, action: #selector(pickFile(_:)))
        pickButton.bezelStyle = .rounded
        let clearFileButton = NSButton(title: "使用订阅链接", target: self, action: #selector(clearFile(_:)))
        clearFileButton.bezelStyle = .rounded
        stack.addArrangedSubview(row([fileLabel, pickButton, clearFileButton]))

        stack.addArrangedSubview(separatorLine())

        // —— 汇总时间 ——
        stack.addArrangedSubview(makeLabel("每日汇总时间", size: 13, bold: true))
        hourPopup = NSPopUpButton(frame: NSZeroRect, pullsDown: false)
        for h in 0..<24 { hourPopup.addItem(withTitle: String(format: "%02d", h)) }
        hourPopup.selectItem(at: Cfg.current.digestHour)
        minutePopup = NSPopUpButton(frame: NSZeroRect, pullsDown: false)
        let minutes = ["00", "15", "30", "45"]
        minutes.forEach { minutePopup.addItem(withTitle: $0) }
        let nearestMinute = minutes.enumerated().min(by: {
            abs(Int($0.element)! - Cfg.current.digestMinute) < abs(Int($1.element)! - Cfg.current.digestMinute)
        })?.offset ?? 0
        minutePopup.selectItem(at: nearestMinute)
        stack.addArrangedSubview(row([makeLabel("每天"), hourPopup, makeLabel(":"), minutePopup,
                                     makeLabel("推送当天与次日的待交清单", size: 11, color: .secondaryLabelColor)]))

        // —— 提前提醒 ——
        stack.addArrangedSubview(makeLabel("提前提醒", size: 13, bold: true))
        lead24 = NSButton(checkboxWithTitle: "提前 1 天", target: nil, action: nil)
        lead2h = NSButton(checkboxWithTitle: "提前 2 小时", target: nil, action: nil)
        lead30m = NSButton(checkboxWithTitle: "提前 30 分钟", target: nil, action: nil)
        lead24.state = Cfg.current.leadMinutes.contains(1440) ? .on : .off
        lead2h.state = Cfg.current.leadMinutes.contains(120) ? .on : .off
        lead30m.state = Cfg.current.leadMinutes.contains(30) ? .on : .off
        stack.addArrangedSubview(row([lead24, lead2h, lead30m]))

        // —— 展望天数 ——
        stack.addArrangedSubview(makeLabel("显示范围", size: 13, bold: true))
        lookaheadPopup = NSPopUpButton(frame: NSZeroRect, pullsDown: false)
        [7, 14, 30].forEach { lookaheadPopup.addItem(withTitle: "未来 \($0) 天") }
        let idx = [7, 14, 30].firstIndex(of: Cfg.current.lookaheadDays) ?? 1
        lookaheadPopup.selectItem(at: idx)
        loginCheckbox = NSButton(checkboxWithTitle: "登录时自动启动", target: nil, action: nil)
        loginCheckbox.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        stack.addArrangedSubview(row([lookaheadPopup, loginCheckbox]))

        stack.addArrangedSubview(separatorLine())

        // —— 按钮行 ——
        let saveButton = NSButton(title: "保存并同步", target: self, action: #selector(saveSettings(_:)))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        let testButton = NSButton(title: "测试通知", target: self, action: #selector(testNotification))
        testButton.bezelStyle = .rounded
        let clearAllButton = NSButton(title: "清除全部本地数据", target: self, action: #selector(clearAllData(_:)))
        clearAllButton.bezelStyle = .rounded
        stack.addArrangedSubview(row([saveButton, testButton, clearAllButton]))

        statusLabel = makeLabel("", size: 11, color: .secondaryLabelColor)
        statusLabel.maximumNumberOfLines = 0
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.widthAnchor.constraint(equalToConstant: 452).isActive = true
        stack.addArrangedSubview(statusLabel)

        stack.addArrangedSubview(makeHint(
            "隐私说明：本程序只向你自己填写的那个 Canvas 域名发 GET 请求，没有其他服务器，没有统计上报，也不会自动更新。所有数据保存在 ~/Library/Application Support/Canvas_DDL/，订阅链接保存在系统钥匙串。"))

        doc.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: doc.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -24),
        ])

        // 回填已保存的链接
        Vault.load { [weak self] saved in
            guard let self else { return }
            if let s = saved, let field = self.urlField {
                // 显示时只露主机名，避免录屏/演示时整串链接暴露
                field.stringValue = s
            }
            if let f = Cfg.current.sourceFile {
                self.fileLabel?.stringValue = (f as NSString).lastPathComponent
            }
        }

        win.center()
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        log("设置窗口已打开")
    }

    func makeWrapped(_ text: String, width: CGFloat) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text)
        l.font = NSFont.systemFont(ofSize: 12)
        l.textColor = .labelColor
        l.translatesAutoresizingMaskIntoConstraints = false
        l.widthAnchor.constraint(equalToConstant: width).isActive = true
        return l
    }

    func guideImageView(_ name: String, width: CGFloat) -> NSView {
        guard let img = Bundle.main.image(forResource: name) else {
            return makeWrapped("（引导图片缺失：\(name).png）", width: width)
        }
        let iv = NSImageView()
        iv.image = img
        iv.imageScaling = .scaleProportionallyUpOrDown
        iv.wantsLayer = true
        iv.layer?.cornerRadius = 6
        iv.layer?.masksToBounds = true
        iv.layer?.borderWidth = 1
        iv.layer?.borderColor = NSColor.separatorColor.cgColor
        iv.translatesAutoresizingMaskIntoConstraints = false
        let h = width * img.size.height / max(1, img.size.width)
        NSLayoutConstraint.activate([
            iv.widthAnchor.constraint(equalToConstant: width),
            iv.heightAnchor.constraint(equalToConstant: h),
        ])
        return iv
    }

    func guideColumn(_ name: String, caption: String, width: CGFloat) -> NSStackView {
        let v = NSStackView()
        v.orientation = .vertical
        v.alignment = .leading
        v.spacing = 4
        v.addArrangedSubview(guideImageView(name, width: width))
        let l = NSTextField(wrappingLabelWithString: caption)
        l.font = NSFont.systemFont(ofSize: 11)
        l.textColor = .secondaryLabelColor
        l.translatesAutoresizingMaskIntoConstraints = false
        l.widthAnchor.constraint(equalToConstant: width).isActive = true
        v.addArrangedSubview(l)
        return v
    }

    func snapshotSettings(to path: String) {
        guard let content = settingsWindow?.contentView else { return }
        func shot(_ v: NSView, _ name: String) {
            v.layoutSubtreeIfNeeded()
            let b = v.bounds
            guard b.width > 0, b.height > 0,
                  let rep = v.bitmapImageRepForCachingDisplay(in: b) else { return }
            v.cacheDisplay(in: b, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                let url = URL(fileURLWithPath: path + name)
                try? data.write(to: url)
                log("自检｜设置界面截图 \(name) \(Int(b.width))x\(Int(b.height))")
            }
        }
        if let scroll = content.subviews.compactMap({ $0 as? NSScrollView }).first,
           let doc = scroll.documentView {
            shot(doc, "-doc.png")
        }
        shot(content, "-win.png")
    }

    func separatorLine() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 460).isActive = true
        return box
    }

    @objc func pasteFeed(_ sender: Any) {
        if let s = NSPasteboard.general.string(forType: .string) {
            urlField.stringValue = s
            statusLabel?.stringValue = "已从剪贴板粘贴，点「保存并同步」生效"
        }
    }

    @objc func toggleReveal(_ sender: NSButton) {
        statusLabel?.stringValue = "为防肩窥，链接始终以掩码显示；如需替换，直接点「粘贴」覆盖后保存。"
        sender.state = .off
    }

    @objc func pickFile(_ sender: Any) {
        let panel = NSOpenPanel()
        if let icsType = UTType(filenameExtension: "ics") {
            panel.allowedContentTypes = [icsType]
        }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "选择从 Canvas 下载的 .ics 文件"
        if panel.runModal() == .OK, let url = panel.url {
            Cfg.current.sourceFile = url.path
            Cfg.current.save()
            fileLabel?.stringValue = url.lastPathComponent
            statusLabel?.stringValue = "已选择本地文件，点「保存并同步」读取"
        }
    }

    @objc func clearFile(_ sender: Any) {
        Cfg.current.sourceFile = nil
        Cfg.current.save()
        fileLabel?.stringValue = "未选择（使用订阅链接）"
        statusLabel?.stringValue = "已切回订阅链接模式"
    }

    @objc func saveSettings(_ sender: Any) {
        // 汇总时间
        Cfg.current.digestHour = hourPopup.indexOfSelectedItem
        let minutes = [0, 15, 30, 45]
        Cfg.current.digestMinute = minutes[max(0, minutePopup.indexOfSelectedItem)]

        // 提前提醒
        var leads: [Int] = []
        if lead24.state == .on { leads.append(1440) }
        if lead2h.state == .on { leads.append(120) }
        if lead30m.state == .on { leads.append(30) }
        Cfg.current.leadMinutes = leads.isEmpty ? [120] : leads

        // 显示范围
        Cfg.current.lookaheadDays = [7, 14, 30][max(0, lookaheadPopup.indexOfSelectedItem)]

        // 开机自启
        setLaunchAtLogin(loginCheckbox.state == .on)

        // 订阅链接
        let raw = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty {
            guard let normalized = Source.normalize(raw), URL(string: normalized) != nil else {
                statusLabel?.stringValue = "链接格式不对：应以 webcal:// 或 https:// 开头"
                return
            }
            Vault.save(normalized)
            Cfg.current.sourceFile = nil
            configured = true
            log("订阅链接已更新 → \(Source.readableHost(normalized))")
        }

        Cfg.current.save()

        if Cfg.current.sourceFile == nil, Vault.cached == nil {
            statusLabel?.stringValue = "请先粘贴 Canvas 日历订阅链接"
            return
        }

        statusLabel?.stringValue = "已保存，正在同步…"
        Task {
            await refresh(reason: "保存设置")
            self.statusLabel?.stringValue = self.lastError == nil
                ? "同步完成，共 \(self.deadlines.count) 条事件"
                : "同步失败：\(self.lastError ?? "未知错误")"
        }
    }

    @objc func clearAllData(_ sender: Any) {
        let a = NSAlert()
        a.messageText = "清除全部本地数据？"
        a.informativeText = "将删除钥匙串里的订阅链接、已提交标记和提醒记录。此操作不可撤销，但不会影响你在 Canvas 上的任何内容。"
        a.addButton(withTitle: "清除")
        a.addButton(withTitle: "取消")
        a.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }

        Vault.clear()
        state = AppState()
        state.save()
        deadlines = []
        configured = false
        lastError = nil
        urlField?.stringValue = ""
        statusLabel?.stringValue = "已清除。请重新粘贴订阅链接。"
        updateStatusTitle()
        log("用户清除了全部本地数据")
    }

    func setLaunchAtLogin(_ on: Bool) {
        if on {
            do {
                try SMAppService.mainApp.register()
                log("开机自启：已开启")
            } catch {
                log("开机自启注册失败: \(error.localizedDescription)")
                writeLaunchAgent()
            }
        } else {
            try? SMAppService.mainApp.unregister()
            removeLaunchAgent()
            log("开机自启：已关闭")
        }
    }

    var agentPlist: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/local.canvas.ddl.plist")
    }

    func writeLaunchAgent() {
        let bin = Bundle.main.bundlePath + "/Contents/MacOS/Canvas_DDL"
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>local.canvas.ddl</string>
            <key>ProgramArguments</key><array><string>\(bin)</string></array>
            <key>RunAtLoad</key><true/>
        </dict>
        </plist>
        """
        try? plist.write(to: agentPlist, atomically: true, encoding: .utf8)
        log("已写入 LaunchAgent 备选方案")
    }

    func removeLaunchAgent() {
        try? FileManager.default.removeItem(at: agentPlist)
    }
}
