# b50：覆盖升级保留输入源登记

## 本轮证据

用户报告：两台设备安装 b49 后 Ni 从 macOS 输入菜单消失，在键盘设置删除再添加才恢复。本机安装日志验证 b49 于 2026-09-08 17:44:44–17:44:51（Asia/Shanghai）完成覆盖安装。

- `NiInputMethodRegistration.log`：17:44:50 的 b49 登记事务在 uid/euid=501、图形访问可用、与控制台用户匹配的会话运行；旧父源与模式均 found/enabled=true，仍执行 register 和两次 enable，全部返回 0。
- `/var/log/install.log`：同一安装在 postinstall 返回之后，17:44:51 才由 Installer 完成 canonical AIIME.app 的最终 bundle registration。
- b49 postinstall 在这之前还执行 root/per-user 强制 LS 登记、移除所有非 canonical LS 记录，并提前 `open -g` 启动 Ni。
- 限定 17:44:40–17:46:15、Ni 标识及菜单/IMK 系统进程的 unified log 查询没有匹配行；这不是系统没有更新/失效事件的证明。

**确认的是：升级对已有完整登记做了不必要的重建，且与 PackageKit 最终登记、提前启动交错。** 它是明确可去除的安装时序风险。尚没有在独立系统中通过 A/B 安装证明其中某一个调用就是菜单丢失的唯一根因，不能将“可能覆盖旧登记”写成已观测的系统内部事件。

## 改动

1. `InputSourceInstallation.reconcile`：完整已启用登记返回 `existing_enabled_preserved`，不调用 register/enable/wait；完整已禁用登记同样不写入。
2. 缺失/不完整登记保留有界发现与启用逻辑；完整模式已启用但父源禁用时只尝试父/子启用，不重新登记。显式用户修复命令继续实际提交 enable，不把 enabled 标记当菜单证据。
3. postinstall 不再 root/per-user `lsregister -f`、批量注销非 canonical LS 记录或提前启动 Ni；应用的最终 LS 登记由 PackageKit 负责，安装后由系统输入源选择启动 IMK。
4. preinstall 仅在旧 malformed 容器确实存在且包 ID 匹配时才注销并清理它，不再无条件向两个不存在的路径提交注销。
5. 新增受控结果日志：`bundle_registration_owner=packagekit`、`launch_status=deferred_to_system_input_selection`、`existing_enabled_preserved`。不记录用户输入/Key。

不改候选窗、AI 路由、输入源 ID、连接名、安装目标或包的原子替换策略；不修改用户词库，不自动删除重加输入源，不重启系统代理，不直接改写 HIToolbox 偏好。

## 验证与边界

- 208 项单元测试通过，含连续多次升级零登记写入、禁用不重新请求授权、部分登记失败和首装回归。
- 6 个完整 postinstall 模拟场景通过：正常、登记失败、无 GUI 用户、错误 bundle ID、架构失败、缺少可执行文件。系统命令全部 mock、可写目标全部隔离，未在开发机执行真正安装器脚本。
- 安装器安全检查和发布验收反例通过，没有生成真实菜单/打字验收通过记录。
- 本机已安装 b49 未被本轮修复替换；后续包内 b50 的源码与本机正在运行版本必须区分。

与 [鼠须管当前登记实现](https://github.com/rime/squirrel/blob/master/sources/InputSource.swift) 对照：其已有启用模式时会跳过重新登记/启用。这里只参考升级保留策略，没有采用其自动选择输入源。
[小麦注音](https://github.com/openvanilla/McBopomofo/blob/master/Source/Installer/AppDelegate.swift) 对 enabled 与菜单显示不一致也有注释；不能因标志为 true 宣布菜单恢复。

## 覆盖安装验收

1. 保持已恢复可用的 b49 和输入源，不先删除。运行 DMG 中“记录安装过程”，等待监听就绪。
2. 覆盖安装 b50。安装结束后不先打开 Ni 设置、不点修复，从系统输入菜单检查 Ni 是否存在并能选择。
3. 正常后在 TextEdit 和另一个编辑器测试 nihao 候选、空格提交及输入源往返切换。
4. 缺失/弹回时先采集日志和截图，不立刻删除重加；日志中的 `existing_enabled_preserved` 只证明执行了新升级分支，不证明菜单可用。
5. 两台设备分别验收；另补首装测试。失败或未做均保持发布 NO-GO。

证据：`.build/upgrade-registration-tests.log`、`.build/upgrade-installer-safety.log`。

## 测试包交付

- 版本 0.3.20（50），构建标识 `0.3.20-b50-preserve-upgrade-registration-test`。
- 包路径 `dist/Ni输入法-0.3.20-b50.dmg`，20,522,808 bytes；包含 Developer ID 签名安装器及两个日志入口。
- 打包过程中重新通过 208 项测试、154 条 Rime 候选回归、arm64/x86_64 编译、隔离候选窗/输入会话和后台/旧隐藏启动检查。
- PKG/DMG Apple 公证均 Accepted，票据装订验证通过，PKG Gatekeeper 为 Notarized Developer ID。
- PKG 公证 ID `fd2a5107-348f-4e85-8ca0-e403d1aef792`；DMG 公证 ID `2b8138c1-96ba-4ebe-9044-1a3712be0568`。
- 最终镜像只读挂载核验通过：包内 PKG 字节一致，安装说明/脚本/工具与当前源码一致，包内版本、签名、主程序及 helper 架构正确。镜像已正常卸载。
- DMG SHA-256：`d0619dbdb5d82e0240863819aa1e87cb9ec3aeeb575dd6500401a832805b4315`。
- PKG SHA-256：`5fc4c6f76019adde5daa05417b444926db2b19bfb95d119ef87d5ce6e4018a3d`。
- 包内主程序 SHA-256：`cc383d32bd97e4863a34b7fda9b7e3193ba98d80a147af03014b0b62bcce6072`。
- 本机仍是用户此前安装的 b49；二进制 `f09196184edf92fee8b8fb1090ba2c24b363c19f8e871a2fb97dbdca37d1170f`、plist 摘要不变。未自动覆盖安装、操作输入源或推送更新，appcast 摘要不变。
- 日志：`.build/b50-package.log`、`.build/b50-notarize.log`、`.build/b50-artifact-verification.log`。核验脚本 `.build/verify-b50-package.sh` 退出 0。
- 保留既有临时隔离应用 sandbox extension / `write: Permission denied` 和 beta 系统 hdiutil 弃用提示；签名与组件结果独立核验，未调整系统安全设置。

**状态：修复候选已实现和交付，覆盖安装是否不再丢菜单仍待用户验证；正式发布维持 NO-GO。** 此包不以自动删除重加修复已经失效的用户输入源列表。
