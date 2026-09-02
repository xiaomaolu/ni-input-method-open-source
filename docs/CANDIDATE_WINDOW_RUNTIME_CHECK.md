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
dist/diagnostics/candidate-window-runtime-<UTC时间>.log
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
4. 安装正式候选包并运行上述真实宿主检查。
5. `prepare_update.sh` 只能接受与待发布 PKG 内部 build ID 对应的 `PASS` 记录。
6. 最后再进行公证、生成 appcast 和 GitHub/在线更新发布。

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
