# Ni 输入法正式上线前检查

检查时间：2026-09-06 晚至 2026-09-07。结论：**NO-GO，暂不正式发布。**

第 1–5 节保留初次审查时的发现和结果。初次审查包括代码审查、自动化测试、隔离 AppKit 诊断、现有安装包信任检查和当前系统输入菜单检查；不是完整跨机验收。该阶段未修改产品代码、安装系统输入法、调用真实启用/禁用/修复操作、读取用户 API Key、付费推理或发布在线更新。

用户随后要求“继续修复”，相关代码修改与复验记录见第 6 节。本机仍未安装新修复包，NO-GO 结论保持。

## 1. 检查对象与证据边界

- 本机：macOS 27.0（26A5425a），Apple Silicon。没有用这台 beta 系统代表 macOS 14/15/26 正式系统或 Intel。
- 已安装版本：0.3.20（45），`0.3.20-b45-registration-reconcile`。现有 b45 PKG/DMG **不包含**随后完成的“已启用仍提交 enable”修复。
- 工作区：包含多轮未提交变更。当前 Release 编译通过；关键文件和二进制指纹保存在 `.build/prelaunch-source-fingerprints.txt`。这不是带不可变发布标记的正式候选包。
- 隔离诊断：使用当前源码编译的 ARM64 Release 二进制，以及已安装 b45 的资源/框架，改用独立 bundle ID，移除输入源注册元数据。不会生成第二个 Ni 系统输入源。它验证组件，不验证最终 PKG 的安装行为。
- 在线 GitHub 最新发布页实际指向 [v0.3.15](https://github.com/xiaomaolu/ni-input-method-releases/releases/tag/v0.3.15)。本轮网页工具未能完成 appcast 下载，不能据此判定用户端更新源故障，也没有验证线上 feed 的密码学签名。

## 2. 必须处理的发现

### R1｜阻断发布：输入菜单缺失尚未在修复版本完成验收

**已复现：** 原生 MenuBarAgent 菜单只有 ABC、微信输入法、简体拼音，没有 Ni。只读 TIS 快照却显示 Ni 父源和 `.pinyin` 子模式 enabled=true，子模式 selectable=true。这次 selected=false，当前为 ABC；不要沿用此前 selected=true 的旧快照。

证据：`.build/prelaunch-registration.jsonl`；原生菜单现场读取；`/Library/Logs/NiInputMethodInstall.log` 最后一次 b45 安装仍打印父子源 `enable_action=already_enabled`。

当前源码已去掉底层短路，7 项模拟调用测试通过。但尚未安装包含此修复的包，不能声称当前故障已消除或唯一根因已确认。

**通过标准：** 固定新的 build（大于 45），新装、覆盖升级后均能从 macOS 原生菜单选中 Ni，且在 TextEdit、Chromium/Electron、微信等真实输入框打出拼音、出现候选、空格上屏；重复切换/关闭设置后仍有效。无需先打开设置才能工作。

### R2｜P1：设置内修复路径仍有隐藏启动与错误吞噬

位置：[DiagnosticsSettingsModel.swift](../Sources/AIIME/Settings/DiagnosticsSettingsModel.swift#L462)。

`performSafeRefresh` 重新注册后仍调用 `launchctl kickstart -k ...TextInputMenuAgent`，随后 `open -g -j`，并忽略两者结果，返回修复成功文案。安装器已经移除类似路径，但设置内的修复没有同步；`verify_installer_safety.sh` 只检查安装脚本，没有覆盖这里。

**影响：** 用户点击“一键刷新”仍会走另一套流程，可能隐藏 App 或在启动失败后看到成功提示。当前独立候选窗能从隐藏状态恢复，并不证明该路径在真实 IMK 中安全；本轮没有点击此修复功能，不能断言它就是本次菜单缺失的唯一触发点。

**修复要求：** 去掉隐藏启动与无条件重启系统代理，明确处理启动返回值，统一显式修复与安装的注册/启用实现及状态文案，新增覆盖设置修复路径的测试。显式用户启用与安装时保留禁用意图仍须区分。

### R3｜P1：输入事件日志可暴露原始按键

位置：[InputController.swift](../Sources/AIIME/InputController.swift#L425)、同文件第 525 行；隐私说明位于 `PrivacySettingsView.swift`。

正式代码的 info 日志包含每次事件的 `keyCode`、`rimeKey`、`modifiers`。其中 rimeKey 对普通字符是可还原的字符编码，不是匿名统计。Apple 明确说明整数/浮点/布尔插值默认不脱敏，见 [Apple 日志隐私文档](https://developer.apple.com/documentation/os/generating-log-messages-from-your-code)。因此即使不直接输出字符串，也与“诊断日志不记录输入正文”的承诺不一致。

**修复要求：** 从正式事件链路去掉逐键编码日志，保留错误类别、耗时、请求状态等必要数据；如确需人工诊断，使用显式、临时开关且不输出可还原键序列。不能只把日志从 info 改成 debug。测试只用人工文本，不收集用户历史输入证明问题。

### R4｜P1：在线发布检查仍可接受没有菜单/打字验收的记录

位置：[prepare_update.sh](../script/prepare_update.sh#L67)、[verify_candidate_window_runtime.sh](../script/verify_candidate_window_runtime.sh#L30)。

在线更新准备脚本只匹配包含 build ID 的行与 `result=PASS`。其运行时检查脚本明确输出 `menu_switch_validation=not_performed` 和 `physical_keyboard_validation=not_performed`；已有 `binary_sha256` 也未参与包与记录的绑定。候选窗历史 presentation 日志不能证明本次安装后原生菜单仍可切换。

已用人工构造记录对相同匹配条件做无写入验证：带两个 `not_performed` 的记录仍满足条件。没有运行签名、生成 appcast 或上传操作。

此外，feed 的版本号取自当前源码 plist，而脚本未检查其与待签名包的 CFBundleVersion/短版本一致；旧包留在默认文件名时存在标错版本的风险。

**修复要求：** 完整匹配发布标识，绑定最终包/二进制摘要、版本号、安装后的验收时间和明确菜单/跨应用打字验收结果；拒绝未执行/失败/旧包记录。先校验包内版本，再生成更新元数据。

### R5｜P1 风险：钥匙串读取仍在输入激活/候选事件路径同步执行

位置：[InputController.swift](../Sources/AIIME/InputController.swift#L328)、第 2520/2866 行；[AIIMEPreferences.swift](../Sources/AIIME/Settings/AIIMEPreferences.swift#L310)；`KeychainStore.swift`。

`activate → prepareAICandidateService → requestAPIKey → SecItemCopyMatching` 同步执行；自动候选也在创建异步任务之前读取 Key。模型网络请求虽异步，但凭据读取仍可能因钥匙串锁定、访问提示或迁移写入拖住事件处理。

这是代码确认的阻塞风险，**不是本轮已复现的主线程卡死，也不是将菜单缺失重新归因于 AI 慢**。本轮未操作真实钥匙串。

**修复要求：** 凭据在输入事件外加载，缓存与服务配置 ID 绑定并在保存/切换/删除时失效；事件链路只读内存快照。无凭据或需要授权时保留本地输入，不在按键回调弹钥匙串授权。

### R6｜P2：设置自检仍会把登记字段解释成输入功能正常

位置：[DiagnosticsSettingsModel.swift](../Sources/AIIME/Settings/DiagnosticsSettingsModel.swift#L267)、第 93–108 行。

`inputSourceCheck` 仅根据子模式 IsEnabled 显示 ready；汇总标题可能显示“核心输入功能正常”或“Ni输入法运行正常”。本轮现场已证明 enabled=true 与菜单缺失可以并存。安装器日志已经区分验收范围，但用户设置 UI 尚未一致。

**修复要求：** 显示“注册记录存在；实际切换待验证”，把登记检查与用户真实输入确认拆开。修复成功只表示已完成对应操作，不能承诺无需任何额外处理。

### R7｜P2，已复现的测试缺陷：会话自测依赖每页候选数量

位置：[AIIMEInputControllerShim.m](../Sources/AIIMEInputControllerShim/AIIMEInputControllerShim.m#L684)、第 752 行；[AIIMEPreferences.swift](../Sources/AIIME/Settings/AIIMEPreferences.swift#L426)。

产品默认 candidate.count=5；符号面板自测先要求 `firstSymbolPage.count == 9`，直到后面的翻译测试才设置 9。独立干净偏好下 `--diagnose-session` 退出 1，报告 symbolPalette=false，其余分项包括 fullPageBilingual=true。

对照：启动参数 `-candidate.count 9` 时整个会话诊断通过；参数强制为 5 时符号与硬性全页翻译断言失败。**这是测试夹具未隔离配置，不应报告为符号面板功能已坏。** 参数对照仅用于定位，不能把它当成正式检查通过或永久绕过。

**修复要求：** 测试开始前配置并恢复全部依赖项，或按候选数量参数化断言；独立覆盖 5/9 等合法配置，不能依靠开发者现有设置获得绿色结果。

### R8｜P2：候选启动检查复用旧日志，可能误判为通过

位置：[verify_candidate_startup.sh](../script/verify_candidate_startup.sh#L49)。

脚本使用固定的 `candidate-startup-check/background.log` / `hidden.log`，启动前未清空，验收只搜索任意 `result=PASS`。本轮结束检查时两个文件各含 6 组历史结果；当前末尾一组均通过（4/5 ms），但如果以后某轮打印 FAIL，文件里的旧 PASS 仍可能满足 grep 条件。诊断程序本身在 FAIL 时仍调用 `NSApp.terminate`，因此也不能靠 open 的退出码替代本轮结果。

**修复要求：** 每次执行独立日志目录或先截断，绑定运行 ID 与本次构建，只接受本轮完整且唯一的结果，并拒绝 FAIL/缺失结果。此次已人工核对末尾输出，不能把历史 12 条 PASS 计作 12 次当前验收。

## 3. 其他风险及未验收项

- `DiagnosticsSettingsModel.runCommand` 先 waitUntilExit 再读取 stdout/stderr 共用管道，且没有超时：输出过多可能管道反压死锁，子进程挂住也无法结束检查。代码风险，未刻意挂起用户系统复现；建议并行读取和有界超时。
- 注册只读脚本直接使用默认 Swift 语言版本运行会报 actor 隔离错误；本轮使用 `swift -swift-version 6 script/watch_input_source_registration.swift 0` 成功。这是开发检查入口问题，不是输入法产品故障。
- 首装被系统提前发现为未启用时，现有策略选择保留状态；README 已描述手动添加，但不能保证新用户知道如何完成。需要干净账户安装和无 GUI 安装后的首次登录验收，不应盲目改成强制启用所有已有记录。
- 本地权重的摘要、固定 revision、HTTPS、断点校验、取消、安装进度、互斥来源和不回退云端有代码/测试覆盖。没有重新下载权重、启动用户模型、实测低内存/低磁盘/睡眠唤醒。本地模型质量仍需独立语料验收，不能用请求格式测试替代准确率测试。
- 云端平台仅做配置/请求/解析策略检查，未使用用户 Key 调用付费模型；429、服务中断、所有平台端到端流式兼容仍需 mock 网络和受控真实账户测试。
- 原位翻译已有请求标识、选区校验和合成事件保护；模拟客户端测试通过不代表微信/Electron 的真实异步编辑器通过。三次空格、取消、切换窗口、Emoji/组合音标、部分删除时中断必须实测，不能容忍写错窗口或丢失原文。
- 本地引擎仅 ARM64；主 App 为双架构。Intel 的普通输入/在线 AI 与本地模型不可用提示尚未跨机实测。
- 最小/大字体设置窗口、深浅色、多屏、中文/英文系统、首次权限拒绝/撤销、密码框、注销登录、卸载重装、Sparkle 从线上旧版升级到最终新包均未在本轮完成。
- 不把仓库中存在许可证文件当成完整许可/法务审计；仅确认本地模型许可证资源存在。

## 4. 本轮执行结果

| 检查 | 结果 | 范围 |
| --- | --- | --- |
| swift test | 148 项通过 | 单元/策略/模拟下载，不是跨应用打字 |
| Release 编译 | 通过 | 当前主机 ARM64 源码 |
| Rime smoke | 154 条候选回归通过 | 独立临时用户词库，含分段后页码回归 |
| 安装流程安全检查 | 通过 | 静态约束 + 3 项启动模拟 + 7 项真实适配函数模拟；遗漏设置修复路径见 R2 |
| 独立引擎诊断 | 通过 | nihao 生成并提交你好 |
| 干净配置会话诊断 | **失败** | 符号面板测试硬性依赖 9 候选，见 R7 |
| 9 候选配置对照 | 通过 | IMK 桥接/剪贴板/分页/符号/模拟翻译/日韩越等；不是原生菜单 |
| 候选窗结构及设置诊断 | 通过 | 布局、hover、右键、共享窗口所有权及恢复分项 |
| 独立启动诊断 | 通过 | 普通/隐藏启动首次显示约 4/5 ms，焦点保留、旧会话隔离、隐藏关闭通过 |
| 当前 b45 原生输入菜单 | **失败** | Ni 缺失，TIS enabled=true |
| b45 App 签名 | 通过 | Developer ID、hardened runtime、deep/strict 校验、双架构 |
| b45 PKG/DMG | 通过 | PKG 签名/公证可信，DMG stapler validate；不是新修复包 |
| 发布检查拒绝未验收记录 | **不满足** | 无菜单/打字验收的人工记录仍满足现有条件，见 R4 |
| shell/plist/差异空白检查 | 通过 | 不是行为正确性验证 |

独立 AppKit 检查部分 stderr 出现 `sandbox_extension_issue_file_to_process ... Operation not permitted`；未尝试绕过。该提示同时存在于失败和通过的配置对照中，不能据此解释为符号面板产品失败；保留原日志供复核。

主要日志（均在工作区 `.build`）：

- `prelaunch-tests.log`、`prelaunch-build.log`、`prelaunch-rime.log`
- `prelaunch-installer-safety.log`、`prelaunch-registration.jsonl`
- `prelaunch-engine.log`、`prelaunch-session.log`、`prelaunch-session-five.log`、`prelaunch-session-nine.log`
- `prelaunch-settings.log`、`prelaunch-candidate-window.log`、`prelaunch-candidate-startup.log`
- `prelaunch-source-fingerprints.txt`、`prelaunch-isolated-check.sh`

## 5. 修复与验收顺序

1. 先统一安装/设置修复路径，去掉隐藏启动、系统服务重启、结果吞噬和误导性成功文案；保留用户禁用意图。
2. 移除逐键日志；把凭据读取移出输入事件链路。
3. 修正干净偏好测试夹具，并把设置修复、配置切换、网络失败/取消等分支补进回归。
4. 加强发布检查：版本、最终包摘要、安装后真实菜单和跨应用验收绑定。
5. 固定一个新的 RC build，先本机安装/覆盖升级验收，再在干净正式 macOS 与另一台设备测试。不反复打仅改版本号的包，不用“先开设置”等待恢复代替通过。
6. 以上关闭后才生成最终签名公证包、Sparkle 更新素材；先受控测试，再由用户确认正式推送。

发布通过条件是用户能稳定完成输入和安全替换，而不是安装器成功、单测全绿或公证通过。初次审查时 R1 未完成验证，R2–R8 尚待修复，因此不能放行；后续状态如下。

## 6. 2026-09-07 继续修复

### 已实施

| 项目 | 修复与验证边界 |
| --- | --- |
| R1 输入菜单缺失 | 源码保留“即使 enabled=true，显式启用仍提交父源、子模式请求”的修复。没有替换已安装 b45，没有执行真实 enable/disable。**仍待新包安装验收。** |
| R2 设置修复入口 | 移除 `kickstart` 与 `open -j`；启动失败不再显示成功。显式修复复用注册/启用命令。安全检查覆盖设置入口，未点击本机修复按钮。 |
| R3 输入日志 | 移除事件、解包事件及命令处理三处逐键编码日志；静态检查拒绝 `keyCode=`、`rimeKey=` 再进入输入控制器。 |
| R4 发布检查 | 精确绑定最终 PKG、二进制 SHA-256、版本、build、安装时间、人工菜单与至少两个编辑器的输入验收。必须有新装/覆盖升级两种独立记录；访问签名密钥前检查。14 个合成用例通过，没有生成真实验收记录。 |
| R5 输入链路凭据 | AI 及股票行情凭据读取移到非交互后台缓存。配置 ID 绑定、保存/删除/切换失效、旧异步结果丢弃；增加设置进程与输入进程之间的不含凭据的失效通知。手动请求可异步等待冷缓存最多 1 秒并支持取消，本地候选不等待；本地翻译也不先等待云端 Key。未操作真实钥匙串或调用用户模型。 |
| R6 自检文案 | 改为“基础检查完成，实际输入待验证”；登记启用只描述注册记录，不再承诺“运行正常”。 |
| R7 会话夹具 | 符号/全页翻译断言按合法候选数量参数化，默认配置及 3/5/9 个候选分别检查。 |
| R8 启动诊断 | 独立日志目录、运行 UUID、build ID、唯一且完整结果；FAIL 非零退出。7 个结果校验用例覆盖旧记录、重复结果与错误隐藏状态。 |
| 诊断子进程 | 边运行边读取输出，限制保留长度，20 秒默认超时并停止自己创建的子进程；失败、管道大输出、普通超时及忽略 TERM 的子进程测试通过。 |
| 只读注册脚本 | 修正 shebang 与 actor 隔离，默认 `swift ... 0` 可运行；只读输出仍明确不是菜单验收。 |

### 本轮遇到并修正的测试问题

- 安全检查首先发现第三处命令路径的 `rimeKey` 日志，已删除；没有放宽隐私断言来获得通过。
- 新启动检查首次正确拒绝 `run.NUJt3b/hidden.log` 中的 FAIL。日志与代码对照发现：测试把 `willFinishLaunching` 的隐藏状态与后续事件循环相比；这期间 LaunchServices 已解除隐藏，而空候选路径本身直接返回，没有解除隐藏调用。现在在被测操作前后立即取样，并在需要时显式恢复旧版隐藏启动夹具，记录 `hidden_fixture_restored=true`。这验证隐藏恢复逻辑，不把平台时序变化当成窗口产品缺陷，也不声称每次 `open -j` 都持续隐藏。
- 独立 Rime CLI 初次缺少动态库搜索路径；显式使用隔离 App 的 Frameworks 后完成回归，没有修改系统动态库或用户词库。

### 自动复验结果

| 检查 | 结果 |
| --- | --- |
| `swift test` | 157 项通过；包含冷缓存、取消、保存/删除后拒绝迟到结果以及诊断超时 |
| ARM64 Release 编译 | 通过，无编译警告 |
| Rime 独立用户词库回归 | 154 条候选通过 |
| 安装安全检查 | 通过：静态约束 + 3 个启动模拟 + 7 个 enable 适配模拟 + 7 个启动结果用例 + 14 个发布校验用例 |
| 隔离 App 引擎/会话/设置/候选窗 | 通过；候选窗包括布局、Hover、右键、所有权和焦点相关组件检查 |
| 每页 3/5/9 个候选 | 会话检查分别通过 |
| 普通启动与隐藏恢复 | 本轮独立运行记录均 PASS，首次显示约 4–5 ms；不等于新装 IMK 首次输入耗时 |
| 脚本语法、plist、`git diff --check` | 通过 |

证据位于 `.build/prelaunch-fixes-{tests,build,safety,rime,isolated}.log`、`.build/prelaunch-fixes-session-{3,5,9}.log`、`.build/prelaunch-fixes-registration.jsonl` 和 `.build/prelaunch-fixes-source-fingerprints.txt`。隔离组件详细日志仍为 `.build/prelaunch-{engine,session,settings,candidate-window,candidate-startup}.log`；启动脚本每次另建 `.build/candidate-startup-check/run.XXXXXX/`，完整路径记录在其输出中。

### 仍不能放行的项目

R1 尚未在新安装包的真实 macOS 原生菜单中验证。最终 PKG、干净账户新装/覆盖升级、跨应用候选与原位翻译、真实钥匙串授权/锁定及跨进程失效通知，仍需要受控端到端验收；不把模拟缓存测试当成系统钥匙串验收。

本轮没有打包、重装、读取/修改实际凭据或推送在线更新。后续按照 [发布前安装验收](RELEASE_ACCEPTANCE.md) 固定新 build 并验证最终包，不能继续复用 b45 或仅凭单测通过正式发布。

## 7. 2026-09-07 b46 本地测试包交付

用户随后要求打包，由用户自行本地安装测试。本次只生成测试包，未自动安装或推送更新；正式发布仍为 NO-GO，等待真实菜单和跨应用输入验收。

- 版本：0.3.20（46），唯一标识 `0.3.20-b46-prelaunch-fixes`。
- DMG：`dist/Ni输入法-0.3.20-b46.dmg`，约 19 MB。
- PKG：`dist/NiInputMethod-0.3.20-b46.pkg`。
- 本次完整打包重新通过 157 项单元测试、154 条候选回归、双架构编译、包内容/签名检查和普通/隐藏启动诊断（本次各约 8 ms，仅隔离诊断）。
- PKG、DMG 均获 Apple 公证 Accepted，票据装订与校验通过；PKG 的 Gatekeeper 安装评估通过。
- 最终 DMG 已只读挂载核对：其中 PKG 与独立 PKG 字节一致，安装说明和包内 plist 均为 b46；随后已卸载测试挂载。包内 App deep/strict 签名与 arm64/x86_64 架构检查通过。
- 打包前后，当前已安装 b45 的二进制/plist 摘要及本地 appcast.xml 摘要保持不变。没有将产物检查当成人工安装验收记录。

最终摘要（SHA-256）：

```text
DMG: c5e307b0b121f18ce154ef52ee750e261dd15868096c85a2e202e35b6aa58cc4
PKG: 410f26e60c7965e1cfb8242e3aa49599df542a719eee0fcc3e0a5ce46012b1d3
包内 AIIME: 7e7b39e662079b40ad36c9a80a2e6c0c8a3ef68b194639e515fc2d8520610e59
```

日志：`.build/b46-package.log`、`.build/b46-notarize.log`、`.build/b46-artifact-verification.log`。临时 App 诊断仍有前述 sandbox extension 提示，未绕过；不把产物校验通过解释为真实输入会话或系统权限已通过。

用户测试顺序：安装后先不打开 Ni 设置，从原生菜单切换到 Ni，在 TextEdit 和另一个常用应用输入 `nihao` 并空格提交，再从 ABC 切回重复。若菜单仍缺失或跳回 ABC，保留现场和安装/注册日志，避免反复重装。

## 8. 2026-09-07 b47 诊断包交付

针对“菜单已经缺失，无法先进行输入测试”的现状，b47 改为安装一次后通过 DMG 独立入口采集，不要求先找到 Ni 菜单。新增程序内结构化埋点和独立双架构采集器；本轮不修改输入/候选或安装策略。

163 项测试、154 条候选回归、完整打包、PKG/DMG 公证与最终只读挂载采集检查通过。当前安装 b46 文件、进程及 appcast 未变。正式发布仍为 **NO-GO**，菜单问题没有宣称修复。完整范围、摘要、公证编号及验证局限见 [b47 诊断包检查](B47_DIAGNOSTIC_PACKAGE_QA.md)。
