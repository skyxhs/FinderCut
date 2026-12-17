import Cocoa
import ApplicationServices

// MARK: - 端到端测试（--e2e）：用真实的合成按键驱动真实的访达

let e2eLogPath = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/FinderCut.e2e.log")

func writeE2ELines(_ lines: [String]) {
    let df = DateFormatter()
    df.dateFormat = "HH:mm:ss"
    let text = lines.map { "[\(df.string(from: Date()))] \($0)" }.joined(separator: "\n") + "\n"
    if let data = text.data(using: .utf8) {
        if let h = FileHandle(forWritingAtPath: e2eLogPath) {
            h.seekToEndOfFile()
            h.write(data)
            try? h.close()
        } else {
            FileManager.default.createFile(atPath: e2eLogPath, contents: data)
        }
    }
}

final class E2ERunner {
    private let fm = FileManager.default
    private let base: URL
    private var passed = 0
    private var failed = 0

    // 虚拟键码（macOS ANSI）
    private let kVK_A: CGKeyCode = 0
    private let kVK_X: CGKeyCode = 7
    private let kVK_C: CGKeyCode = 8
    private let kVK_V: CGKeyCode = 9
    private let kVK_Return: CGKeyCode = 36
    private let kVK_Escape: CGKeyCode = 53

    init() {
        base = URL(fileURLWithPath: "/tmp/findercut_e2e_\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        try? fm.removeItem(atPath: e2eLogPath)
    }

    // MARK: 运行

    func run() -> Int32 {
        writeE2ELines(["== FinderCut 端到端测试 =="])
        testCutMovesFiles()
        testCopyUnaffected()
        testClipboardReplaced()
        testRenameFieldPassthrough()
        // 清理临时目录
        try? fm.removeItem(at: base)
        let code: Int32 = failed == 0 ? 0 : 1
        writeE2ELines(["SUMMARY pass=\(passed) fail=\(failed) exit=\(code)"])
        return code
    }

    // MARK: 测试用例

    /// 核心场景：访达里 ⌘X 后再到目标文件夹 ⌘V，文件被移动而不是复制
    private func testCutMovesFiles() {
        let src = makeFolder("t1_src", files: ["a.txt": "A", "b.txt": "B"])
        let dst = makeFolder("t1_dst", files: [:])

        openFolder(src)
        postKey(kVK_A, flags: .maskCommand)   // 全选
        usleep(250_000)
        postKey(kVK_X, flags: .maskCommand)   // ⌘X：被 FinderCut 拦截
        let registered = waitUntil(2.0) { CutController.shared.currentState.active }
        record(registered, "剪切：⌘X 后进入“剪切待粘贴”状态")
        record(exists(src.appendingPathComponent("a.txt")) && exists(src.appendingPathComponent("b.txt")),
               "剪切：⌘X 后源文件原地未动")
        record(contents(src) == ["a.txt", "b.txt"], "剪切：源目录仍含 2 个文件", "实际 \(contents(src))")

        openFolder(dst)
        postKey(kVK_V, flags: .maskCommand)   // ⌘V：被 FinderCut 拦截，改发 ⌘⌥V
        let moved = waitUntil(3.0) {
            self.contents(dst) == ["a.txt", "b.txt"] && self.contents(src).isEmpty
        }
        record(moved, "剪切：⌘V 后文件移动到目标目录", "src=\(contents(src)) dst=\(contents(dst))")
        record(!CutController.shared.currentState.active, "剪切：移动完成后状态已清空")

        // 等剪贴板清理完成（0.45s）后再按 ⌘V：不应做任何事（Windows 剪切后剪贴板已空）
        usleep(900_000)
        postKey(kVK_V, flags: .maskCommand)
        usleep(500_000)
        record(contents(dst) == ["a.txt", "b.txt"], "剪切：移动后剪贴板已清空，再次 ⌘V 不会复制出副本", "dst=\(contents(dst))")
    }

    /// 回归：普通 ⌘C / ⌘V 复制粘贴不受影响
    private func testCopyUnaffected() {
        let src = makeFolder("t2_src", files: ["copy.txt": "C"])
        let dst = makeFolder("t2_dst", files: [:])

        openFolder(src)
        postKey(kVK_A, flags: .maskCommand)
        usleep(200_000)
        postKey(kVK_C, flags: .maskCommand)   // 普通复制
        usleep(300_000)
        openFolder(dst)
        postKey(kVK_V, flags: .maskCommand)   // 普通粘贴
        let copied = waitUntil(3.0) { self.exists(dst.appendingPathComponent("copy.txt")) }
        record(copied, "复制：普通 ⌘C / ⌘V 仍然是复制")
        record(exists(src.appendingPathComponent("copy.txt")), "复制：源文件保留")
    }

    /// 边界：⌘X 后剪贴板被别的内容替换，⌘V 应退回普通粘贴，不移动文件
    private func testClipboardReplaced() {
        let src = makeFolder("t3_src", files: ["move.txt": "M"])
        let dst = makeFolder("t3_dst", files: [:])

        openFolder(src)
        postKey(kVK_A, flags: .maskCommand)
        usleep(200_000)
        postKey(kVK_X, flags: .maskCommand)
        let registered = waitUntil(2.0) { CutController.shared.currentState.active }
        record(registered, "剪贴板替换：先正常进入剪切状态")

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("hello", forType: .string)   // 替换剪贴板

        openFolder(dst)
        postKey(kVK_V, flags: .maskCommand)
        usleep(600_000)
        record(exists(src.appendingPathComponent("move.txt")), "剪贴板替换：⌘V 不触发移动，源文件保留")
        record(!contents(dst).contains("move.txt"), "剪贴板替换：目标目录没有 move.txt（⌘V 交给系统按普通文本粘贴处理）", "实际 \(contents(dst))")
        record(!CutController.shared.currentState.active, "剪贴板替换：旧剪切状态已作废")
    }

    /// 边界：访达重命名输入框里按 ⌘X 不应被拦截成文件剪切
    private func testRenameFieldPassthrough() {
        let src = makeFolder("t4_src", files: ["rename.txt": "R"])

        openFolder(src)
        postKey(kVK_A, flags: .maskCommand)
        usleep(250_000)
        postKey(kVK_Return)                   // 回车进入重命名
        usleep(600_000)
        postKey(kVK_X, flags: .maskCommand)   // 输入框内 ⌘X：应放行
        usleep(400_000)
        record(!CutController.shared.currentState.active, "重命名输入框：⌘X 未被拦截为文件剪切")

        postKey(kVK_Escape)
        usleep(200_000)
        postKey(kVK_Escape)
        usleep(200_000)
    }

    // MARK: 工具

    private func record(_ ok: Bool, _ name: String, _ detail: String = "") {
        if ok {
            passed += 1
            writeE2ELines(["PASS  \(name)"])
        } else {
            failed += 1
            writeE2ELines(["FAIL  \(name)  \(detail)"])
        }
    }

    private func makeFolder(_ name: String, files: [String: String]) -> URL {
        let dir = base.appendingPathComponent(name, isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for (n, content) in files {
            try? content.write(to: dir.appendingPathComponent(n), atomically: true, encoding: .utf8)
        }
        return dir
    }

    private func exists(_ url: URL) -> Bool {
        fm.fileExists(atPath: url.path)
    }

    private func contents(_ dir: URL) -> Set<String> {
        Set((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
    }

    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            usleep(50_000)
        }
        return condition()
    }

    private func postKey(_ code: CGKeyCode, flags: CGEventFlags = []) {
        let src = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        usleep(25_000)
        up.post(tap: .cghidEventTap)
    }

    private func openFolder(_ url: URL) {
        NSWorkspace.shared.open(url)
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: finderBundleID).first {
                finder.activate(options: [.activateAllWindows])
            }
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == finderBundleID { break }
            usleep(50_000)
        }
        usleep(900_000)   // 等访达把窗口加载出来
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: finderBundleID).first {
            finder.activate(options: [.activateAllWindows])
        }
        usleep(250_000)
    }
}