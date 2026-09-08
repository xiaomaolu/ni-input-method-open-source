# b47 诊断包交付检查

日期：2026-09-07。范围：补充诊断日志并交付可独立采集的 DMG；不安装、不在线发布、不声称输入菜单已修复。

## 产物

- 版本：0.3.20（47）。构建标识：`0.3.20-b47-registration-diagnostics`。
- DMG：`dist/Ni输入法-0.3.20-b47.dmg`。
- PKG：`dist/NiInputMethod-0.3.20-b47.pkg`。
- DMG 内含安装 PKG、安装说明、`采集诊断日志.command` 和 `诊断工具/NiInputSourceDiagnostics`。采集器独立编译并签名，支持 arm64 / x86_64，仅链接系统库，不需要 Xcode 或输入法菜单。

## 本次变更边界

程序内增加固定生命周期和注册事件，含 build、PID、run_id、诊断/正式安装标记与耗时，不记录输入文字或凭据。事件不会查询 TIS 或执行子进程。独立采集器只读系统状态，不调用 register/enable/select，不自动启动输入法。

打包自检改为唯一 Bundle ID 的隔离副本，防止会话测试的 `UserDefaults.standard` 写入正式版偏好域；实际安装包 Bundle ID 不变。安装器 preinstall/postinstall 与本轮开始前的摘要一致。本轮没有调整输入、候选或安装注册策略。

## 验证结果

| 检查 | 结果 |
| --- | --- |
| 完整打包与回归 | 163 项测试、154 条候选回归通过 |
| 安装安全检查 | 静态与模拟用例通过；不等于安装验收 |
| 双架构 | 包内 App / Rime / 独立采集器均含 arm64 和 x86_64 |
| 隔离组件 / 候选启动 | 组件通过；普通及隐藏启动检查通过，不算真实 IMK 验收 |
| 签名与公证 | App deep/strict、独立采集器 strict、PKG Installer 签名、DMG 签名通过；PKG / DMG Apple Accepted 且 stapler validate 通过 |
| Gatekeeper | PKG 安装评估通过；未模拟另一台 Mac 的 Finder 下载隔离环境 |
| 最终 DMG | 只读挂载；内置 PKG 与独立 PKG 字节一致；说明、采集脚本一致；随后已卸载 |
| 采集入口 | 从最终 DMG 通过 bash 运行成功，所有系统查询 status=0，LS 输出未截断；无 Xcode 编译步骤 |
| 错误路径 | 缺少采集器返回 1；隔离自检拒绝注册命令并返回 2，拒绝发生在复制/运行之前 |
| 新埋点 | 读到 b47 的 process_started / first_menu_request / first_candidate_visible，明确 diagnostic=true、canonical_installation=false |
| 现有环境 | 安装 App 二进制/plist、安装脚本及 appcast 摘要不变；已安装 b46 PID 97899 未改变 |

第一次新增工具打包被 `lipo -verify_arch` 参数顺序错误拦下；修正后重新执行完整打包成功，未将失败中间产物交付。构建中仍出现与 b46 相同的临时 App sandbox extension 和 `write: Permission denied` 提示，未绕过或据此推断系统故障原因；最终包内容、签名和隔离测试已另外核验。macOS 27 的 hdiutil 弃用提示亦保留，校验及卸载返回成功。

## 最终摘要与证据

```text
DMG SHA-256: 546719e8c5a6ec78fc989caef356347fb7f6a7f59e7a4ef9cea4a9c5239b71f0
PKG SHA-256: 15d86ce3eeee4082f1e14a29e01d30dcc35483792386c969671975bbda3b4887
包内 AIIME SHA-256: 73aab2ebef73cace52339223ffd6167f57f97c245964d4977de7fa8bc1f6c034
PKG notarization: 8a0d2c93-59cf-4917-8b1a-7e4b62b9b809
DMG notarization: 11e5f77a-b92e-4909-bf3a-77d04a84fc35
```

构建证据：`.build/b47-package.log`、`.build/b47-notarize.log`、`.build/b47-artifact-verification.log`、`.build/b47-runtime-trace.log`。最终包复核脚本：`.build/verify-b47-package.sh`。

实际采集目录：`~/Library/Logs/NiInputMethod/Diagnostics/<capture-id>`。目录 0700、文件 0600。正确记录仍安装 b46；只有正式路径 LS 记录，launchDisabled=true；TIS 父源/子模式 enabled=true、selected=false。没有把采集器或诊断副本认作已安装 b47。

## 下一步与发布门槛

用户安装一次 b47，在安装完成后 15 分钟内运行 DMG 的采集入口；菜单缺失时不要求先切换 Ni 或测试文字输入。不要反复重装、点击修复或重启，保留现场后再关联安装与进程时间线。

当前仍为正式发布 NO-GO：没有新装/覆盖安装后的真实原生菜单与跨应用输入验收；`launch-disabled` 与菜单缺失的因果尚未证实。本轮没有发布在线更新，也没有生成虚假的人工验收记录。

后续用户安装记录（22:52）：用户安装 b47，先采集，再在系统设置删除重加后恢复；工具确认恢复后的原生菜单包含 Ni。删除前 LS 已无 launch-disabled，故该标记不能单独解释缺失。该恢复需要手动操作，不构成自动安装验收。详见 [b47 删除重加对照](B47_INPUT_SOURCE_READD_DIAGNOSIS.md)。
