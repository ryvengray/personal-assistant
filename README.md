<p align="center">
  <img src="macOS/Design/PAS-icon-source.png" width="112" height="112" alt="PAS Icon" />
</p>

<h1 align="center">PAS (Personal Assistant)</h1>

<p align="center">
  原生 macOS 效率启动器与开发者随身助手 —— 轻快、离线优先、开箱即用。
</p>

<p align="center">
  <a href="https://github.com/ryvengray/personal-assistant/releases/latest">
    <img src="https://img.shields.io/github/v/release/ryvengray/personal-assistant?style=flat-square&label=Release" alt="Latest Release" />
  </a>
  <img src="https://img.shields.io/badge/macOS-15.5%2B-blue?style=flat-square" alt="macOS 15.5+" />
  <img src="https://img.shields.io/badge/Arch-Apple%20Silicon%20%26%20Intel-green?style=flat-square" alt="Universal Binary" />
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-orange?style=flat-square" alt="SwiftUI + AppKit" />
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-lightgrey?style=flat-square" alt="MIT License" />
  </a>
</p>

---

## 下载安装

前往 [GitHub Releases](https://github.com/ryvengray/personal-assistant/releases/latest) 下载最新 Universal 通用版 `PAS-v*.dmg`（同时支持 Apple Silicon 与 Intel Mac），打开后将 `PAS.app` 拖入「应用程序」即可使用。

内置 **Sparkle 2** 自动更新，后续可在菜单栏 `✨ → 检查更新…` 一键升级。

---

## 界面预览

<p align="center">
  <img src="docs/screenshots/launcher.jpg" width="680" alt="主搜索框 · Liquid Glass 液态玻璃" />
  <br />
  <sub>原生 macOS Liquid Glass 液态玻璃主搜索栏（支持位置记忆与默认搜索引擎配置）</sub>
</p>

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/translate.jpg" alt="离线中英词典" />
      <br />
      <sub><b>离线中英词典</b> · 音标、释义与双语例句</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/clipboard.jpg" alt="剪贴板历史" />
      <br />
      <sub><b>剪贴板历史</b> · 文字与图片持久化、一键回填粘贴</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/scripts.jpg" alt="本地 Shell 脚本" />
      <br />
      <sub><b>本地 Shell 脚本</b> · 内置 8 个工具脚本与彩色实时日志</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/whiteboard.jpg" alt="白板与涂鸦" />
      <br />
      <sub><b>白板（Markdown / 涂鸦）</b> · 刷新归档与左侧历史抽屉</sub>
    </td>
  </tr>
  <tr>
    <td align="center" colspan="2">
      <img src="docs/screenshots/json.jpg" width="680" alt="JSON 查看与编辑" />
      <br />
      <sub><b>JSON 查看与编辑</b> · 语法高亮、格式化、压缩与剪贴板侧栏快速载入</sub>
    </td>
  </tr>
</table>

---

## 核心功能

### 1. 快速启动与计算
- **应用搜索**：支持中英文、拼音与首字母检索本机应用，按回车秒开；支持浏览器搜索兜底。
- **实时计算器**：输入四则运算表达式（如 `18.5 * (3 + 2)`）即时得出结果，回车一键复制。

### 2. 截屏与桌面悬浮（`shot` / `⌥A`）
- **智能选区**：基于 `ScreenCaptureKit` 冻结 Retina 画面，悬停自动锁定桌面窗口（单击即选）、拖拽自由框选、`⌘A` 全屏、8 向缩放与坐标微调。
- **屏幕取色**：框选前实时显示色块、HEX 色值与坐标，按 `C` 一键复制色值。
- **完整标注**：矩形、椭圆、箭头、画笔、像素马赛克打码、行内文字标注与 `⌘Z` 撤销。
- **离线 OCR**：内置 Apple Vision 中英文字识别，一键提取选区文字到剪贴板。
- **桌面悬浮置顶（`P`）**：将截屏以圆角阴影浮窗置顶悬浮在任意桌面空间；支持任意拖拽移动、滚轮平滑缩放（25%～400%）、透明度调节、双击复制、OCR 识别与多浮窗管理。

### 3. Markdown 白板与涂鸦（`board` / `⌥B`）
- **文字模式（默认 Markdown）**：编辑态实时 Markdown 语法高亮、支持等宽字体切换（适合查看日志/代码）；按 `⌘E` 切换渲染预览，支持标题、表格、代码块一键复制及**可点击勾选的待办复选框**。
- **涂鸦模式**：暗色点阵画布、平滑曲线绘制、画笔/橡皮擦、6 色 3 档笔触、撤回/重做（`⌘Z` / `⌘⇧Z`），支持一键复制为 PNG 图片。
- **刷新归档 & 历史抽屉**：点击「刷新」（`⌘R`）自动保存当前内容并开启空白页；展开左侧历史抽屉（`⌘\`）可预览文字摘要与涂鸦缩略图、随时载入或删除，本地自动持久化。

### 4. 本地 Shell 脚本执行器（`scripts` / `⌥S`）
- **8 个开箱即用的内置脚本**：
  - `port <端口>`：查看指定端口占用进程与命令行，底部提供**一键复制进程号（PID）**与**快捷 Kill** 按钮
  - `kill [-9] <PID>`：安全结束单个或多个进程（默认 `SIGTERM`，支持 `-9` / `-f` 强制结束）
  - `ports`：列出本机所有监听中的 TCP 端口与对应进程
  - `ip`：查看局域网 IP、默认出口、网关、DNS、系统代理与公网 IP
  - `sysinfo`：CPU、内存、磁盘、电池与开机时长速览
  - `topcpu`：CPU 与内存占用 Top 10 进程
  - `disk`：磁盘空间及 Xcode / Homebrew / npm / Docker 等常见开发缓存体积统计
  - `devcheck`：一键检测 Git / Node / Python / Go / Rust / Docker 等开发工具版本
- **自定义脚本**：支持导入本地 `.sh` / `.zsh` / `.bash` / `.py` 等脚本，支持命令行传参（如 `scripts deploy --env prod`），实时流式输出带 ANSI 与语义高亮的彩色日志。

### 5. 剪贴板历史（`clipboard`）
- 自动捕获文字与图片（PNG / TIFF / JPEG / GIF / HEIC），默认本地持久化保存 30 天、最多 50 条。
- 支持关键词过滤，选中条目后自动切回原应用并粘贴完整内容。

### 6. 离线中英词典（`translate`）与 JSON 编辑器（`json`）
- **离线词典**：完全离线查词，自动识别中英方向，展示音标、释义与双语例句，无需 API Key（详见 [macOS/DICTIONARY.md](macOS/DICTIONARY.md)）。
- **JSON 查看与编辑**：支持语法高亮、格式化美化、压缩、站内搜索（`⌘F`）以及侧边栏直接载入剪贴板内容。

---

## 默认快捷键

所有快捷键均可在「设置 → 通用 → 快捷键」中自由录制、修改或新增任意「快捷键 → 预填文本」规则。

| 快捷键 | 功能 | 说明 |
| --- | --- | --- |
| `⌘ Space` | 打开 / 隐藏助手 | 需在系统设置中关闭或修改聚焦搜索的同一快捷键 |
| `⌥ A` | 截屏 | 立即进入全屏交互截屏与标注 |
| `⌥ B` | 白板 | 打开 Markdown 文字 / 涂鸦白板 |
| `⌥ S` | 本地脚本 | 打开脚本列表，支持输入脚本名与参数执行 |
| `⌘ ⇧ T` | 快速查词 | 默认预填 `translate` 进入离线词典 |
| `Esc` | 返回 / 收起 | 逐级退出当前视图并收起面板 |

---

## 系统权限说明

- **屏幕录制**（用于截屏）：首次使用截屏时系统会提示授权，在「系统设置 → 隐私与安全性 → 屏幕录制」中开启 `PAS` 即可。
- **辅助功能**（用于剪贴板历史自动粘贴）：若希望选中剪贴板条目后自动粘贴回原应用，请在「系统设置 → 隐私与安全性 → 辅助功能」中开启 `PAS`。

---

## 项目结构

```text
.
├── LICENSE
├── README.md
├── docs/
│   └── screenshots/                        # README 展示截图
└── macOS/
    ├── DICTIONARY.md                       # 离线词典数据来源与构建说明
    ├── Design/
    │   └── PAS-icon-source.png             # 应用图标源文件
    ├── PersonalAssistant.xcodeproj/        # Xcode 工程（自动同步源码目录）
    ├── PersonalAssistant/
    │   ├── App/                            # 应用入口、菜单栏与启动器面板控制
    │   ├── Models/                         # 数据模型与词典许可信息
    │   ├── Services/                       # 截屏、白板、脚本执行、剪贴板、词典、快捷键、更新
    │   ├── Views/                          # SwiftUI 界面与桌面悬浮窗
    │   ├── Assets.xcassets/                # 应用图标资源
    │   ├── Resources/                      # 词典许可与本地生成的 dictionary.sqlite
    │   └── AssistantStore.swift            # 全局状态协调中心
    ├── Scripts/
    │   ├── build_dictionary.py             # 离线词典数据库构建脚本
    │   ├── build_dmg.sh                    # Universal DMG 打包与签名校验脚本
    │   └── publish_release.sh              # 版本递增、Sparkle 签名与 GitHub Release 发布脚本
    └── Tests/                              # 可独立运行的 CLI 回归测试套件
```

---

## 本地开发与构建

### 环境要求
- macOS 15.5+
- Xcode 16+（支持 Swift 5 / SwiftUI / ScreenCaptureKit / Vision）

### 1. 准备离线词典（可选）
`dictionary.sqlite`（约 119 MB）未提交至 Git。如需启用离线词典，请参考 [macOS/DICTIONARY.md](macOS/DICTIONARY.md) 运行 `macOS/Scripts/build_dictionary.py` 生成。

### 2. 使用 Xcode 运行
打开 `macOS/PersonalAssistant.xcodeproj`，在 **Signing & Capabilities** 中选择你的开发团队，选择 **My Mac** 后运行即可。

> Debug 构建使用 `com.ryven.personalassistant.debug`，Release DMG 使用 `com.ryven.personalassistant`，两者在系统隐私权限中相互独立。

### 3. 命令行编译检查
```sh
xcodebuild -project macOS/PersonalAssistant.xcodeproj \
  -scheme PersonalAssistant -configuration Debug \
  -derivedDataPath /tmp/personal-assistant-build \
  build CODE_SIGNING_ALLOWED=NO
```

### 4. 构建安装包与发布
```sh
# 本地构建 Universal DMG（产物位于 dist/PAS.dmg）
zsh macOS/Scripts/build_dmg.sh

# 递增版本、Sparkle 签名并发布 GitHub Release
zsh macOS/Scripts/publish_release.sh --patch --notes "更新说明"
```

---

## 致谢与开源许可

- 本项目源码采用 [MIT License](LICENSE) 开源。
- 自动更新框架采用 [Sparkle](https://sparkle-project.org/)。
- 离线词典数据来源与各自许可详见 [macOS/DICTIONARY.md](macOS/DICTIONARY.md) 及 [Dictionary-LICENSES.txt](macOS/PersonalAssistant/Resources/Dictionary-LICENSES.txt)。
