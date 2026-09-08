# 贡献指南

感谢关注 Ni。提交改动前，请先阅读[用户手册](docs/guide/README.md)和[来源说明](THIRD_PARTY_NOTICES.md)。Ni 自有代码采用 [MIT License](LICENSE)。提交贡献时，请确认你有权提供相关内容，并同意贡献按项目适用的许可证分发；引入第三方内容须单独标明来源和许可。

## 开发环境

- macOS 14 或更高版本，以及支持 Swift 6 的 Xcode 工具链。
- Git；更新词库时另外需要 Python 3。
- 内置本地模型运行时仅支持 Apple Silicon；不要将其与普通输入引擎的架构支持混为一谈。
- API Key、Apple 签名凭据和公证凭据由开发者自行配置，不随仓库提供。

## 先检查，再安装

在仓库根目录执行不安装输入法的单元测试：

```sh
swift test
bash script/verify_installer_safety.sh
bash script/test_input_source_diagnostics.sh
```

这些测试不代替真实输入法验收。若本地工具链或第三方依赖导致失败，请附上脱敏后的首个错误，不要提交整个构建目录。

需要构建可运行应用、但不安装时：

```sh
./script/build_and_run.sh --stage-only
```

此步骤会构建与测试，并可能下载构建依赖和本地模型运行时；不是纯静态检查。需要实际安装测试时，先读 [README](README.md#build-and-install)，再在独立测试账户运行 `./script/build_and_run.sh --verify`。不要同时安装相同输入源 ID 的开发版和正式版。

## 提交范围

- 小步提交：说明现象、根因、修改范围、测试结果和未验证项。
- 候选排序、翻页、翻译选区、输入源登记等修改须补充对应回归用例。
- 不上传真实聊天内容、个人词库、用户偏好、密钥、安装诊断原始包或截图中的私人信息。
- 不提交 DMG、PKG、下载的模型权重或构建产物。
- 修改第三方代码或数据时，保留署名、许可证和可追溯来源，不把上游数据改称为自研数据。
- 不在修复中强制切换输入法、清除用户词库、修改其他输入法设置或关闭更新签名校验。

## 安全检查

安装 [Gitleaks](https://github.com/gitleaks/gitleaks) 后执行：

```sh
bash script/check_repository_safety.sh
bash script/check_repository_safety.sh --history
bash script/test_repository_safety.sh
```

默认检查当前受跟踪及未被忽略的新文件；`--history` 额外扫描所有本地 Git 引用的历史密钥及文档中的个人路径。检查器只输出脱敏的密钥结果和问题文件名；无告警不等于完整安全审计。忽略规则不会从 Git 历史中删除已经提交的数据。

## 输入法验收

使用明确版本和构建号，分别记录全新安装与覆盖升级。至少在 TextEdit 和另一实际应用验证：菜单中可选 Ni、候选弹窗、翻页、空格提交、切换应用及取消翻译。AI 和本地模型测试分别记录服务来源、模型、响应速度与结果质量，不附 API Key。

自动化通过不代表这些人工项目通过。详细门槛见[发布验收](docs/RELEASE_ACCEPTANCE.md)。

## 联系

普通问题可使用 Issue 模板；漏洞或疑似泄漏请按 [SECURITY.md](SECURITY.md) 私下联系，不要公开提交敏感材料。
