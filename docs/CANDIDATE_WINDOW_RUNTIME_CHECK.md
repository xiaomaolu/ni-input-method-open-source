# 候选窗重复故障检查记录

## 结论

候选窗多次“代码测试通过、安装后不显示”的核心原因，是过去把普通 AppKit
诊断进程的结果当成了真实 InputMethodKit 运行结果。两者虽然执行同一个二进制，
窗口生命周期和 WindowServer 注册上下文并不相同。

从现在开始，候选窗只有同时满足以下条件才算通过：

1. `/Library/Input Methods/AIIME.app` 是唯一的系统安装位置。
2. 正在运行的进程来自该路径，且启动时间晚于已安装二进制的修改时间。
3. 运行进程上报的 `AIIMEBuildIdentifier` 与安装包内部一致。
4. 真实选择 Ni 输入法并输入一次拼音后，当前进程日志出现
   `Candidate panel presentation ready visible=true window=N`，其中 `N > 0`。
5. 在至少两个不同编辑器中检查候选窗、切换输入法后的隐藏行为，以及 Hover、
   右键菜单不抢走正文输入焦点。

普通的 `--diagnose-candidate-window` 仍可用于布局、绘制和事件单元测试，但不能再
单独作为发版依据。

## 2026-09-02 事件记录

| 阶段 | 观察结果 | 判断 |
| --- | --- | --- |
| 安装器诊断进程 | `visible=true window=8082` | 只能证明普通 AppKit 进程能显示 |
| 系统实际启动进程 PID 43347 | 候选数据持续生成并可正常提交 | Rime 和输入事件链正常 |
| 同一实际进程 | `visible=false window=-1` | NSPanel 未注册为 WindowServer 窗口 |
| 安装路径与签名 | `/Library/Input Methods/AIIME.app`，Developer ID 有效 | 不是旧路径、架构或签名问题 |
| 根因 | 面板由输入会话拥有，创建时机依赖 IMK 回调；测试没有覆盖真实宿主 | 改为进程级共享窗口表面 |

### 本次复检状态

- 当前系统实际运行的是 16:38 安装的旧测试构建，版本仍为 `0.3.14 / 34`，但没有
  `AIIMEBuildIdentifier`。自动检查因此返回 `FAIL`，没有把旧进程误认成新包。
- 失败记录：
  `dist/diagnostics/candidate-window-runtime-20260902T084807Z.log`。
- 新测试包的唯一构建标识为
  `0.3.14-local-candidate-runtime-gate-test-20260902T084554Z`。它必须安装后在真实
  输入框触发一次候选窗，再产生对应的 `PASS` 记录；在此之前不得推送在线更新。

## 为什么容易反复

- 候选内容、窗口绘制和窗口注册是三条不同链路。候选能够选择和提交，不代表窗口
  已经显示。
- Hover、右键菜单会改变面板的鼠标与激活行为；普通应用可接受的窗口状态不一定被
  InputMethodKit 宿主接受。
- InputMethodKit 会保留多个编辑器会话。每个会话各建窗口容易出现生命周期竞争；
  直接全局共享但没有所有权保护，又会发生旧会话把新窗口关闭的问题。
- 之前多个本地安装包都使用 `0.3.14 / build 34`。文件名后缀没有写进 App，导致
  安装包、磁盘文件与正在运行的进程难以一一对应。
- 安装器运行的静态诊断没有进入系统真实输入源连接，因此产生了假阳性。

## 当前结构约束

- 候选面板由输入法进程在 `applicationWillFinishLaunching` 阶段创建并全程复用。
- 每个 `InputSession` 只拥有一个轻量代理和独立 owner ID。
- `show` 会把共享表面交给当前 owner；非当前 owner 的 `hide` 必须被忽略。
- 面板必须保持 `.nonactivatingPanel`，不能成为主窗口或抢走宿主编辑器焦点。
- 面板使用当前进程唯一的 WindowServer 表面，避免每个编辑器重复创建窗口。
- 日志只记录构建号、长度、窗口编号与状态，不记录用户输入内容、API Key 或文档。

## 自动检查

安装测试包后，切换到 Ni 输入法，在任意输入框输入 `nihao`，同时运行：

```sh
./script/verify_candidate_window_runtime.sh --wait 30
```

检查结果会写入：

```text
dist/diagnostics/candidate-window-runtime-<UTC时间>-<UUID>.log
```

成功记录必须包含：

```text
build_id=<安装包内的唯一构建标识>
candidate_window_number=<正整数>
result=PASS
```

缺少实际输入、进程仍是旧版本、窗口编号为 `-1`、构建标识不一致或签名无效都会
返回失败。

## 发布门槛

1. `swift test` 全部通过。
2. Rime 候选回归全部通过。
3. 候选窗静态绘制、Hover、右键和共享表面测试通过。
4. 对签名、公证完成的最终 PKG，分别进行新装与覆盖升级，运行上述真实宿主检查并完成人工菜单/跨应用打字验收。
5. `prepare_update.sh` 必须校验版本、最终 PKG/二进制摘要、安装时间及两种场景的独立验收记录；仅 build ID 和 `PASS` 不足以放行。格式见 [发布前安装验收](RELEASE_ACCEPTANCE.md)。
6. 验收后才生成 appcast；GitHub/在线更新发布仍需授权。若重新打包造成摘要变化，必须重新验收。

任何候选窗改动都不能跳过第 4 步。

## 2026-09-02 17:13 复发记录

| 检查 | 真实输入法进程 | 独立诊断进程 |
| --- | --- | --- |
| 构建标识 | `0.3.14-local-deepseek-latency-test-20260902T1708Z` | 相同安装包 |
| 候选内容 | 持续生成并可上屏 | 正常 |
| 面板结果 | `visible=false window=-1` | `visible=true window=8365` |

这次证明了“进程级共享面板”还不足够：面板虽然在
`applicationWillFinishLaunching` 创建，但 `NSPanel(..., defer: true)` 仍然允许
WindowServer 表面延后到首次显示时才创建。在真实 InputMethodKit
宿主中，`orderFront` 和 `orderFrontRegardless` 都没有使该面板获得窗口号；
独立诊断进程却会获得窗口号，因此再次出现假阳性。

修复约束：

1. 进程共享候选面板必须使用 `defer: false` 创建。
2. 静态诊断新增 `panel_materialized=true`，要求面板在尚未显示时已有
   正数 WindowServer 窗口号。
