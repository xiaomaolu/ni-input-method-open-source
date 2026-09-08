# b49：AI 候选与设置改进本地测试包

日期：2026-09-08。用户明确要求将本轮已完成的改动打包，供本地安装测试；不是正式上线验收，不推送在线更新。

## 范围

- 版本：0.3.20（49），构建标识 `0.3.20-b49-ai-candidate-reliability-test`。
- 包含当前工作区已完成的 AI 设置状态梳理、完整译文保存、候选流式预览、异步选择锁定、错误分类和有限重试。
- 实现及质量边界见 `AI_SETTINGS_CLARITY_QA.md` 与 `AI_CANDIDATE_RELIABILITY_QA.md`；这两个记录中的“未打包”描述指此前源码验证阶段。
- 本次打包仅更新构建号和随包安装说明，没有修改安装器 preinstall/postinstall、输入源注册策略或在线 appcast。
- 保留 b48 及以前的独立 DMG/PKG；`dist/release` 是重新生成的当前打包暂存目录。
- 包内保留“记录安装过程”和“采集诊断日志”工具，不包含用户模型权重、Key、个人词库或设置。

## 构建检查

- 打包入口使用 `--stage-only`，没有安装、替换或重启开发机的已安装输入法。
- `swift test`：205 项通过。
- Rime 候选回归：154 条通过。
- Apple Silicon / Intel 分别 release 编译，再合并 universal 主程序。
- 隔离 bundle、候选窗、输入会话、设置、更新组件诊断通过。
- 隔离 LaunchServices 启动测试：后台和旧隐藏启动路径的首次候选呈现、焦点、所有权和关闭检查通过。它们不是系统输入源菜单的实机安装验收。
- 安装器静态安全检查、模拟启动/启用、旧启动结果拒绝和发布验收反例检查通过；未生成真实验收记录。
- Developer ID App、内嵌 runtime / Sparkle / helper、诊断工具、Installer 及 DMG 签名检查通过。
- 保留既有 beta 系统的临时诊断 app sandbox extension、`write: Permission denied` 与 hdiutil 弃用提示；未绕过安全设置或声称这些提示已修复。

## 仍需人工测试

1. 安装前开始“记录安装过程”，覆盖安装后先检查原生输入菜单；不先删除重加、点修复或打开 Ni 设置。缺失时先保留日志和截图。
2. 菜单正常后，在 TextEdit 和另一编辑器测试 `nihao` 的候选与空格提交、输入法往返切换、悬停/右键焦点。
3. 检查 AI 设置显示的当前引擎与功能状态、候选出现、长译文全文插入和选词期间的顺序稳定。
4. `ce shi fan yi x su` 的小模型仍可能只返回“测试”，当前会拦截；散尾葵/灰犀牛等翻译仍可能发生语义错误。不能据此宣称准确率问题已全部解决。

菜单缺失发布阻断项仍保留；组件、签名、公证通过不能替代全新安装、覆盖升级和真实跨应用验收。

## 证据

- `.build/b49-package.log`
- `.build/b49-notarize.log`
- `.build/verify-b49-package.sh`：最终包只读挂载、内容比对和签名/版本/架构核验。

## 最终交付核验

- PKG 与 DMG 均 Apple `Accepted`，公证票据装订和 `stapler validate` 通过；PKG Gatekeeper 评估为 `accepted / Notarized Developer ID`。
- PKG 公证 ID：`bea985cf-127e-4169-9a5d-005620bf70e9`。
- DMG 公证 ID：`43327b9e-db4e-4d79-a745-563f9e136899`。
- 最终 DMG 只读读回：内置 PKG 与独立 PKG 字节一致，安装说明、两个诊断入口与源码一致；包内版本、构建标识、输入源 ID、签名与架构核验通过。
- 最终主程序使用 hardened runtime；未改变现有 entitlements。
- 没有替换本机已安装主程序/plist；安装器两个脚本和 `dist/appcast.xml` 摘要均保持打包前的值。
- 核验脚本首次在退出清理时把 `/tmp` 与 `/private/tmp` 的挂载路径视为不同，未卸载只读镜像；内容校验已通过，但该次退出状态为失败。已显式卸载该临时镜像，并改为记录成功挂载状态；重新完整核验退出 0，正常卸载。DMG/PKG 内容未修改，失败日志保留。
- 最终完整核验日志：`.build/b49-artifact-verification-final.log`；首次清理失败记录：`.build/b49-artifact-verification.log`。

产物：

- `dist/Ni输入法-0.3.20-b49.dmg`，20,520,473 bytes（约 19.6 MiB）。
- `dist/NiInputMethod-0.3.20-b49.pkg`，19,993,944 bytes。
- DMG SHA-256：`e1c6a382ccfe1cdef72190c97709479b68de3ddc551c55774c396e685fe4f7d9`。
- PKG SHA-256：`8b067f9aa84c190a2931c1843b87fba1978d27a222ea42e52c19d18ecfe324b4`。
- 包内主程序 SHA-256：`f09196184edf92fee8b8fb1090ba2c24b363c19f8e871a2fb97dbdca37d1170f`。

仅交付本地测试包。没有自动安装、生成正式验收通过记录、准备 Sparkle 更新素材或在线发布。
