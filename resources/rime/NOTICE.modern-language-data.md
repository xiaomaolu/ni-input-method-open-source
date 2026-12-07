# Ni输入法现代词库与统计词汇表

Ni输入法随附的 `ni_modern.dict.yaml` 是从万象拼音模型项目的
`dicts/jichu.dict.yaml` 生成的精简改编版本：

- 上游项目：https://github.com/amzxyz/RIME-LMDG
- 固定提交：`10cba04177199845ce9c3fd4abc190947db39052`
- 上游源文件 SHA-256：
  `843dc975ef554d19917ec8d8b3fa4eea46d4d2536c014b97d74934fa5fd61786`
- 改编内容：只保留权重不低于 100 的 2–6 字 CJK 词条，移除拼音声调，
  合并相同文字与编码的重复项，跳过已有人工补充词。新增的低频词按上游权重的八分之一参与排序，并保留统计词表中已有词的权重下限。
- 授权：Creative Commons Attribution 4.0 International，完整文本见
  `LICENSE.ni-modern-CC-BY-4.0`。

`essay-zh-hans.txt` 是从 Rime 官方简化字八股文项目生成的高置信精简版：

- 上游项目：https://github.com/rime/rime-essay-simp
- 固定提交：`dc06d4c96ae72ad46b29e3aa824a5d1e8f721fd0`
- 上游源文件 SHA-256：
  `93fc191743fc2b9b454a5cee0dde102afef1a566f4e7b32289f82580e4d8f3ac`
- 改编内容：只保留权重不低于 50、长度不超过 8 字、且每个字都能由
  Ni 基础拼音表编码的 CJK 词汇；生成文件 SHA-256：
  `e70ff3fce1cf90c42ac6fba8e03adf8910811082cb59dfee62057a5d50bfe6c1`
- 授权：GNU Lesser General Public License 3.0，完整文本见
  `LICENSE.essay-simp-LGPL-3.0`。

上述第三方数据仅参与本地 Rime 候选生成，不会触发网络请求，也不会上传
用户输入。Ni输入法手工维护的 `ni_core.dict.yaml` 不属于上述第三方数据。

整句搭配使用本地 Rime Octagram 插件（BSD 3-Clause，见 LICENSE.librime-octagram）与
[八股文简体词二元精简模型](https://github.com/lotem/rime-octagram-data/releases/tag/20260712)
zh-hans-t-essay-bgw-compact.gram，采用上游 LGPL-3.0 授权，未经修改。
SHA-256 为 d3cb2438c1fdcd6a855dd6ca8f5c1060a29273c6b64c2c2c69af67cd71b6aa7e。

混合拼音索引 mixed-readings.tsv 由 script/build_mixed_readings.py 从上述 ni_modern 词表生成，沿用 CC BY 4.0。索引保存有明显词频优势的读音，不含用户输入或学习数据。

同一生成脚本生成的 mixed-alternatives.tsv 记录有完整音节约束的候选读音，数据同样沿用 CC BY 4.0。
