# FinderCut

[![CI](https://github.com/skyxhs/FinderCut/actions/workflows/ci.yml/badge.svg)](https://github.com/skyxhs/FinderCut/actions/workflows/ci.yml) [![Release](https://img.shields.io/github/v/release/skyxhs/FinderCut)](https://github.com/skyxhs/FinderCut/releases/latest)

<img src="assets/AppIcon_1024.png" width="128" align="right" alt="FinderCut 图标">

让 macOS 访达（Finder）里的 **⌘X 真正“剪切”文件、⌘V “粘贴”（移动）**，像 Windows 的 Ctrl+X / Ctrl+V 一样。

纯原生 Swift 手写，无第三方依赖，仅一个菜单栏小工具（macOS 13+，LSUIElement，不占 Dock）。

## 特性

- 访达里选中文件按 **⌘X**（文件原地不动，进入“待移动”状态），到目标文件夹按 **⌘V** —— 文件被**移动**过去，不是复制
- 移动完成后自动清空剪贴板：再按 ⌘V 不会复制出“副本”，与 Windows 剪切语义一致
- 只在访达生效：其他 App、重命名等文本输入框、剪贴板已被别的内容替换时，一律按系统原本行为工作
- 菜单栏图标：开关功能 / 登录时自动启动 / 跳转辅助功能权限设置 / 退出
- 单实例锁（`flock`），重复启动不会出现两个图标

## 安装 / 构建

### 直接下载

到 [Releases](https://github.com/skyxhs/FinderCut/releases/latest) 下载 `FinderCut-*-macOS-arm64.zip`（macOS 13+，Apple Silicon），解压后把 `FinderCut.app` 拖进「应用程序」。首次打开请右键 → 打开（ad-hoc 签名、未公证），随后在 系统设置 → 隐私与安全性 → 辅助功能 中勾选 FinderCut。

### 从源码构建

需要 Xcode 命令行工具（`swiftc`）。

```bash
git clone https://github.com/skyxhs/FinderCut.git
cd FinderCut
./build.sh            # 编译 + ad-hoc 签名 + 安装到 ~/Applications/FinderCut.app
open ~/Applications/FinderCut.app
```

首次运行后在 **系统设置 → 隐私与安全性 → 辅助功能** 中打开 `FinderCut` 开关（授权后约 1.5 秒内自动生效，菜单栏图标由半透明变亮）。

> 应用为 ad-hoc 临时签名，**每次重新编译指纹（cdhash）都会变**，需要重新授权一次：
> `tccutil reset Accessibility local.findercut`，再启动并在「辅助功能」里打开开关。不重新编译、不移动 app 路径则长期有效。

## 原理

1. 用 `CGEventTap` 监听全局按键（需要「辅助功能」权限）。
2. 仅当**访达在最前面**且按下 **⌘X**（焦点不在重命名等文本框里）：
   拦截 ⌘X，改发 **⌘C** 让访达把文件放进剪贴板，并记下此刻剪贴板的 `changeCount` 作为状态。
3. 随后在访达里按 **⌘V** 时，如果剪贴板仍是当初那份文件（`changeCount` 一致且文件仍存在）：
   拦截 ⌘V，改发 **⌘⌥V**（访达自带的“移动到这里”），状态清空；0.45 秒后清空剪贴板。
4. 其他情况一律原样放行。

## 测试

```bash
./test.sh             # 单元 16 条 + 真实访达端到端 13 条 + 单实例 1 条
```

| 层 | 文件 | 说明 |
|---|---|---|
| 单元测试 | `UnitTests.swift` | 决策矩阵 16 条：非访达前台、重命名文本框、组合修饰键、剪贴板变化、文件已不存在等 |
| 端到端测试 | `E2ETests.swift` | 合成按键真实驱动访达 13 条：剪切=移动、普通复制不受影响、剪贴板替换、重命名输入框放行、移动后剪贴板清空等 |
| 单实例测试 | `test.sh` | 重复拉起后进程数仍为 1 |

- 单元测试可单独跑：`~/Applications/FinderCut.app/Contents/MacOS/FinderCut --unit-test`
- 端到端：`open -n ~/Applications/FinderCut.app --args --e2e`，日志 `~/Library/Logs/FinderCut.e2e.log`
- 运行日志：`~/Library/Logs/FinderCut.log`；完整测试报告：`~/Library/Logs/FinderCut.report.txt`
- 最近一次结果见 [`测试报告.txt`](测试报告.txt)

## 目录结构

| 文件 | 说明 |
|---|---|
| `Engine.swift` | 纯逻辑决策层：输入按键 + 状态 → 输出动作（可单测） |
| `main.swift` | 系统胶水：CGEventTap 监听、剪贴板、菜单栏、单实例锁、登录启动 |
| `UnitTests.swift` | 单元测试（`--unit-test`） |
| `E2ETests.swift` | 端到端测试（`--e2e`） |
| `test.sh` | 一键测试：单元 + 端到端 + 单实例 |
| `build.sh` | 一键编译 + 签名 + 安装 |
| `assets/` | 图标素材：AI 生成原图、`make_icons.py`（生成 iconset / icns / 菜单栏模板）、`FinderCut.icns`、`MenuBarIconTemplate*.png` |

## 卸载

退出 FinderCut，删除 `~/Applications/FinderCut.app`；若开了「登录时自动启动」，再删除 `~/Library/LaunchAgents/local.findercut.launcher.plist`，并在「辅助功能」列表里移除 FinderCut。

## License

[MIT](LICENSE)