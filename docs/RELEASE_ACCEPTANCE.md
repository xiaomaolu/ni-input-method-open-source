# 发布前安装验收

自动组件测试、TIS 的 enabled 字段、公证成功，都不能代替原生菜单与真实编辑器验收。
`prepare_update.sh` 在访问 Sparkle 签名密钥之前，会校验本页规定的记录；默认没有记录就停止，不能生成在线更新素材。

## 发布负责人明确授权的例外

仅当用户明确决定承担缺少人工验收的风险时，可使用 `prepare_update.sh --authorized-exception record.json`。
例外记录必须绑定最终版本、build、构建标识、PKG 与二进制 SHA-256，并包含 24 小时内的授权时间、授权人、实际授权原话和全部未验证项目。
校验器输出 `release_acceptance=WAIVED`，绝不输出人工验收 PASS。没有显式参数时，例外文件不会生效。
此流程不豁免 Developer ID 签名、公证、版本一致性或 Sparkle 签名校验。发布说明须披露未完成的新装、升级菜单与跨应用人工验收。
2026-09-08 用户针对 0.3.21（51）发布明确回复“没有测试过 但是不管了”，本次按此例外执行；并非所有设备已通过验收。

## 顺序

1. 固定发布版本与 build，生成签名、公证并装订完成的最终 PKG。之后不得重新打包或修改二进制；任何摘要变化都需要重新验收。
2. 在干净测试账户/设备完成新安装（`fresh`），再在已有旧版的账户/设备完成覆盖升级（`upgrade`）。不要为测试擅自删除用户的输入源、词库或偏好。
3. 每次安装结束记录 UTC Unix 秒数 `installedAt`。不先打开 Ni 设置，从 macOS 原生输入菜单选择 Ni，检查不会跳回 ABC，也不会意外打开系统设置。
4. 至少在 TextEdit 和另一个真实编辑器中，输入人工测试文本 `nihao`，确认候选出现、空格提交“你好”，再切换输入法并重复。检查 Hover/右键不抢焦点；不要记录实际文档、聊天正文或密码。
5. 保持 Ni 被选中并触发候选后，运行 `bash script/verify_candidate_window_runtime.sh --wait 30`。这个脚本只验证进程身份与候选面板日志，不自动执行菜单切换和打字。
6. 由实际执行者填写人工验收记录。新装与升级必须分别检查，不能复用同一份运行时日志。失败或未做的项目保持 false，不得因为日志 PASS 改成 true。
7. 两种场景均通过后才运行 `prepare_update.sh`。在线上传/发布仍须用户明确授权，校验通过不会自动上传。

## 记录格式

运行时日志位于 `dist/diagnostics/candidate-window-runtime-<UTC时间>-<UUID>.log`。
人工记录放在 `dist/diagnostics/release-acceptance/` 中，每次独立命名一个 JSON。
下面是**未验收模板**，值不完整且布尔项为 false，不能用于通过发布检查：

```json
{
  "schemaVersion": 1,
  "tester": "实际执行者",
  "buildID": "包内 AIIMEBuildIdentifier",
  "version": "包内 CFBundleShortVersionString",
  "build": "包内 CFBundleVersion",
  "packageSHA256": "最终 PKG 的 SHA-256",
  "binarySHA256": "包内 Contents/MacOS/AIIME 的 SHA-256",
  "installedAt": 0,
  "checkedAt": 0,
  "installScenario": "fresh",
  "menuSwitchPassed": false,
  "typingPassed": false,
  "appIDs": [],
  "runtimeRecordFile": "本次运行时日志的文件名.log",
  "runtimeRecordSHA256": "本次运行时日志的 SHA-256"
}
```

- 版本字段均为字符串，时间字段为 Unix 秒数。`checkedAt` 在人工验收和运行时检查结束后记录，记录有效期为 7 天。
- `appIDs` 必须包含 `com.apple.TextEdit` 和另一个实际测试应用的 bundle ID，不要填窗口标题或用户输入内容。
- 摘要可用 `shasum -a 256 /absolute/path/to/file` 读取。包内二进制需从相同最终 PKG 展开获取，不能用工作区新编译的文件代替。
- 运行时日志自身的 `menu_switch_validation=not_performed` 等字段保持原样；人工操作的结论写在独立 JSON，不能修改日志伪装自动完成。
- 校验器会拒绝版本不一致、摘要不一致、缺失/重复结果字段、安装前日志、过期记录、未做菜单/打字验收，以及新装和升级复用的运行时证据。
- 人工记录是本地流程证据，不是防篡改的独立认证；不能据此声称所有 macOS 版本、Intel 或全部编辑器已通过。

## 不影响本机安装的自动回归

```sh
bash script/verify_installer_safety.sh
```

这会覆盖安装/设置修复约束、模拟启用与启动、启动结果防旧日志误判、人工验收记录校验的合成反例。测试只生成临时夹具，不产生真正的通过记录，也不启用输入源或访问发布密钥。
