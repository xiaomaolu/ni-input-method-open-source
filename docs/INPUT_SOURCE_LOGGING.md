# 输入源诊断日志

用于复现“安装后 Ni 不在系统输入菜单 / 点选退回 / 候选窗不出现”。日志不是修复，不会自动启用输入源，也不能代替真实菜单与实体键盘验收。

## b47 诊断 DMG：不依赖菜单的采集入口

`0.3.20（47）` / `0.3.20-b47-registration-diagnostics` 将独立的、双架构的 `NiInputSourceDiagnostics` 放在 DMG 的“诊断工具”目录中，由“采集诊断日志.command”启动。无需打开设置、选择 Ni 或安装 Xcode。

安装一次 b47 后，在 15 分钟内双击采集入口，即使系统菜单里没有 Ni 也可以继续。入口以参数 `0` 立即取前后快照，并读取最近 15 分钟的系统日志，不要求用户在计时窗口内完成操作。不要反复重装、点击修复或重启，以免改变现场。采集目录创建失败或工具缺失会返回非零状态；具体查询失败/截断仍需按目录里的状态字段判读。

该采集器不放入输入法启动路径，也不由安装器自动执行。DMG 公证重建会保留工具和启动脚本；它们不是另一个注册输入法的 App。若 macOS 阻止打开，请保留提示，不要求用户关闭系统安全保护。

打包时的组件自检改用唯一 Bundle ID 的临时副本，并移除输入源声明及 IMK 连接名。这样 `UserDefaults.standard` 测试写入不会使用正式版偏好域。自检副本退出即清理；该测试仍不能验证系统输入菜单。安装包本身的正式 Bundle ID 不变，安装脚本未因此改变。

## 当前版本也能采集

在项目根目录运行：

```sh
bash script/capture_input_source_diagnostics.sh 60
```

当前源码版：看到 `Capturing read-only diagnostics` 时监听已开启；等到 `Observation ready` 后，在这 60 秒内执行事先约定的复现操作。参数范围 0–60 秒，默认 15 秒；0 不额外等待操作，仍监听初始/结束查询期间的通知，不会覆盖工具结束后的操作。编译、初始/结束快照查询及读取系统日志的额外时间不计入指定操作窗口。采集器退出即停止，不安装后台服务。已交付 b47 DMG 内仍为旧采集器，不会因修改源码自动更新。

输出到当前用户 `Library/Logs/NiInputMethod/Diagnostics/时间-唯一编号/`：

| 文件 | 内容 |
| --- | --- |
| `summary.json` | 系统、安装 build、采集范围和完整性；菜单/实体键盘始终标明未验证；schema=2 区分新版采集器 |
| `input-sources.jsonl` | Ni 父源/子模式的 found（是否在列表）、enabled、selected、selectable；毫秒时间、顺序、轮询/全局通知、会话上下文和丢弃计数 |
| `launchservices-before/after.json` | Ni 的正式/非正式路径分类、版本、launch-disabled，及命令是否失败/截断 |
| `processes-before/after.log` | Ni、TextInputMenuAgent、MenuBarAgent、imklaunchagent 的 PID、启动时间、可执行路径；不含启动参数 |
| `system-timeline.log` | 最近 15 分钟白名单内的系统登记、Ni 生命周期/候选面板状态日志，最多 256 KiB |

目录权限 0700，文件 0600；仅本地保存，不自动上传。不会读取输入文字、按键、剪贴板、API Key 或 AI 请求。LaunchServices 完整 dump 仅在采集器内临时解析，最多保留 32 MiB 内存，落盘仅含 Ni 的白名单字段。系统日志中的 `<private>` 路径不能独立关联到 Ni。

每个外部查询最长 15 秒，失败/截断会明确记录。缺失事件也可能是系统日志未保留或旧版本没有新埋点，不能据此断言“从未启动”。多次手动采集会保留不同目录，用户可检查后自行删除。

## 新构建的程序内日志

统一 subsystem：`com.bluuemp.inputmethod.aiime`。

- `InputSourceTrace`：进程进入、IMK 启动前/成功/失败、App 即将/完成启动、首次激活、首次菜单回调、候选窗首次显示/失败、正常退出。每进程每类最多一次；`run_id`、PID、build、诊断模式、正式路径标记和耗时便于关联。诊断事件标记 `diagnostic=true`，不能算真实输入验收。
- `InputSourceRegistration`：安装登记前后快照、register/enable 返回值、安装策略结果；与原有 `NiInputMethodRegistration.log` 共用 run_id/PID/build。2026-09-08 源码新增真实/有效 UID、控制台 UID、安全会话 ID、图形访问及远程/根会话标记；仅在原有登记日志调用位置读取，不进入打字或候选回调。
- 原有 `Lifecycle` / `CandidateWindow` 日志继续保留，未替换候选或安装逻辑。

