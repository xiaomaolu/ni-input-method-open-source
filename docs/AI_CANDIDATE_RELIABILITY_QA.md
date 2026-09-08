# AI 候选与完整译文检查记录（2026-09-08）

## 范围与发布边界

- 修改候选生成、流式处理、翻译内容保存和原生候选窗交互；没有改输入源注册、安装器、版本号或在线更新。
- 源码与独立预览验证，不是正式发布验收。已安装的 `/Library/Input Methods/AIIME.app` 未替换。
- 已安装主程序 SHA-256 前后相同：`73aab2ebef73cace52339223ffd6167f57f97c245964d4977de7fa8bc1f6c034`。
- 未读取或使用第三方 Key；模型实测仅使用固定测试语句、隔离模型副本和本机回环服务。

## 确认的问题和改动

1. 本地 prompt 原来要求 1–5 个英文词，grammar 最多 48 字符；候选解析还有 80/96 字符上限，写缓存前又缩为 32 字符，候选窗再次缩短后用于右键插入。现在生成预算随输入增长，完整内容独立保存，只有显示层缩略。页翻译和独立流式译文也不再截为 160/240 字符。
2. `CandidateDisplayItem` 保留完整译文和是否允许翻译操作的标志。悬停提示、右键插入和发音使用全文；智能价格行不可误当译文插入。窄行显示省略号，而不是无提示裁切。
3. 旧版自动翻译缓存没有完整性标记，可能含摘要。读取时保留但不复用；新的完整结果带 `contentVersion=2`。不清除个人词库或用户选择记录。AI 候选缓存使用新的签名版本。
4. 中文候选的闭合字段和有效置信信息可先显示；译文尚未完成时不阻挡选词。流式预览仅存在当前会话，最终通过校验后才写缓存；低置信候选、中文原文回显、达到 grammar 长度边界的释义不写入完整译文缓存。
5. 本地小模型的 grammar 明确保证 `text → confidence → kind → gloss` 顺序，不依赖 JSON 字典的键顺序。较长拼音请求去掉无法覆盖整段的本地前缀线索，实际本地候选列表不变。
6. 键盘导航/悬停开始后保持候选顺序、选中项和已显示 AI 的身份；只原位补齐释义。晚到但未展示的新答案不能写成用户拒绝反馈。新输入取消旧请求；旧菜单跨 composition 无效。
7. 同一请求使用 UUID 关联网络首内容、完成、候选接受/失败。公开日志只含类别、阶段、时长和长度，不含原文、译文、Key、URL、模型原始回复或远端错误正文。
8. 自动请求最多一次短暂故障重试，共用 12 秒截止时间；仅连接中断/无法连接或 HTTP 502/503/504，且请求仍有效、尚无可用预览时重试。认证、限流、截断、解析/质量失败不重试，不改变本地/在线路由。
9. `finish_reason=length`、Anthropic `max_tokens` 和流提前结束会失败，不能作为完整译文提交。主动原位翻译失败保留既有恢复路径，提示再次按快捷键重试；不添加自动弹出的模态警告。

## 检查结果

- `swift test`：205 项通过，包含真实客户端 + URLProtocol 流响应夹具（正常 / 截断 / 断流）、预算、长文本、保留原文省略号、缓存迁移、取消、重试和拼音完整性测试。
- `swift build --product AIIME`：通过。
- 独立 `--diagnose-candidate-window`：布局、hover、右键、完整长译文插入、价格行禁用翻译操作、panel 材质/创建/恢复均通过。
- 独立 `--diagnose-session`：实际输入会话类的异步排序、尾项选中、固定 AI 槽位、旧请求隔离检查通过；原有原位翻译、连续翻译、三空格、翻页、英文字母/符号和多语言回归通过。
- 独立 `--diagnose-settings`：通过。这里的 ready 表示组件诊断，不等于第三方 API 连通或发行安装验收。
- 已查看原生长译文渲染结果：纵向排列、蓝色选择、系统字体保持，长译文末尾省略号可见。未做真实系统输入法跨应用安装测试。
- 系统日志中已确认实际诊断进程发出 `phase=failed reason=candidateSyllables`，与对应 UUID 可关联。
- 临时 app 仍有既有 `sandbox_extension_issue_file_to_process ... Operation not permitted` 提示；未修改安全设置，各项独立诊断正常完成。

## 模型实测与剩余限制

使用 Ni Lite（Qwen3.5 0.8B Q4）与 Ni Classic（Qwen3 0.6B Q8）各 5 条固定输入，模型与 runtime.lock 均在临时目录，与已安装输入法隔离，结束后关闭测试服务并移除副本。

- Ni Lite：萝卜、散尾葵、灰犀牛、明天请把文件发给同事的中文候选通过完整性检查；后三者不能只凭格式通过就视为语义全部正确。
- 长句得到完整英文 `tomorrow please send the file to the colleague`，中文候选先于英文完成；这是单条功能实测，不是延迟 SLA。
- `ce shi fan yi x su` 仍返回前缀“测试”，被音节校验拦截。**这条原始反馈的 AI 语义能力问题尚未解决**，不会通过放松校验强行让错误答案上屏。
- Ni Lite 曾把散尾葵译为 `spiderwort`；Ni Classic 曾把灰犀牛译为 `gray lion`，或把中文原样放入英文 gloss。这些明确说明仍需要术语/翻译质量回归。原文回显已可拦截，外语词义错误不能靠字符/JSON 校验发现。
- 当前没有统计有代表性的成功率/P50/P95：样本太少，机器同时有已安装与预览模型运行，不作性能比较结论。没有调用第三方平台作对照。
- 本轮不声称小模型翻译质量达标，不生成正式 DMG，不清除此前的 macOS 输入菜单发布阻断项。

## 复现与证据

- `swift test > .build/ai-candidate-reliability-tests.log 2>&1`
- `bash script/preview_local_models.sh`
- `bash script/run_isolated_app_diagnostics.sh '.build/local-model-preview/Ni Local Models Preview.app' --diagnose-candidate-window --diagnose-session --diagnose-settings`
- `bash script/check_local_candidate_reliability.sh '<已安装模型目录>' [qwen35-08b-q4|qwen3-06b-q8]`
- 日志：`.build/ai-candidate-reliability-{tests,preview,diagnostics,local-model,classic}.log`
- 原生渲染：`.build/ai-candidate-long-preview.png`
- 日志过滤：subsystem `com.bluuemp.inputmethod.aiime`，category `InputSession` / `AINetwork`，按 `request=<UUID>` 关联。

实现参考：[llama.cpp JSON grammar](https://github.com/ggml-org/llama.cpp/blob/master/grammars/json.gbnf)、[server grammar 参数](https://github.com/ggml-org/llama.cpp/blob/master/tools/server/server-schema.cpp)。这里只复用约束输出机制，不把语法约束当成语义正确保证。
