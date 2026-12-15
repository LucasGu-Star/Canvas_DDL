import AppKit

// 顶层代码默认不在 MainActor 上，NSApplication 的初始化要求主线程隔离上下文，
// 这里显式声明（main.swift 的顶层代码本身就在主线程执行）。
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
