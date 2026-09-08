# 技术来源与致谢

Ni 不是从零实现所有输入算法、词库和模型的产品。普通中文输入建立在 Rime 与开源词库之上，Ni 在此基础上实现 macOS 候选界面、设置、AI 服务管理、翻译交互和智能识别。

本页对应 0.3.21（51），区分**实际依赖、改编数据、可选模型、实现参考和灵感来源**。感谢这些项目的作者、维护者与社区贡献者；列出来源不表示上游项目对 Ni 提供官方背书。

## 输入引擎与词库

| 来源 | Ni 中的用途 | 关系与许可记录 |
| --- | --- | --- |
| [Rime / librime](https://github.com/rime/librime) | 本地中文拼音转换、候选生成与用户词频学习 | 实际引擎依赖；当前使用 librime 1.17.0，BSD-3-Clause |
| [袖珍简化字拼音 · rime-pinyin-simp](https://github.com/rime/rime-pinyin-simp) | 基础拼音词表 | 使用并规范化基础数据；Apache-2.0。词表头部另注明来源于 Android 开源 PinyinIME |
| [万象 · RIME-LMDG](https://github.com/amzxyz/RIME-LMDG) | Ni 的现代中文词库层 | 从固定版本的基础词库精简改编；Ni 的随附声明记录为 CC BY 4.0 |
| [简化字八股文 · rime-essay-simp](https://github.com/rime/rime-essay-simp) | 本地统计词汇表 | 从固定版本筛选生成；随附声明记录为 LGPL-3.0 |
| [CC-CEDICT / MDBG](https://www.mdbg.net/chinese/dictionary?page=cc-cedict) | 候选旁的本地中英释义 | 精简衍生词典数据，CC BY-SA 4.0 |

因此，普通候选并不都是 AI 生成，英文释义也不一定来自在线模型。引擎、词表、统计数据和释义分别承担不同作用。

### Ni 对数据做了哪些处理？

- **基础拼音表**：按 Ni 使用的编码格式进行规范化。
- **万象现代词库层**：取固定版本 `dicts/jichu.dict.yaml`，保留权重不低于 1000 的 2–6 字 CJK 词条，去除拼音声调、合并重复项并确定性排序。不是完整安装万象方案，也不是加载其整个语法模型。
- **简化字八股文**：保留权重不低于 50、长度不超过 8 字，且可由 Ni 基础表编码的词汇。
- **CC-CEDICT 释义**：保留 Ni 随附词表中的词头，每个词头至多保留两条精简英文释义。释义数据仍按其原有共享方式分发。
- **Ni 自行维护的词库层**：`ni_core.dict.yaml` 与 `ni_supplement.dict.yaml` 单独维护；补充层含 AI 辅助提出、再筛选和校验的现代词语，不把运行时 AI 回答直接写入公共词库。

补充词语整理参考了[国家语言资源监测与研究中心的年度词语资料](https://nlp.ccnu.edu.cn/news/148)和[植物智](https://www.iplant.cn/)等公开资料，用于词语发现与名称核对，不把这些网站的整篇解释或语料库直接纳入 Ni。

### 数据版本可以追溯吗？

可以。当前生成流程固定了以下上游提交，而不是每次构建随意使用上游最新内容：

| 数据 | 固定提交 |
| --- | --- |
| 基础拼音表 | `0c6861ef7420ee780270ca6d993d18d4101049d0` |
| 万象现代词库来源 | `10cba04177199845ce9c3fd4abc190947db39052` |
| 简化字八股文 | `dc06d4c96ae72ad46b29e3aa824a5d1e8f721fd0` |

CC-CEDICT 精简词典头部记录的来源快照时间为 `2026-08-27T07:58:01Z`。更详细的文件摘要、转换规则与生成脚本保留在源码仓库中；这不代表未来版本不会更新这些数据。

## Ni 与这些项目的实际关系

### Rime：实际使用的底层引擎

Ni 直接集成 [Rime / librime](https://github.com/rime/librime)，由它负责普通中文拼音转换、候选生成与用户词频学习。这是运行时的技术依赖，不只是参考或灵感。

Ni 在引擎之上实现自己的 macOS 输入接入、候选窗、设置界面、AI 候选与翻译交互。可以理解为：**Rime 提供本地中文输入的基础能力，Ni 提供面向用户的产品界面与扩展功能。** Ni 的 AI 候选、模型管理和智能识别不应写成 Rime 本身提供的功能。

### 鼠须管：同一引擎生态中的实现参考

[鼠须管（Squirrel）](https://github.com/rime/squirrel) 是 Rime 的 macOS 输入法前端。Ni 与鼠须管都使用 Rime，但它们不是同一个应用，也不需要用户先安装鼠须管才能使用 Ni。

Ni 在排查覆盖安装后输入菜单缺失时，参考了鼠须管的输入源登记实现，尤其是“已有启用登记时避免重复注册与启用”的处理方式。这里的关系是**具体兼容实现的参考**，不是把鼠须管整个应用、界面或功能直接打包进 Ni；Ni 也没有照搬其中自动选择输入源的步骤。

### 雾凇拼音：灵感来源

感谢 [雾凇拼音（rime-ice）](https://github.com/iDvel/rime-ice) 为 Ni 的产品探索提供灵感。**在 Ni 当前的项目关系说明中，雾凇列为灵感来源，而不是直接引擎依赖或直接词库来源。**

Ni 当前构建没有直接导入整套雾凇配置，也不把普通中文候选能力描述为“由雾凇驱动”。实际使用的基础词表、万象精简数据与统计词汇表，分别按本页列出的上游来源署名。该分类不抹去上游数据自身可能具有的更早来源；相关署名仍以对应数据声明为准。

### 万象：实际采用并改编的数据来源

[万象（RIME-LMDG）](https://github.com/amzxyz/RIME-LMDG) 是当前 Ni 现代词库层可直接追溯的上游项目。Ni 从固定版本的基础词库筛选、规范化并生成精简数据，属于实际的数据使用与改编，不只是灵感。

这不等于 Ni 使用了完整万象输入方案或整个语法模型，也不应把这部分直接数据来源改写为雾凇。

另外，Ni 在 macOS 输入源状态与菜单显示不一致的排查中，也参考了[小麦注音（McBopomofo）](https://github.com/openvanilla/McBopomofo)的安装器实现。这属于兼容性研究与实现参考，不表示 Ni 使用其注音引擎。

Ni 与这些项目各自独立。遇到 Ni 的安装、候选界面或 AI 功能问题，请先[联系 Ni 支持](support.md)，不要默认由上游项目负责。

## 翻译、本地模型与更新组件

| 来源 | Ni 中的用途 | 关系 |
| --- | --- | --- |
| [llama.cpp / ggml](https://github.com/ggml-org/llama.cpp) | Ni 本地模型的推理运行时 | 当前构建固定使用 b10816；运行时随应用分发，MIT |
| [Qwen3.5 0.8B GGUF](https://huggingface.co/ggml-org/Qwen3.5-0.8B-GGUF) | Ni Lite 的模型文件来源 | 可选下载的 Q4_0 模型；不是 Ni 自行训练的大模型 |
| [Qwen3 0.6B GGUF](https://huggingface.co/Qwen/Qwen3-0.6B-GGUF) | Ni Classic 的模型文件来源 | 可选下载的 Q8_0 模型；不是安装包内置权重 |
| [Sparkle](https://github.com/sparkle-project/Sparkle) | 检查和安装在线更新 | 当前使用 2.9.6；核心许可为 MIT，另保留项目随附声明 |
| Apple 系统框架 | InputMethodKit 输入接入、AppKit / SwiftUI 界面、系统翻译与语音 | 系统能力，不作为 Ni 自研算法或开源词库声明 |

“Ni Lite”和“Ni Classic”是产品中的展示名称，设置同时显示基础模型名称。模型下载固定到版本、文件大小和 SHA-256；模型许可应查看对应模型版本及随附声明，不能仅由推理运行时的许可推断。

在线 AI 平台、CoinGecko 和 Twelve Data 是按用户配置调用的服务，不是随 Ni 打包的开源算法。Hugging Face 是模型文件的分发来源，不是自动代替模型作者的署名。有关请求范围见[数据与隐私](privacy.md)。

## 许可与署名如何查看？

源码仓库中保留以下来源记录及许可文本：

- `Vendor/librime/LICENSE`：Rime 引擎许可。
- `resources/rime/LICENSE.pinyin-simp`：基础拼音数据许可。
- `resources/rime/NOTICE.modern-language-data.md`：万象与八股文数据版本、摘要及改编说明。
- `resources/rime/LICENSE.ni-modern-CC-BY-4.0`、`LICENSE.essay-simp-LGPL-3.0`：对应数据许可。
- `resources/rime/NOTICE.curated-supplement.md`：Ni 补充词库的整理方式与参考来源。
- `resources/CC-CEDICT-NOTICE.txt`：双语释义来源与衍生数据说明。
- `resources/LocalModels-LICENSE.txt` 及本地运行时随附 LICENSE：模型与运行时许可记录。

本页是主要来源的产品说明，不是全部传递依赖清单，也不替代完整许可文本。不同组件和数据的许可分别适用；不能把某一词库的许可直接当作整个 Ni 产品的统一许可。

如发现遗漏的署名或来源错误，请通过 [ni@redmud.cc](mailto:ni@redmud.cc) 联系我们，并附上对应文件或项目链接。
