# Personal Assistant

原生 macOS 个人助手。macOS 客户端放在 `macOS/` 下，项目根目录为未来后端服务预留。

## 项目结构

```text
macOS/
├── PersonalAssistant/          # SwiftUI App、服务、视图和资源
├── PersonalAssistant.xcodeproj # Xcode 工程
├── Scripts/                    # 本地词典构建脚本
├── Tests/                      # 可独立运行的回归检查
└── DICTIONARY.md               # 离线词典来源与许可
```

## 运行

用 Xcode 打开 `macOS/PersonalAssistant.xcodeproj`，选择 **My Mac** 后运行。首次使用请在「系统设置 → 键盘 → 键盘快捷键 → 聚焦」关闭或改掉系统的 `⌘ Space`，让本应用接管它。

也可以在终端进行无签名 Debug 构建：

```sh
xcodebuild -project macOS/PersonalAssistant.xcodeproj \
  -scheme PersonalAssistant -configuration Debug \
  -derivedDataPath /private/tmp/personal-assistant-build \
  build CODE_SIGNING_ALLOWED=NO
```

功能：

- 菜单栏常驻与开机启动开关（macOS 26+）
- 可录制和修改全局唤起快捷键（默认 `⌘ Space`）、Esc 关闭
- 自动搜索和启动 `/Applications`、`/System/Applications` 中的 App
- 四则运算（如 `18.5 * (3 + 2)`）
- `translate 文本` 离线中英查词，提供词库音标和双语例句；详见 [离线词典说明](macOS/DICTIONARY.md)
- `json` / `json { ... }` 美化和编辑 JSON
- `clipboard` 剪贴板历史：自动记录文字和图片，默认持久化保存 30 天、最多 50 条；长文字仅在列表中折叠显示，点击或按回车会复制完整原文。支持 PNG、TIFF、JPEG、GIF 与 HEIC 图片。输入 `clipboard 关键词` 可过滤历史，英文不区分大小写。
- 可添加短命令别名，并为任意预填文本录制独立快捷键

交互：失焦时面板会收起但保留当前内容；再次按 `⌘ Space` 恢复。面板显示时再次按 `⌘ Space` 会收起。`Esc` 会逐级撤销输入、退出工具，最后收起面板。

在“设置 → 插件 → 剪贴板”中可以关闭持久化、选择保留天数和最大条数，或只清空助手保存的历史（不会清空系统当前剪贴板）。

在“设置 → 通用 → 快捷键”中可以录制主唤起快捷键，也能添加任意“快捷键 → 预填文本”规则。按下自定义快捷键会打开助手、填入文本并追加一个空格；例如为 `clipboard` 录制 `⌥C`，即可直接进入剪贴板插件。预填文本不必是插件命令，也可以是任意常用输入。录制时请使用至少一个 `⌘`、`⌥` 或 `⌃` 修饰键；发生系统或其他应用的冲突时，设置页会提示。

## 离线词典资源

`dictionary.sqlite` 是本地生成的约 119MB 数据文件，已被 Git 忽略，避免普通 Git 托管平台的单文件大小限制。克隆项目后如需启用离线翻译，请按 [词典说明](macOS/DICTIONARY.md) 运行构建脚本；应用运行时不需要网络。

## 生成安装包

本机具备词典资源后，可生成可拖拽安装的 DMG：

```sh
zsh macOS/Scripts/build_dmg.sh
```

产物为 `dist/PersonalAssistant.dmg`。打开后，把 `PersonalAssistant.app` 拖到“应用程序”快捷方式即可安装。该脚本生成的是本机未签名、未公证版本；第一次打开如被系统拦截，请在“系统设置 → 隐私与安全性”确认打开。

## Git 约定

`.gitignore` 已排除 Xcode 用户状态、构建产物、系统杂项和可再生的词典数据库。源码、工程文件、测试、词典构建脚本与许可说明会纳入版本控制。
