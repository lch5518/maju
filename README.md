<div align="center">

<img src="Artwork/AppIcon.png" alt="Maju icon" width="112" height="112">

# Maju

**Native macOS real-time multilingual face-to-face interpreter.**<br>
On-device Whisper & Cohere ASR + Apple Translation, floating Liquid Glass captions, and optional Gemini Live.

<p>
  <a href="https://github.com/lch5518/maju/releases/tag/v0.1.2"><img alt="Version" src="https://img.shields.io/badge/version-v0.1.2-4A1033?style=flat-square"></a>
  <img alt="Platform" src="https://img.shields.io/badge/macOS-26.0%2B-1D1D1F?style=flat-square&logo=apple&logoColor=white">
  <img alt="Arch" src="https://img.shields.io/badge/Apple_Silicon-arm64-537F18?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6.2%2B-F05138?style=flat-square&logo=swift&logoColor=white">
  <img alt="Notarized" src="https://img.shields.io/badge/Apple-Notarized-007AFF?style=flat-square&logo=apple&logoColor=white">
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/license-Apache--2.0-blue?style=flat-square"></a>
</p>

<p>
  <a href="https://github.com/lch5518/maju/releases/download/v0.1.2/Maju-0.1.2-arm64.dmg">
    <img alt="Download Maju v0.1.2 for macOS" src="https://img.shields.io/badge/Download_Maju_v0.1.2-%28.dmg%29-1D1D1F?style=for-the-badge&logo=apple&logoColor=white">
  </a>
</p>

<p>
  <strong>English</strong> ·
  <a href="docs/ko/README.md">한국어</a> ·
  <a href="https://github.com/lch5518/maju/releases/tag/v0.1.2">Release Notes</a> ·
  <a href="docs/GUIDE.md">Full Guide</a> ·
  <a href="SECURITY.md">Security</a>
</p>

</div>

---

<p align="center">
  <img src="docs/ui/main-light.png" alt="Maju main window showing live English-Korean interpretation" width="820">
</p>

<p align="center">
  <img src="docs/ui/overlay-clear-light.png" alt="Maju floating Liquid Glass caption overlay over light, color, and dark backdrops" width="820">
</p>

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/ui/menu-light.png" alt="Menu bar popover"><br><sub><b>Menu Bar Popover</b> (left & right click)</sub></td>
    <td align="center" width="33%"><img src="docs/ui/settings-light.png" alt="General settings and language switcher"><br><sub><b>Settings · Live EN/KO UI</b></sub></td>
    <td align="center" width="33%"><img src="docs/ui/settings-light-models.png" alt="Local speech models manager"><br><sub><b>Local Model Manager</b></sub></td>
  </tr>
</table>

<sub>All screenshots are captured from the isolated <code>--ui-demo</code> build using synthetic captions.</sub>

---

## Highlights

- **100% Offline by Default** — Local ASR (`whisper.cpp` Metal / Cohere Core ML) + Apple Translation run completely on your Mac with zero API keys and zero outbound traffic.
- **25 Bidirectional Languages** — Switch any `A ↔ B` pair from the toolbar dropdown (25 languages on Whisper & Gemini Live, 13 on Cohere Transcribe 2.0). Auto-detect or lock direction with `⌘1` / `⌘2` / `⌘3`.
- **Floating Liquid Glass Overlay** — Always-on-top caption window with a pinned previous-translation line, adjustable transparency (30–95%), and remembered position/size across launches.
- **Global Shortcut Without Extra Permissions** — Toggle interpretation from any app with `⌃⇧↩` (Carbon exclusive registration — no Accessibility or Input Monitoring needed) without stealing focus.
- **Conversational Turn Auto-Breaking** — Automatically closes long/rapid turns on brief pauses (360 ms after 5.5 s) or length caps (~110–170 chars), and switches rows immediately when speakers change language.
- **Optional Cloud & Name Correction** — Stream to Gemini 4 Live when needed, or keep audio local and send only a single 160-character sentence to Gemini Decision 1 to fix dictionary terms (re-translated locally).

---

## Supported Environments

