import Foundation

// MARK: - 单元测试：决策引擎（纯逻辑，不触碰真实系统）

private var unitPass = 0
private var unitFail = 0

private func check(_ name: String, _ actual: KeyAction, _ expected: KeyAction) {
    if actual == expected {
        unitPass += 1
        print("PASS  \(name)")
    } else {
        unitFail += 1
        print("FAIL  \(name)  期望 \(expected) 实际 \(actual)")
    }
}

func runUnitTests() -> Int32 {
    print("== FinderCut 单元测试：DecisionEngine ==")

    let cmdX = KeyInput(keyCode: KeyCode.x, modifiers: .command, isRepeat: false)
    let cmdV = KeyInput(keyCode: KeyCode.v, modifiers: .command, isRepeat: false)
    let cmdXRepeat = KeyInput(keyCode: KeyCode.x, modifiers: .command, isRepeat: true)
    let cmdC = KeyInput(keyCode: KeyCode.c, modifiers: .command, isRepeat: false)
    let idle = CutState.idle
    let active = CutState(active: true, changeCount: 42)

    // 基础：仅访达生效
    check("非访达前台按 ⌘X → 放行",
          DecisionEngine.decide(key: cmdX, state: idle, isFinderFrontmost: false, isEditingText: false,
                                pasteboardChangeCount: 1, pasteboardHasExistingFiles: false), .passThrough)
    check("访达前台按 ⌘X → beginCut",
          DecisionEngine.decide(key: cmdX, state: idle, isFinderFrontmost: true, isEditingText: false,
                                pasteboardChangeCount: 1, pasteboardHasExistingFiles: false), .beginCut)
    check("访达前台按住 ⌘X 重复事件 → swallow",
          DecisionEngine.decide(key: cmdXRepeat, state: idle, isFinderFrontmost: true, isEditingText: false,
                                pasteboardChangeCount: 1, pasteboardHasExistingFiles: false), .swallow)
    check("访达重命名输入框内 ⌘X → 放行（不拦截）",
          DecisionEngine.decide(key: cmdX, state: idle, isFinderFrontmost: true, isEditingText: true,
                                pasteboardChangeCount: 1, pasteboardHasExistingFiles: false), .passThrough)
    check("⌘⇧X 不拦截",
          DecisionEngine.decide(key: KeyInput(keyCode: KeyCode.x, modifiers: [.command, .shift], isRepeat: false),
                                state: idle, isFinderFrontmost: true, isEditingText: false,
                                pasteboardChangeCount: 1, pasteboardHasExistingFiles: false), .passThrough)
    check("⌘C 不拦截",
          DecisionEngine.decide(key: cmdC, state: idle, isFinderFrontmost: true, isEditingText: false,
                                pasteboardChangeCount: 1, pasteboardHasExistingFiles: false), .passThrough)
    check("单独按 X 不拦截",
          DecisionEngine.decide(key: KeyInput(keyCode: KeyCode.x, modifiers: [], isRepeat: false),
                                state: idle, isFinderFrontmost: true, isEditingText: false,
                                pasteboardChangeCount: 1, pasteboardHasExistingFiles: false), .passThrough)

    // ⌘V 的判定
    check("未剪切过，⌘V → 放行（普通粘贴）",
          DecisionEngine.decide(key: cmdV, state: idle, isFinderFrontmost: true, isEditingText: false,
                                pasteboardChangeCount: 42, pasteboardHasExistingFiles: true), .passThrough)
    check("⌘X 后剪贴板未变、文件仍在，⌘V → pasteAsMove",
          DecisionEngine.decide(key: cmdV, state: active, isFinderFrontmost: true, isEditingText: false,
                                pasteboardChangeCount: 42, pasteboardHasExistingFiles: true), .pasteAsMove)
    check("⌘X 后剪贴板被替换（changeCount 变化），⌘V → 放行",
          DecisionEngine.decide(key: cmdV, state: active, isFinderFrontmost: true, isEditingText: false,
                                pasteboardChangeCount: 43, pasteboardHasExistingFiles: true), .passThrough)
    check("⌘X 后文件已被移走/删除，⌘V → 放行",
          DecisionEngine.decide(key: cmdV, state: active, isFinderFrontmost: true, isEditingText: false,
                                pasteboardChangeCount: 42, pasteboardHasExistingFiles: false), .passThrough)
    check("重命名输入框内 ⌘V（有剪切状态）→ 放行",
          DecisionEngine.decide(key: cmdV, state: active, isFinderFrontmost: true, isEditingText: true,
                                pasteboardChangeCount: 42, pasteboardHasExistingFiles: true), .passThrough)
    check("⌥⌘V 不拦截（访达自带移动）",
          DecisionEngine.decide(key: KeyInput(keyCode: KeyCode.v, modifiers: [.command, .option], isRepeat: false),
                                state: active, isFinderFrontmost: true, isEditingText: false,
                                pasteboardChangeCount: 42, pasteboardHasExistingFiles: true), .passThrough)
    check("⌃V 不拦截",
          DecisionEngine.decide(key: KeyInput(keyCode: KeyCode.v, modifiers: .control, isRepeat: false),
                                state: active, isFinderFrontmost: true, isEditingText: false,
                                pasteboardChangeCount: 42, pasteboardHasExistingFiles: true), .passThrough)
    check("非访达前台 ⌘V（有剪切状态）→ 放行",
          DecisionEngine.decide(key: cmdV, state: active, isFinderFrontmost: false, isEditingText: false,
                                pasteboardChangeCount: 42, pasteboardHasExistingFiles: true), .passThrough)

    // 状态机语义：移动一次后状态清空，再按 ⌘V 不能重复移动
    let afterMove = CutState.idle
    check("移动完成后状态已清空，再次 ⌘V → 放行",
          DecisionEngine.decide(key: cmdV, state: afterMove, isFinderFrontmost: true, isEditingText: false,
                                pasteboardChangeCount: 42, pasteboardHasExistingFiles: true), .passThrough)

    print("SUMMARY unit pass=\(unitPass) fail=\(unitFail)")
    return unitFail == 0 ? 0 : 1
}