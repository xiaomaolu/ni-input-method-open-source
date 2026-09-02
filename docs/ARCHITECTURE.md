# Architecture

The product is macOS-first while preserving a narrow boundary for a future
Windows TSF host.

```text
macOS InputMethodKit host
          |
          +--> Objective-C++ bridge --> C++17 core + librime
          |                                  |
          |                                  +--> local userdb + punctuation/Emoji tables
          |                                  +--> local English recognition + bilingual comments
          |
          +--> automatic candidate enrichment
          |          |
          |          +--> synchronous memory + curated/compact dictionaries + cache
          |          +--> async installed macOS Translation model (visible candidates)
          |          +--> optional, explicitly enabled OpenAI-compatible fallback
          |
          +--> debounced stable-slot AI candidate --> AIIMEAI --> authorized endpoint
          +--> explicit Tab refresh
          +--> optional Shift+Tab translation expansion

SwiftUI settings --> UserDefaults + macOS Keychain
```

Platform key codes, windows, secure storage, HTTP, and cursor positioning stay
in the native host. The shared core owns UTF-8 candidate data and librime
sessions. The isolated AIIMEAI target owns endpoint normalization, HTTP request
encoding, Chat Completions response parsing, and AI candidate normalization.

Candidate comments are enriched automatically without a shortcut. Local
selection memory, the curated phrase dictionary, a compact CC-CEDICT-derived
glossary, and a bounded persistent cache are queried synchronously. For every
visible Rime candidate that still lacks a comment, the host starts a debounced
async lookup using an installed macOS Translation model and stores successful
results in the local cache. Mixed Chinese and English candidates are partitioned
by direction before system translation. Optional automatic network fallback
requires its own setting and AI permission; it batches all remaining visible
misses into one request, caches successes, and applies a short negative-cache
cooldown to failures. Every new composition key cancels the previous task, and
results are applied only when both the request ID and composition still match.

Automatic AI candidate generation is separately opt-in and debounced. Each
request asks for three structured suggestions with confidence metadata. The
AIIMEAI target rejects implausible continuations, then deterministically reranks
the suggestions using local candidates and pinyin-scoped selection feedback;
only the winning result occupies the fixed second slot. A duplicate keeps its
original Rime identity so selection still follows local learning. The request
uses only the fuzzy pairs enabled by the selected pinyin mode. When explicitly
selected in settings, it may also include the recent short sentence before the
caret (up to 40 characters); this context is never persisted. Tab is an explicit
refresh path. Shift+Tab only expands translation alternatives for the
highlighted candidate; neither shortcut is required for ordinary bilingual
comments.

English recognition is also outside the network path. A pure policy layer keeps
the raw case and recognizes contractions, abbreviations, digits, and hyphens;
the host consults the bundled bilingual dictionary and `NSSpellChecker` for
validation and a bounded spelling correction. An unambiguous English token
enters direct-English mode with the original text in slot 1 and pauses automatic
Chinese AI generation. Ambiguous pinyin/English tokens remain supplemental so
`can`, `fan`, and `men` cannot displace the local Chinese first candidate. The
display candidate retains an explicit source mapping. Space commits a literal
trailing space, Return passes through after committing, punctuation commits
atomically, and Tab cycles to a spelling suggestion.

Quick send does not synthesize a second keyboard event. When enabled, Return
commits the current candidate and the input method returns the original Return
to the host app, preserving the app's own newline/send behavior.
