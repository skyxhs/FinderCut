import Cocoa
import ApplicationServices

// FinderCut —— 让访达（Finder）里的 ⌘X 真正“剪切”文件、⌘V “粘贴”（移动）
//
// 架构：
//   Engine.swift     纯逻辑决策层（可单元测试）
//   main.swift       系统胶水：CGEventTap 监听、剪贴板操作、菜单栏界面、单实例锁
//   UnitTests.swift  单元测试（--unit-test）
//   E2ETests.swift   端到端测试（--e2e，真实驱动访达）

let finderBundleID = "com.apple.finder"

// MARK: - 日志

func fcLog(_ message: String) {
    let path = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/FinderCut.log")
    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let line = "[\(df.string(from: Date()))] \(message)\n"
    if let data = line.data(using: .utf8) {
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: data)
        }
    }
}

// MARK: - 单实例锁

/// 进程存活期间一直持有该 flock；进程退出（包括崩溃）由内核自动释放。
private var instanceLockFD: Int32 = -1

func acquireInstanceLock() -> Bool {
    let dir = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/FinderCut")
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let path = dir + "/instance.lock"
    let fd = open(path, O_CREAT | O_RDWR, 0o644)
    if fd < 0 { return true } // 极端情况下拿不到锁文件也不阻塞启动
    if flock(fd, LOCK_EX | LOCK_NB) != 0 {
        close(fd)
        return false
    }
    instanceLockFD = fd
    return true
}

// MARK: - 控制器：把 Engine 的决策落到系统操作上

final class CutController {
    static let shared = CutController()

    private let lock = NSLock()
    private var state = CutState.idle
    private var tap: CFMachPort?
    private var enabled = true
    private(set) var running = false

    // MARK: 状态访问（线程安全）

    var currentState: CutState {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    private func setState(_ s: CutState) {
        lock.lock(); state = s; lock.unlock()
    }

    var isEnabled: Bool {
        lock.lock(); defer { lock.unlock() }
        return enabled
    }

    // MARK: 启动事件监听

    @discardableResult
    func startIfPossible() -> Bool {
        if running { return true }
        guard AXIsProcessTrusted() else { return false }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.tapDisabledByTimeout.rawValue) |
            (1 << CGEventType.tapDisabledByUserInput.rawValue)

        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: finderCutTapCallback,
            userInfo: nil
        ) else {
            fcLog("tapCreate 失败（无辅助功能权限？）")
            return false
        }
        tap = port
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        running = true
        fcLog("事件监听已启动")
        return true
    }

    func reenable() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func setEnabled(_ on: Bool) {
        lock.lock()
        enabled = on
        if !on { state = .idle }
        lock.unlock()
    }

    // MARK: 事件处理（在事件监听线程调用）

    /// 返回 true 表示吞掉该按键事件，false 表示原样放行
    func handle(_ event: CGEvent) -> Bool {
        lock.lock()
        let on = enabled
        lock.unlock()
        guard on else { return false }

        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier == finderBundleID else {
            return false
        }

        let key = KeyInput(
            keyCode: event.getIntegerValueField(.keyboardEventKeycode),
            modifiers: modifierMask(from: event.flags),
            isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        )

        let pb = NSPasteboard.general
        let changeCount = pb.changeCount
        let urls = Self.fileURLs(on: pb)
        let hasExistingFiles = urls.contains { FileManager.default.fileExists(atPath: $0.path) }

        let stateNow = currentState
        let action = DecisionEngine.decide(
            key: key,
            state: stateNow,
            isFinderFrontmost: true,
            isEditingText: Self.isEditingText(),
            pasteboardChangeCount: changeCount,
            pasteboardHasExistingFiles: hasExistingFiles
        )

        switch action {
        case .passThrough:
            // 在访达里按了 ⌘V 但不满足移动条件 → 旧状态作废，按普通粘贴处理
            if key.keyCode == KeyCode.v && key.modifiers == .command {
                setState(.idle)
            }
            return false

        case .swallow:
            return true

        case .beginCut:
            fcLog("拦截 ⌘X -> 改发 ⌘C")
            beginCut()
            return true

        case .pasteAsMove:
            setState(.idle)
            fcLog("拦截 ⌘V -> 改发 ⌘⌥V（移动）")
            postKey(KeyCode.v, flags: [.maskCommand, .maskAlternate])
            clearClipboardAfterMove(expectedChangeCount: stateNow.changeCount)
            return true
        }
    }

    /// 移动完成后清空剪贴板：贴近 Windows 的剪切语义——再按一次 ⌘V 不会把文件复制出“副本”
    private func clearClipboardAfterMove(expectedChangeCount: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            let pb = NSPasteboard.general
            if pb.changeCount == expectedChangeCount {
                pb.clearContents()
                fcLog("移动完成，已清空剪贴板")
            }
        }
    }

    // MARK: 具体动作

    /// ⌘X：清掉旧状态，向访达发 ⌘C，轮询等待文件进入剪贴板后登记状态
    private func beginCut() {
        let before = NSPasteboard.general.changeCount
        setState(.idle)
        postKey(KeyCode.c, flags: .maskCommand)

        var attempts = 0
        func poll() {
            attempts += 1
            let p = NSPasteboard.general
            let urls = Self.fileURLs(on: p)
            if p.changeCount != before, !urls.isEmpty {
                setState(CutState(active: true, changeCount: p.changeCount))
                fcLog("已登记剪切状态，changeCount=\(p.changeCount)，文件数=\(urls.count)")
                return
            }
            if attempts < 30 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: poll)
            } else {
                fcLog("等待访达写入剪贴板超时，放弃本次剪切")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: poll)
    }

    private func postKey(_ code: Int64, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .hidSystemState)
        let keyCode = CGKeyCode(code)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    // MARK: 工具

    static func fileURLs(on pb: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (pb.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }

    /// 访达当前焦点是不是在文本输入框里（例如重命名）
    static func isEditingText() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var focused: AnyObject?
        let err = AXUIElementCopyAttributeValue(axApp, kAXFocusedUIElementAttribute as CFString, &focused)
        guard err == .success, let element = focused else { return false }
        var role: AnyObject?
        AXUIElementCopyAttributeValue(element as! AXUIElement, kAXRoleAttribute as CFString, &role)
        guard let r = role as? String else { return false }
        return ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(r)
    }
}

