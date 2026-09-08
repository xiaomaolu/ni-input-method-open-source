# b46：macOS 输入法菜单缺失现场诊断

日期：2026-09-07。范围：只读诊断；未重装、重新注册、切换启用状态、重启系统服务或修改产品代码。

结论状态：**菜单缺失已现场确认；安装收尾的 LaunchServices 状态变化是优先验证假设，尚未完成因果对照。b46 仍为 NO-GO。**

后续修正（b47，2026-09-07 22:52）：用户确认先采集再删除重加，删除前 `launchDisabled=false` 而菜单仍缺失；删除重加后同一进程恢复激活和菜单。不能将本页历史 `launch-disabled` 差异继续作为唯一/必要原因。见 [b47 删除重加对照](B47_INPUT_SOURCE_READD_DIAGNOSIS.md)。

## 已确认的现场

| 层级 | 结果 |
| --- | --- |
| 系统 | macOS 27.0 / 26A5425a |
| 安装版本 | `/Library/Input Methods/AIIME.app`，0.3.20 / 46，`0.3.20-b46-prelaunch-fixes` |
| 包与进程 | 正式 AIIME PID 97899 于 10:42:40 启动；不是仍运行 b45 |
| 签名与权限 | `codesign --verify --deep --strict` 通过；App 和可执行文件 root:wheel、0755 |
| TIS | 新进程只读查询：父源和 `.pinyin` 都 enabled=true；子模式 selectable=true，selected=false |
| 持久配置 | `com.apple.inputsources/AppleEnabledThirdPartyInputSources` 仍有 Ni 父源及子模式 |
| LaunchServices | 当前 Ni 记录仅指向标准安装路径，标记 `has-display-name ui-element launch-disabled`；微信输入法对应记录没有 `launch-disabled` |
| 原生菜单 | 12:24 实际展开 MenuBarAgent：ABC、微信输入法、简体拼音；没有 Ni。检查后用 Escape 收起，未切换输入源 |
| 输入服务 | 10:42:40.414，imklaunchagent 收到 IMK endpoint；10:45:53 候选面板有 `visible=true` 记录；12:07 还有实际候选请求处理 |
| 菜单线程 | TextInputMenuAgent PID 26336 的 2 秒 sample 主线程位于正常事件循环等待；该快照不支持“持续死锁”，但不能排除间歇失配 |

注意：旧的 `com.apple.HIToolbox/AppleEnabledInputSources` 中连微信也不在，因此不能用这个旧列表断言 Ni 被移除。没有直接修改偏好文件或账户记录。

## 安装时间线（本地时间）

1. 10:42:35：PackageKit 原子替换 App，开始 postinstall。
2. postinstall 日志确认父输入源和子模式的 `TISEnableInputSource` **实际执行**，两次 status=0；不是旧版“看到 enabled=true 就跳过”。
3. 10:42:39.875、10:42:40.257、10:42:40.378：LaunchServices 登记日志为 `will be registered trusted`。同时间、同工作线程的 transaction 日志关联 Ni bundle ID。
4. 10:42:40.303：Ni 服务器启动；10:42:40.414：系统收到 IMK endpoint。
5. 10:42:40：postinstall 结束；PackageKit 写收据并 touch bundle。随后 10:42:40.538、.561、.587、.628 及 10:42:41.073 出现与 Ni 登记 transaction 对应的 `will be registered launch-disabled`。
6. 10:42:41：Installer 日志明确记录对正式 App 的最终登记，并通知系统组件更新。
7. 本轮只读查询中，正式 App 仍为 `launch-disabled`，TIS 启用标记仍为 true，原生菜单没有 Ni。

日志中的 bundle 路径部分为 `<private>`；上面的关联使用同一时间、线程的 Ni transaction 及 Installer 正式路径记录。尚无调用栈证明每次登记由哪个客户端发起，不能把所有 launch-disabled 行都归到 Ni。

证据文件：