3. 发版前仍必须在真实 IMK 进程中跑过
   `verify_candidate_window_runtime.sh`，静态诊断不能替代它。

第一次正式 `0.3.15 / 35` 发布门禁继续捕获到：面板已获得
`window=9476`，但 `visible=false`。第二层原因是面板被放在
`CGShieldingWindowLevel`；该私有级别可以创建窗口号，但真实 IMK 进程不一定
被 WindowServer 允许将它置于前台。面板级别回到上一个已验证可用的
公开 AppKit `.popUpMenu` 级别，全屏跟随仍由 `.fullScreenAuxiliary` 保证。

## 2026-09-05：安装后候选窗要打开设置才出现

### 实际运行证据

本轮仅定位问题，没有改动正式启动/候选窗逻辑或替换已安装输入法。

- 已安装及实际运行：`0.3.20 / 41`，构建标识 `0.3.20-b41-about-settings`，PID `12204`，路径 `/Library/Input Methods/AIIME.app`。
- 15:52:32.392：IMK 服务启动；15:52:32.492：候选面板已创建，窗口号 `25276`。
- 15:52:47.723 至 15:53:23.502：同一进程累计 354 次 `presentation failed after recovery`，状态为 `visible=false`、正数窗口号、`mainThread=true`、`appRunning=true`、`activationPolicy=1`。
- 15:53:26.857：设置窗口调用 `.regular` 并激活应用；15:53:38.543：同一进程首次报告候选窗显示成功，`visible=true window=25651 generation=355`。
- 因此不是没有生成候选，也不是候选窗在等待 AI；失败已经发生在窗口显示阶段。

### 代码根因及隔离对照

安装脚本成功路径及两条恢复路径都执行 `open -g -j "$APP"`。本机 `man open` 明确区分：`-g` 仅不把应用带到前台；`-j` 将应用隐藏。候选面板的 `orderFront` / `orderFrontRegardless` 没有解除应用级隐藏状态。

使用独立 bundle ID 的 AppKit 小程序，在同一台 macOS 27.0 电脑对照；采用与候选窗相同的 accessory 应用策略、nonactivatingPanel、非延迟窗口和 popUpMenu 层级。未停止或激活真实输入法。

| 启动方式 / 操作 | 应用隐藏 | 应用激活 | 候选面板显示 |
| --- | --- | --- | --- |
| `open -g -j`，首次显示及等待后重试 | true | false | false |
| 上述进程调用 `unhideWithoutActivation()` | false | false | true |
| `open -g`，首次显示 | false | false | true |

这解释了为什么打开设置会恢复：设置入口显式显示并激活应用，间接解除了隐藏状态。等待本身不是可靠恢复方式。354 次重建共享面板也不会解除应用级隐藏，反而制造额外开销。

