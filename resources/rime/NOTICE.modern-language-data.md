# Ni输入法现代词库与统计词汇表

Ni输入法随附的 `ni_modern.dict.yaml` 是从万象拼音模型项目的
`dicts/jichu.dict.yaml` 生成的精简改编版本：

- 上游项目：https://github.com/amzxyz/RIME-LMDG
- 固定提交：`10cba04177199845ce9c3fd4abc190947db39052`
- 上游源文件 SHA-256：
  `843dc975ef554d19917ec8d8b3fa4eea46d4d2536c014b97d74934fa5fd61786`
- 改编内容：只保留权重不低于 1000 的 2–6 字 CJK 词条，移除拼音声调，
  合并相同文字与编码的重复项，并按编码确定性排序。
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
