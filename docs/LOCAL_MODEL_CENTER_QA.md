# 本地模型中心检查记录

日期：2026-09-05。构建：`0.3.20-local-model-center-test`。测试机器：Apple M5 Pro / 24 GB，macOS 27 beta。

本文件保留初版测试记录。后续按用户要求加入互斥来源选择、默认本地候选、真实校验进度和设置精简，见 [设置与来源检查](SETTINGS_LOCAL_MODEL_REFINEMENT_QA.md)；下文“默认关闭”描述的是初版行为。

## 已落地

设置 → AI → 本地模型：应用内下载、进度、暂停/继续、取消下载、完整校验、安装多个、启用其中一个、关闭、移除确认、测试翻译。无需用户安装 Ollama 或访问外部下载页。权重不进入 DMG，保存在 `~/Library/Application Support/NiInputMethod/Models`。

应用携带 llama.cpp b10816（签名的独立运行时）和生命周期监护程序。模型由固定上游 revision 下载，核对字节数、GGUF 头与 SHA-256，再原子安装。127.0.0.1 服务每次启动使用随机令牌；无 Web UI、代理或工具调用，屏蔽继承的 LLAMA/HF 配置。

本地已启用但启动失败时，不自动切换云端。普通拼音引擎不等待模型加载。第一候选和第三智能槽位不因这次接入改变；本地候选增强默认关闭，开启实验功能后仍走原有音节/自然度校验。

## 实测与边界

| 项目 | 实测结果 | 不能据此声称 |
| --- | --- | --- |
| Ni Lite 权重 | 563,036,064 字节；完整 SHA-256 通过 | 所有设备都能快速下载 |
| Ni Classic 权重 | 639,446,688 字节；完整 SHA-256 通过 | 小模型质量等于云端模型 |
| Ni Lite 实际 IME 中英短句（10 条） | 首字 22–42 ms，完整输出 49–79 ms；方向均正确 | 10 条语义全部准确、M1 同速 |
| Ni Lite 运行时启动与预热 | 多次约 0.9–4.1 s，不包含此前完整文件校验 | 干净系统冷启动/首轮 Metal 编译时间 |
| Ni Lite 预热后进程 RSS | 725,584 KiB，约 709 MiB | 总统一内存峰值或 8 GB 机器结论 |
| 两个模型的候选词 | `luo bo` 能确认萝卜；万象城、散尾葵未稳定命中，简拼存在偏差 | 候选增强已经通过质量验收 |
| 日/韩/越试句 | 均能输出目标语言；日语含不自然表达，部分信息省略 | 这三种语言已达到产品级准确率 |
| 词语释义 | 批量解析可工作；某次将萝卜翻成 Cabbage | 所有本地 AI 释义都可信 |

因此：Ni Lite 为首测模型，Ni Classic 用于对照。本地候选增强标为实验并默认关闭；不能因为运行速度快就自动接管用户的正常候选。现有词典、离线翻译、缓存仍先于 AI 补缺。翻译应由用户核对，不适合无人复核的重要内容。

## 本轮发现并修复

1. **首次下载目录不存在**：URL 的目录尾斜杠使安全路径比较误判；改为规范路径比较，并补首次创建父目录测试。
2. **响应为空**：仅使用 reasoning budget=0 不足；明确关闭 reasoning 和模板 enable_thinking，加载后用真实推理预热验证。
3. **小模型答非所问**：沿用云端的条件式中英判断时会回答问题或输出原语言；本地先确定方向，使用简短、明确的中文翻译指令。实际 IME 提示词已复测，不只测一个简化 API 请求。
4. **设置页卡住**：自动读取云端 Keychain 导致同步等待权限；读取改为用户展开在线服务编辑后执行，本地管理页不因此阻塞。
5. **模型切换/删除竞争**：串行等待上一进程退出，过期任务不能覆盖当前选择；删除期间禁止该模型再次启用/下载。
6. **文案变化导致模型“丢失”**：安装凭据只比对不可变下载标识与摘要，修改名称/说明不再要求重下载。
7. **候选 JSON 过长或不完整**：本地请求限制 JSON schema 的项数、字符串长度与字段，原有结果校验继续生效。此保护不等于纠正语义错误。

## 已执行的检查

- `swift test`：132 项通过。
- 两模型真实下载、暂停/续传、校验、手动启用、互斥切换、关闭。
- 设置内“测试翻译”返回 `See you tomorrow.`，一次完整耗时 128 ms。
- 终止测试推理进程：窗口仍存在并显示错误；重试可恢复。
- SIGKILL 独立测试应用：监护与推理进程退出；重开恢复所选模型且不读取云端 Key。
- 原生移除确认可打开/取消；并未为测试删掉已下载的用户模型。
- 最小 760×560 设置窗口：标题、模型行、进度、菜单和按钮对齐，无水平溢出；沿用系统字体、语义色与分组表单。
- 构建内引擎、IMK 会话、设置、候选窗结构、更新器诊断通过；PKG 展开后目标仍为 `/Library/Input Methods/AIIME.app`，非重启/注销安装策略保持。
- 模型服务只监听回环地址；未带令牌的 `/v1/models` 返回 401。

测试日志：`.build/local-model-tests.log`、`.build/local-model-benchmark-lite.log`、`.build/local-model-benchmark-classic.log`、`.build/local-model-package.log`、`.build/local-model-notarize.log`。日志中的测试句均为人工样例，不是用户文稿。

## 尚未验收

未覆盖最终安装后的微信/Chrome/Codex 全部编辑器，未替换用户正在使用的输入法。候选窗口诊断通过不等于所有真实编辑器均已通过。低磁盘空间是代码检查，未在用户磁盘做填满测试；Intel 上保留普通输入功能，本地模型仅支持 Apple 芯片。M1 / 8 GB、干净账户、断电/睡眠恢复还需跨机测试。

本地测试包：`dist/Ni输入法-0.3.20-local-model-center-test.dmg`。不推送 GitHub、不发布在线更新。

最终 PKG 与 DMG 均完成 Developer ID 签名、Apple 公证与票据装订；DMG 的 stapler validate 通过。
`spctl` 显示 Notarized Developer ID / accepted，但本机同时报告 `override=security disabled`；因此不能用本机 Gatekeeper 结果代替干净电脑上的安装验收。本轮未更改该系统安全设置。
DMG SHA-256：`395a55000d5fa33e7c06fb0999b2e063c84abc2b7e61ebf8df664d45424e213e`。
测试结束已关闭独立预览中的本地模型，保留下载数据供正式安装后使用。

## 上游依据

- [llama.cpp b10816 Server 文档](https://github.com/ggml-org/llama.cpp/blob/b10816/tools/server/README.md)：回环 API、SSE、JSON schema 与禁用 thinking。
- [Qwen3.5 0.8B GGUF](https://huggingface.co/ggml-org/Qwen3.5-0.8B-GGUF) 与 [Qwen3 0.6B GGUF](https://huggingface.co/Qwen/Qwen3-0.6B-GGUF)：固定文件与版本；许可随应用保留。