Apple 对 [unhideWithoutActivation()](https://developer.apple.com/documentation/appkit/nsapplication/unhidewithoutactivation%28%29) 的定义是恢复隐藏窗口而不激活所属应用，符合输入法不抢编辑器焦点的要求。

### 待实现与验证（本轮未实施）

1. 安装器三个启动位置移除 `-j`，保留后台启动 `-g`。
2. 在真实输入会话需要显示候选窗时检查应用隐藏状态，必要时仅解除隐藏；不以打开设置或强制激活作为恢复手段。
3. 区分“应用隐藏”与“面板失效”，避免隐藏状态下每次候选刷新都重建面板。
4. 加入安装器启动参数检查和冷启动回归；从安装后的真实启动路径输入拼音，期间不打开设置，验证首次显示与焦点保持。

原始证据保存在 `.build/candidate-delayed-startup.log`；隔离测试源文件与两组输出位于 `.build/launch-visibility-probe/`。独立 AppKit 对照用于确认隐藏状态的机制，不取代修复后真实 IMK 冷启动验收。

## 2026-09-05：build 42 修复与交付检查

用户再次明确：问题是重新安装后候选输入框出现迟，不是 AI 响应慢。

### 已实施

- 安装器三条启动路径共用 `start_input_method`，仅使用 `open -g`；移除隐藏启动参数。
- 真正有候选内容需要展示时，检测 `NSApp.isHidden` 并调用 `unhideWithoutActivation()`，不打开设置、不改变 accessory 策略、不激活输入法；空候选不会解除隐藏。
- 隐藏未解除时不重建面板，其他显示失败最多每两秒恢复一次；正常显示恢复后清除退避状态。
- 新增 `--diagnose-candidate-startup` 与 `script/verify_candidate_startup.sh`，在独立 bundle ID 下通过 LaunchServices 运行实际候选窗代码和 AppKit 事件循环，避免静态诊断假阳性。脚本已接入打包流程，并比对 PKG 内嵌的 postinstall 与源码。

### 检查结果

- Swift 测试：135 项通过；Rime 候选回归：154 项通过；ARM64 / Intel 通用构建通过。
- 普通后台启动与模拟旧安装器隐藏启动均 `first_presentation=true`，分别为 8 ms / 4 ms（仅候选窗展示调用耗时，不是安装耗时或 AI 延迟）。
- 两组均验证空候选不解除隐藏、首次显示无需重建、编辑器焦点保持、旧会话不能隐藏新会话面板、关闭候选有效。证据：`.build/candidate-startup-check/`。
- macOS 安装器实际打开 `NiInputMethod-0.3.20-b42.pkg` 并显示“安装成功。软件已安装。”；已安装版本、二进制及 DMG 内 payload 比对一致。
- 真实运行进程 PID `20689`，构建 `0.3.20-b42-candidate-startup-fix`。16:40:10.282 创建窗口 `25913`；首次候选显示日志为 19:06:39.437，`visible=true window=25913 generation=1`，期间没有设置窗口日志、显示失败或重建。
- 初次自动化按键曾直接落成英文，未触发候选日志，因此不计作真实拼音成功；随后真实进程出现上述成功日志。不能把进程启动到测试输入之间的间隔解释为出窗延迟，也不能把隔离测试的毫秒数当成实体键盘实测。
- `script/verify_candidate_window_runtime.sh` 返回 PASS；记录：`dist/diagnostics/candidate-window-runtime-20260905T110826Z.log`。未将尚未得到的实体键盘反馈宣称为人工视觉验收通过。

### 交付

- 文件：`dist/Ni输入法-0.3.20-b42.dmg`；版本 `0.3.20`，构建号由 `41` 升为 `42`。
- PKG 与 DMG 均 Developer ID 签名、公证 Accepted、装订票据并校验成功。
- PKG 公证：`2dddfb12-ff0d-4654-b45c-eb5ac22e0c74`；DMG 公证：`0c19b6ff-9068-44c4-bf77-1f67313e97d5`。
- DMG SHA-256：`ebb525f110baa175a21b381bd47b51f6547be2a78c19f2eb4c4a2e5ca1eee331`。
- 未发布 GitHub Release，未推送在线更新。用于本地测试，不宣称覆盖所有宿主和 macOS 版本。

## 2026-09-05：菜单点 Ni 却打开系统键盘设置

### 现象与证据

- 用户反馈所有应用均受影响：菜单点击 Ni 后仍勾选 ABC，并弹出“系统设置－键盘”。这与上一节候选窗隐藏是不同故障，不能由候选窗 PASS 推断输入源菜单也正常。
- 当前实际运行 build 42，PID `23799`，安装路径唯一，TIS 父输入法和拼音子模式均启用；查询当前输入源为 Ni。同一进程 19:12:02 已正常显示候选，19:17 仍收到实际按键并提交中文，未观察到切换时 Ni 崩溃。
- 系统菜单进程 `TextInputMenuAgent` PID `3220` 从 9 月 1 日持续运行。当天 13:54（早于 build 42）及用户反馈时反复出现 `didChangeStateImage` / `didChangeIndent: rep returned item view with wrong item`，包括 expected 输入源动作 `activateFromMenuItem:` 与 actual 不同或空项。
- 19:16:39、19:16:49、19:16:50 的菜单动作由 TextInputMenuAgent 发起应用启动，随后启动 System Settings。Ni 的选择入口没有调用系统键盘设置；源码中的该入口仅位于快捷键设置和检查修复页面。
- 因而优先怀疑系统菜单呈现项与动作关联失配；不能仅凭 `InputMethodConnectionName` 错误断言 Ni 注册损坏，该通用错误也出现在 System Settings 新进程初始化期间。

### 本机恢复及验证边界

- `launchctl kickstart -k gui/501/com.apple.TextInputMenuAgent` 被 SIP 拒绝，未生效；未关闭或降低 SIP。
- 核对菜单进程属于当前用户后，仅向 PID `3220` 正常发送 SIGTERM。macOS 自动重建菜单进程为 PID `26336`，LaunchAgent 为 running，runs 从 1 到 2；Ni PID `23799` 未变，输入源查询仍为 Ni。
- 未重启 IMK 服务、未退出用户会话、未改动输入源偏好、未删除词库、未重新安装。
- 刷新后暂未观察到新菜单进程的错项日志；尚待用户再点击 Ni 确认，不将“尚未再次点击”或“重启成功”称为问题已彻底解决。源码未作猜测性修改，未另行打包。
- 原始诊断：`.build/b42-menu-action-mismatch.log`、`.build/b42-switch-investigation.log`、`.build/b42-switch-rejection.log`。

### 后续反馈：菜单刷新后 Ni 消失（尚未解决）

- 用户提供刷新后的截图：菜单只有 ABC、微信输入法、简体拼音。前述菜单重载未解决问题，不能作为已验证的修复方案。
- 重新核对：安装包未被删除，唯一 LaunchServices 路径仍为 `/Library/Input Methods/AIIME.app`，实际进程仍为 PID `23799`；新的 TIS 查询仍报告 Ni 父源和拼音子模式已启用。
- 系统设置 → 键盘 → 文字输入 → 编辑中，实地读取到 `Ni输入法、Ni输入法`；添加输入法面板也能发现 Ni，但图标为 disabled（已添加）。这排除了“当前系统完全发现不了安装包”，没有证明菜单能正常选择。
- 注意 macOS 27 的存储差异：`com.apple.HIToolbox/AppleEnabledInputSources` 不包含 Ni 或微信，不能单凭这个旧列表断定被移除；只读检查 `com.apple.inputsources/AppleEnabledThirdPartyInputSources` 和账户的 `dsAttrTypeNative:inputSources`，两者都保留 Ni 的父源与子模式。未直接写入这些偏好或账户记录。
- 曾通过公开 TIS API 仅针对 Ni 尝试重新启用，以及停用/启用父源和子模式（没有修改其他输入法）。命令返回 `noErr`，但 19:33:55 的 `cfprefsd` 日志拒绝 `swift-frontend` 对 `com.apple.inputsources` 的写入：`setting these preferences requires user-preference-write or file-write-data sandbox access`。随后新进程读回的启用状态仍为 true，不能把 API 返回成功当作状态变更已保存。发现拒绝后停止此路径，没有绕过系统保护。
- 新菜单进程 PID `26336` 在 19:33:49 再次记录 `didChangeStateImage: rep returned item view with wrong item`，所以不能继续声称重启已消除菜单失配。该日志仍不足以单独解释 Ni 条目丢失的全部原因。
- 原生界面自动化能够打开输入法列表和添加面板，但无法选中已添加的 Ni 行；未执行 UI 删除/重新添加。已回到原有列表，没有留下新增输入法。
- 本轮没有再次重启菜单、IMK 或 Ni，没有改动词库、模型配置、正式程序或已安装包；未构建或推送新版本。菜单与真实中文输入仍需要实际操作验证。新增证据：`.build/b42-input-source-state-rejection.log`。

### 23:06 后复查：设置中有 Ni，菜单中没有（仍未解决）

- 用户新截图同时显示两个界面：系统设置左侧有 Ni，当前仍选中“所有输入法”；菜单栏只有 ABC、微信和简体拼音。没有收到已完成移除/重新添加的确认，不能据此认定该操作已经做过。
- 当前系统为 macOS `27.0 / 26A5425a`。重新核对已安装签名为 Developer ID、Team ID `H8C24Q8KV5`；LaunchServices 仍只有标准安装路径。`TISCreateInputSourceList(nil, false)` 的启用列表也包含 Ni 父源和子模式。
- 使用 AppKit 从正式包实际加载：`InfoPlist.strings` 的拼音模式名称返回 `Ni输入法`；菜单 PDF 图标可解码、`isValid=true`、尺寸 16×16，与微信菜单图标尺寸一致。暂不支持“名字或图标文件丢失”这个猜测，因此没有修改这些资源。
- 新发现 macOS 27 的显示层是独立的 `MenuBarAgent`，不是 TextInputMenuAgent。经确认属于当前用户、标准系统路径、LaunchAgent `KeepAlive=true` 后，向原 PID `1121` 发送一次 SIGTERM。它自动重建为 PID `33120`；Ni PID `23799` 和 TextInputMenuAgent PID `26336` 未变。未修改系统功能开关或安全设置。
- 重建后通过 MenuBarAgent 的原生 UI 自动化打开并读取真实菜单，条目仍为 ABC、微信输入法、简体拼音、表情符号、虚拟键盘等，**没有 Ni**。该对照没有修好问题，不能把“进程重建成功”写成菜单修复成功；停止重复重启组件。
- System Settings 的 Ni 行仍无法被自动化选中，AX 选中项始终为“所有输入法”；因此未操作移除按钮。已向用户询问实体鼠标点击 Ni 行后是否变蓝、减号是否可用。这是当前原生界面修复的验证缺口，不用自动化失败推断用户也无法点击。
- 不能把上一小节的 `swift-frontend` 偏好写入拒绝归因到 root 安装器；它只证明那次诊断工具的 TIS 返回值不足以确认持久变更。本轮没有再次尝试被拒绝的写入路径。
- 补充日志：`.build/b42-missing-menu-latest.log`。未改正式启动逻辑、未安装试验版、未重新打包或发布；仍等待原生界面操作结果，不宣称已找到完整根因。

## 2026-09-06：原生设置重新添加后，菜单与切换恢复

- 用户确认实体鼠标可以选中 Ni，截图中 Ni 行为蓝色，减号可用。12:20 的原生界面读回同样确认 `Ni输入法` 为 selected，移除按钮可用。
- 仅通过系统设置移除 Ni 输入源；读回确认该行消失。随后打开“添加”，简体中文下的 Ni 自动选中且可添加，点击添加后读回 Ni 行重新出现。没有删除 App、词库、模型或服务配置。
- `com.apple.inputsources.plist` 的修改时间更新到 `2026-09-06 12:20:53`；重新保存后的第三方启用列表内容与恢复前一致（微信和 Ni 各有父源、拼音子模式）。因此不是简单缺少某个 plist 条目，不能推荐手写该列表作为修复。
- 通过 `MenuBarAgent` 的原生 UI 展开菜单，实际读取到 ABC、简体拼音、微信、**Ni输入法**。点击 Ni 后再次获取菜单栏状态，按钮名称已变为 `Ni输入法`；重新展开，能看到 Ni 的输入语言、持续翻译、设置、更新和数据文件夹等菜单。菜单出现及真实菜单切换这两项已验证恢复。
- 期间仍是 build 42、Ni PID `23799`、TextInputMenuAgent PID `26336`、MenuBarAgent PID `33120`，没有重装、重启进程、退出应用或重启电脑。12:21:10 的 Ni 日志记录了激活回调。
- 本次对照支持输入源登记/菜单状态未同步的故障分类；仅重新保存同一输入源状态就能恢复，不能归因到候选生成或 AI 加载。导致原始失配的确切触发点仍未得到对照证明，不宣称彻底解决安装器的跨设备问题。
- 在 TextEdit 新建独立空白文稿“未命名3”，未修改原有文稿；自动化逐键发送 `nihao` 后直接出现英文与系统拼写提示，未获得 Ni 候选窗日志。这条自动化路径不能算实体键盘拼音验证通过，也不能据此认定实体键盘候选失效。已请用户在常用输入框亲手输入 `nihao` 并空格选词。
- `verify_candidate_window_runtime.sh` 增加检查范围输出，明确它只验证进程标识及候选面板日志，菜单切换和实体键盘验证均为 `not_performed`；其 PASS 不代表端到端验收通过。本次仅调整诊断脚本/记录，未变更正式二进制、版本或发布渠道。

## 2026-09-06 21:54：build 43 重装后菜单缺失再次复现（验收失败）

- 用户安装本地测试 DMG 后再次报告系统设置有 Ni、菜单没有 Ni。已安装 Info.plist 为 `0.3.20 (43)`，21:51:13 启动的 Ni PID 为 `66968`，Lifecycle 日志构建标识为 `0.3.20-b43-local-retest`。服务器和 applicationWillFinishLaunching 均有正常启动日志。
- 安装器 21:50:56 开始，父源/子模式注册和启用检查、引擎及模拟输入会话检查全部报成功。但 21:53 原生 MenuBarAgent 菜单实际只有 ABC、微信、简体拼音，没有 Ni，菜单栏按钮仍是 ABC。
- 同期只读 TIS 查询却返回 Ni `enabled=true selected=true selectable=true`；AppleSelectedInputSources 包含 Ni 子模式，AppleEnabledThirdPartyInputSources 包含 Ni 父源与子模式。LaunchServices 当前仅列出 `/Library/Input Methods/AIIME.app`。这些事实证明注册检查不能代表菜单可用，不能继续输出端到端“修复成功”。
- 21:51:48 的 TextInputMenuAgent 再次报告 `didChangeStateImage: rep returned item view with wrong item`。该日志支持菜单状态异常，但不能单独证明最初触发原因。注册时间线可见同一 bundle 被多次构建记录；尚未以受控实验区分安装器注册顺序、诊断进程生命周期与 macOS 菜单缓存的影响。
- 证据：`.build/b43-menu-reinstall.log`、`.build/b43-registration-timeline.log`、`/Library/Logs/NiInputMethodInstall.log`、本轮原生菜单读回。未重启系统代理、未改输入源偏好、未重装或推送新包；待用户同意后可用系统设置移除/重新添加 Ni 做恢复对照，这仅是临时恢复，不是根因修复。
- build 43 的签名、公证、135 项测试、154 条候选回归和隔离窗口启动检查仍有效，但本机重装菜单验收明确失败，不应作为已解决该问题的稳定版分发。

### 21:58：用户同意后通过系统设置恢复

- 在系统设置中确认选中的是 Ni，点击“移除”，读回确认 Ni 行消失；随后点击“添加”，确认选中简体中文下的 Ni 后添加，读回 Ni 行恢复。没有删除程序、用户数据或模型。
- 通过 MenuBarAgent 展开真实输入法菜单，读回 Ni 已恢复；点击 Ni 后菜单栏按钮名称从 ABC 变为 Ni输入法。再次展开，输入语言（中/日/韩/越）、持续翻译开关、设置、更新等 Ni 自身菜单均出现，未跳回 ABC 或打开键盘设置。
- Ni PID 仍为 `66968`，TextInputMenuAgent 为 `26336`，MenuBarAgent 为 `33120`，三者均未重启。已收起菜单，保留 Ni 为当前输入法。这是同一 build 43 的临时恢复对照，不是新的代码修复，也不证明下次重装不会复发。
- 仍需用户实体键盘输入 `nihao` 并空格选词，才能确认候选窗口及文字提交。此轮未用粘贴或自动化按键冒充真实输入验收，未生成或推送新包。

## 2026-09-06：恢复后继续只读检查安装流程

用户随后确认输入可用。本轮仅核对现有代码、日志与上游源码，没有运行 preinstall/postinstall、注册/启用命令或输入会话自测，没有修改正在运行的 build 43。

### 新增可确认事实

1. `/var/log/install.log` 记录 21:50:55 执行 preinstall，21:50:56 原子替换 App 并执行 postinstall，直到 21:51:13 postinstall 结束后 Installer 才触碰 bundle、写收据并再次注册，21:51:14 通知系统组件更新。Ni 脚本内的注册、启用检查发生在这次最终系统注册之前，不能代表安装完成后的可用性。
2. 21:50:58.346，imklaunchagent 记录 `TISFileInterrogator updateSystemInputSources false but old data invalid`，并报告缓存头为空、系统输入源表数量 0。这里只能确认安装期间出现缓存无效状态，不能证明这是 Ni 导致或一直持续到故障时。
3. `main.swift:113` 的 `enableInputSource` 遇到已有 enabled 标记直接返回 noErr；`--enable-input-source` 仍打印 enabled。`--diagnose-input-source` 也只看父源/子模式 found/enabled，不检查菜单、实际 IMK 激活或输入回调。此次登记为 true 而菜单缺失时，这条“修复”路径会跳过启用动作并通过检查。这解释了自动检查漏报，尚不解释最早如何产生失配。
4. postinstall:196 在用户会话中运行 `--diagnose-session`；ObjC 测试使用 `NSUserDefaults.standard` 暂时更改语言、AI 联网/系统翻译开关、候选数量和快捷键，然后恢复。21:51:13.190–.212 的诊断 PID `66958` 确实依次执行日/韩/越语言切换。词库诊断目录隔离不等于偏好隔离，测试应移出用户安装流程并隔离偏好；未发现本次配置未恢复的证据，也不能将其当成菜单缺失已证实根因。
5. 21:50:48 / 21:50:52 的 `unrecognized InputMethodConnectionName` 日志关联 peer PID `65908` / `66832`，其中 `65908` 在 install.log 明确为 Installer，不是 Ni PID。不能用该报错证明 Ni 服务连接名错误。Ni 正式 PID `66968` 在 21:51:13.321 启动服务器，21:51:13.457 系统收到其 setIMKXPCEndpoint。

### 上游对照及后续验证方案（未实施）

- 阅读鼠须管 [InputSource.swift](https://github.com/rime/squirrel/blob/master/sources/InputSource.swift) 与 [postinstall](https://github.com/rime/squirrel/blob/master/scripts/postinstall)：其已启用模式会保留，注册/启用有幂等判断，安装脚本另有选择输入源步骤。它同样使用 postinstall，故不能仅因 Ni 在 postinstall 注册就断言机制错误，也不能把上游方案当作本机 macOS 27 问题已验证修复。
- 优先隔离一个变量：将有 AppKit/用户偏好副作用的输入会话自测保留在打包验证，不在用户安装过程中执行；在隔离用户或测试机进行同一旧版到新包的覆盖安装对照。
- 其次审查并收敛 root、用户子进程、Aqua LaunchAgent 三条注册路径及重复 LS 强制注册；对首次安装、升级保留已启用模式、用户主动禁用三类状态分别设计，不直接套用强制 disable/enable 或写系统 plist。
- 验收要在 Installer 完全退出安装流程后读回真实菜单、实际选择与跨应用实体键盘输入，并验证重复覆盖安装；不再用 enabled=true 或历史候选窗日志替代。若只能在当前用户做试验，应提前获得用户同意并保留原生重新添加的恢复路径。
- 新证据文件 `.build/b43-install-session-timeline.log`；此前 `.build/b43-registration-timeline.log` 与 `/var/log/install.log` 提供安装时间线。本轮未修改应用逻辑、安装脚本或系统状态，未打包/发布。

## 2026-09-06：用户授权后的第一阶段修改

- 从 `resources/installer-scripts/postinstall` 移除 `--diagnose-engine`、`--diagnose-session` 调用。尤其不再在收件人的用户会话里运行会创建 AppKit 面板、暂改语言/AI/快捷键偏好的模拟输入测试。打包脚本和构建脚本中的诊断覆盖仍保留；这次未宣称所有构建诊断已完成偏好隔离。
- postinstall 明确输出 `check_scope=payload_and_tis_registration`、`menu_switch_validation=not_performed`、`physical_keyboard_validation=not_performed`；不再输出笼统的 registration completed successfully。
- `--diagnose-input-source` 输出改为 `input_source=registered_and_enabled` 并标注检查范围。启用路径现在区分 `enable_action=already_enabled` 与 `enable_action=requested`，保留原有幂等行为，避免为了制造通知而强制禁用/重新启用用户输入源。
- 新增 `script/verify_installer_safety.sh`，接入 `package_release.sh` 的打包入口。静态检查禁止安装脚本执行应用自测、隐藏启动或宣称端到端 ready，同时检查打包阶段仍包含引擎和输入会话诊断。这项 PASS 只代表静态约束，不代表真实安装成功。
- 为便于后续对照，未同时调整注册顺序、root/Aqua 路径、重试机制、强制 LS 注册、preinstall 或版本号；未运行安装脚本、未替换当前 b43。Ni PID `66968` 未重启。尚未覆盖安装本次修改，因此菜单失同步的根因和重装修复效果仍未验证。
- 验证：`bash script/verify_installer_safety.sh`、shell 语法检查、`git diff --check` 通过；`swift test` 135 项通过；release AIIME 编译通过；临时独立用户词库下的 Rime smoke 154 条候选回归通过。日志位于 `.build/installer-safety-{tests,build,rime}.log`。未生成新 DMG，也未发布在线更新。

### 22:14：build 44 本地测试安装包

- 用户要求打包后，版本为 `0.3.20 (44)`，构建标识 `0.3.20-b44-installer-safety`。产物 `dist/Ni输入法-0.3.20-b44.dmg`（约 19 MB），SHA-256 `30b97629a499dba53ae1fa40671277ec237f662310a06a29d37264586f85cd8d`。
- 完整打包检查通过：135 项测试、154 条候选回归、隔离候选窗启动检查、引擎/输入会话/设置/更新诊断。解包确认 build 44、arm64/x86_64 通用架构、深度签名有效，包内 postinstall 与本次源码完全一致。
- PKG 与 DMG 均已获得 Apple Accepted 并附加公证票据；最终 DMG stapler validate、hdiutil checksum 通过，PKG 签名检查为 Apple notary service trusted。日志 `.build/b44-package.log`、`.build/b44-notarize.log`。
- 未安装本包，未推送在线更新。当前已安装 b43 PID `66968` 未重启；覆盖安装后菜单与实际输入仍待用户验证。本次打包成功不等于此前菜单失同步已根治。

## 2026-09-06 22:27：build 44 安装后仍缺失菜单

- 用户截图再次报告菜单只有 ABC、微信、简体拼音。已安装 CFBundleVersion 确认为 44；最新 postinstall 在 22:22:31 开始，日志不再执行引擎/输入会话自测，父源与子模式均打印 `enable_action=already_enabled`。移除安装自测不足以解决该问题，不能继续把这一改动当成菜单修复方案；也不能据此证明历史自测与最初触发绝对无关。
- Ni PID `72581` 于 22:22:44 启动。TextInputMenuAgent `26336`、MenuBarAgent `33120`、imklaunchagent `1344` 未重启。LaunchServices 当前只列出正式 `/Library/Input Methods/AIIME.app`。
- 新增只读 `script/watch_input_source_registration.swift [0...60秒]`：分别记录 includeAllInstalled=true/false 的 Ni 父源/子模式以及启用/选择通知，不读取文字、不注册/切换输入源。快照两种列表均包含 Ni，子模式 enabled/selected/selectable=true，故不是诊断仅列出未启用安装项造成的假象；仍不代表菜单可用。
- 证据 `.build/b44-registration-timeline.log`、`.build/b44-registration-snapshot.jsonl`；脚本已通过 Swift 6 warnings-as-errors 编译运行。待用户确认后，计划在故障现场仅用正式 App 的 `--register-input-source` 做一次注册对照，然后读取真实菜单，不重装、不删除输入源、不重启系统代理。此操作尚未执行。
- 本轮未修改正式 App、安装流程或当前输入源；没有生成新的 DMG。菜单故障仍未解决。

## 2026-09-06：安装注册流程收敛（代码优化，尚未覆盖安装验收）

- 用户同意先优化代码。本轮未运行安装脚本、未注册/启用/切换系统输入源、未替换已安装 b44，也未改版本号或发布渠道。
- `preinstall` 在替换二进制前停止已加载的 Ni 登录登记助手，并等待旧 Ni 进程退出；若助手无法停止或旧进程持续存在，则在替换前报错退出，不强杀或继续覆盖。尚未实测系统自动重拉旧进程时的安装器交互。
- `postinstall` 不再执行 root TIS 登记、bootstrap/kickstart 登录助手、二次 pkill 或重启 macOS 输入服务。保留系统/用户 LaunchServices 发布；用户 TIS 操作改为一个同步的 `--reconcile-installed-input-source` 事务，不与临时启动的 LaunchAgent 并行执行。
- 新事务即使发现旧的已启用记录也会明确登记当前 canonical bundle；在同一进程里保存启用意图，登记和启用各最多重试 3 次。每次登记都检查返回码和记录存在，每次启用都检查父源/子模式状态；结果仍只代表 TIS 状态，不代表菜单或 IMK 会话可用。
- 已有安装的禁用模式保持禁用；不调用 disable/select，不为制造通知而反复切换。首次安装通过已有 PKG receipt 判别并传入 `--initial-install`，防止系统自动发现的新禁用记录被误当作升级用户的主动禁用。没有历史 receipt 的手动安装/人为清除 receipt 场景仍需单独验证；包数据库查询失败时默认保留已有状态。
- 未登录 GUI 用户时，明确提示登录助手只尝试发现，仍需在键盘设置添加/启用；事务失败记录 `activation_status=needs_attention`，不再声称后台助手能够完成启用。保持 payload 已安装但激活未完成时的非致命处理，不主动弹出系统设置。
- 注册/诊断命令改在 `AIIMEPreferences.registerDefaults()` 前退出，避免登记过程触发应用配置迁移。候选窗、AI、引擎业务代码本轮未更改。
- 新增纯策略 `InputSourceInstallation` 和 11 项注入模拟操作的测试，覆盖首次安装、自动发现记录、已启用升级仍重登记、禁用保留、部分记录、登记返回错误、记录不完整、重试意图保留、启用返回成功但状态未变、延迟读回和父源状态。测试不调用真实 TIS。
- 扩展安装静态约束：禁止并行登记/强制重启回归、检查偏好迁移位置、检查 receipt ID 与包标识一致及失败提示。候选启动检查的启动分支断言同步由 3 个调整为 2 个，未删除该检查。
- 验证日志：`.build/registration-flow-tests.log`（146 项测试通过）、`.build/registration-flow-build.log`（release AIIME 编译），以及 `bash script/verify_installer_safety.sh` 和 `git diff --check`。本轮没有运行 GUI 候选烟测或实际安装，因此不能宣称菜单缺失已根治。
- 修改后只读进程核对：已安装 Ni 仍为 PID `72581`，启动时间 22:22:44；TextInputMenuAgent `26336`、MenuBarAgent `33120` 不变。后续需要独立进行首次安装、覆盖安装/重复覆盖、主动禁用后升级和跨应用键盘输入验收，尤其检查 Installer 最终登记之后的真实菜单。

## 2026-09-06：深度 Debug 复查（发现两个逻辑缺口及一项验证差异）

本轮为进一步诊断，没有修改生产代码、安装脚本或当前系统输入源；新增的独立模拟探针仅位于 `.build/deep-registration-audit.swift`。

1. **缺少 receipt 不足以判定首次安装，可能覆盖已有禁用选择。** `postinstall:11–15` 在包收据查询失败时传入 `--initial-install`，而策略的 `isFirstInstallation` 无条件优先于已有禁用状态。编译生产 `InputSourceInstallation.swift` 加模拟探针，固定已有父源/子模式均存在且子模式禁用：普通升级 `enable_calls=0 / registered_preserved_disabled`；缺少 receipt 路径 `enable_calls=1 / registered_and_enabled`。这明确复现了手动安装或收据丢失场景的行为差异，不能再笼统承诺所有已有禁用选择都被保留。应在安装替换和 LS 更新之前捕获可信的旧安装/用户状态，未知情况不自动视作首次安装。没有在真实系统删除 receipt 或启用输入源。
2. **真实启动失败会被吞掉。** `start_input_method()` 的 `open` 后有 `|| true` 且丢弃错误。提取当前源码函数，用始终返回 1 的 `run_as_console_user` 模拟替代外部操作，观察到 `simulated_open_failure=1 reported_start_exit=0`。这样登记正常但启动失败时，外层无法区分；当前末尾文案只声称注册检查通过，因此不是直接宣称菜单成功，但缺少启动失败状态与诊断。应保留启动错误并明确分开 payload、注册、启动、菜单四种状态。未执行真实 open。
3. **Debug 开发安装不是新版 PKG 安装流程的等价测试。** `script/build_and_run.sh:323–345` 仍使用用户级路径、先 LS 注销再注册、Swift 工具登记和延时重新登记；没有调用新的同步事务。系统级安装已存在时，脚本前置检查会拒绝再装用户级副本，这个保护仍在。本轮未运行该安装脚本；不能将 Debug 编译/开发安装通过当作新版 PKG 安装链路验收，更不能据此断言它就是当前 b44 菜单故障触发源。

验证结果：

- `swift build -c debug --product AIIME -Xswiftc -warnings-as-errors` 通过（`.build/deep-debug-build.log`）。
- `swift test -c debug` 146 项通过（`.build/deep-debug-tests.log`）。现有测试未包含“有旧禁用状态但 receipt 缺失”的冲突语义，也没有模拟启动命令失败。
- 新编译的 Debug Rime smoke 使用独立临时用户词库；154 条候选回归、分页与新音节页码重置检查通过（`.build/deep-debug-rime.log`）。没有使用用户正式词库。
- 安装静态安全检查和 `git diff --check` 通过；这些检查没有覆盖上面两个行为缺口，所以 PASS 不等于无 bug。
- Ni PID `72581`、TextInputMenuAgent `26336`、MenuBarAgent `33120` 仍不变；未进行 GUI/实体键盘/覆盖安装验证，未生成或发布新包。上述发现是本轮复现的代码行为，不是原始菜单失同步根因已经得到证明。

## 2026-09-06：修复收据误判与启动错误吞噬

- 删除 postinstall 的 receipt 查询、`--initial-install` 分支及 Swift 策略的 `isFirstInstallation` 输入。启用策略只依据事务开始时观测到的 TIS 状态：原来启用则保持启用，没有父/子记录则按新增处理；已存在但禁用或部分不明记录则保留，不以收据缺失/查询失败覆盖选择。
- 明确保守策略的边界：如果真正的首次安装已经被 macOS 提前发现为禁用记录，此时不能安全地与手动安装后的禁用区分，因此保留禁用，输出 `activation_status=manual_enable_required` 和键盘设置路径。没有增加安装前状态快照持久化，也不宣称已解决所有生命周期失配。
- `start_input_method()` 保留 `open` 的系统错误与实际返回码；返回成功只记为 `launch_status=request_accepted`，失败记为 `launch_status=failed exit_code=...`。postinstall 分别记录 `launch_needs_attention` 或 `registration_and_launch_need_attention`，失败分支不会再输出末尾的启动请求已接受消息。payload 已安装后的激活失败仍为非致命结果，避免误称文件未安装；错误明确进入安装日志，不自动弹系统设置，也不宣称菜单可用。
- 新增 `script/verify_installer_launch.sh`，仅提取生产启动函数、用模拟函数替代唯一的外部启动操作，分别验证退出码 0、1、69、错误文本保留以及成功/失败状态互斥。接入安装安全检查和现有打包入口；不执行完整安装脚本、不调用真实 open。
- 更新自动发现禁用记录测试，增加父源启用/禁用两种情况下仍保留子模式禁用的参数化测试；静态检查禁止恢复 receipt 启用启发式，并要求手动启用提示、两个启动失败状态。
- Debug 脚本的重复安装保护提前到 build/stage/应用诊断之前，防止发现系统级副本时仍先跑可能改变偏好的设置诊断。非 stage-only 路径明确标注 `verification_scope=development_user_installation`、`package_install_validation=not_performed`、菜单/实体键盘未验证。用户级开发安装与 PKG 流程仍未合并，差异已显式化；没有把新事务的 canonical 路径保护放宽到开发临时包。
- 验证通过：147 项 Swift 测试（含参数化子用例）、3 个模拟启动场景、Debug 和 Release 的 `-warnings-as-errors` 编译、shell 语法与 `git diff --check`。日志：`.build/installer-fix-tests.log`、`.build/installer-fix-debug.log`、`.build/installer-fix-release.log`。按 macOS 启动/测试/打包技能将编译、模拟行为与真实安装验收分开；未运行重装型 build_and_run 入口。
- 当前 Ni 仍为 PID `72581`，两个系统菜单进程不变；没有修改已安装 b44、版本号或更新渠道，没有打包。候选/AI 业务代码未改；这两个已复现逻辑缺口已修正，但最初菜单缺失仍需新包覆盖安装、重复覆盖和跨应用实体键盘验证，不能据此承诺根治。

### 2026-09-06 22:54：build 45 本地测试包

- 用户要求新包后，递增为 `0.3.20 (45)`，构建标识 `0.3.20-b45-registration-reconcile`。DMG 为 `dist/Ni输入法-0.3.20-b45.dmg`，约 19 MB；SHA-256：`b9878f21019a32c19c60a589a1d86d0b7a3254a13fa702bd91523f91e30d8e1d`。旧 b42/b43/b44 DMG 保留，仅重新生成 release 下的打包输出。
- 147 项 Swift 测试、154 条 Rime 候选回归、3 个模拟启动场景及隔离候选窗启动检查通过。完整包验证通过：arm64/x86_64 主程序、签名、资源、引擎/会话/设置/更新诊断；新增校验确保包内前后安装脚本与源码一致、CFBundleVersion 一致，并包含新同步注册命令。
- PKG 公证 Accepted：`3cf1e025-9d40-451d-963b-77df76bc4032`；DMG 公证 Accepted：`eaf3ff64-28e3-49bb-a46b-fdcd61ddd2dc`。均已附加票据；最终 DMG stapler validate、checksum 和 PKG 签名检查通过。日志 `.build/b45-package.log`、`.build/b45-notarize.log`。
- 安装说明同步更正：不再承诺首次安装一定自动启用，也不把注册状态或 open 成功等同实际输入可用；强调菜单选择和实体键盘验证。打包期间临时目录 LS 操作仍有 Permission denied / sandbox warning，未绕过权限或重启系统进程；这些警告不被当作真实菜单验证通过。
- 未运行安装器、未推送在线更新。已安装 Ni 仍是 b44 的 PID `72581`，系统菜单进程未重启。本包是本地覆盖安装验收用包，不能将签名、公证或自动化通过作为菜单问题已根治的证明。

## 2026-09-06：b45 菜单仍缺失，上游网络案例对照

- 用户提供新截图：菜单栏输入源按钮空白，展开仍只有 ABC、微信输入法、简体拼音，没有 Ni。只读检查确认已安装 build 45，系统 `macOS 27.0 (26A5425a)`；这次实际菜单验收仍失败。
- 22:56:30 的 b45 postinstall 日志显示父源和子模式都是 `enable_action=already_enabled`，随后 `input_source=registered_and_enabled` 和 `launch_status=request_accepted`。当前 `main.swift` 的 `enableInputSource` 在 enabled=true 时提前返回，未调用真正的 `TISEnableInputSource`。外层同步登记改造保留了这个底层短路，因此没有验证重新提交 enable 对菜单状态的作用。
- **最接近的上游源码证据：** 小麦注音 [Installer/AppDelegate.swift](https://github.com/openvanilla/McBopomofo/blob/master/Source/Installer/AppDelegate.swift#L213-L219) 明确说明 macOS 12+ 的 `kTISPropertyInputSourceIsEnabled` 可能为 true，但输入法仍不在用户当前输入菜单中；其安装器即使读到 true，也调用 enable。已直接核对原始源码和 [InputSourceHelper](https://github.com/openvanilla/McBopomofo/blob/master/Packages/InputSourceHelper/Sources/InputSourceHelper/InputSourceHelper.swift)，实际 enable 调用为 `TISEnableInputSource`。这是第三方项目的兼容性处理，不是 Apple 对当前 macOS 27 构建的根因确认。
- **相关但不同的案例：** [Squirrel #1162](https://github.com/rime/squirrel/issues/1162)（2026-07-26，macOS 26.5.2）报告程序化切入后 TIS 已选中、IMK 却未激活，表现为直接输入英文和功能菜单缺失；报告称原生菜单选择正常。它支持“登记/选择标记不等于真实激活”的区分，但不等同于 Ni 顶层输入源条目消失，不应直接套用其原因。
- [Squirrel 发布说明](https://github.com/rime/squirrel/releases) 有退出登录后再登录、缺失时手动添加的提示。这是上游的恢复建议，不能证明当前 Ni 必须重启或已经修好；本轮没有执行这些操作。
- 下一步应隔离验证“对已启用但菜单缺失的 Ni，真正重新提交父源/子模式 enable”与“仅重新 register”的差异；保留用户主动禁用选择，不默认执行 disable/enable，不清理系统偏好或重启系统服务。此操作需要用户授权，尚未执行，也没有再改生产代码或打包。系统状态栏图标空白可能是当前源无法映射的伴随表现，未证明是图标资源本身错误。

## 2026-09-06：移除底层启用短路（代码修复，菜单验收待完成）

- 用户同意优化后，修改 `main.swift` 的 `enableInputSource`：找到输入源后，不再因 `IsEnabled=true` 提前返回，实际提交 `TISEnableInputSource` 并记录 `was_enabled` 和真实返回码；仍先父源再子模式，父源失败立即停止。对启用字段的读取仅用于日志，不作为菜单成功证据。
- 保留 `InputSourceInstallation.reconcile` 的既有意图保护：安装前子模式已启用或父子记录均不存在时才请求启用；既有未启用/含糊的部分记录不被自动打开。登录发现助手不调用启用流程。未加入禁用再启用、清理 HIToolbox、重启系统代理或自动选择输入法。
- 新增 `script/verify_installer_enable.sh` 与 `Tests/Fixtures/InputSourceEnablementProbe.swift`：提取当前生产代码中的两个底层启用函数，在假 TIS 环境执行，不导入 Carbon，不触碰真实输入源。修改生产函数前，第一项用例失败，证据为 `status=0, calls=[]`；这说明原有上层单测虽然执行了 enable 闭包，却没有覆盖闭包内部跳过系统调用的问题。
- 修复后 7 个底层用例通过，覆盖已启用仍提交、未启用提交、父子混合状态、父源失败停止、子模式失败透传、父源缺失、子模式缺失。该检查已接入 `verify_installer_safety.sh`，随现有打包入口自动运行。
- 增加“旧 enabled 字段全为 true，但启用请求失败，仍必须报告失败”的上层回归，确认重试有界；全量 `swift test` 共 148 项通过，安装安全检查及 3 项模拟启动检查通过。日志见 `.build/enable-resubmission-tests.log`、`.build/enable-resubmission-safety.log`。
- 第一次 Release 编译期间补写了源码参考链接注释，被 Swift 检测为输入文件构建中变更而终止；不是产品编译错误。停止修改源码后重新运行 `swift build --configuration release --product AIIME` 通过，日志 `.build/enable-resubmission-release-retry.log`；`git diff --check` 通过。
- 本轮仅修改工作区代码与测试，未替换当前已安装 App，未运行真实注册/启用操作，未打包或发布、未更改版本号。已确认并修正底层跳过调用的问题，但仍需新包安装后的原生输入菜单和跨应用打字验收，不能声称已确认 b45 故障的唯一根因或当前菜单已恢复。