- `.build/b46-install-mechanism-timeline.log`
- `.build/b46-launch-registration-detail.log`
- `.build/b46-launchservices-records.txt`
- `.build/b46-system-mechanism.log`
- `.build/b46-TextInputMenuAgent.sample.txt`
- `/Library/Logs/NiInputMethodInstall.log`
- `/var/log/install.log` 中 10:42:35–10:42:41 段

## 解释边界

- 目前证据支持问题位于 **安装/系统登记/原生输入菜单的衔接**，不能由 AI 延迟解释 Ni 条目缺失。
- 不能说“代码完全没问题”：我们的启用和启动发生在 postinstall，早于 Installer 最后的登记；这仍可能是安装流程与系统机制不兼容。
- `launch-disabled` 是重要差异，**还不能断言它就是菜单过滤的直接条件**。Ni 已有运行进程且能够处理部分输入，与“整个程序被禁止执行”不是一回事。
- 安装附近的其他 cfprefsd 拒绝涉及 TimeMachine/triald/apsd，不能移花接木成 Ni 输入源偏好写入被拒绝。本轮未获得 b46 的这类拒绝证据。
- sample 没有持续阻塞证据；一个 `BSBlockSentinel` 错误或普通手势 Failed 日志不足以证明菜单卡死。
- 没有确认这是所有 macOS 版本的通用问题；仍需稳定系统与干净用户环境对照。

## 上游对照

[小麦注音安装器源码](https://github.com/openvanilla/McBopomofo/blob/master/Source/Installer/AppDelegate.swift) 的安装逻辑明确记录：macOS 12+ 可能出现 TIS enabled=true 但当前输入菜单没有该输入法，因此会再次执行 enable；并注明系统设置负责询问用户是否激活。

这说明“API 启用标记不等于菜单可用”有同类项目依据，但 b46 已再次执行 enable，不能重复这一修改当成新修复，也不能用上游注释证明本机具体原因。

## 下一步受控验证（需用户同意后执行）

先只改变一个变量：在 Installer 已退出的状态下，对现有正式 Ni App 执行一次普通 LaunchServices 打开请求，不重装、不杀进程、不改 TIS 启用列表。立即对照：

1. Ni 的 `launch-disabled` 是否消失，进程 PID 是否保持。
2. 原生菜单是否出现 Ni；不能只读 TIS。
3. 若可见，再由用户选择并实体键盘输入；登记恢复不代表候选和提交已验收。

如果 launch-disabled 消失但菜单仍缺失，直接否定“该标记单独足以解释菜单缺失”；再研究输入源/菜单会话同步，不能无休止重启或堆叠重试。

若这一步恢复，也只能证明安装后重新打开能够恢复；仍需在隔离环境重做覆盖安装，比较 postinstall 内启动与安装完全结束后启动，才能将安装时序假设提升为已验证根因。通过后再设计安装完成后的激活流程，不使用固定 sleep、私有 API、手写偏好或更换正式 bundle ID 绕过。

## 12:46：用户同意后的一轮采集

- 采集目录：`~/Library/Logs/NiInputMethod/Diagnostics/<capture-id>`。
- 保存操作前 LS/进程状态后才提示用户操作；TIS 观察窗口为本地 12:46:29–12:47:29，LS 收尾快照时间 12:47:36。
- before/after 的 LS 查询均 status=0、未截断；正式 b46 记录均为 `launchDisabled=true`。
- TIS 记录中 Ni 父源和子模式均 enabled=true、selected=false；观察到了输入源选择变更通知，但通知本身不能证明用户选择过 Ni。
- Ni PID 97899、TextInputMenuAgent 26336、MenuBarAgent 33120、imklaunchagent 1344 均未改变。
- 限定日志中在上述操作窗口没有新的 Ni 生命周期/候选面板或 LS 登记事件；不能据此断言双击没有发生，已运行应用的再次打开可能不产生这些事件。
- **本轮尚待用户确认是否已在窗口内双击，以及菜单实际显示结果。不能把本次状态未变称为“重新打开也无效”的已完成实验。** 未执行自动打开、注册、启用、重启或修复。