| Category | Supported | Notes |
|---|---|---|
| **Hardware** | Apple Silicon (M-series) | Developed & benchmarked on M6 MacBook Pro |
| **Operating System** | macOS **26.0+** | **26.4+** recommended for Apple Translation strategy API (verified on macOS 27.2.1) |
| **App Distribution** | Signed & Apple-notarized `.dmg` | Gatekeeper passes with no warning (`arm64`, Hardened Runtime) |
| **Build from Source** | Swift **6.2+** · macOS 26.4+ SDK | Command Line Tools alone suffice (verified with Swift 6.4.2) |
| **UI Display Language** | English · 한국어 | Follows macOS by default; live switch in Settings without restarting |
| **Network** | Optional | Required only for initial model/pack downloads and optional Gemini features |
| **Not Supported Yet** | Intel Mac · Windows · iOS/iPadOS | Uses Metal, Core ML, AppKit, and Apple Translation ([architecture](docs/GUIDE.md#9-architecture)) |

<details>
<summary><b>Supported Interpretation Languages (25 Whisper / Gemini Live · 13 Cohere)</b></summary>

<br>

- **Whisper (`turbo` / `q5`) & Gemini Live — 25 languages:**  
  `en` `ko` `ja` `zh` `es` `fr` `de` `it` `pt` `nl` `pl` `ar` `vi` `ru` `hi` `id` `th` `tr` `uk` `da` `fi` `he` `ms` `no` `sv`
- **Cohere Transcribe 2.0 (`Nano` / `2B`) — 13 languages:**  
  `en` `ko` `ja` `zh` `es` `fr` `de` `it` `pt` `nl` `pl` `ar` `vi` *(Greek `el` excluded — unsupported by Apple Translation)*

> Real-audio end-to-end streaming has been verified on **English ↔ Korean**. The remaining supported pairs are verified via macOS `LanguageAvailability`, `whisper_lang_id`, FluidAudio `CohereAsrConfig.Language`, and unit tests. Feedback via the [Language Feedback issue form](.github/ISSUE_TEMPLATE/language_feedback.yml) is welcome!

</details>

---

## Local Models & Performance

Models are downloaded on demand in **Settings › Local Models** over HTTPS with pinned revisions, streaming SHA-256 verification, and HTTP `Range` resume. Switching models mid-session automatically stops and unloads the previous model before starting the new one.

### Model Lineup

| Model | ID | Runtime | Size / Params | Languages | Best For |
|---|---|---|---|---|---|
| **Whisper large-v3-turbo** ⭐ | `turbo` | `whisper.cpp` · Metal GPU | **1.62 GB** · 809M (F16) | **25** | **Default** — best balance & Korean numbers |
| **Whisper large-v3-turbo q5** | `q5` | `whisper.cpp` · Metal GPU | **574 MB** · 809M (`q5_0`) | **25** | Saving ~1 GB disk & RAM with 25 languages |
| **Cohere Transcribe 2.0 Nano** | `cohere-2.0-nano` | FluidAudio · Core ML (NE) | **530 MB** · 450M (INT8/FP16) | 13 | Lowest latency & lightest live captions |
| **Cohere Transcribe 2.0 (2B)** | `cohere-2.0` | FluidAudio · Core ML (NE) | **4.26 GB** · 2B (FP16) | 13 | Lowest Korean source CER on long speech |

### Benchmark Comparison (Apple M6 · macOS 27.2.1)

Measured with `say`-synthesized speech streamed in real-time 100 ms frames through the production session + Apple Translation (`.highFidelity`).

#### Long Utterances (45 s EN · 39 s KO, Auto Direction, 2 Runs)

| Metric | Whisper `turbo` (Default) | Cohere `Nano` | Cohere `2B` |
|---|---|---|---|
| **First source caption** | 1.12–1.24 s | **0.56–0.59 s** | 1.19–1.56 s |
| **Median translation update gap** | 0.59–0.66 s | **0.52–0.53 s** | 0.97–1.43 s |
| **EOS → final full translation** | 2.93–3.48 s | **2.36–2.97 s** | 3.54–4.56 s |
| **Source error rate** (EN WER / KO CER) | 0.097–0.110 / 0.074 | **0.076** / 0.079 | **0.076** / **0.060** |
| **Peak process footprint**\* | 1.99 GB | **0.10 GB**\* | 0.26 GB\* |
| **Warm reload time** | 0.53–1.57 s | **~0.2 s** | ~0.2 s (+3–9 s 1st decode) |
| **Korean `"쉰"` (50)** | ✅ `"50개만"` | ❌ `"10개만"` | ❌ `"10개만"` |

#### Short Dialogues (9 Utterances, Warm Median, Auto / Fixed)

| Metric | Whisper `turbo` | Whisper `q5` | Cohere `Nano` | Cohere `2B` |
|---|---|---|---|---|
| **First source** (Auto / Fixed) | 1.10 / 0.81 s | 1.19 / 0.83 s† | 1.08 / **0.58 s** | 1.20 / 1.14 s |
| **EOS → final translation** (Auto / Fixed) | 1.51 / 1.49 s | 1.61 / 1.53 s† | **1.27 / 1.27 s** | 1.78 / 1.80 s |
| **Standalone `"네."` / `"Yes."`** | ✅ Both | ✅ Both | ✅ Both (auto recheck) | ✅ Both (auto recheck) |
| **Offline 5 s `"쉰 개만"` (50)** | ✅ Accurate | ❌ `"5개만"` (4/4) | ❌ `"쉬운 개만"` | ⚠️ `"쉰 개만"` → *"Only six"*‡ |

<sub>
\* Core ML Neural Engine memory may not be fully reflected in process <code>phys_footprint</code>.<br>
† Whisper <code>q5</code> figures come from Run B in <a href="docs/LOCAL.md">docs/LOCAL.md</a> §7B (same 9 utterances; <code>turbo</code> Run B was 1.14 / 0.83 s first interim, 1.71 / 1.58 s EOS → translation).<br>
‡ Apple Translation itself mistranslates spelled-out Korean <code>"쉰 개만"</code> as <i>"Only six"</i>; numeric <code>"50개"</code> translates correctly as <i>"Only 50"</i>.<br>
Full raw tables, cold/warm load timings, and reproduction commands: <a href="docs/LOCAL.md">docs/LOCAL.md</a> · <a href="docs/COHERE.md">docs/COHERE.md</a>.
</sub>

---

## Privacy Scopes

Switching Live → Local, pressing Stop, turning off Correction, or deleting the API key closes `NetworkGate` **synchronously before the first `await`**, cancelling in-flight requests immediately.

| | Scope | What Leaves Your Mac | API Key |
|---|---|---|---|
| ① | **Fully Local** | Nothing — audio & text stay on this Mac | Not required |
| ② | **Local + Gemini Correction** | Audio stays local; **only 1 sentence (≤ 160 chars)** with dictionary candidates | Required |
| ③ | **Gemini Live** | 16 kHz mono PCM audio stream (100 ms frames) | Required |
| ④ | **Gemini Live + Correction** | ③ + correction text from ② | Required |

Transcripts live in memory only (latest 200 rows) — no audio files, transcripts, or logs are ever saved to disk.

---

## Tech Stack

| Layer | Technology | Role |
|---|---|---|
| **Language & UI** | Swift 6.2 · SwiftUI · AppKit | Native macOS 26+ UI, Liquid Glass overlay, menu bar popover, bilingual localization |
| **On-Device ASR (Metal)** | [`whisper.cpp`](https://github.com/ggml-org/whisper.cpp) `v1.9.5` (`b5454`) | Official XCFramework (SHA-256 pinned), embedded Metal shaders |
| **On-Device ASR (Core ML)** | [`FluidAudio`](https://github.com/FluidInference/FluidAudio) `0.18.6` (exact pin) | `CoherePipeline` on Neural Engine (`traits: []` — ASR only, no downloader/TTS) |
| **On-Device Translation** | Apple Translation (`Translation.framework`) | Offline bidirectional `.highFidelity` translation & progressive previews |
| **Audio & Language** | `AVAudioEngine` · CoreAudio · `NaturalLanguage` | 16 kHz mono 100 ms capture, device routing, same-script language disambiguation |
| **Global Shortcut** | Carbon `RegisterEventHotKey` | Exclusive system hotkey (`⌃⇧↩`), zero extra macOS permissions |
| **Cloud (Optional)** | Gemini 4 Live (WebSocket) · Gemini Decision 1 (REST) | Streaming audio interpretation & bounded proper-noun correction (`x-goog-api-key` header) |
| **Security & Packaging** | macOS Keychain · `codesign` · `notarytool` | Hardened Runtime, library validation enabled, Apple notarized & stapled `.dmg` |

---

## Quick Start

### Option 1 — Download DMG (Recommended)

1. Download **[`Maju-0.1.2-arm64.dmg`](https://github.com/lch5518/maju/releases/download/v0.1.2/Maju-0.1.2-arm64.dmg)** *(~8 MB · Apple Notarized)*
2. Open the DMG and drag **Maju** into **Applications**.
3. On first launch, download a model in **Settings › Local Models** and translation packs in **Settings › Language Packs**.
4. Future releases can be installed with one click via **Maju › Check for Updates…** (SHA-256 + Apple Developer ID signature verified before replacing).

<sub>Optional checksum check: <code>shasum -a 256 -c Maju-0.1.2-arm64.dmg.sha256</code></sub>

### Option 2 — Build from Source

```sh
git clone https://github.com/lch5518/maju.git
cd maju
scripts/package.sh
open dist/Maju.app
```

<details>
<summary><b>Keyboard Shortcuts</b></summary>

<br>

| Shortcut | Action |
|---|---|
| `⌃⇧↩` | Start / Stop from **any app** (global, customizable in Settings › Shortcuts) |
| `⌘↩` | Start / Stop (in-app) |
| `⌘1` / `⌘2` / `⌘3` | Auto-detect / `A → B` / `B → A` |
| `⌃⇧K` | Show / Hide floating caption window from **any app** (global, customizable in Settings › Shortcuts) |
| `⌘+` / `⌘−` / `⌘0` | Main window font size (reset with `⌘0`) |
| `⌥⌘+` / `⌥⌘−` | Overlay caption font size |
| `⌘↓` | Jump to latest captions |
| `⇧⌘⌫` | Clear captions (memory only) |

</details>

<details>
<summary><b>Development, Demo Mode & Tests</b></summary>

<br>

```sh
swift run Maju                                              # Dev run (mic permission attaches to terminal)
dist/Maju.app/Contents/MacOS/Maju --self-check              # Inspect packs, models, mic, Keychain presence
scripts/ui-demo.sh --demo-lang=en --demo-appearance=light   # Isolated UI demo (no mic/network/Keychain)
scripts/test.sh                                             # Root suite (280 tests)
(cd Packages/LocalKit && swift test)                        # LocalKit (69 tests)
(cd Packages/GeminiBridge && swift test)                    # GeminiBridge (66 tests)
```

For notarized release packaging, run `MAJU_SIGN_IDENTITY="…" MAJU_NOTARY_PROFILE="…" scripts/dmg.sh`.

</details>

---

## Architecture

```text
Mic ─▶ MajuCapture (16 kHz mono, 100 ms) ─▶ Single pump ─▶ Active Engine (LocalKit | GeminiBridge)
                                                                       │
CaptionStore (in-memory, revisioned) ◀─ InterpreterSession (@MainActor) ◀┘
  ├─▶ TranslationScheduler  (progressive previews · full finals · 2 s Live preview fallback)
  └─▶ CorrectionCoordinator (dictionary match · ≤160-char sentence · local re-translate · atomic apply)
```

---

## Documentation

| Document | Contents |
|---|---|
| **[Full Guide](docs/GUIDE.md)** · [한국어](docs/ko/GUIDE.md) | Detailed usage, global shortcut rules, caption internals, packaging & full verification matrix |
| **[Local Engine (Whisper)](docs/LOCAL.md)** · [한국어](docs/ko/LOCAL.md) | Pinned revisions, SHA-256 digests, streaming VAD, `turbo` vs `q5` benchmarks |
| **[Cohere Transcribe 2.0](docs/COHERE.md)** · [한국어](docs/ko/COHERE.md) | Core ML setup, 13-language routing, EN/KO recheck, 3-model comparison |
| **[Progressive Translation](docs/PROGRESSIVE.md)** · [한국어](docs/ko/PROGRESSIVE.md) | Clause stabilization, draft invalidation, Live 2 s preview deadline |
| **[Gemini Live & Decision](docs/GEMINI.md)** · [Live QA](docs/GEMINI-LIVE-QA.md) | Protocol design and real-endpoint QA report |
| **[UI Review](docs/UI-REVIEW.md)** · [한국어](docs/ko/UI-REVIEW.md) | macOS 27 Liquid Glass design rationale, contrast calculations, demo screenshots |
| **[SECURITY.md](SECURITY.md)** | Private vulnerability reporting, Keychain/header design, signing policy |
| **[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)** | Bundled libraries, Phosphor icon attribution, downloaded model licenses |

> **Honest verification note**: All **407 tests** pass and **Developer ID signing + Apple notarization** are verified on real macOS. End-to-end live audio streaming is tested on synthesized **English ↔ Korean** speech (plus 1 real Google Gemini run). Human voices/microphones, non-EN/KO live audio, and Intel/Windows builds are not yet verified — see the full table in [docs/GUIDE.md](docs/GUIDE.md#verification-status-real--simulated--unverified).

---

## License

Licensed under the [Apache License 2.0](LICENSE). Third-party notices and model licenses are listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) and [`licenses/`](licenses/).
