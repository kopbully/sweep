# Sweep — 安静的 macOS 空间管家

<p align="center">
  <img src="docs/logo.jpg" alt="Sweep 图标" width="160">
</p>

> 参考 [Nivo](https://app.nivoclean.com)（Mole CLI 的商业壳）的产品思路，用 **Swift + SwiftUI** 做的本地原生桌面应用。无遥测、不上传任何数据：所有扫描与文件操作都在本机完成；唯一的联网动作是你在「卸载 → 检查更新」里主动点击后，抓取对应应用自己的官方更新源（只读，不安装、不上传）。

<p align="center">
  <a href="https://github.com/kopbully/sweep/stargazers"><img src="https://img.shields.io/github/stars/kopbully/sweep?style=social" alt="Stars"></a>
  <img src="https://img.shields.io/badge/platform-macOS%2013%2B-blue" alt="平台">
  <a href="https://github.com/kopbully/sweep/releases/latest"><img src="https://img.shields.io/badge/下载-通用版%20Intel%20%2B%20Apple%20Silicon-2ea043" alt="下载通用版"></a>
  <img src="https://img.shields.io/badge/Swift-5.9-FA7343?logo=swift&logoColor=white" alt="Swift">
  <img src="https://img.shields.io/github/license/kopbully/sweep" alt="许可证">
  <img src="https://img.shields.io/github/last-commit/kopbully/sweep" alt="最近提交">
  <!-- 全功能开放，无付费墙或授权门控 -->
</p>

<p align="center">
  <img src="docs/black-hole-demo.gif" alt="Sweep 桌面黑洞：拖入文件即被吸入废纸篓" width="340">
</p>

## ✨ 桌面黑洞：把文件拖进黑洞，安静地消失

Sweep 在你桌面上藏了一个会发光的 **黑洞**——把任意文件或文件夹从 Finder 拖进去，它会被吸入、螺旋拉伸、缩成光点，然后送进系统「废纸篓」（可恢复）。不是永久删除，也不是命令行 `rm`，只是让「扔掉东西」这件事变得好玩一点。

- **拖入即回收**：从 Finder 拖入本地文件 / 文件夹，由 AppKit 接收并调用系统 `trashItem` 移入废纸篓；失败的条目会回弹并说明原因。
- **真实物理感**：暖色吸积盘、光子环与漂浮星点，指针靠近时盘面与光晕会响应；文件图标旋转、拉伸、缩小被吸入。
- **不抢点击**：黑洞悬浮窗在指针圈外时四角空白直接穿透到桌面，平时不挡事；只在拖拽进行时才接管接收，保证文件一定落得进来。
- **桌面只留一个**：单实例守卫（内核 `flock`）保证全屏只有一个黑洞，第二个进程会唤起已有窗口后自行退出。
- **克制与安全**：此入口不使用永久删除或管理员回退；关键目录与凭据位置受到保护，误拖也有反悔余地。

<p align="center">
  <img src="docs/app-overview.jpg" alt="Sweep 主界面" width="760">
</p>

## 主功能一览

Sweep 是一个 **完全在本机运行** 的 macOS 空间管家，把「腾空间、看状态、卸应用、清隐私、管智能体项目」收进一个原生窗口。十四个模块按侧栏分六组：

### 🧹 空间 —— 释放被占用的容量

<table>
<tr><td width="280" valign="top"><img src="docs/feature-clean.jpg" width="280" alt="清理"></td><td valign="top">

**清理** — 扫描 25 类可重建缓存（浏览器、Xcode、npm/pip/uv/Homebrew/Gradle 等），默认勾选全部可清理项，一键释放。

</td></tr>
<tr><td width="280" valign="top"><img src="docs/feature-large-files.jpg" width="280" alt="大文件"></td><td valign="top">

**大文件** — 按 100 MB / 500 MB / 1 GB / 5 GB 门槛找出单个大文件，边扫边出结果，批量移入废纸篓。

</td></tr>
<tr><td width="280" valign="top"><img src="docs/feature-duplicates.jpg" width="280" alt="重复文件"></td><td valign="top">

**重复文件** — 大小分桶 → 首尾 64 KB 摘要 → 全文件 SHA256 三段校验，只归组逐字节一致的文件。

</td></tr>
<tr><td width="280" valign="top"><img src="docs/feature-analyze.jpg" width="280" alt="磁盘分析"></td><td valign="top">

**磁盘分析** — 列表 / 矩形树图 / 旭日图三种视图看空间去向，逐层钻取，右键移入废纸篓。

</td></tr>
</table>

### ⚙️ 系统 —— 看清并维护本机状态

<table>
<tr><td width="280" valign="top"><img src="docs/feature-status.jpg" width="280" alt="监控"></td><td valign="top">

**监控** — 每秒采样 CPU、内存、磁盘、上下行流量、电池/电源，带 60 秒实时曲线、健康分与进程列表；另设历史趋势面板，四种指标 × 五个时间窗口（1 分钟～7 天）可切换，数据本地持久化、随重启累积。

</td></tr>
<tr><td width="280" valign="top"><img src="docs/feature-optimize.jpg" width="280" alt="优化"></td><td valign="top">

**优化** — DNS 刷新、缩略图清理、旧日志修剪、清空废纸篓等 6 个维护任务。

</td></tr>
<tr><td width="280" valign="top"><img src="docs/feature-startup.jpg" width="280" alt="启动项"></td><td valign="top">

**启动项** — 扫描三个 LaunchAgents / LaunchDaemons 目录，体检失效项，一键停用可恢复。

</td></tr>
<tr><td width="280" valign="top"><img src="docs/feature-memory.jpg" width="280" alt="内存"></td><td valign="top">

**内存** — 应用 / 联动 / 压缩 / 交换构成、压力等级、进程排行，可调用系统 `purge` 整理可回收内存。

</td></tr>
</table>

### 🗑️ 应用 —— 干净卸载

<table>
<tr><td width="280" valign="top"><img src="docs/feature-uninstall.jpg" width="280" alt="卸载"></td><td valign="top">

**卸载** — 列出 `/Applications` 与 `~/Applications` 应用，按 Bundle ID／应用名找出 `~/Library` 残留，本体与残留一起进废纸篓。

**残留清理** — 侧栏「应用 → 残留清理」独立模块，收两类尾巴：

- **已卸载应用残留（agent 等）** — 应用本体被拖走后，`~/Library` 里往往还躺着 `Application Support`、`Logs`、`Caches`、`Preferences` 等尾巴。Sweep 用一份已知清单（已收录 OpenClaw、Hermes 等）先精准命中这些"孤儿"，并预留可选的通用自动发现（实验开关，默认关，避免把仍在用的 app 数据误判为残骸）。命中的残留同样走废纸篓，可恢复。
- **开发项目残留** — 装了一堆 agent、攒了一堆项目后，仓库里常残留 `node_modules`、`.build`、`dist`、`.venv`、`target` 这类可重建的构建缓存，整项目目录也越堆越多。Sweep 扫描你指定的开发目录（默认 `~/Developer`、`~/Projects` 等真实存在的目录），先把构建缓存列出来放心清（删了重新安装 / 编译会再生），再把"超过 N 天没动过"的项目单独列出、按最久未修改排序，整目录删除需逐条确认，且一律进废纸篓可恢复。扫描根可在界面里增删。

</td></tr>
</table>

### 📝 记录 —— 可追溯、可清理痕迹

<table>
<tr><td width="280" valign="top"><img src="docs/feature-privacy.jpg" width="280" alt="隐私清理"></td><td valign="top">

**隐私清理** — 浏览器缓存 / 历史 / Cookie、最近使用、崩溃报告、Shell 历史、剪贴板，按安全等级分级。

</td></tr>
<tr><td width="280" valign="top"><img src="docs/feature-history.jpg" width="280" alt="操作历史"></td><td valign="top">

**操作历史** — 每次删除与系统改动写入结构化日志，按天分组、按类型筛选、可导出 CSV。

</td></tr>
</table>

## 5 秒上手

1. **跑起来**：直接下载 [最新版通用二进制](https://github.com/kopbully/sweep/releases/latest) 的 `Sweep-<版本>-universal.zip`，解压后把 `Sweep.app` 拖进「应用程序」即可——**一份安装包同时支持 Intel 与 Apple Silicon**（macOS 13+）。想从源码构建：`swift build && .build/debug/Sweep` 直接起 GUI；或 `zsh Scripts/make_app.sh` 打包安装到 `/Applications/Sweep.app`（装 Command Line Tools 即可，无需完整 Xcode）。源码树不再产出第二份 `.app`。
2. **看状态**：打开默认在「监控」，CPU / 内存 / 磁盘 / 流量 / 电池每秒刷新；磁盘飘红就点「分析」看是谁占着空间。
3. **腾空间**：进「清理」一键清掉可重建缓存；进「大文件 / 重复文件」挑大的、重复的批量移入废纸篓。
4. **卸应用**：进「卸载」，本体连同 `~/Library` 残留一起进废纸篓，不留尾巴。
5. **玩黑洞**：侧栏点「隐藏桌面黑洞」放出悬浮黑洞，从 Finder 把不要的文件拖进去——吸入、消失、进废纸篓。

所有扫描与文件操作都在本机完成，无遥测、不上传数据；「卸载」模块的「检查更新」会在你主动点击时访问对应应用的官方更新源，仅此一项联网。

参考 [Nivo](https://app.nivoclean.com)（Mole CLI 的商业壳）的产品思路，用 **Swift + SwiftUI** 做的一个本地原生桌面应用。十四个模块分六组：

| 模块 | 功能 |
|------|------|
| **清理 Clean** | 扫描浏览器与应用缓存、Xcode DerivedData/模拟器缓存、npm/pip/uv/Homebrew/Gradle 等 25 类可重建缓存。扫描完成后默认勾选全部可清理项，主按钮直接显示项数与体积；被占用、只读或需手动确认的项目默认不勾。 |
| **大文件 Large files** | 按 100 MB / 500 MB / 1 GB / 5 GB 门槛找出单个文件，边扫边出结果，可批量移入废纸篓。隐藏目录与缓存树不在范围内。 |
| **重复文件 Duplicates** | 大小分桶 → 首尾 64 KB 摘要 → 全文件 SHA256 三段校验，只有逐字节一致才归组；默认保留修改时间最早的一份。 |
| **磁盘分析 Analyze** | 列表 / 矩形树图 / 旭日图三种视图看空间去向，逐层钻取，右键可移入废纸篓；可按需做一次 Mole 子树洞察，补出跨层级大文件速览、文件总数与最后访问时间。 |
| **智能体项目 Agent projects** | 识别 Claude Code、Codex、Cursor、MCP、LangChain、LlamaIndex、CrewAI 等项目，检查 README、Git、锁文件与配置模板遗漏；分开管理开发残留、项目散落文件和聊天文件。 |
| **监控 Status** | 一秒采样：CPU、内存、磁盘、上下行流量、电池/电源、负载、开机时长，每项带 60 秒 sparkline；健康分与进程列表，并接入 Mole 的硬件规格、核心构成与各卷 SMART / 外接识别。 |
| **优化 Optimize** | 6 个维护任务：DNS 刷新、Quick Look 缩略图清理、旧日志修剪、清空废纸篓、下载目录安装包清理、系统日志修剪。 |
| **启动项 Startup** | 扫描三个 LaunchAgents/LaunchDaemons 目录，体检出程序已不存在或配置为空的失效项并一键停用（可恢复），用户级可停用与恢复，系统级只读。 |
| **内存 Memory** | 应用/联动/压缩/交换内存构成、压力等级、进程占用排行；「整理可回收内存」调用系统 purge（需管理员密码）。 |
| **卸载 Uninstall** | 列出 `/Applications` 与 `~/Applications`（含 Utilities 一层子目录）的应用与体积，按 Bundle ID／应用名找出散落在 `~/Library` 的残留，本体与残留一起进废纸篓；目录不可写的装机应用会请求一次管理员授权，界面上提前说明这一步不可恢复。Sweep 自己不会出现在清单里；另用 Mole 应用清单做只读交叉校验，提示常规扫描路径之外的应用。 |
| **残留清理 Leftovers** | 侧栏「应用」组独立模块。已卸载应用残留：已知清单（OpenClaw、Hermes 等）+ 实验性通用发现，扫出 agent / 已卸载应用留在 `~/Library` 的孤儿目录。开发项目残留：扫描指定开发目录里的 `node_modules`/`.venv`/`target` 等可重建构建缓存一键清，疑似废弃项目按最久未修改排序、逐条确认后整体进废纸篓。 |
| **隐私清理 Privacy** | 浏览器缓存、历史、Cookie，以及最近使用、崩溃报告、Shell 历史、剪贴板；按「安全 / 丢记录 / 会退出登录」分级。 |
| **操作历史 History** | 每次删除与系统改动写入结构化 `history.jsonl`，界面同时解析旧版日志，按天分组、按类型筛选、可导出 CSV。 |

## 构建与运行

```bash
# 开发调试（swift run launch GUI application）
swift build && .build/debug/Sweep

# 首次打包前：准备 Mole 独立后端（需要 Go，见下文）
MOLE_SRC=/path/to/Mole zsh Scripts/prepare_mole_backend.sh

# 直接打包安装到 /Applications/Sweep.app（全机只有这一份）
zsh Scripts/make_app.sh          # 默认 release
open /Applications/Sweep.app
```

要求：macOS 13+，Apple Command Line Tools（无需完整 Xcode）；准备 Mole 后端时另需 Go（版本见 Mole 的 `go.mod`）。

## Mole 只读诊断（融入现有模块）

Sweep 把 [Mole](https://github.com/tw93/Mole) 作为**独立程序**随包分发，但**不单独设模块页面**。它的三份只读 JSON 按职责注入已有模块，只补 Sweep 原本没有的信息，不重复实现进程列表、内存曲线、体积占比等能力。

| 落在哪 | Mole 补充了什么 |
|---|---|
| **监控** | 机型、处理器型号、P/E 核构成、内存与磁盘规格、macOS 版本；各挂载卷的占用、外接识别与 SMART 状态；Mole 的健康诊断语。 |
| **磁盘分析** | 对当前目录做一次只读子树分析，给出大文件速览、文件总数与最后访问时间；只在点开时计算，点击可在 Finder 定位，不提供删除。 |
| **卸载** | 应用清单交叉校验，列出 Mole 识别到但 Sweep 常规路径没覆盖到的应用，仅供核对，不作为卸载依据。 |

- **边界**：Sweep 是 MIT，Mole 是 GPL-3.0。两者不链接、不合并源码；`MoleBridge.swift` 用 `Process` 启动 `Contents/Resources/Mole/mole`，从 stdout 读 JSON；`MoleInsights.swift` 提供共享数据源（`MoleDiagnostics`）并把结果分发给三个原生模块，同一份快照跨页面复用。
- **白名单**：只注册 `--version`、`status --json`、`analyze --json <目录>`、`uninstall --list`。Mole 的 `clean` / `purge` / `installer` / `slim` / `optimize` / `uninstall`（不带 `--list`）等会改动磁盘的命令一律不暴露；分析前校验目录真实存在，参数以数组直传不经 shell，所有调用写入操作日志，超时自动终止进程。清理、卸载与优化仍由 Sweep 自己的模块负责并保留逐项确认。
- **合规**：`Contents/Resources/Mole/` 内含 GPL-3.0 全文（`LICENSE`）、精确源码版本与重建命令（`SOURCE.txt`），以及**完整对应源码**（`cmd/`、`internal/`、`go.mod`、`go.sum`、`mole`、`bin/*.sh`、`lib/`）。两个 Go 二进制由未修改源码本地编译。归总说明见 `Sources/Sweep/Resources/ThirdParty/README.txt`。
- **构建**：`Scripts/prepare_mole_backend.sh` 负责编译并组装资源；`make_app.sh` 缺后端时直接失败，不产出功能不全的包。

```bash
MOLE_SRC=/path/to/Mole zsh Scripts/prepare_mole_backend.sh
zsh Scripts/make_app.sh
```

> 开发期用 `swift build` 直接跑时，`MoleBridge` 回退到源码树 `Sources/Sweep/Resources/Mole/`；也可用 `SWEEP_MOLE_ROOT` 指向任意位置。监控页底部的「许可与源码」可直接打开随包 LICENSE。

## 支持与反馈

Sweep 的全部功能直接开放，不包含付费墙、授权码、购买链接或功能门控。

- ⭐ **Star 与分享**：给仓库点个 Star，把「桌面黑洞」的体验分享出去，就是最好的支持。
- 🐛 **反馈与共建**：在 Issues 里报告问题或建议，帮助它变得更好。

## 许可证

本项目以 **MIT 许可证** 开源（详见仓库根目录 `LICENSE` 文件）：你可以自由使用、修改、再分发本项目的源代码；若用于商业产品，请保留版权与许可声明。作者不对使用后果承担责任。

> 随包分发的 [Mole](https://github.com/tw93/Mole) 是**独立的 GPL-3.0 程序**，不受本节 MIT 条款覆盖。它的许可证全文、完整对应源码与重建方式都在 `Sweep.app/Contents/Resources/Mole/`（`LICENSE`、`SOURCE.txt`）。

如需其他授权方式（例如商业闭源授权、非商业限制），欢迎通过 Issues 联系。

## 0.9.5 通用二进制：同时支持 Intel 与 Apple Silicon

- **架构**：打包脚本改为产出 arm64 + x86_64 通用二进制（`swift build --arch arm64 --arch x86_64`），一个 Sweep.app 同时运行在 Apple Silicon 与 Intel Mac 上，不产生第二个应用图标；打包自检会校验 x86_64 切片存在，缺失即失败。
- **后端**：随包的 Mole 后端为纯 shell 脚本实现，无架构依赖，两种架构下行为一致。
- **验证**：`lipo -archs` 确认双切片；本机为 Apple Silicon 且未装 Rosetta，x86_64 切片的运行时验证需在 Intel 机器（或装了 Rosetta 的机器）上进行。

## 0.9.4 滑动交互推广到全部删除类页面

- **覆盖页面**：滑动决策行（右滑删除 / 左滑保留）从「大文件、卸载」推广到「重复文件、开发残留、智能体项目、磁盘分析」四个页面，全 App 删除类列表交互统一。
- **重复文件**：非保留份支持右滑单项移入废纸篓（每组保留份带锁，永不误删）；左滑标记「已保留」，不参与批量移除。
- **开发残留**：构建缓存右滑直接单项进废纸篓（可重建产物，低风险）；废弃项目右滑先弹逐项确认再整体进废纸篓；左滑标记「已保留」。
- **智能体项目**：每项支持右滑（弹逐项确认；聊天文件与「需复核」项的确认文案会额外提醒核对内容）、左滑保留；「全选」不会再勾上已保留项。
- **磁盘分析**：每一行（含目录）右滑走原确认弹窗移入废纸篓并自动重扫；左滑标记「已保留」帮助逐层核对时记住已确认的项。
- **验证**：新增四个引擎的保留语义与保留份保护断言。

## 0.9.3 大文件与卸载：右滑删除、左滑保留

- **滑动决策**：大文件与卸载列表的每一行都支持水平拖动。向右拖露出红色「删除」，拖过阈值松手即执行（大文件直接进废纸篓可恢复；应用弹出单项确认后走现有卸载链路）；向左拖露出绿色「保留」，拖过阈值松手即标记「已保留」，取消勾选且不会被批量操作带走。
- **触控友好**：未拖过阈值自动回弹，行内复选框与「显示 / 残留」按钮照常可点，批量勾选流程不变；列表上方新增「右滑删除 · 左滑保留」提示条。
- **验证**：新增滑动阈值判定断言。

## 0.9.2 启动项可读命名：直接看出是哪个程序

- **真实程序名**：不再只显示 `com.xxx.yyy` 和 `/bin/zsh`、`/usr/local/bin/node` 这类解释器路径；从 `.app` 包读取显示名、从 `ProgramArguments` 里解析出真正执行的脚本/项目目录、对 Homebrew 与系统服务给出用途名称（如「防止休眠 (caffeinate)」「PostgreSQL 16 数据库」），并保留 bundle id 与完整命令作为对照。
- **应用图标与分类图标**：位于 `.app` 内的启动项直接显示该应用的真实图标；脚本与服务按类型显示终端、数据库、网络、更新组件等图标。
- **触发方式与定位**：每项标出「登录时 / 定时 / 周期 / 常驻 / 按需」，新增「定位程序」按钮直接选中实际 App 或脚本，「plist」按钮仍可查看配置文件；一键优化的确认清单也改用人可读名称。
- **验证**：新增启动项命名与触发方式断言。

## 0.9.1 启动项优化：失效项体检 + 一键优化

- **启动项体检**：扫描时逐个检查 `Program` / `ProgramArguments[0]` 是否还存在于磁盘，给出 `程序已不存在`、`空配置`、`更新组件`、`系统组件` 等结论；纯只读判断，不改任何文件。
- **一键优化**：顶部新增「启动项体检」卡片，统计「已启用 / 建议优化」数量；一键停用所有用户级失效项（程序已不存在或 plist 没有声明可执行程序），弹确认框列出清单，停用沿用原有可恢复机制（`launchctl bootout` + plist 移入 Sweep 停用目录），误停可从本页启用回来。
- **安全边界**：系统级 LaunchAgents / LaunchDaemons 永远不参与一键优化（只读展示）；已停用的项不会再被算作可优化；只有 `com.apple.` 前缀的组件标为系统组件，不给出停用建议。
- **顺带修复**：`isEnabled` 之前用 `restoredFromDisabledStore || loaded`，会把已停用项误算进「已启用」数量并亮起圆点，改为 `!restoredFromDisabledStore && loaded`。
- **操作历史**：一键优化写入 `OperationKind.startup` 记录，可在「操作历史」里查到。
- **验证**：`Scripts/test.sh` 271/271 通过（新增体检规则与可优化筛选断言）。

## 0.9.0 全功能开放 + 智能体项目分析与清理

- **移除收费功能**：删除专业版、付费墙、授权码、支付客户端、购买配置与所有 Pro 门控；相似图片、批量卸载、增长标记等能力直接开放，启动时不再做授权复核。
- **智能体项目分析**：新增侧栏「智能体 → 智能体项目」。依据 AGENTS.md、CLAUDE.md、.claude、.cursor、.codex、MCP 配置和依赖签名识别 Claude Code、Codex、Cursor、MCP、LangChain、LlamaIndex、CrewAI 等项目；统计项目体积、技术栈和开发残留，检查 README、.gitignore、Git、依赖锁文件、.env.example 与协作规则遗漏。
- **开发残留**：识别 node_modules、.venv、.build、target、dist、coverage、.turbo、.pytest_cache 等可重建目录，逐项勾选后移入废纸篓。
- **项目散落文件**：识别 .DS_Store、临时文件、编辑器备份、合并遗留、日志与 Python 字节码，默认不勾选；.env、凭据、源码、Git 元数据不进入清理清单，Terraform 状态目录不再误判为可丢弃缓存。
- **聊天文件清除**：分开识别 Claude Code / Codex / Continue / OpenClaw 会话、Aider 项目聊天、豆包剪贴附件缓存、豆包聊天工作目录和智能体会话工作记录。聊天类全部默认不勾选并标注「需复核」，只清理当前分类的已选项，其他分类不会被连带执行。
- **安全边界**：扫描只读；依赖分析最多读取清单前 512 KB，不读取 .env 内容；所有新增删除都经 `Remover` 移入系统废纸篓并复用路径保护，不做永久删除。
- **验证**：`Scripts/test.sh` 263/263 通过；新增 `SWEEP_AGENT_PROBE=1` 只读诊断入口。


## 0.8.9 清理做深：覆盖所有应用的缓存与运行时

- **沙盒应用缓存**：新增 `~/Library/Containers/*/Data/Library/Caches` 与 `*/Data/tmp` 通配，把微信/飞书/企微/QQ 等容器应用的可再生缓存与临时文件纳入「清理」，默认勾选。
- **Electron 应用缓存**：新增 `~/Library/Application Support/*/{Cache,Code Cache,GPUCache,CachedData,…}` 通配，命中豆包/kimi/quickwork/Claude 等 Chromium 壳应用的缓存。
- **语音/模型运行时**（由你决定）：VoiceStudio `runtime`、豆包 `sandbox_runtime`/`sdk_storage` 单独成类，删除后相关功能首次使用会重新下载，默认不勾选、需显式点选。
- **Rust 工具链**（由你决定）：`~/.rustup` 单独成类，默认不勾选。
- **安全闸门同步放宽**：`PathSafety` 新增「容器缓存/临时目录 + 支持目录缓存叶子」识别，只放行标准缓存目录名与 `Data/tmp`，非缓存数据（如 `SomeApp/Documents`）仍拒绝永久删除；`CleanupPathRules` 允许通配仅进入「应用支持」「容器」两层且限制深度。
- **空目录不展示**：通配会命中大量系统容器的 0 字节缓存目录，现只跳过「干净、可选、无告警」的空项，被符号链接/运行中/告警拦下的项仍显示原因。
- **实测**：本机新增命中约 10 GB——容器缓存 689 MB、应用缓存 736 MB、运行时引擎 7.4 GB、Rust 工具链 1.4 GB；回归 264/264。

## 0.8.8 全盘概览可下钻 + 修掉重复计数

- **下钻明细**：全盘概览原来把最大的空间塞进「隐藏配置 / 应用数据 / 其他主目录 / 其他应用缓存」四个不透明桶里，点了看不到是谁。现在每个桶都列出子项，按实测大小降序显示（如 `.openmausbot 21G`、`~/WorkBuddy 11G`、`Application Support 20G`、`Containers 14G`），并给每项一个「显示」按钮直接定位到 Finder。
- **修重复计数**：`named.contains($0)` 拿完整路径去比文件名，永远为 false，导致「其他主目录」把 Library、文稿、下载、桌面又算了一遍，概览虚高几十 GB。改为按 basename 比对后，`code` 块从 91 GB 回落到真实的 24 GB。
- **二级扫描**：新增 `~/Library/Caches`、`~/Library/Application Support`、`~/Library/Containers` 三个二级目录的占用测量，让「应用数据 / 应用缓存」能继续下钻到具体 App。
- **实测**：本机真实磁盘运行一次概览，各块相加与卷已用一致（`系统数据 63 GB` 为 macOS 系统 + 可清除空间，非重复计数）；回归 256/256。

## 0.8.7 打包不再把旧版丢回废纸篓

- **复发根因**：本机 `rm` 被沙盒代理成「移入废纸篓」，`make_app.sh` 里的 `rm -rf /Applications/Sweep.app` 每次都把上一版变成 `~/.Trash/Sweep.app`，它仍以同名应用注册，重复图标又回来。
- **修法**：不再用 `rm -rf` 覆盖安装；先把旧版注销注册、移入废纸篓并改名（`Sweep-previous-<时间戳>.app`），再写入新包，末尾只保留 `/Applications/Sweep.app` 一个注册路径。
- **实测**：连续两次 `make_app.sh` 后，`lsregister -dump` 里只有 `/Applications/Sweep.app`，废纸篓里不再出现新的 `Sweep.app`。

## 0.8.6 修复「打开方式」出现两个 Sweep

- **根因**：源码树与 `.build` 里还留着 0.7.12 / 0.7.13 的旧 `.app`，系统 LaunchServices 一共注册了 5 个 `Sweep.app` 路径，Finder 的打开列表就把它们都列出来。
- **收口**：`make_app.sh` 固定产出到 `/Applications/Sweep.app`，不再支持在源码树生成副本；构建前把历史副本移入废纸篓（可恢复）并注销其系统注册，构建后自检版本号、二进制哈希与唯一注册路径。
- **顺带修掉**：`swift build | tail` 会吞掉构建失败退出码，改为先落日志、失败时打印末尾 40 行并退出。
- **实测**：`lsregister -dump` 里只剩 `/Applications/Sweep.app`；用 `NSWorkspace.urlsForApplications(toOpen:)` 查 `/Applications/Sweep.app`，返回的应用列表里只有一个 `Sweep.app`。

## 0.8.0 前端重做

- **总览首页**：启动即见磁盘已用占比、可清理缓存、最近操作与快捷入口，一点直达各模块；原有 12 个模块全部保留。
- **视觉重做**：更暖的中性底色与更清晰的信息层级，侧栏「工作台」置顶。

## 0.7.14 Rake 逆向取证：全盘概览、孤儿扩展与 AI 资产

- **全盘概览**（磁盘分析新增第 4 个视图）：参考 [JonasJoe233/rake-mac](https://github.com/JonasJoe233/rake-mac) 的整盘切块算法——规则先认领精确路径，再从所属大块里扣掉，余量才归「系统数据」；各块加总超过卷已用量的部分显式记为 `overcount`，不静默吞掉。每天落一份分类快照，只标记比前一天增长超过 50 MB 的块。
- **旧版编辑器扩展**（残留清理）：读 VS Code / Cursor 的 `extensions.json`，只识别已被新版本替代、但扩展 id 仍在册的旧版本目录；手工安装的野生扩展不动，清理走废纸篓。
- **AI 资产只读清单**（残留清理）：Claude 虚拟机镜像、豆包缓存、Codex 运行时、HuggingFace / Ollama / LM Studio 模型只识别、只量大小、不提供删除入口（对应 Rake 的 manual 档）；要清理仍到「清理」页按类别显式勾选。
- **安全护栏**：统一删除守卫并入 Rake 的 KEEP 清单——钥匙串、iCloud / CloudStorage、邮件、iOS 备份按子树保护，任何位置的 `.photoslibrary` 按组件后缀保护，废纸篓入口同样拒绝。
- 模块数仍为 **12**，没有新增独立程序；回归 **220/220** 通过。

## 0.7.13 修复 root 权限应用卸载失败

- **问题**：点击卸载后，Microsoft Excel / PowerPoint / 百度网盘等 `root:wheel` 应用仍留在 `/Applications`。原因是这些应用自身不可写导致 `trashItem` 失败，而 `needsAuth` 只看父目录 `/Applications`（用户可写）被判为 `false`，失败后既没回退管理员删除、也没真正移除。
- **修复**：废纸篓失败后不再依赖 `needsAuth` 预检，对所有位于应用目录内的应用统一回退管理员授权删除；确认弹窗如实说明"root 权限应用会请求管理员授权并永久删除，不可恢复"。
- **实测**：新增回归覆盖"预检不需要授权但 trash 失败仍须回退管理员删除"的场景。

## 0.7.12 监控历史持久化与趋势图

- **历史不再只有一分钟**：监控模块新增两级本地日志——秒级采样滚动保留 1 小时（`monitor-recent.jsonl`）、每分钟平均滚动保留 7 天（`monitor-minute.jsonl`），都写在 Sweep 自己的日志目录，随 App 重启继续累积，不上传任何数据。
- **趋势图并入「监控」**：历史面板支持 CPU / 内存 / 下载 / 上传四种指标，以及 1 分钟 / 5 分钟 / 1 小时 / 1 天 / 7 天五个窗口；带网格、纵轴刻度、最低/平均/最高统计与采样点数，长窗口按时间均匀降采样后绘制。
- **写入克制**：秒级文件每约 10 分钟整理一次、分钟文件每约 24 小时整理一次；长期日志只有分钟精度，7 天体积保持在 KB 级。
- **实测**：常规回归 202/202、真实废纸篓集成 210/210 通过。

## 0.7.11 XicoClean 逆向取证的能力补齐

- **方法，不抄代码**：用 [rea](https://github.com/morluto/rea) 对闭源商业软件 XicoClean 1.8.1（官方 DMG，SHA-256 已核验）做静态二进制取证，仅取行为/路径线索，在 Sweep 内 clean-room 重写；不复制闭源代码、不新增独立模块，Sweep 仍为 MIT、最低 macOS 13。
- **AI 工具缓存分层并入「清理」**：新增 Claude Code 遥测缓存（可再生，默认勾选）；Claude Code 项目会话、Codex 工作树与产物、LM Studio / Ollama 本地模型仓库归入「由你决定」——默认不勾选且需逐项确认，删除后不可恢复的项明确标注。
- **云凭据永久排除**：`~/.aws`、`~/.config/gcloud`、`~/.kube` 加入递归保护树，任何 trash/永久删除入口都无法触碰；显式 extraAllow 也不能越过凭据保护。
- **相似图片并入「重复文件」**：新增「相似图片」模式，用 9×8 灰度差异哈希（dHash）+ 汉明距离 + 滑动窗口聚类，找出缩放/格式不同的近似图片；默认保留最早一份，按实际可释放字节计数，仍只进废纸篓。
- **App 更新检查并入「卸载」**：读取各应用 Info.plist 的 Sparkle `SUFeedURL`，抓取 appcast 解析最高版本并与本机版本比较；需主动点击、带超时、只读、不安装不上传，无更新源的应用单独标注。
- **实测**：常规回归 194/194、真实废纸篓集成 202/202 通过。

## 0.7.10 Peel 启发的删除安全增强

- **只学设计，不复制 GPL 源码**：参考 Peel 的最终路径守卫、应用优先卸载与失败关闭思路，在 Sweep 内 clean-room 重写；没有引入 Peel 模块、依赖或源码，Sweep 仍保持 MIT，最低系统仍是 macOS 13。
- **统一废纸篓入口**：所有 `trashItem` 都收口到 `Remover`，解析父目录 symlink、保留最终 symlink 本身；递归保护 `~/.ssh`、`~/.gnupg`，并阻止永久删除白名单通过父 symlink 越界。
- **卸载按成功结果推进**：应用本体未成功移除时不再扫描或处理残留；只有实际进入废纸篓的残留才计数，失败项保留原位并明确提示。应用扫描与管理员回退同时校验词法路径和真实路径都位于应用目录。
- **管理员删除与文案对齐**：删除路径改用独立 argv 传给固定 AppleScript，核验退出码和目标确实消失后才记成功；磁盘分析不再把废纸篓失败静默升级成永久删除，确认框和历史统一显示实际占用。
- **实测**：常规回归 178/178、真实废纸篓集成 186/186 通过；release 构建、固定证书签名和 `codesign --verify --deep --strict` 通过。

## 0.7.9 Mole 诊断并入原生模块

- **撤销独立模块**：去掉侧栏「Mole 引擎」与 `MoleView.swift`，模块数回到 12 个。Mole 不再自成一页，避免与监控、磁盘分析、卸载三处能力重复。
- **按职责注入**：新增 `MoleInsights.swift`，提供共享只读诊断数据源与三个嵌入式面板 —— 监控页补硬件规格、核心构成与卷 SMART；磁盘分析页补子树大文件速览、文件总数与最后访问时间；卸载页补应用清单交叉校验。原有进程列表、内存曲线、体积占比、卸载与清理链路完全不变。
- **共享缓存与只读边界**：`MoleDiagnostics` 单例让三个页面复用同一份快照，避免切页重复拉起后端；白名单仍只含 `--version`、`status --json`、`analyze --json <目录>`、`uninstall --list`，所有会改动磁盘的操作继续由 Sweep 原生模块执行。
- **避免副本复发**：`make_app.sh` 固定产出到 `/Applications/Sweep.app`，并自动把源码树 / `.build` 里的旧副本移入废纸篓、注销其系统注册，防止「打开」列表再次出现重复图标。
- **实测**：`swift build` 通过、`Scripts/test.sh` 158/158 通过（含「每个模块只出现在一个侧栏分组」）、release 打包与签名校验通过；打包后从监控 / 卸载页分别启动，日志确认 `status --json` + `version`、`uninstall --list` 由 Swift 层实际调用。

## 0.7.8 Mole 引擎：把 Mole 的只读诊断接进原生界面

> 0.7.9 起该独立模块已撤销并并入原生模块，以下保留为当时实现记录。

- **独立后端，不做源码合并**：Mole（GPL-3.0）以独立程序随包分发在 `Contents/Resources/Mole/`，Sweep（MIT）只通过 `Process` + stdout JSON 与它通信。随包附上 GPL-3.0 全文、精确 commit 与重建命令，以及完整对应源码（`cmd/`、`internal/`、`go.mod`、`go.sum`、shell 入口与 `lib/`），避免许可证冲突。
- **只读白名单是硬边界**：`MoleBridge.swift` 只注册 `--version`、`status --json`、`analyze --json <目录>`、`uninstall --list` 四个命令。Mole 的 `clean` / `purge` / `installer` / `slim` / `optimize` / `uninstall`（不带 `--list`）都不挂到界面上；分析前校验目录存在，参数数组直传不经 shell，超时自动终止，每次调用写操作日志。
- **三个原生视图**：系统快照（健康分、硬件、CPU/内存/磁盘卷、进程）、空间分析（路径选择、占用明细、大文件、`cleanable` 提示）、已安装应用清单（可按名称 / Bundle ID / 路径筛选）。页面内明确标注只读语义，清理与卸载仍走 Sweep 自己带逐项确认的模块。
- **构建链**：新增 `Scripts/prepare_mole_backend.sh` 编译 Mole 的 `status-go` / `analyze-go` 并组装资源；`make_app.sh` 在缺后端时直接失败，不再产出功能不全的包；`Info.plist` 版权字段改为区分 MIT 与 GPL-3.0。
- **实测**：release 打包 + 签名校验通过；打包后的 app 启动到 Mole 模块成功调用 `version` 与 `status --json`；独立 harness 从 `Sweep.app/Contents/Resources/Mole/` 跑通并解码 `status --json`、`analyze --json`、`uninstall --list`（52 个应用）。

## 0.7.7 残留清理：中文可辨读 + 扫描根一键建议

- **条目全部可辨读**：孤儿残留与构建缓存条目补上中文说明——已收录 agent 显示用途描述（如 "OpenClaw · AI 编程 agent，残留含网关日志、缓存与配置"），构建缓存按目录名标注含义（node_modules → "Node.js 依赖包（重新安装会再生）"），通用发现条目标注来源与含义。
- **空态可信**：孤儿与项目扫描完成后显示"已于 ×月×日 ×:× 完成扫描"，空结果时列出已收录 agent 名单，用户能确认"扫过了、确实没有"，而不是怀疑功能没生效。
- **扫描根一键建议**：自动检测 ~ 与 ~/Documents 下真实含有项目的目录（轻量探针，只找项目标记文件、不算体积），列出"N 个项目"供一键加入扫描根。实测本机命中 `~/Documents/ChatGPT`（23 个项目）等 14 个此前未被扫描的位置。

## 0.7.6 孤儿扫描：覆盖家目录点目录与死链 shim

CLI/桌面 agent 的残留不只躺在 `~/Library`——`~/.hermes`、`~/.openclaw` 这类家目录点目录、`~/.cache`/`~/.config`/`~/.local/share` 下的同名目录、以及 `~/.local/bin/<name>` 指向已删目标的启动 shim，都常被漏掉。0.7.6 起已知清单的应用会额外扫描这些家目录扩展路径（含悬空符号链接，按链接自身字节计）。夹具验证：`~/.hermes` 目录与 `~/.local/bin/hermes` 悬空 shim 均被命中。

## 0.7.5 卸载模块：新增「开发项目残留」清理

针对"装了很多 agent、攒了很多项目"留下的两类尾巴：

- **构建缓存**：扫描用户指定的开发目录（默认 `~/Developer`、`~/Projects`、`~/code`、`~/dev` 等真实存在的目录，可在界面增删），找出 `node_modules`、`.build`、`dist`、`.venv`、`target` 等可重建产物，列清单后一键移入废纸篓（可恢复）。这些是 Clean 模块扫不到的——它们躺在项目目录内部，不在 `~/Library`。
- **疑似废弃项目**：按"项目标记文件"（package.json / Cargo.toml / pyproject.toml / go.mod / *.xcodeproj …）识别项目根，按最久未修改排序，仅展示超过阈值（默认 90 天）未修改的项目；整目录删除需逐条确认，且一律进废纸篓，可恢复，绝不做不可恢复的永久删除。

两项都走 `Remover.remove(mode: .trash)`，受 `PathSafety` 保护（~/Desktop、~/Documents、~/Library 等受保护目录不会越界）。扫描根持久化在 `UserDefaults`。命令行诊断：`SWEEP_DEV_PROBE=1`。本机验证：默认根命中 2 个 `.venv`（约 918 MB）与 8 个项目根。

- **打包版本号不再滞后**：`Scripts/make_app.sh` 原来把 `CFBundleVersion` 硬编码成 `0.7.3`，导致后续发版打出来的包一直显示旧版本。现在从 README 最新变更条目自动读取版本号写进 `Info.plist`，以后加一条 changelog 就自动同步。
- **「残留清理」独立成侧栏模块**：这两个功能最初塞在「卸载」页的应用长列表底部，agent 残留面板还只在扫到残留时才出现——用户根本看不到。现在侧栏「应用」组新增独立入口「残留清理」，孤儿残留面板改为始终显示（空态说明清单与开关），打开侧栏一眼可见。

## 0.7.4 卸载模块：新增「已卸载应用残留」发现

应用本体被拖走后，`~/Library` 里常残留 `Application Support`、`Logs`、`Caches`、`Preferences` 尾巴，旧版卸载只扫 `/Applications` 里的 `.app`，这些孤儿从未被入口发现。

- 新增 `OrphanApp` 与 `UninstallEngine` 的孤儿扫描：`knownOrphans()` 用一份已知清单先精准命中（已收录 `ai.openclaw.mac` / OpenClaw、`com.nousresearch.hermes` / Hermes）。
- 预留 `discoverGenericOrphans(excluding:)` 通用自动发现，仅在 UI「通用发现（实验）」开关打开时启用——默认关，避免把仍在用的 app 数据误判为残骸（实测通用模式会命中大量活跃 app 的 Support 目录）。
- 命中的残留走废纸篓（`Remover.remove`），与卸载本体一致、可恢复。
- 命令行诊断入口：`SWEEP_ORPHAN_PROBE=1` 打印清单命中，`SWEEP_ORPHAN_PROBE_GENERIC=1` 额外打印通用发现。本机验证：OpenClaw 约 168 KB、Hermes 约 4.4 MB 残留均被正确命中。

## 0.7.3 数据：稀疏文件不再虚报体积

实测发现「磁盘分析」把 `~/Library` 报成 262.94 GB，而整块盘只有 228 GiB、家目录 `du` 出来才 18 GB。
元凶是 `~/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw`：**逻辑长度 228.27 GB，实际只占 0.23 GB**
（Docker 的稀疏磁盘镜像）。原来的 `Sizer` 只累加 `st_size`，等于把稀疏文件的"声明长度"当成"占用"。

- `Sizer` 一次遍历同时取两种口径：`logical`（`st_size` 之和）与 `allocated`（`st_blocks × 512`，与 `du` 同口径）。
  新增 `Sizer.footprint()`，凡是「占多少空间 / 能腾出多少」的展示都用它。
- `DiskEntry` 增加 `allocated`，并给出 `footprint`（实际占用，界面一律以它为准）、`inflated`、`isInflated`。
  **纯稀疏文件 `allocated` 就是 0，这里不能回退成逻辑长度**——那正是要修的错误。
- 磁盘分析：排序、树图面积、旭日图占比、图例、列表主数字全部改按实际占用；条目虚高时（多出 512 MB 以上且至少翻倍）
  在行内补一行「逻辑 xxx」，悬停提示也会写清两个口径。顶部的「本层合计」改成「本层占用」。
- 卸载、隐私清理、系统残留三处也一并改到实际占用口径（清理页本来就自带 logical / allocated / reclaimable 三口径，未动）。
- 回归 158/158（新增 9 条：稀疏文件两种口径、纯稀疏条目占用为 0、占用排序不被逻辑长度带偏）。

修复后同一台机器：Library 18.32 GB（副行标注「逻辑 263.01 GB」），本层占用 71.78 GB（原报 313 GB）。

## 0.7.2 界面：图表发光 · 分段滑动 · 行入场

- **矩形树图**：配色从「单一强调色的透明度阶梯」改成青 → 蓝 → 紫的色相环（深浅外观各一套明度阶梯，保证小字号名称仍可读）；每块左上打一道高光，悬停时描边转白、块放大 1.04 并投出同色发光，其余块退到 0.5 透明；换一层目录时按块序错开淡入（`signature` 变化触发重建）。
- **旭日图**：悬停那一瓣向外探出 0.022 并投同色发光，其余瓣退到 0.45；中心数值走 `TickerText`，占比带数字滚动过渡。
- **分段控件**：`SegmentedBar` 用 `matchedGeometryEffect` 做滑动胶囊——选中项挂同一个几何标识，切换时胶囊自己滑过去，填充改为上白下蓝的渐变 + 0.5pt 强调色内描边。
- **列表行入场**：新增 `StaggerIn`，按索引错开淡入 + 上移 6pt（最多错开 24 行，每行 18ms）。只播一次，List 复用行时不会重播。已用在清理页分类卡、大文件行、重复文件分组、卸载行、磁盘分析列表行。
- **忙碌呼吸**：新增 `PulseGlow`，扫描/清理中主按钮缓慢呼吸（1.25s），卸载页取危险色。这是转圈之外的第二重反馈。
- 磁盘分析列表行里手写的占比 Capsule 换成 `ProgressBar`，与全局进度条一致。
- 回归 149/149。截图见 `verification/ui-treemap-0.7.2.png`、`ui-sunburst-0.7.2.png`、`ui-clean-0.7.2.png`、`ui-uninstall-0.7.2.png`、`ui-status-0.7.2.png`。

## 0.7.1 界面：磨砂玻璃 + 环境光

- **面板换成玻璃**：`Panel` 从实色白改成 `ultraThinMaterial` + 0.55 透明度的自适应底色，底下的环境光能透上来，文字对比度靠自己那层实色兜住。描边是左上偏蓝、右下回灰的渐变，比一圈死灰线更像“有光打过来”。统计和主操作卡片加 `lift: true`，悬停时抬 1.5pt、阴影加深。
- **环境光**：`AmbientBackdrop` 在内容区底下铺三团蓝/青/紫雾，14–22 秒挪一次位置（浅色 0.16–0.30，深色 0.26–0.40）。为了让它看得见，各页自带的 `.background(Theme.bg)` 全部撤掉，底色统一由外壳提供。
- **侧栏选中态**：换成渐变胶囊 + 内描边 + 顶部高光 + 蓝色投影；未选中行悬停时图标转成强调色。
- **图表**：`Sparkline` 加渐变面积、一层模糊描边的外发光和末点光点；`GaugeRing` 改成角向渐变 + 发光 + 数值过渡；`ProgressBar` 渐变填充 + 半高发光（原先 0.9 倍高度的发光会把下方说明文字糊掉）。
- **细节**：主视觉徽标换成渐变方块 + 白色图标 + 周期性高光扫过；清理页的大数字改成蓝色渐变；`MetricTile` / `MetricSummary` 走 `TickerText`（macOS 14+ 有数字滚动过渡）；骨架屏从呼吸改成扫光；空状态图标背后加两圈缓慢扩散的呼吸光晕；工具栏底边换成一束慢慢游走的高光。
- 全部动效都遵守 `accessibilityReduceMotion`，关掉“减弱动态”就静止。
- 回归 149/149。界面截图见 `verification/ui-glass-clean.png`、`ui-glass-status.png`、`ui-glass-uninstall.png`。

## 0.7.0 应用图标 · 卸载模块

- **自带图标**：`IconArt.swift` 是唯一的几何来源——824×824 内容区、0.2255 圆角（对齐 macOS 图标模板）、一条自左下笔尖收细到右上圆头的“清扫弧”。`Scripts/make_icon.swift` 用它渲染 10 档尺寸交给 `iconutil` 出 `AppIcon.icns`，侧边栏的 `SweepLogo` 用同一份路径在 SwiftUI Canvas 里画，改一处两边一起变。`make_app.sh` 负责把 icns 塞进 bundle 并写 `CFBundleIconFile`。
- **底板踩过的坑**：先用超椭圆（n=5）做底板，NSWorkspace 解析出来的图标会被系统套上一层灰色“应用底板”，蓝底缩到 54%；换成系统模板的圆角比例后恢复正常。锥形笔画最初用“整条子路径 + nonzero 填充”，圆头与笔画绕向相反，重叠处被挖空——现在按子路径分别填充。
- **卸载模块接进界面**：`Uninstall.swift` 早就写好了，但只在 `ShellView` 里 `@StateObject` 了一个没人用的 `UninstallEngine`，所以侧栏看不到入口。现在 `Module.uninstall` 挂在新建的「应用」组下，渲染 `UninstallView`。
- **残留匹配收紧**：旧版用 `kid.contains(baseName)` 判匹配，`Code` 会命中 `Code Cache` 这类无辜目录。现在 Bundle ID 走精确或 `.`/`-` 分段，应用名只接受完全同名或以 `.`、空格、`-`、`_` 续写；0 字节的空目录/空 plist 也计入残留（留着比清掉更碍事）。
- **结果说清楚**：能进废纸篓的写“可恢复”，走管理员删除的单独说明“已永久删除”，失败项点名；每次卸载写一条 `kind=uninstall` 的历史记录。
- **验证**：`Scripts/test.sh` 149 项通过（新增 6 项匹配规则断言）；用一个假应用 `~/Applications/SweepTestApp.app` 与 5 份残留跑通端到端，诱饵目录 `SweepTestAppShadow` 未被误删。见 `verification/uninstall-0.7.0.md`。

## 0.6.6 家目录之外的大块占用（磁盘占满的真凶）

- 清理页新增卡片「家目录之外的大块占用」：系统升级残留、系统更新缓存、移动端更新残留、更新器临时副本、诊断日志、交换镜像。**只报告体积**，不越出清理器的家目录安全边界。
- `adminStaging` 类（如 `macOS Install Data` 13.16 GB）提供「移除 · 需授权」，点一次弹一次系统授权；`userTempClone` 直接删 `X/*.code_sign_clone`；`infoOnly` 只显示「系统自管」。
- 排查结论：`df` 在本机不可信（写入/删除 800 MB 数值不变），要看 `diskutil apfs list` 的 `Capacity Not Allocated`；`du` 对 APFS 克隆会按逻辑大小重复计数——21 GB 的 Chrome `code_sign_clone` 删掉后一个字节都没释放。
- 但更新器泄漏是真的：GoogleUpdater 每 ~6 分钟复制一份 App 重新签名，2 分钟涨 1.4 GB × 2。停用三个 launch agent 后连续 7 分钟保持 0 B。恢复命令见 `verification/disk-full-0.6.6.md`。
- 详见 `verification/disk-full-0.6.6.md`。

## 0.6.5 清理真的会清、授权只要给一次

- **默认勾选全部可清理项**：以前只勾 `recommended`（pip / SwiftPM 这类保守项），120 个候选里只勾中 2 项 17 MB，点清理几乎看不出变化。现在新增 `CacheItem.autoSelected`：可清理 + 类别安全 + 非 `explicitOnly` 就默认勾上，主按钮直接写「清理 N 项 · X GB」，空选时点主按钮会自动全选。
- **`explicitOnly` 类别**：默认永不勾选（留给废纸篓这类删掉就找不回的目标）。
- **稳定的代码签名**：`Scripts/setup_signing.sh` 生成固定的本地证书 "Sweep Local Signing"，`make_app.sh` 优先用它签名。designated requirement 变成 `identifier "com.sweep.macos" and certificate root = H"…"`，跨重打包不变，**系统授权（桌面/文稿/下载、其他应用数据）只需给一次**；此前用 ad-hoc 签名，每次重新打包 cdhash 都变，等于每次都换了个 App，授权反复失效。缺证书时仍退回 ad-hoc。
- 移除 Safari 容器内缓存路径（需要「完全磁盘访问权限」才能读，只会反复报读取受限）；`Info.plist` 补 `NSAppleEventsUsageDescription`。
- 优化页里需要提权的任务，点击后先说明「接下来会弹一次系统密码窗口」，不再让人莫名撞上授权框。
- 详见 `verification/clean-and-permissions-0.6.5.md`。

## 0.6.1 / 0.6.2 桌面黑洞：尺寸与交互

- 面板 240 → **168pt**，投递半径 112 → 62pt。指针在圈外（>74pt）时窗口 `ignoresMouseEvents`，四角空白直接穿透到桌面，不再抢点击；拖拽进行中强制恢复可接收，保证文件一定落得进来。
- 几何量集中在 `BlackHoleMetrics`，前端 `WIDGET_SIZE` 取真实窗口尺寸换算中心、半径与图标偏移，改大小不用动两处。
- **视觉沿用上游 `charleypeng/kakabin` 的暖色吸积盘**（0.6.1 曾试过冷色刻线环，观感不佳，0.6.2 整体退回）：橙色盘面 + 光子环 + 淡星点，圆形软边外透明。
- 界面文字/图标按 168pt 收紧（34px 图标、9–10px 标签），配色仍用暖调以贴合盘面。
- 详见 `verification/black-hole-widget-0.6.1.md`（含 0.6.2 回退记录）。

## 0.6.0 macOS 玻璃界面

参考 [macos27-claude](https://github.com/a2d2-dev/macos27-claude) 的 `glass.css`、窗口与 Finder 组件，将界面层次适配为原生 SwiftUI：

- 系统磨砂侧栏与工具栏、蓝色选中态、浅色阅读面、细描边和轻阴影；十个模块沿用现有分组与功能。
- 浅色/深色随系统外观切换；减少透明度时使用实色侧栏，减少动态效果时关闭按钮和导航动效。
- 清理页突出所选大小、当前选择和缓存分组，路径、受限原因与永久删除确认仍完整显示。
- 监控页统一指标卡片高度，放大实时数值与趋势图，磁盘可用量和占用进度同时展示。
- 按钮使用原生 `ButtonStyle` 的按下状态，支持鼠标与键盘；移除原来的附加拖动手势。
- 黑洞绘制资源、文件投递、回收流程与单实例守卫保持既有实现。

界面通过 AppKit 材质与 SwiftUI 控件实现。参考项目的 MIT 许可证随应用资源打包，说明见 `Sources/Sweep/Resources/ThirdParty/`。

## 0.5.0 界面重构 · 六个新模块

### 视觉系统

界面按 [ai-design-skills](https://github.com/elayadesign/ai-design-skills)（MIT）的 `landing-page-design` 视觉系统重做，落在 `DesignSystem.swift`：

- **底板只取五档**：`#000000` 窗口、`#181818` 面板、`#1F1F1F` 次级面、`#272727` 悬停、`#313131` 描边。背景一律平涂，不做渐变。
- **渐变只用于标题文字**：白 → `#9B9B9B`，侧边栏品牌名与每个页头标题都用它。
- **字号阶梯** 12 / 14 / 16 / 18 / 20 / 24 / 30；**间距令牌** 2 / 4 / 8 / 12 / 16 / 24 / 32；**圆角** 6 / 8 / 12 / 16，嵌套时按 `inner = outer − gap` 收窄。
- **动效**统一 `cubic-bezier(0.22, 1, 0.36, 1)`，只作用于透明度与缩放，并尊重「减弱动态效果」。
- **状态齐全**：每个交互都有悬停、按下 `scale(0.98)`、禁用、加载骨架与空状态；空状态是带下一步动作的完整版面，不是空白面板。
- 刻意偏离的两处：图标用 SF Symbols 而不是 Phosphor/Solar（原生应用不引 Web 图标库）；滚动显隐改用 SwiftUI 原生动画，不搬 `IntersectionObserver` 那一套。

### 新增能力

- **大文件**：`LargeFileScanner` 只走普通文件，跳过 `.app`/`.photoslibrary` 等包内部，每 2000 个文件回传一次部分结果，扫描过程就能看到列表；取消立即生效。
- **重复文件**：默认不自动扫描（整文件校验开销大），需手动开始。`DuplicateGroup.keeper` 取最早修改的一份，`wasted` 按「份数 − 1」计。
- **矩形树图**：`TreemapLayout.squarify` 实现 squarified treemap，最多画 24 块 + 其余合并；面积严格正比于体积，测试校验了填充率与比例。
- **旭日图**：按钻取路径逐层成环，悬停时中心显示该分段名称、体积与占比，右侧图例与扇区共用同一套明度阶梯。
- **内存**：`host_statistics64` 读应用/联动/压缩内存，`sysctlbyname(vm.swapusage)` 读交换，`kern.memorystatus_vm_pressure_level` 读压力；进程排行来自 `ps`，退出走 `NSRunningApplication.terminate()`。
- **隐私清理**：`Remover.remove(..., extraAllow:)` 只放行条目自己声明的路径，全局白名单不放宽；测试覆盖了「清单内可删 / 清单外仍被拒」。
- **操作历史**：`history.jsonl` 是权威来源，旧 `operations.log` 只保留早于第一条结构化记录的部分，避免同一操作被计两次；测试产生的记录写到临时目录，不污染用户历史。

## 0.4.0 启动项 · 规则扩容 · 删除闸门修复

- 新增 **启动项** 模块：扫描 `~/Library/LaunchAgents`、`/Library/LaunchAgents`、`/Library/LaunchDaemons`，解析 Label / 程序路径 / RunAtLoad，并用 `launchctl list` 标出运行状态。用户级代理可停用与恢复（`launchctl bootout` + 把 plist 移入 `~/Library/Application Support/Sweep/disabled-launch-agents`，不删除文件）；系统代理与守护进程只读展示，提示需管理员权限。
- **清理规则从 13 类扩到 25 类**：新增 Cargo、Go 构建缓存、CocoaPods、SwiftPM、JetBrains、VS Code 缓存、Yarn、pnpm 缓存与全局存储（复核项）、Playwright/Cypress/Selenium、electron-builder、Xcode 辅助缓存。所有新增路径都先过 `PathSafety` 白名单，`~/Library/Application Support/Code` 只放行 4 个缓存子目录，设置与工作区仍在保护区。
- **修复删除闸门**：`PathSafety.protected` 里的根目录 `/` 参与了前缀匹配，导致**每一条绝对路径都被判为受保护**，`Remover` 全线拒绝。日志里累计 618 条 `SKIP(protected)`，也就是说 0.3.x 的「优化」一键任务、分析页「移入废纸篓」、卸载残留清理实际上从未成功执行。现在根目录只做精确匹配，白名单照旧生效。
- 规则覆盖面的参考来自 [MangoDisk](https://github.com/harry0703/MangoDisk)（GPL-3.0）：只借鉴了路径清单与「可重建」结论，未复制其代码或 TOML 规则文件，Sweep 仍是 MIT。

## 0.3.1 单实例与重复悬浮窗

桌面只应出现一个黑洞悬浮窗。0.3.1 在启动早期用 `flock` 抢占 `~/Library/Application Support/Sweep/instance.lock`：第二个 Sweep 进程会唤起已有窗口后立刻退出，不再各自创建一个黑洞面板。锁由内核持有，进程崩溃会自动释放，可用 `SWEEP_ALLOW_MULTI_INSTANCE=1` 临时绕过（仅用于调试）。

同一症状的另一个来源是旧的原型 App（`/Applications/DiskPilot.app`，Python 悬浮小组件）也在画黑洞。该应用与它的 `com.diskpilot.widget` 开机自启项已移除，应用本体在废纸篓、备份在 `~/ZCodeProject/disk-monitor/_removed-20261026/`。

## 0.3.0 磁盘清理

- 扫描范围限于明确的用户缓存目录；不扫描废纸篓、Xcode Archives、个人文件或应用数据目录。
- 所有候选初始未选；浏览器、开发工具和包管理器的明确缓存可加入“选择推荐项”，其他 `~/Library/Caches` 直接子目录只供逐项复核。
- 运行中的应用缓存、Sweep 自身缓存、同步状态、模型、项目依赖、符号链接、云占位、跨卷内容和扫描不完整的条目不会进入可清理选择。
- 显示逻辑大小、磁盘占用和硬链接回收估算；扫描有取消、当前路径和受限详情。执行前重查候选身份与内容，结果逐项汇总；清理页的缓存清理为永久删除，不经过废纸篓。

## 0.2.0 桌面黑洞

侧边栏点击「桌面黑洞」显示悬浮黑洞；再次点击或右键可隐藏。鼠标从窗口外靠近时，吸积盘与光晕响应；左键拖动可调整位置。

从 Finder 拖入本地文件或文件夹后，由 AppKit 接收文件 URL，Swift 使用系统 `trashItem` 移到可恢复的废纸篓。成功后，真实文件图标旋转、拉伸、缩小吸入；失败项回弹并显示原因。此入口不使用永久删除或管理员回退，关键目录及凭据位置受到保护。

画面基于 [Kakabin](https://github.com/charleypeng/kakabin) 的 MIT 授权 GLSL / Three.js 代码，许可证随应用资源一起打包；画面和文件操作均在本机完成。

已生成的本地资源随源码提供。修改画面时，在 `BlackHoleWeb/` 运行 `npm ci && npm run build`，再打包 Swift app。隐藏黑洞后停止画面刷新。

0.2.1 将原生文件接收区放到画面上层，避免 WebKit 自己的拖放接收路径截获文件；使用由接收方处理的拖放操作，回收由 Sweep 根据系统废纸篓结果完成。

`SWEEP_TEST_REAL_TRASH=1 zsh Scripts/test.sh` 仅回收本工作区自动生成的夹具，并将其从废纸篓恢复；普通测试跳过真实废纸篓操作。

## 0.1.1 性能与数据修正

- 系统指标在后台采样，每秒合并发布；离开监控页后取消任务，重新进入先建立差分基线。
- CPU 使用相邻采样的内核计数；进程内存直接读取 RSS，采用二进制内存单位。
- 网络读取真实 `if_data`，按 Wi-Fi / 以太网物理接口分别差分，处理回绕和接口重连；不重复累计 VPN 隧道。
- 进程表独立刷新、按需渲染，保留排序与按 PID 置顶；读取错误直接显示。
- 仪表按采样结果更新，去除每秒重复启动的补间动画；CPU、内存、磁盘颜色统一按 80% / 90% 使用率分级。
- 普通文件和嵌套应用包纳入大小统计，硬链接在同一棵目录树内按设备号与 inode 去重。
- 三个状态扫描页面复用已有结果，刷新按钮可手动重新统计。

使用 `zsh Scripts/test.sh` 运行独立回归检查，无需安装 XCTest 或完整 Xcode。
文件体积是逻辑大小估算；APFS 克隆、稀疏文件以及跨条目共享的硬链接会影响实际释放空间。
实测记录与已发现的原有删除分支问题见 `verification/investigation.md`。

## 安全设计（故意保守）

- **先展示后删除**：清理/卸载均要求逐项确认，删除前有确认弹窗。清理页使用独立的缓存范围验证与执行前重检。
- **卸载走废纸篓**：应用本体和残留都移入 Trash，错误点击可恢复；缓存类为真正释放字节才永久删除。
- **路径保护清单**：其他模块继续使用 `Common.swift` 的 `PathSafety`；清理页使用独立缓存白名单，仅允许列出的用户缓存根及其受检子路径。
- **无遥测**：所有扫描本地完成，不上传任何数据；唯一联网是「卸载 → 检查更新」在你点击后抓取各应用自己的 Sparkle 更新源（只读、带超时，详见下方更新检查说明），每个操作只写本地日志（`~/Library/Logs/Sweep/operations.log`）。
- **软链不跟随**：大小统计用 `URLDirectoryEnumerator` + `lstat`，硬链接在树内去重避免 uv/pnpm 目录双倍计数。

## 版本管理

版本用 git commit + tag 记录，不再复制整份目录当快照（历史上 `verification/` 下的整份源码快照已清理，只在废纸篓留档）。

```bash
git tag -a v0.3.1 -m "单实例守卫，去掉重复悬浮窗"   # 一个版本一个 tag
zsh Scripts/make_app.sh                              # 直接产出到 /Applications/Sweep.app
```

`.build/`、`node_modules/`、`*.app/` 和测试夹具不进版本库；回滚用 tag 重新构建，而不是保留安装包副本。

## 想扩展的点

- Treemap 可视化（目前 Analyze 是排行条）
- `sudo` 相关更强的免打扰体验（Touch ID 集成）
- 清理白名单（`~/.config/sweep/whitelist`）
- `sparkline` 量程自适应

模块结构：

```
Sources/Sweep/
├── SweepApp.swift    # 侧边栏 + 14 模块路由
├── AgentProjects.swift # 智能体项目识别、遗漏分析、残留/散落文件/聊天清理
├── MoleBridge.swift  # Mole 独立后端定位、只读命令白名单、JSON 模型
├── MoleInsights.swift# 只读诊断数据源 + 注入监控/磁盘分析/卸载的嵌入式面板
├── Theme.swift      # 暗色设计系统（卡片/仪表环/sparkline）
├── Common.swift     # 格式化、路径保护、删除策略、大小统计、操作日志
├── Status.swift     # mach/IOKit/getifaddrs 采样 + 仪表盘视图
├── Clean.swift      # 缓存目录分类 + 扫描/确认/删除引擎
├── Uninstall.swift  # 应用清单 + 残留追踪
├── Optimize.swift   # 维护任务目录 + 一键执行链
└── Analyze.swift    # 目录钻取排行
```

MIT License。

## 关于

本项目由 **kopbully** 维护，所有相关账号统一为同一身份：

- **GitHub**：[@kopbully](https://github.com/kopbully) —— 源码、Issue 均在 `kopbully/sweep`。
- **关联 Google 账号**：`kopbully@gmail.com` —— 用于本项目封面等资源的生成（如 Gemini 端封面制作），与 GitHub 身份一致。

如需反馈问题或交流，优先使用 GitHub Issues；也欢迎通过 [支持与反馈](#支持与反馈) 参与共建。
