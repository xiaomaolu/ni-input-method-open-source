# GitBook 接入与维护

此页面向维护者，不属于对外用户手册的同步目录。

## 文件布局

- 仓库根目录 `.gitbook.yaml`：把文档根限定为 `docs/guide/`。
- `docs/guide/README.md`：用户手册首页。
- `docs/guide/SUMMARY.md`：显式侧边栏目录。
- `docs/guide/*.md`：中文产品文档。
- 根目录 README 与其他 `docs/` 文件：保留开发、架构和历史诊断用途，不纳入这套 GitBook 手册。

配置采用 [GitBook 官方内容配置](https://gitbook.com/docs/getting-started/git-sync/content-configuration)的 `root` 与 `structure` 机制。

## 接入现有 GitBook 空间

1. 在目标 GitBook 空间设置 GitHub Git Sync，选择私有源码仓库 `xiaomaolu/ni-input-method`。
2. 选择 `main` 分支。首次同步时，以 GitHub 中的现有文档为源导入，避免空空间反向覆盖仓库。
3. Project directory 保持仓库根目录，让 GitBook 读取根目录的 `.gitbook.yaml`。不要同时把 Project directory 设成 `docs/guide`，造成配置定位混淆。
4. 预览首页和目录，检查页面链接、表格、代码块及下载链接。
5. 确认公开范围和域名后，再由空间管理员发布站点。

GitHub 源码同步与 GitBook 站点发布是两件事。提交这些文件不会自动创建 GitBook 空间、授权 GitHub 应用或发布公开站点。仅授予目标仓库所需权限，不需要把源码仓库改为公开。

Project directory 与 YAML root 的区别见 [GitBook Monorepos 文档](https://gitbook.com/docs/getting-started/git-sync/monorepos)。具体 GitBook 界面如有变动，以当前空间设置为准。

## 内容维护

- 用户手册只写已实现的产品行为；设想与内部排障过程放在手册目录外。
- 每次发布核对首页版本、版本说明、默认值、设置名称和模型管理能力。
- 新页面加入 SUMMARY；一个文件不要在 SUMMARY 中重复引用。
- 页面之间使用相对 Markdown 链接；下载链接指向公开发布仓库，而不是私有源码附件。
- 不放入 API Key、真实输入、私人截图、绝对开发机路径或未经确认的性能宣传。
- 不将“签名通过”“TIS 已启用”写成“菜单和跨应用输入验收通过”。
- Git Sync 开启后，通过仓库维护首页 README，避免两边同时编辑产生冲突。
- 当前文档未附旧版设置截图，避免错误引导；如添加截图，应使用当前版本的无隐私测试界面。

内容核对基线：0.3.21（51）的设置视图、默认配置、模型目录、AI 路由与发布说明。已有历史 QA 文档仍保留原始时间和结论，不作为当前用户指南直接发布。