输入回调中的埋点只记固定事件，不读取 TIS、不查系统状态、不启动子进程、不写独立日志文件。系统日志由 macOS 管理保存与轮转。`first_menu_request` 只表示系统向 Ni 请求过菜单，不代表 Ni 已出现在系统输入源列表；`first_candidate_visible` 也不是人工可见性验收。

## 本轮验证（2026-09-07）

- Swift 编译通过；新增 6 项测试覆盖字段白名单、重复/并发事件限流、run_id 隔离、日志编码、LS 解析与敏感字段丢弃。
- 全部 163 项测试通过；从 macOS unified log 读到了标记为诊断的 smoke 事件，不以此声称真实 IMK 新埋点已上线。
- 当前 b46 上的独立采集完成；before/after 均读到正式路径 `launchDisabled=true`，TIS 父源与子模式 enabled=true，原始状态未被自动修复。
- Ni PID 97899、TextInputMenuAgent PID 26336、MenuBarAgent PID 33120 在本轮采集前后未变。
- 未安装新 App、未重新注册或选择输入源、未打包/发布。本机 b46 不含新增程序内埋点；只有安装后续新构建才会自动产生这些新事件。

回归命令：`swift test`、`bash script/test_input_source_diagnostics.sh`、`bash script/verify_installer_safety.sh`。完整根因诊断见 `B46_MACOS_REGISTRATION_DIAGNOSIS.md`。

## 2026-09-08：补齐会话及时间线证据（源码，未打包/安装）

- 使用公开只读 [SessionGetInfo](https://developer.apple.com/documentation/security/sessiongetinfo(_:_:_:)) 和 [SCDynamicStoreCopyConsoleUser](https://developer.apple.com/documentation/systemconfiguration/scdynamicstorecopyconsoleuser(_:_:_:))。不记录用户名，不获取/修改授权或钥匙串；查询失败字段保持 unknown。安全会话和图形/launchd 会话并非完全等同；UID 相同也不能证明用户授权或菜单可见。
- 注册通知先于初始 LS/进程查询；耗时命令和 LS 解析移到后台，TIS 查询仍在真实主线程，源码有检查，实际采集也保存 `tis_sample_thread_is_main`。每两秒采样是尽力而为，非硬实时承诺。
- 日志逐条写入 0600 文件，保留毫秒时间、单调耗时和序号。最多 240 条，预留最后一条；超额事件计入 `dropped_events`，不再继续执行昂贵快照。`capture_complete=false` 表示尚未结束或中断，不能当成功；`capture_complete=true` 仅表示采集流程写完，仍需检查各查询状态。
- 全局输入源通知不一定由 Ni 引起，只记录固定事件类别及 Ni 状态，不保存通知的 object/userInfo。记录到通知不等于菜单已刷新。
- 新增 7 个测试：会话未知值、不将 UID 匹配等同图形会话、字段白名单、只读日志 smoke、时间线顺序、通知范围、限流与 final 保留。全量 170 个测试通过；已从 unified log 读回 `diagnostic=true event=session_context_smoke`。这是隔离测试事件，不是已安装 b47 的新埋点。
- 实机只读采集（4 秒操作窗口，未切换输入源）：`2026-09-08T01-42-08Z-AA29F11C-D1F1-4100-B8ED-16C5BFB52E00`。共 11 条、丢弃 0；初始查询约 6 秒，期间已经有两次 poll。该次未主动触发系统输入源通知，未验证删除重加事件链。
- 安装文件 SHA-256 仍为 `73aab2ebef73cace52339223ffd6167f57f97c245964d4977de7fa8bc1f6c034`，AIIME PID 85952 及三个菜单/IMK 代理 PID 不变。新增注册日志需后续测试构建才会出现在安装流程；没有重新安装、改变启用策略、重启系统进程或推送更新。

故障结论未升级为已修复：仍需独立测试账户/测试系统，以连续监听覆盖安装和系统设置删除重加，并结合原生菜单人工观察定位；不在当前恢复的日常环境强行制造故障。

## b48：第二台 Mac 的覆盖安装记录

用户确认另一台为 Apple 芯片、最新 macOS beta，且安装过 Ni。本次按有安装历史的环境准备覆盖安装采集，是否实际覆盖以安装前快照为准，不假定是全新用户或正式 macOS。

b48 增加 `记录安装过程.command`，调用独立工具的 `--installation` 模式。显式等待窗口为 300 秒，开始前已安装通知监听，结束后再保存快照和有限系统日志；总执行时间会包含两端查询时间。普通数字参数仍限于 0–60 秒。只记录，不自动打开安装器或改输入源。完整顺序见随包安装说明及 [第二台 Mac 诊断包检查](B48_SECOND_MAC_DIAGNOSTIC_QA.md)。

`summary.json` 的兼容字段 `build`/`bundle_version` 标记的是采集开始时版本，新增 `build_phase=capture_start`、`installed_before`/`installed_after` 和 `mode`。覆盖安装时应同时检查两端版本，不把采集器版本等同于被观察的已安装版本。新日志只有实际安装 b48 后才进入正式安装调用；本机依然保留 b47。
