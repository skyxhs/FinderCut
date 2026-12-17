import Foundation

// MARK: - 纯逻辑决策层（不依赖任何系统状态，可单元测试）

/// 修饰键（只关心与快捷键判定有关的四个）
struct Modifier: OptionSet, Equatable {
    let rawValue: Int
    static let command = Modifier(rawValue: 1 << 0)
    static let option  = Modifier(rawValue: 1 << 1)
    static let control = Modifier(rawValue: 1 << 2)
    static let shift   = Modifier(rawValue: 1 << 3)
}

/// 一次按键输入
struct KeyInput: Equatable {
    let keyCode: Int64
    let modifiers: Modifier
    let isRepeat: Bool
}

/// 需要的虚拟键码（macOS ANSI 键位）
enum KeyCode {
    static let x: Int64 = 7
    static let c: Int64 = 8
    static let v: Int64 = 9
}

/// 决策结果
enum KeyAction: Equatable {
    /// 原样放行给当前 App
    case passThrough
    /// 吞掉该按键（按住不放产生的重复事件）
    case swallow
    /// 吞掉 ⌘X，改发 ⌘C，并开始登记“剪切待粘贴”状态
    case beginCut
    /// 吞掉 ⌘V，改发 ⌘⌥V（访达“移动到这里”）
    case pasteAsMove
}

/// “剪切待粘贴”状态：active 表示处于剪切后的等待粘贴阶段；
/// changeCount 是按下 ⌘X 时剪贴板的编号，用于确认 ⌘V 时剪贴板仍是当初那份文件。
struct CutState: Equatable {
    var active: Bool = false
    var changeCount: Int = -1

    static let idle = CutState(active: false, changeCount: -1)
}

/// 决策引擎：所有条件判断集中在这里，返回应该执行的动作。
enum DecisionEngine {
    /// - Parameters:
    ///   - key: 本次按键（键码、修饰键、是否按住重复）
    ///   - state: 当前的剪切状态
    ///   - isFinderFrontmost: 访达是否在最前面
    ///   - isEditingText: 焦点是否在文本输入框里（例如访达重命名）
    ///   - pasteboardChangeCount: 当前剪贴板的 changeCount
    ///   - pasteboardHasExistingFiles: 剪贴板是否包含仍然存在于磁盘上的文件 URL
    static func decide(
        key: KeyInput,
        state: CutState,
        isFinderFrontmost: Bool,
        isEditingText: Bool,
        pasteboardChangeCount: Int,
        pasteboardHasExistingFiles: Bool
    ) -> KeyAction {
        guard isFinderFrontmost else { return .passThrough }

        // ⌘X：访达里非文本焦点 → 剪切
        if key.keyCode == KeyCode.x && key.modifiers == .command && !isEditingText {
            return key.isRepeat ? .swallow : .beginCut
        }

        // ⌘V：仅当之前按过 ⌘X、剪贴板仍是那批有效文件、且不在编辑文本时 → 移动
        if key.keyCode == KeyCode.v && key.modifiers == .command && !isEditingText {
            if state.active && state.changeCount == pasteboardChangeCount && pasteboardHasExistingFiles {
                return .pasteAsMove
            }
        }

        return .passThrough
    }
}