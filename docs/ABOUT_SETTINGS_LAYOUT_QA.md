# 关于页排版检查（2026-09-05）

## 范围

- 只精简“关于”页：品牌区、版本、软件更新、联系邮箱、功能与技术信息。
- 保留原生字体、蓝色重点色、更新检查和管理员授权提示。
- 联系邮箱为 `ni@redmud.cc`，原生链接目标为 `mailto:ni@redmud.cc`。
- 技术说明默认收起；标题、更新区、联系信息使用同一左边线。
- `SettingsPage` 的无副标题和左对齐选项仅在关于页启用；其他页面保留原有参数默认值。

## 本地验证

- `swift build --product AIIME` 成功。
- `swift test`：135 项通过。
- `git diff --check` 通过。
- 隔离预览的 `--diagnose-settings` 和 `--diagnose-updater` 通过。
- 原生界面检查了 760 像素和 900 像素窗口宽度；展开说明没有水平截断，主要控件对齐。
- “功能与技术信息”展开/收起正常；邮箱的辅助功能名称和实际 mailto 目标正确。
- 自动更新开关关闭后，预览应用偏好为关闭；重启预览后仍为关闭，随后恢复原来的开启状态。
- 点击“检查更新…”得到 Sparkle 的版本检查结果，没有安装更新；返回预览后最后检查时间同步更新。
- 发布记录沿用原有入口；本次未重新操作浏览器跳转。邮箱未发送测试邮件。

## 交付边界

通过 `./script/preview_local_models.sh --show-about` 打开独立预览，使用独立 bundle ID 和偏好；没有替换用户当前输入法、变更版本号、重新打包 DMG 或发布在线更新。

原生 UI 自动化在跨页和窗口调整期间偶发连接中断，预览进程仍存在；重启隔离预览后继续完成检查。此现象没有被当作输入法运行崩溃的证据，也不替代真实输入会话回归。

## 后续本地安装包（2026-09-05）

用户随后要求打包，生成 `dist/Ni输入法-0.3.20-b41.dmg`，版本 `0.3.20（41）`，构建标识 `0.3.20-b41-about-settings`。

- 135 项 Swift 测试、154 项 Rime 候选回归通过；打包流程的设置、会话、候选窗、更新器诊断通过。
- 从安装器载荷读回版本与构建标识，确认 `mailto:ni@redmud.cc` 存在于实际通用二进制中；主程序架构为 arm64 / x86_64。
- Developer ID 签名及嵌套代码校验通过；安装位置为 `/Library/Input Methods/AIIME.app`，Distribution 没有要求注销、重启或关机。
- PKG 公证 Accepted：`e8d51dd2-be80-41f5-817d-cd14956db3f3`。
- DMG 公证 Accepted：`f14697f2-79b8-4110-90db-d30895bc348d`；staple、validate 和镜像 CRC 校验通过。
- Apple 时间戳服务导致重建 DMG 的再次签名失败，改为公证最初已有有效时间戳的签名镜像。此方式符合 [Apple 嵌套分发容器流程](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)。只读挂载后核对，镜像内安装器解包内容与已公证 PKG 完全一致；镜像已卸载。
- 文件大小：20,106,859 字节。
- DMG SHA-256：`24845dbc53802fd2ef1d8ca7c6ad6aad17b0b352ad75c7a30fdc02d76167fa20`。
- 本轮未替换本机输入法、未做安装后的真实输入会话验证、未发布 GitHub 或在线更新；`dist/appcast.xml` 校验和保持不变。

构建日志：`.build/about-b41-package.log`；DMG 公证结果：`.build/about-b41-final-dmg-notary.json`。
