# 第三方组件、数据与来源

本文件是仓库级索引，不取代各组件的完整许可证，也不表示全部传递依赖已经完成法律审查。Ni 自有代码的 [MIT License](LICENSE) 不覆盖下列第三方内容；分发修改版或安装包时仍须保留适用的声明与义务。

| 内容 | 关系 | 仓库内记录 |
| --- | --- | --- |
| Rime / librime | 实际输入引擎依赖 | [BSD 许可证](Vendor/librime/LICENSE) |
| rime-pinyin-simp | 基础词库 | [Apache-2.0](resources/rime/LICENSE.pinyin-simp) |
| 万象 / RIME-LMDG 精简数据 | 使用与改编 | [来源与转换记录](resources/rime/NOTICE.modern-language-data.md)、[CC BY 4.0](resources/rime/LICENSE.ni-modern-CC-BY-4.0) |
| rime-essay-simp 精简数据 | 统计词汇表 | [来源与转换记录](resources/rime/NOTICE.modern-language-data.md)、[LGPL-3.0](resources/rime/LICENSE.essay-simp-LGPL-3.0) |
| CC-CEDICT | 双语释义衍生数据 | [署名与 CC BY-SA 4.0 说明](resources/CC-CEDICT-NOTICE.txt) |
| Sparkle | 在线更新依赖 | 版本由 [Package.swift](Package.swift) 固定；完整许可随依赖与构建产物保留 |
| llama.cpp / ggml、Qwen 模型 | 本地推理运行时与可选下载权重 | [构建脚本](script/bootstrap_local_runtime.sh)、[模型目录](Sources/AIIMELocalModels/LocalModelCatalog.swift)、[随附许可](resources/LocalModels-LICENSE.txt)；以各固定版本自身许可为准 |

Ni 的补充词库整理说明见 [NOTICE.curated-supplement.md](resources/rime/NOTICE.curated-supplement.md)。不要因文件位于本仓库就推定所有内容具有相同许可。

**水杉输入法是产品灵感来源**；鼠须管和小麦注音是部分兼容实现的参考。灵感、实现参考、实际代码依赖与数据使用需要分别说明，详见[技术来源与致谢](docs/guide/sources-and-credits.md)。上游项目不为 Ni 的功能或分发提供官方背书。