func modifierMask(from flags: CGEventFlags) -> Modifier {
    var m: Modifier = []
    if flags.contains(.maskCommand)   { m.insert(.command) }
    if flags.contains(.maskAlternate) { m.insert(.option) }
    if flags.contains(.maskControl)   { m.insert(.control) }
    if flags.contains(.maskShift)     { m.insert(.shift) }
    return m
}

private let finderCutTapCallback: CGEventTapCallBack = { _, type, event, _ in
    let controller = CutController.shared
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        controller.reenable()
        return Unmanaged.passUnretained(event)
    }
    if type == .keyDown {
        if controller.handle(event) {
            return nil
        }
    }
    return Unmanaged.passUnretained(event)
}

// MARK: - 菜单栏界面 & 登录启动

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let launchAgentLabel = "local.findercut.launcher"

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let custom = NSImage(named: "MenuBarIconTemplate") {
            custom.isTemplate = true
            statusItem.button?.image = custom
        } else {
            statusItem.button?.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: "FinderCut")
        }
        statusItem.button?.toolTip = "FinderCut：访达里 ⌘X 剪切 / ⌘V 粘贴（移动）"

        let menu = NSMenu()
        let enableItem = NSMenuItem(title: "启用访达剪切（⌘X / ⌘V）", action: #selector(toggleEnabled), keyEquivalent: "")
        enableItem.target = self
        enableItem.state = .on
        menu.addItem(enableItem)

        let loginItem = NSMenuItem(title: "登录时自动启动", action: #selector(toggleLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = isLoginEnabled() ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())

        let helpItem = NSMenuItem(title: "辅助功能权限设置…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
        helpItem.target = self
        menu.addItem(helpItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 FinderCut", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu

        // 请求辅助功能权限
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(opts)
        fcLog("FinderCut 启动，辅助功能权限=\(trusted)")

        if trusted {
            _ = CutController.shared.startIfPossible()
        }
        refreshIcon()

        // 未授权时定时检测，用户勾选后自动生效，无需重启
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            if !CutController.shared.running {
                _ = CutController.shared.startIfPossible()
                self.refreshIcon()
            }
        }
    }

    private func refreshIcon() {
        let ok = CutController.shared.running && CutController.shared.isEnabled
        statusItem.button?.alphaValue = ok ? 1.0 : 0.35
    }

    @objc private func toggleEnabled(_ sender: NSMenuItem) {
        let newValue = sender.state != .on
        sender.state = newValue ? .on : .off
        CutController.shared.setEnabled(newValue)
        refreshIcon()
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: 开机自启动（LaunchAgent）

    private var launchAgentPath: String {
        (NSHomeDirectory() as NSString).appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    private func isLoginEnabled() -> Bool {
        FileManager.default.fileExists(atPath: launchAgentPath)
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        if sender.state == .on {
            bootoutAgent()
            try? FileManager.default.removeItem(atPath: launchAgentPath)
            sender.state = .off
        } else {
            writeAgent()
            bootstrapAgent()
            sender.state = .on
        }
    }

    private func writeAgent() {
        let execPath = Bundle.main.executablePath ?? ((Bundle.main.bundlePath as NSString).appendingPathComponent("Contents/MacOS/FinderCut"))
        let plist: [String: Any] = [
            "Label": launchAgentLabel,
            "ProgramArguments": [execPath],
            "RunAtLoad": true,
            "KeepAlive": false,
            "LimitLoadToSessionType": "Aqua",
        ]
        let dir = (launchAgentPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            FileManager.default.createFile(atPath: launchAgentPath, contents: data)
        }
    }

    private func bootstrapAgent() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = ["bootstrap", "gui/\(getuid())", launchAgentPath]
        try? task.run()
        task.waitUntilExit()
    }

    private func bootoutAgent() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = ["bootout", "gui/\(getuid())/\(launchAgentLabel)"]
        try? task.run()
        task.waitUntilExit()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

// MARK: - 入口

let arguments = CommandLine.arguments

if arguments.contains("--unit-test") {
    exit(runUnitTests())
}

if !acquireInstanceLock() {
    fcLog("已有实例在运行，本实例退出（PID \(getpid())）")
    exit(0)
}

if arguments.contains("--e2e") {
    // 端到端测试模式：不启动菜单栏界面，直接把事件监听挂到主 RunLoop 上
    let trusted = AXIsProcessTrusted()
    fcLog("E2E 模式启动，辅助功能权限=\(trusted)，PID \(getpid())")
    guard trusted, CutController.shared.startIfPossible() else {
        writeE2ELines(["ABORT 辅助功能权限未授予或事件监听启动失败", "SUMMARY pass=0 fail=1 exit=2"])
        exit(2)
    }
    DispatchQueue.global().async {
        let code = E2ERunner().run()
        exit(code)
    }
    CFRunLoopRun()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()