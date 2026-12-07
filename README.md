# Ni输入法

[![Repository safety](https://github.com/xiaomaolu/ni-input-method-open-source/actions/workflows/repository-safety.yml/badge.svg)](https://github.com/xiaomaolu/ni-input-method-open-source/actions/workflows/repository-safety.yml)

**中文用户手册：** [从这里开始](docs/guide/README.md) · [完整目录](docs/guide/SUMMARY.md)

Ni 是以本地中文输入为基础的 macOS 输入法，提供可选的 AI 候选、翻译和本地模型。普通拼音输入不需要 API Key。

- **下载安装：** [官方 Releases](https://github.com/xiaomaolu/ni-input-method-releases/releases/latest) · [安装指南](docs/guide/getting-started.md)
- **参与开发：** [贡献指南](CONTRIBUTING.md) · [安全反馈](SECURITY.md)
- **来源与许可：** [第三方说明](THIRD_PARTY_NOTICES.md) · [技术来源与致谢](docs/guide/sources-and-credits.md)
- **维护者：** [开源准备清单](docs/OPEN_SOURCE_READINESS.md)

当前分支为 **0.3.31 b82 源码预览**。[预览改动与测试结果](docs/B82_PREVIEW.md) · [稳定版 b81 源码](https://github.com/xiaomaolu/ni-input-method-open-source/tree/v0.3.30)。

[0.3.30（b81）发布核对与已知问题](docs/RELEASE_0.3.30.md)

Ni 自有代码采用 [MIT License](LICENSE)，版权署名为公开维护者账号 xiaomaolu。第三方组件和词库继续遵循各自许可，详见[第三方说明](THIRD_PARTY_NOTICES.md)。

Ni输入法 is a lightweight, native macOS input method. Version 0.3.30 integrates
librime with a layered Simplified Chinese pinyin dictionary, selectable fuzzy
pinyin, local user-frequency learning, Chinese punctuation, full-width symbols,
and pinyin-matched Emoji. It
displays a native candidate window near the insertion point and adds opt-in AI
candidate reference plus layered Chinese-English translation.

The same Ni input source can now switch among Simplified Chinese, Japanese,
Korean, and Vietnamese without adding duplicate entries to macOS. Japanese
uses romaji with common Kanji plus Hiragana/Katakana candidates, Korean uses
the standard two-set keyboard, and Vietnamese uses Telex. These three paths
compose locally and do not require an AI service.

The existing `com.bluuemp.inputmethod.aiime` bundle and input-source IDs stay
unchanged so an update is recognized as the same installed input method rather
than creating a duplicate entry.

## Build and install

Requires macOS 14 or later and an Xcode toolchain with Swift 6 support.
The optional embedded model runtime requires Apple Silicon. Start with the
non-installing checks in [CONTRIBUTING.md](CONTRIBUTING.md).
The following command **installs and launches the development input method**;
use a separate test account and do not run it just to inspect the source:

```sh
./script/build_and_run.sh --verify
```

The script tests and builds the executable in a temporary `.build` staging
directory, signs it
with the first available Apple Development identity (or ad-hoc signing as a
fallback), installs it in the current user's `Library/Input Methods` directory,
removes the staging copy, registers the single installed bundle, launches it,
and verifies the process and bundle. It refuses a development install while a
package-installed copy exists in `/Library/Input Methods`, because macOS can
corrupt the input-source registration when the same IDs exist at two paths.

After the first installation, add Ni输入法 in System Settings under Keyboard,
Text Input, Edit, Simplified Chinese. Select Ni输入法 and type in TextEdit or Notes.
Type `nihao` and press Space to commit `你好`. The current build shows the
pinyin composition inline and a configurable native candidate window near the
cursor. Fresh installations use the vertical candidate layout by default;
existing users keep their saved layout preference.

Choose the language in Ni’s 快捷设置… menu or from Settings > Language &
Dictionary. Examples: `nihon` → `日本`, `dkssudgktpdy` → `안녕하세요`, and
`tieengs Vieejt` → `tiếng Việt`. Space commits the highlighted candidate;
numbers, Tab, and the arrow keys continue to work in the shared candidate
panel.

macOS caches input-method registration and icons per login session. Normal
updates preserve complete existing input-source registrations and intentionally
disabled states. PackageKit owns final bundle registration; the installer does
not force-republish or start Ni before that completes. Missing sources are
reconciled separately, and macOS starts Ni when selected. Do not repeatedly
reinstall after a registration failure; collect the installation logs instead.

To watch those events:

```sh
./script/build_and_run.sh --telemetry
```

Candidate-window changes require a real InputMethodKit runtime check after the
package is installed. Select Ni输入法, type `nihao`, and run:

```sh
./script/verify_candidate_window_runtime.sh --wait 30
```

The command records the installed build identity, canonical process, and actual
WindowServer presentation result under `dist/diagnostics`. A positive window
number from the real input-method process is required; the standalone AppKit
diagnostic is not sufficient. The incident history and release checklist are in
[`docs/CANDIDATE_WINDOW_RUNTIME_CHECK.md`](docs/CANDIDATE_WINDOW_RUNTIME_CHECK.md).

The same script supports `--debug`, `--logs`, and `--telemetry`.

## Installer image

Create the local release image with:

```sh
./script/package_release.sh
```

This produces `dist/Ni输入法-0.3.30.dmg`, containing a package that installs Ni输入法
in `/Library/Input Methods`. The app and DMG use Developer ID Application, and
the installer package uses Developer ID Installer. Release builds are universal
`arm64 + x86_64` binaries. Neither a clean installation nor an update requests
logout, restart, or shutdown. Complete existing registrations are preserved;
the installer defers final bundle publication to PackageKit and process launch
to system input selection. Missing registrations are reconciled with bounded
checks in the active GUI user's session. A system LaunchAgent also
runs in each real Aqua user session and registers a missing source at login;
it does not re-enable a source which that user intentionally disabled. The
installer transcript is available at `/Library/Logs/NiInputMethodInstall.log`,
and the per-user registration transcript is available at
`~/Library/Logs/NiInputMethodRegistration.log`. Packaging does not reinstall the
installed input method, and all temporary `.app`
payload/inspection copies are removed when the package finishes.

Before distribution, notarize both the Sparkle package and first-install DMG:

```sh
AIIME_NOTARY_PROFILE=NiInputMethodNotary ./script/notarize_release.sh
```

The keychain profile is created once with `xcrun notarytool store-credentials`.
The script waits for Apple, staples the PKG ticket, rebuilds the DMG around that
package, notarizes the outer container, and validates both tickets.

## Online updates

Ni uses Sparkle 2.9.6 with package-based updates because the input method is
installed in `/Library/Input Methods`. The About page includes “检查更新”, an
automatic-check toggle, the last check time, and a link to release notes. A
package update always asks for administrator authorization, but an ordinary
upgrade preserves existing input-source registrations and does not request logout.

The update feed and every update package are signed with a dedicated Ed25519
key. Signed-feed validation and pre-extraction package verification must remain
enabled together. The background input method also supplies Sparkle's gentle
reminder delegate so scheduled update alerts remain discoverable. The public
key is bundled as `SUPublicEDKey`; the private half remains in the developer
login Keychain under account
`com.bluuemp.inputmethod.aiime` and is never committed.

After creating the release DMG, prepare the two online update assets with:

```sh
./script/package_release.sh
./script/notarize_release.sh
./script/prepare_update.sh
```

Upload `dist/NiInputMethod-<version>.pkg` and `dist/appcast.xml` to the public
binary-only repository's matching `v<version>` GitHub release. Source code may
remain private; the feed and package must be reachable without a GitHub login
for installed copies to update.

## Current milestone

M5 keeps librime as the default local input path and enriches ordinary
candidates with bilingual comments as soon as they appear. Selection memory,
the curated phrase dictionary, a compact 40,000-entry offline glossary, and the
persistent translation cache are synchronous. Any visible candidate still
missing a comment is enriched by an installed macOS offline language model.
Optional AI translation sends all remaining misses from the visible page in one
batch request, caches successes, and temporarily suppresses failed lookups.
Chinese and English candidates can be translated in the same page. Every
keystroke cancels stale work, so a late result cannot be attached to a newer
composition or reorder the page.

AI service profiles include presets for OpenAI, Anthropic, Google Gemini,
DeepSeek, Volcengine Ark, Kimi, Zhipu AI, Alibaba Cloud Model Studio, MiniMax,
SiliconFlow, Groq, OpenRouter, and local Ollama, plus a custom OpenAI-compatible
endpoint. Anthropic uses its native Messages request, authentication, response,
and streaming formats; the other hosted presets use each provider's documented
OpenAI-compatible route. Every profile keeps an independent API key in the
macOS Keychain. The candidate-model field remains editable and provides native
completion suggestions. Opening the service editor also loads the provider's
available models from its model-list endpoint when credentials are available;
Ollama uses its local `/api/tags` catalog, and any unsupported service continues
to accept a manually entered model ID.

When automatic AI candidate is enabled, a debounced request asks for one
structured candidate, validates it locally, then inserts only
the best result in the fixed second position.
It carries the small Ni logo, shows request state in the candidate header, and
uses both memory and a small persistent local response cache. AI candidate work
has priority over optional network translation, so two requests do not compete
for the same provider. The position is no longer a preference: old saved values
are migrated automatically, and Rime's original first candidate always remains
first. A matching later local candidate moves into the AI slot while
retaining Rime learning; agreement with the first candidate marks that row
without inserting a duplicate. Tab can explicitly refresh that
reference; it is not required for ordinary use or translation.

The AI request follows the selected pinyin fuzzy mode instead of applying a
hidden universal correction rule. Users can optionally include only the recent
short sentence before the caret (up to 40 characters); unsupported editors
fall back to composition-only context. Ni records selected or skipped AI
candidates by normalized pinyin in `AICandidateFeedback.json`, but never stores
the surrounding document context. That feedback participates in the next
local rerank and can be cleared independently from AI settings.

AI and recognized-English candidates now have a separate local-only learning
layer. After the same candidate is selected twice for the same normalized
composition, it can reappear immediately without a network request. The first
Rime candidate remains protected, and a later matching Rime candidate is
promoted without losing Rime's own selection learning. This data is stored in
`LocalCandidateMemory.json` alongside the other Ni user data.
The “个人词库” settings page exposes that layer without editing Rime's active
LevelDB files: users can add pinned entries that take effect immediately,
search learned entries, delete individual mistakes, clear only automatic
learning, and import or export a UTF-8 TSV backup. Selecting a different Rime
candidate gradually lowers a stale Ni memory, while long-unused automatic
entries move behind recent choices.
Shift+Tab is retained only as an optional way to expand translation alternatives
for the highlighted candidate.

Horizontal candidates use a compact stacked layout: the candidate text stays
on top and its smaller translation appears directly underneath. Longer English
phrases wrap downward within a narrow column instead of widening the whole
window. Each top candidate group and its translation are centered on the same
column; two enabled meanings occupy separate lines. Dictionary metadata such
as surnames, variant forms, and regional pronunciations is deprioritized, while
long annotations are shortened only for display without changing the cached
translation.

The local-quality phases are tracked in
[`docs/LOCAL_LEXICON_MEMORY_ROADMAP.md`](docs/LOCAL_LEXICON_MEMORY_ROADMAP.md).
The first modernization pass is now implemented: Ni combines the stable compact
base table with a 92,007-entry, high-confidence modern layer derived from a
pinned 2026 Wanxiang snapshot, plus Rime's Simplified Chinese statistical
vocabulary. The modern layer is generated deterministically, includes full
attribution, and can be refreshed with:

```sh
python3 script/update_modern_dictionary.py
python3 script/update_essay_vocabulary.py
```

All of this data is used locally; updating the candidate corpus does not add a
network request to typing. Rime still stores learned selections in the existing
`pinyin_simp.userdb`, so upgrading the bundled dictionary does not discard the
user's established ranking.

The bundled Rime table also removes obsolete one-letter `m` dialect entries.
Without that correction, an incomplete `weishenm` could be composed as the
unnatural `为什呒`; the clean-engine smoke test now requires `为什么` first.

Ni's compact local overlay fixes high-confidence gaps such as `fudimo` →
`伏地魔` and adds common input-method, AI, privacy, installation, and appearance
phrases. The new “拼音与词库” settings page provides three real Rime schemes:
“精确拼音” accepts standard spelling only, “常用容错” (the default) accepts
conservative fuzzy initials/finals plus several adjacent-key mistakes, and
“宽松模糊” additionally accepts `n/l`, `f/h`, and broader nasal-final confusion.
The selected scheme takes effect on the next composition without reinstalling
or restarting the input method.

Every build runs the clean-engine candidate regression corpus in
`resources/rime/candidate_regression.tsv`. It
checks daily expressions, Ni product vocabulary, technical terms, proper nouns,
current internet language, natural full sentences, English product names, and
common fuzzy spellings against explicit top-1/top-3 expectations. The smoke suite
also switches among all three schemas to ensure their fuzzy boundaries do not
silently collapse into one shared Rime prism.

English-looking text inside a pinyin composition is recognized locally. Clear
English intent—for example a word with no viable pinyin candidates, `ChatGPT`,
`GPT-5`, `API`, or `don't`—switches the composition to direct-English mode. The
original spelling and case become candidate 1, a compact Chinese meaning is
shown below it, and the duplicate automatic Chinese AI candidate is suppressed.
Space commits the word plus a real trailing space; Return passes the original
Return to the editor after committing; punctuation commits both pieces in one
keystroke. A nearby macOS spelling correction can be selected with Tab.
Ambiguous inputs such as `can`, `fan`, and `men` remain Chinese-first. Pinyin
separators are still normalized (`ni'ce` and `ni ce` become `nice`). Recognition
uses only the bundled bilingual dictionary and macOS spell checker, never the
network.

One-shot translation keeps the committed source unchanged while the result is
streamed in the candidate panel, then performs one final replacement. Native
editors use the standard text responder path without extra permission. WeChat,
Codex, and browser content-editable fields can opt into a narrow Accessibility
compatibility permission from Settings > Shortcuts. The compatibility layer
first tries the focused Accessibility text range, then standard Shift+Left
selection. If a Chromium/Electron editor visibly selects the exact source but
keeps reporting its old InputMethodKit range, Ni completes the deterministic
selection asynchronously before starting the same delete-and-retype animation.
Synthetic selection keys are passed through every IMK controller session and
cannot cancel the translation which created them. The safety boundary and
regression checklist are recorded in
[`docs/INLINE_TRANSLATION_COMPATIBILITY_CHECK.md`](docs/INLINE_TRANSLATION_COMPATIBILITY_CHECK.md).

Rime records selected local candidates in its user database. Press Shift+Space
to toggle half/full-width symbols; pinyin such as `xiaolian`, `zan`, `duigou`,
and `jiantou` matches common Emoji or symbols. Optional quick send lets a single
Return commit the highlighted candidate and pass that same Return to the current
app; no synthetic key event or Accessibility permission is used. The release
build runs smoke diagnostics for pinyin, paging, Emoji, punctuation, user data,
clipboard passthrough, and quick send before packaging.

Candidate appearance supports independent accent, fill, and border colors plus
opacity. The border can be disabled completely instead of being simulated with
a transparent color. macOS 26 and later use native Liquid Glass
(`NSGlassEffectView`) with the chosen fill color applied as a tint; earlier
systems keep the custom translucent AppKit surface.

The settings window uses a fixed native sidebar and a pinned page header rather
than `NavigationSplitView`'s injected toolbar. This prevents page titles from
sliding underneath the macOS title bar. Narrow windows use vertically stacked
pinyin-mode cards, while longer descriptions wrap instead of clipping controls.

The compact local glossary is derived from CC-CEDICT published by MDBG and is
distributed under CC BY-SA 4.0. Attribution and snapshot metadata are bundled
in `resources/CC-CEDICT-NOTICE.txt` and the glossary header.

## Local model center (local test build)

Settings → AI → 本地模型 now manages optional model downloads inside Ni. Users
can pause/resume downloads, install multiple models, and enable one at a time.
Downloads are pinned to a revision, size, and SHA-256; executable code is bundled
and signed with the app rather than downloaded as a plugin. Apple Silicon only;
normal input remains available on Intel.

Ni Lite (Qwen3.5 0.8B Q4_0) and Ni Classic (Qwen3 0.6B Q8_0) are the initial
translation test models. Settings now explicitly select Local or Online/Custom
as the exclusive source for candidates and translation. Local candidates default
on for a new configuration; explicit opt-outs are preserved. Small-model candidate
accuracy remains experimental and is validated before display. Download and hash
verification show actual byte progress; installation/loading/prewarm show stages,
not invented percentages. Disabling Local does not silently select Online.
Full scope, measured
results, known quality limits, and outstanding installed-editor tests are in
[`docs/LOCAL_MODEL_CENTER_PLAN.md`](docs/LOCAL_MODEL_CENTER_PLAN.md) and
[`docs/LOCAL_MODEL_CENTER_QA.md`](docs/LOCAL_MODEL_CENTER_QA.md).

## Versioning

Patch releases use the full `1...99` range within a minor line (for example,
`0.3.3` through `0.3.99`). The minor number changes only for a meaningful
milestone, while `CFBundleVersion` increments independently for every release
build.
