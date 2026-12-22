<p align="center">
  <img src="Artwork/AppIcon.png" alt="Maju app icon — overlapping plum and pear-green speech bubbles on a white tile" width="128" height="128">
</p>

<h1 align="center">Maju — Real-Time Multilingual Face-to-Face Interpreter</h1>

<p align="center">
  <strong>English</strong> · <a href="docs/ko/README.md">한국어</a> · <a href="SECURITY.md">Security</a>
</p>

Maju is a native macOS SwiftUI app for real-time bidirectional face-to-face interpretation between two people.
Translations are displayed large, source captions smaller underneath, and an always-on-top floating caption window stays visible above other apps.
The app supports **25 languages** with Whisper and Gemini Live (and **13 languages** with Cohere Transcribe 2.0), with a bilingual **English / Korean** UI that follows your macOS language by default and switches live without restarting.

- **Local Processing**: Transcribes speech on this Mac and translates with Apple Translation. The default ASR model is Whisper large-v3-turbo (`whisper.cpp`, Metal, 25 languages), and you can switch to Whisper `q5` (25 languages) or Cohere Transcribe 2.0 Nano / 2.0 (2B) (Core ML, 13 languages) in Settings—even mid-session with automatic reload. Works without an API key, and when Gemini correction is off, nothing leaves this Mac.
- **Gemini 4 Live Processing**: Streams audio to Google to receive transcription and translation together across all 25 languages.
- **Gemini Decision 1 Correction** (toggled independently of the processing engine): Queries Gemini only for candidates matching your short name dictionary to correct the source transcript, then re-translates the corrected sentence locally on this Mac.

> Verification scope: See [Verification Status: Real / Simulated / Unverified](#verification-status-real--simulated--unverified) for what has been tested on real hardware/services versus simulated or unverified.

---

## 1. Running Maju

### Download Signed & Notarized DMG (Recommended)

Download the latest Apple-notarized disk image (`Maju-*-arm64.dmg`) from **[GitHub Releases](https://github.com/lch5518/maju/releases/latest)**, open it, and drag **Maju** into **Applications**.

- Signed with **Developer ID Application** (Hardened Runtime, library validation enabled) and notarized by Apple so macOS Gatekeeper opens it with no warning.
- Optional checksum check in `~/Downloads`: `shasum -a 256 -c Maju-*-arm64.dmg.sha256`

On first launch, download a speech recognition model under **Settings › Local Models** and prepare Apple Translation packs for your active language pair under **Settings › Language Packs**. Register an API key in Settings only if you plan to use Gemini. ([Local Models](#3-local-models-whisper--cohere) · [Apple Translation Language Packs](#4-apple-translation-language-packs) · [Gemini API Key](#5-gemini-api-key))

The app name is unified as **Maju** across Finder, Dock, window titles, and menus regardless of UI language. On a Mac that previously ran the earlier name **Maru (마루)**, Maju migrates previous preferences, the name dictionary, installed models, and the Gemini Keychain item once on first launch. See [8. Privacy](#8-privacy) for details.

### Build from Source

Clone the repository and run the following commands from the project root. ([Requirements](#requirements))

```sh
scripts/package.sh
open dist/Maju.app
```

The build output is `dist/Maju.app` (ad-hoc signed for local use; use `scripts/dmg.sh` for Developer ID–signed and notarized `.dmg` releases).

### Requirements

| Item | Requirement |
|---|---|
| Mac | Apple silicon (developed and verified on an M6 MacBook Pro) |
| macOS | 26.0 or later. Verified on macOS 27.2.1 (`26B7131`). Uses the Apple Translation strategy API from macOS 26.4+. |
| Toolchain | Swift 6.2+ and macOS 26.4+ SDK. Builds with Command Line Tools alone (verified with Swift 6.4.2, macOS 27.2 SDK). |
| Network | On first build, SwiftPM fetches pinned dependencies including the `whisper.cpp` XCFramework and FluidAudio `0.18.6`. Once recognition models and translation language packs are installed, local mode works completely offline. |

### Development Run

```sh
swift build
swift run Maju                 # Run without an .app bundle (microphone permission attaches to the terminal app)
```

### Installation Self-Check

```sh
dist/Maju.app/Contents/MacOS/Maju --self-check
```

`--self-check` prints actual system state: language pack status (by strategy), local model installation status, audio input devices and route, microphone permission, and whether a Keychain key item exists. The key value itself is never printed.

`--demo-captions` is a UI review flag that loads 4 sample captions into memory (3 final lines including 1 corrected term, plus 1 live recognizing line). While sample captions remain, a notice bar below the toolbar shows "표본 자막 · 실제 인식 결과 아님" (*Sample captions · not live recognition*). Clicking "표본 지우기" (*Clear Samples*) removes only the sample rows while keeping any real captions captured in the meantime. Clear all captions separately with `⇧⌘⌫`.

### Isolated UI Review Demo

```sh
scripts/ui-demo.sh --demo-appearance=light --demo-size=520x760 --demo-scope=2   # Launch one scene
scripts/ui-shots.sh /tmp/maju-shots                                              # Capture window scenes
scripts/ui-interact.sh /tmp/maju-interact                                        # Verify keyboard, menus, popovers, AX tree
MAJU_DEMO_FROM=dist/Maju.app scripts/ui-shots.sh /tmp/maju-shots                 # Capture using packaged release binary
```

- `scripts/ui-demo.sh` packages `.build/ui-demo/MajuUIDemo.app` under bundle ID `app.maju.Maju.uidemo` and runs it with `--ui-demo`.
- The demo uses only synthetic transcripts, synthetic audio input, and synthetic translation. It never touches the microphone, ASR models, network, or Keychain.
- Preferences stay in memory only and no menu bar icon is added. A pill banner ("화면 미리보기 · 합성 자막 · 마이크 꺼짐" — *UI preview · synthetic captions · mic off*) stays visible below the toolbar.
- Flags include `--demo-lang=en|ko`, `--demo-pair=en-ko` (any supported pair such as `ja-en` or `ko-zh`), `--demo-scope=1…4`, `--demo-direction=auto|en-ko|ko-en`, `--demo-appearance=light|dark`, `--demo-size=WxH`, `--demo-running`, `--demo-overlay`, `--demo-menu`, `--demo-settings`, `--demo-settings-tab=general|shortcut|models|packs|gemini|dictionary|privacy`, `--demo-rapid-turns` (fast back-and-forth turns for checking the overlay previous-translation line), `--demo-late-turns` (sample where turns after an earlier "Thank you." are failed or still translating), and more (`Sources/Maju/LaunchOptions.swift`).
  - Inspection flags: `--demo-activate` (render window as active), `--demo-backdrop` (display white document, colored, and dark backdrop windows behind the overlay to check Liquid Glass readability), `--demo-reduce-transparency` / `--demo-increase-contrast` (override accessibility settings inside this demo process only without changing system preferences), `--demo-remember-frame` (persist only the overlay window frame to test domain `app.maju.Maju.uidemo.frame` across relaunches), and `--demo-overlay-resize=WxH` (resize the overlay window in-process on first show since it does not accept AXSize).
  - `scripts/ui-interact.sh` sends synthetic key events and accessibility actions exclusively to the demo process (never to other apps).
  - The demo does not register a global hotkey (Settings › Shortcut shows isolated demo status). Only `--demo-hotkey-test` (for check scripts) registers test-only keys `⌃⇧F16–F19` and writes shortcut settings to isolated test domain `app.maju.Maju.uidemo.hotkey`.
  - Pass option values joined with `=`. Space-separated arguments are interpreted by AppKit as files to open and prevent the main window from opening.
- Design rationale, WCAG contrast calculations, representative screenshots, and verification scope are documented in **[docs/UI-REVIEW.md](docs/UI-REVIEW.md)**.

### Usage

| Action | How |
|---|---|
| Start / Stop continuous interpretation | Left toolbar button **Start / Stop** (system accent when idle, red while running), `⌘↩`, menu bar popover (left- or right-click menu bar icon), or the always-visible control row in the caption overlay. Also menu **Interpret** › Start. Clicking the Dock icon reopens or focuses the main window. |
| Start / Stop from other apps | **`⌃⇧↩`** (Control-Shift-Return, default). Whenever Maju is running — even with all windows closed or another app focused — each press toggles continuous interpretation without bringing Maju to the front. Disable or record a different shortcut under Settings › Shortcuts ([details below](#startstop-from-other-apps-global-shortcut)). |
| Languages & direction | Center toolbar dropdowns **`[ Language A ▾ ]` · `[ ⇄ Auto / → / ← ▾ ]` · `[ Language B ▾ ]`** (compact codes in narrow windows). `⌘1` (Auto) / `⌘2` (A → B) / `⌘3` (B → A), plus **Swap Languages**. Supports 25 languages with Whisper & Gemini Live and 13 with Cohere. Takes effect immediately mid-session. |
| Processing engine & local model | Toolbar **Interpreter Options** (sliders icon) › Engine **Local (This Mac) / Gemini Live**, menu **Interpret**, menu bar popover, or Settings › General. Switching engines or selecting a different local model under Settings › Local Models mid-session automatically stops and unloads the previous model before restarting with the new one. Engine switching intentionally has no keyboard shortcut to prevent accidental cloud streaming. |
| App display language | **Settings › General › Language** (`System Default` / `한국어` / `English`). Applies immediately across all windows, menus, and tooltips without restarting. |
| Correction | Interpreter Options › **Gemini Correction**, menu **Interpret**, menu bar popover, or Settings › General (requires a saved API key). |
| What is currently being sent | One-line summary in the main window bottom bar (e.g., *"Local + Gemini Correction: Audio stays on this Mac · Only correction text sent to Google"*). Click `ⓘ` to compare all four scopes. |
| Microphone | Interpreter Options › Microphone, menu bar popover, or Settings › General › Input. Active device and live input level (while running) appear on the bottom bar right; exact input route (e.g., `Built-in · 48 kHz · 1 ch → 16 kHz mono`) is shown in tooltips and Settings. |
| Always-on-top caption overlay | Toolbar **Caption Window** button or `⇧⌘K` (open/close). Displays the current caption large, with the finished translation of the immediately preceding turn pinned as a single compact line above it. Long current captions scroll cleanly while keeping the previous translation line fixed. Adjust font size with `A−`/`A+` (`가−`/`가+` in Korean UI) on the right of the header row or `⌥⌘−` / `⌥⌘+`. Remembers its last moved position and size across close/reopen and relaunch. |
| Main window font size | `⌘+` / `⌘−` / `⌘0` (View menu) or Settings › General. Also scales dynamically with window width. |
| Before / after correction | Click the blue underlined word in the source line, or click the keyboard-accessible **N Corrections** (`교정 N건`) button next to it to open a popover showing original vs. corrected terms and translations. |
| Read earlier captions | Scrolling up pauses auto-follow so new captions do not yank the view back down. Click **Latest Captions** (`⌘↓`) to resume following. Right-click to copy translation or source text. |
| Clear captions | `⇧⌘⌫` (clears from memory only — captions are never written to disk). |

### Start/Stop from Other Apps (Global Shortcut)

While Maju is running (including in the menu bar with all windows closed), **`⌃⇧↩`** toggles continuous interpretation even when another app is focused. In-app `⌘↩` remains unchanged.

- **One press, one toggle**: Holding the key down (OS key repeat) triggers only once. Presses during starting/stopping or before the prior toggle settles are ignored. Even if a key-up event is missed (e.g., released inside a secure text field), responsiveness recovers after 2 seconds.
- **Never steals focus**: Maju stays in the background; state is visible via the filled menu bar icon and the caption overlay.
- **Opens caption overlay on shortcut start** (Settings › Shortcut › **Open caption window when starting via shortcut**, enabled by default; applies to `⌘↩` even if the global shortcut is disabled). When interpretation actually starts via the global shortcut, in-app `⌘↩`, or the **Interpret** menu, the floating caption window appears once without opening the main window or activating Maju (so the foreground app keeps typing focus). If already open, its frame and focus are untouched. Does not open on stop, start failure, ignored press, key repeat (including `⌘↩`), or toggling the setting mid-session; stopping leaves the window and last caption visible (closing it manually mid-session keeps it closed until the next start). Toolbar, menu bar popover, and overlay Start buttons do not auto-open the overlay. Stored as `shortcutStartCaptionsOff` (written only when disabled).
- **No extra permissions required**: Uses Carbon `RegisterEventHotKey` exclusively (`kEventHotKeyExclusive`). Does not require Input Monitoring, CGEvent taps, or Accessibility permissions. Registered once on app launch and unregistered on change, disable, or quit.
- **Where the active shortcut is shown**: Menu bar popover ("Also from other apps: `⌃⇧↩`" + **Change…**), informational item in the **Interpret** menu, Start/Stop button tooltip and VoiceOver hint, and Settings › Shortcut. Every display reflects only the actually registered key combination.

| Settings › Shortcut | Behavior |
|---|---|
| **Start/Stop from other apps** | Toggle on/off. Turning off unregisters immediately and persists across launches. |
| **Shortcut** field | Click to start recording. Pressing a valid combination updates immediately. `esc`, **Cancel**, switching apps/windows, or changing tabs cancels recording (keeping the prior shortcut). VoiceOver exposes label, current key name, and recording/rejection feedback. |
| **Reset to Default** | Restores `⌃⇧↩`. If the default is unavailable, the current working shortcut is preserved. |
| **Status** | Active (`⌃⇧↩` in use) / Unavailable (`⌃⇧↩` could not be registered + reason + **Check Again**) / Off. |

- **Accepted combinations**: Two or more modifiers including `⌃` or `⌘` plus one key (e.g., `⌃⇧↩`, `⌃⌥M`, `⇧⌘↩`). For two-key shortcuts, only **`⌃↩`** (Control-Return) is accepted when explicitly recorded (the default remains `⌃⇧↩`). If `⌃↩` is enabled in macOS Keyboard Shortcuts (as on the test Mac), recording rejects it with a clear conflict reason and preserves the existing shortcut.
- **Rejected combinations** (shows reason and stays in recording mode): unmodified keys, `⇧`/`⌥`-only typing combinations, single-modifier shortcuts other than `⌃↩` (like `⌘S`, `⌃C`, `⌃A`, `⇧↩`, `⌥↩`), ordinary keys pressed with `fn` (Globe) because Carbon hotkeys cannot distinguish `fn` (AppKit's automatic `fn` flag on function/arrow keys is ignored and accepted), virtual key codes outside `0x00–0x7E`, Maju's in-app shortcuts (`⌘↩`, `⌘1–3`, `⇧⌘K`, `⇧⌘⌫`, `⌘+/−/0`, `⌥⌘+/−`, `⌘↓`, `⌘,`), and common macOS system shortcuts (`⇧⌘Z`, `⌥⌘H`, `⌃⌘F`, `⌃⌘Space`, `⌥⌘⎋`, `⌃⌘Q`, `⇧⌘Q`, etc.).
- **Conflict handling**: Shortcuts active in macOS Keyboard Shortcuts (`CopySymbolicHotKeys`) are not registered; shortcuts exclusively registered by another app are rejected by macOS (`eventHotKeyExistsErr`). Both display the reason. Maju never steals another app's shortcut and **never silently falls back to a different combination**.
- **Failed changes preserve the active shortcut**: The new combination is registered first; only on success is the old combination unregistered and persisted. On failure, the old shortcut keeps working unchanged.
- **While recording**: Keys received by Maju are consumed strictly by the recorder (pressing `⌘↩` does not start interpretation and is rejected as an in-app shortcut; pressing the current shortcut finishes with "unchanged"). Combinations already intercepted by macOS or another app go to that app and are not recorded.
- **First launch & relaunch**: With no saved preference, Maju registers `⌃⇧↩` enabled. If unavailable, it displays the conflict reason (and a warning line in the menu bar popover); once freed, **Check Again** re-registers the same combination.
- **Keyboard layouts**: Registration uses physical virtual key codes. Letter labels follow the active ASCII-capable layout (matching macOS menus), so the J key renders as `J` rather than `ㅓ` while typing Korean 2-Set, and the Q position renders as `A` on French AZERTY. Labels update when the input source changes.
- **Storage**: Stored in UserDefaults under `toggleShortcut` (removed when default) and `toggleShortcutOff`. Unreadable, out-of-range, or invalid values fall back to `⌃⇧↩`, and display formatting never crashes on corrupt key codes (`"Key 70000"`). Legacy keys (`globalShortcutOff`, `globalShortcutChoice` from build `405cae4`) are ignored so they do not override the new `⌃⇧↩` default.
- **Overlaps macOS cannot report**: App-local shortcuts in another foreground app, non-exclusive global registrations, or key-remapping utilities (e.g., Karabiner). If another app also reacts, record another shortcut or turn it off.
- Unit tests, isolated demo mode, and `--self-check` never register real OS hotkeys. `--self-check` prints only the stored choice, macOS shortcut conflict check, and display keyboard layout.

### Interface

Built around the macOS 27 design system (UI Kit, HIG, Liquid Glass), using one consistent control vocabulary across all windows:

- **Toolbar** (system Liquid Glass): Start/Stop, language pair & direction dropdowns (`[ Language A ▾ ] · [ ⇄ Auto / → / ← ▾ ] · [ Language B ▾ ]`), Caption Window toggle, Interpreter Options. Window subtitle shows status (Ready / Interpreting). Even at the 520 pt minimum width, Start/Stop and the language/direction controls remain in the toolbar.
- **Captions**: Translation large (22–40 pt scaled by window width), source caption smaller in secondary color underneath. The spoken language label (e.g., `"English"` / `"Korean"`) sits in a left column (or above the translation in narrow windows) and appears only when the spoken language changes, grouping consecutive turns tightly.
  - Live recognizing rows render translation in muted gray with `"Listening…"` (`"인식 중…"`) at the end of the source line. Font size and layout stay fixed when finalized so rows never jump.
- **Bottom bar**: One-sentence privacy scope summary on the left, active input device and level on the right.
- **Notices**: Readiness and error banners appear below the toolbar only when relevant.
- **Always-on-top caption overlay**: Shows the current caption large (translation + smaller source) with a **single compact previous-translation line** pinned above it so fast conversations stay readable.
  - One unified top header row holds the previous translation on the left and font size (`A−`/`A+`), Main Window, and Start/Stop on the right. There is no separate status text row (the red "Stop" pill signals active state, and VoiceOver reads status, direction, and scope as the button's accessibility value). The current caption sits directly below this header row even when the window is resized taller.
  - Default initial size is compact (`820×160`, bottom-center of screen), resizable down to `460×120`. Moving or resizing saves the window frame (`x y w h`) and restores it on every reopen (`⇧⌘K`, toolbar, menu, shortcut start, or relaunch) without auto-opening on app launch. If the remembered frame falls off-screen (e.g., disconnected display), it is clamped into the visible area or re-centered at the bottom of the main screen preserving size.
  - The previous-translation line displays spoken language + translation on a single truncated line, with the full sentence in a hover tooltip, full VoiceOver readout, and right-click Copy.
  - Inspects **only the turn immediately preceding the current caption**. Pins it only when its final source text has a completed translation for that revision; never pins recognizing rows, "Translating…", or failure messages. Intermediate updates, re-translations, or corrections of the same utterance UUID do not count as a new turn, and a correction updates the pinned line in place.
  - If the immediately preceding turn is still translating or failed (streaming Live translation or pending local translation), the compact header line stays empty and that turn remains large (secondary ink, translation only) above the current caption until finished. It never skips back to an older turn, preventing stale lines from lingering or reappearing late.
  - Derived purely from in-memory captions (never persisted); cleared together with `⇧⌘⌫`.
  - **Window dragging**: Click and drag anywhere on the translation text, non-link source text, or empty background. Use right-click to copy text.
  - **Overlay background transparency**: Adjustable in **Settings › General** from 30% to 95% in 5% steps (default 80%; previously 70%). User-chosen values persist, and **Reset** restores 80%. Adjusts only the backing dim layer so text and controls stay crisp, updating open overlays live.
  - macOS **Reduce Transparency** switches the overlay to an opaque surface; **Increase Contrast** deepens the dim layer and adds a crisp border.

![Main interpreter window (isolated demo)](docs/ui/main-light.png)

![Always-on-top caption overlay (isolated demo over light document, color gradient, and dark backdrop): compact previous-translation line at the top](docs/ui/overlay-clear-light.png)

---

## 2. Four Network Scopes

The active scope is determined by combining the **Processing Engine (Local / Gemini Live)** and the **Gemini Correction toggle**. The main window bottom bar and menu bar popover always display the exact `Name: Statement` string; the overlay exposes the name visually and the full statement via tooltip and VoiceOver. Numbers (`①–④`) are used only in documentation tables and omitted from the UI. Compare all four scopes in the bottom bar `ⓘ` popover, Settings › General, or Settings › Privacy.

| | Name | On-Screen Statement (English UI; matching Korean in Korean UI) | What Is Sent | API Key |
|---|---|---|---|---|
| ① | Fully Local (`완전 로컬`) | Audio and text stay on this Mac · Nothing sent | Nothing | Not needed |
| ② | Local + Gemini Correction (`로컬 + Gemini 교정`) | **Audio stays on this Mac · Only correction text sent to Google** | **Only the current final utterance's sentence** containing dictionary candidates (capped at 160 chars including ellipses), the matched phrase, and candidate canonical terms | Required |
| ③ | Gemini Live | Audio sent to Google Gemini Live · Recognition & translation on Google | Microphone audio (16 kHz mono PCM, 100 ms frames) | Required |
| ④ | Gemini Live + Correction (`Gemini Live + 교정`) | Audio sent to Google Gemini Live · Correction text also sent to Google | ③ + correction text from ② | Required |

Narrowing the scope takes effect **synchronously inside the same call**:
- **Switching Live → Local, Stop, or terminal failure**: The audio pump's engine slot and `NetworkGate` close before the first `await`. Subsequent audio chunks never reach the socket (verified by chunk tag numbers in wire tests).
- **Disabling Correction or deleting the API key**: Increments the fencing generation and cancels all in-flight Decision requests and local re-translation tasks. Already-arrived responses or in-flight re-translations are discarded. `GeminiDecider` re-checks the gate both immediately before sending and immediately after receiving a response.

## 3. Local Models (Whisper · Cohere)

| Model (stored ID) | Description | Languages | Download | Default |
|---|---|---|---|---|
| `turbo` | Whisper **large-v3-turbo**, full precision (F16), `whisper.cpp` · Metal GPU | 25 | 1.62 GB | ✅ Default |
| `q5` | `q5_0` quantized variant of the same model | 25 | 574 MB | |
| `cohere-2.0-nano` | **Cohere Transcribe 2.0 Nano** (450M), INT8 encoder + FP16 decoder, Core ML · Neural Engine | 13 | 530 MB | |
| `cohere-2.0` | **Cohere Transcribe 2.0 (2B)** — 2B parameters, FP16, Core ML · Neural Engine | 13 | 4.26 GB | |

- **Supported languages**: Whisper (`turbo`/`q5`) and Gemini Live support **25 languages** compatible with Apple Translation (`en, ko, ja, zh, es, fr, de, it, pt, nl, pl, ar, vi, ru, hi, id, th, tr, uk, da, fi, he, ms, no, sv`). Cohere Transcribe 2.0 Nano & 2B support **13 languages** for on-device translation (`en, ko, ja, zh, es, fr, de, it, pt, nl, pl, ar, vi`; Greek `el` is excluded because Apple Translation does not support it). Switching to Cohere while an unsupported language is active automatically adjusts the pair to supported languages.
- **Automatic mid-session model switching**: Selecting a different local model in Settings › Local Models while interpreting automatically stops and unloads the previous model before loading and restarting with the newly selected model, so two models are never resident in memory simultaneously.

For Cohere installation, recognition pipeline, out-of-pair output handling, and measured comparisons, see **[docs/COHERE.md](docs/COHERE.md)**. The comparison below covers the two Whisper models.

### Whisper Model Comparison (Measured on Apple M6 — Final Code, Run B)

Measured with the LocalKit benchmark harness (`maju-local-bench stream`, Run B) on final LocalKit code (`c5f50d1`). Full per-run and per-sample tables are in **[docs/LOCAL.md](docs/LOCAL.md) §7B**. Uses real Metal inference and real Apple Translation (high-fidelity) on 9 `say`-synthesized utterances (4 English: question, negation, name, "Yes."; 5 Korean: "네.", reply, negation, name, morning sentence) mixed with −62 dBFS room noise and streamed in real-time 100 ms frames.

- **Aggregation rule**: Table values are standard medians over 9 samples per run (first interim is median over 8 samples in auto mode because standalone "네" emits no interim). The harness's separate "warm medians" summary line (`turbo` 876 / 1254 / 1680 ms, `q5` 845 / 1215 / 1582 ms) takes upper medians across 18 combined warm runs.

| Metric | `turbo` (Default) | `q5` |
|---|---|---|
| Model file size | 1.62 GB | 0.57 GB |
| First interim (warm, Auto / Fixed) | 1.14 s / 0.83 s | 1.19 s / 0.83 s |
| End-of-speech → final source (Auto / Fixed) | 1.26 s / 1.25 s | 1.24 s / 1.18 s |
| End-of-speech → translated caption (Auto / Fixed) | 1.71 s / 1.58 s | 1.61 s / 1.53 s |
| Missing key terms (18 warm utterances, source / translation) | 2 / 6 | 2 / 6 |
| Quantities — streaming source (§7B) | fifteen / fifty / 열다섯 / 쉰 → 15 / 50 / 15 / 50, negation intact | Same |
| Quantities — offline 5 s decode (§7.6) | No errors observed | **"쉰 개만" → "5개만"** (4/4 runs) |
| Proper nouns | "제미니 위스퍼 빌드" → "재민이 위스퍼필드" (all runs); translation "Gemini Whisper" → "제미니 휘퍼" | Same |
| Standalone "네" (actual output) | "네." → "Yes." (all runs) | "네." → "Yes." (all runs) |

- **File size vs. RSS**: 1.62 GB and 0.57 GB are on-disk weights; live process memory is higher (e.g., Maju with prewarmed `turbo` measured ~1.9 GB RSS 12 s after launch via `ps`).
- **Three distinct quantity cases** (`docs/LOCAL.md` §7.6):
  1. In streaming ASR, both models transcribed "쉰" as `"50"` and passed source and translation keyword checks (§7B `ko-negation`: *"…Only 50 are needed after Orion's review."*).
  2. Only `q5` mis-transcribed `"쉰 개만"` as `"5개만"` in offline 5 s decode (4/4 runs).
  3. Apple Translation itself mistranslates spelled-out Korean `"쉰 개만 필요해요"` as `"Only six are needed"`, whereas `"50개"` translates accurately as `"Only 50"`. Maju does not post-edit this Apple Translation bug (§8).
- In Run A (earlier build), standalone `"네"` occasionally failed as `"0."` or English. Locking windows under 3 s to greedy decoding yielded 20/20 `"네."` across 20 noise seeds (§7.4) and 100% accuracy in Run B (§7B).
- **Why `turbo` is default**: Full F16 precision per spec, within 0.1 s latency of `q5` in Run B with identical keyword accuracy, and without `q5`'s repeated offline quantity error. Users wanting to save ~1 GB of disk and memory can explicitly choose `q5` in Settings › Local Models; Maju never downgrades automatically.
- Proper-noun misrecognitions shared by both models (e.g., 제미니 → 재민이) are addressed by the Name Dictionary + Gemini Correction (scopes ② / ④).
- Not yet measured: live human voices/microphones and other Mac models (`docs/LOCAL.md` §8).

- In **Settings › Local Models**, view real installation status and download size for all four models, download with live progress, cancel, and resume (`HTTP Range`), and select the active model. All files use pinned revisions verified by streaming SHA-256; once installed, verification and loading never touch the network.
- Storage path: `~/Library/Application Support/Maju/Models` (**Show in Finder** in Settings).
- Missing models are never silently substituted with another model or CPU fallback; a banner prompts installation before starting.
- When the local engine is selected, Maju calls `LocalModels.prewarm` at launch and on model/engine switches (when idle). Cohere 2B takes tens of seconds on first load (starting while loading shows a "Loading…" state that can be cancelled with Stop). Freshly built binaries take ~7–8 s on first load for Metal shader compilation, then 0.5–1.6 s (`turbo`) or ~0.25 s (`q5`) thereafter (`docs/LOCAL.md` §2). Prewarming removes this wait from Start.
- See **[docs/LOCAL.md](docs/LOCAL.md)** for pinned revisions, SHA-256 digests, streaming details, and full benchmarks.

## 4. Apple Translation Language Packs

- Local translation (①②) and post-correction re-translation (②④) run **entirely on this Mac** via Apple Translation.
- **Settings › Language Packs** reports real status for both directions of your **active selected language pair** **per strategy**: *Installed (High-Fidelity)*, *Installed (Low-Latency)*, *Download Required*, or *Unsupported* (across all 25 supported Apple Translation languages).
- **Download Language Packs** invokes macOS's system download sheet via `translationTask` + `prepareTranslation()`, explicitly requesting `.highFidelity`.
  - Why: Leaving the strategy unspecified defaults to low-latency depending on the executable's recorded SDK version, causing already-installed high-fidelity packs to show as "Download Required" and trigger redundant downloads (observed on the M6 test machine).

## 5. Gemini API Key

- Entered in **Settings › Gemini** and stored in the login Keychain as an app-specific generic password (service `app.maju.Maju.gemini`, account `gemini-api-key`, label `"Maju – Gemini API 키"`). Saving deletes any pre-existing entry before adding a fresh one so the item receives the default ACL trusting only Maju.
- The saved key is never displayed back in the UI or logged; status shows only "Saved in Keychain". It is read at session start and not retained separately in app memory.
- Sent exclusively in the `x-goog-api-key` HTTP header on both the Live WebSocket upgrade and Decision REST requests — never in URL query parameters.
- Without a saved key, scopes ③ and ④ cannot start and the Gemini Correction toggle stays off and disabled. Scope ① works with no key.
- Obtain a key at <https://aistudio.google.com/apikey>.
- Ad-hoc signed builds change code signature on every rebuild, so macOS may prompt again for Keychain access after rebuilding.

## 6. Short Name Dictionary & Correction

Register *canonical* terms and comma-separated *variants* under **Settings › Name Dictionary** (e.g., `Kubernetes` ← `쿠버네티스, 큐버네티스`).

1. **Matches only final source text** — interim hypotheses are never sent for correction.
   - Latin terms enforce word boundaries and match case-insensitively.
   - Korean terms enforce a leading boundary and allow only trailing Korean particles (`은/는/이/가/를/에서/으로 …`): e.g., `마주는` matches, while `산마주` and `마주타` do not.
   - Overlapping matches prefer the longest span; spans already in canonical form are skipped.
2. Occurrences sharing the same surface text and candidate set are grouped into a single Decision request (at most 4 requests per caption), sending **only the candidate canonical forms**.
3. Context is limited to **the single sentence of the current final utterance containing the candidate**, centered on the candidate and truncated to at most 160 characters including ellipses. Prior utterances are never sent.
4. Abstention (`keep_original`), low confidence (`< 0.75`), out-of-set answers, errors, or timeouts **leave the original text untouched**.
5. Accepted replacements edit **only the matched spans** (unmatched occurrences elsewhere stay intact), re-translate **locally on this Mac**, and commit source + translation **atomically to the same caption UUID**. If the source changed or correction was turned off in the meantime, the result is discarded.
6. Click any corrected word to inspect the before/after correction popover.

## 7. Caption Behavior

- Each UUID emitted by an engine represents one caption row. Interim updates refine the same row until finalized; late interims after finalization are ignored. An empty final retracts a still-provisional row.
- **Progressive translation (recognizing rows)**: Long continuous speech advances translation smoothly inside the same caption UUID. Leading clauses/sentences unchanged across two hypotheses (three if containing numbers, negations, or dates) are translated once and reused, while only the changing tail is re-translated with the immediately preceding clause as context (deduplicated on merge). Even without punctuation, long tails split for preview at clause conjunctions (`but`/`so`, `-는데`/`-지만`) or stable word boundaries. If ASR revises an earlier clause or switches language, stale previews are invalidated and re-translated. Slow translations preserve the previous preview rather than blinking blank. Unsettled trailing words (`-지`, auxiliaries, numbers) are held back until the next word arrives. Full rules and measurements: **[docs/PROGRESSIVE.md](docs/PROGRESSIVE.md)**.
- **Finals always re-translate the entire utterance**: Even if the final source matches the last interim hypothesis, the draft preview is replaced by a fresh full-utterance translation (displaying the preview with "Updating translation…" in the meantime). Translations are versioned by source revision, one task per caption at a time, and finalized rows only accept translations matching the final revision.
- When Live translation is empty or delayed on finalization, local Apple Translation fills in the final caption; if an authoritative Live translation arrives afterward, it takes precedence.
- **Live preview**: If a recognizing Live row has source text but no meaningful Live translation progress for 2 seconds, on-device Apple Translation produces a progressive preview. The 2 s deadline runs from when the source first advances past the last translation progress and is not deferred by frequent source updates or repeated stale Live chunks. Genuine new Live translations immediately win without mixing, discarding earlier local tasks. Final Live translations and corrections are never overwritten by late local previews. If a final arrives carrying only a stale Live chunk behind meaningful new source text, the full utterance is supplemented locally. Numeric punctuation (`1.5`/`15`, `−15`/`15`) is compared semantically. Previews add zero network calls (no Gemini audio, Google calls, or Decision calls). If language packs are absent, previews quietly stay off while Live runs normally.
- Caption language follows the source language code reported by the engine per utterance (and target language for the active pair), so late finals from before a mid-session direction or language-pair change still translate in their original direction.

## 8. Privacy

- **Not stored**: Transcripts and translations live only in memory (latest 200 rows). No audio files are written, no speech or translation text is logged, and neither speaker diarization nor audio playback (TTS) is performed.
- **Stored locally**: Preferences (app display language `appLanguage`, language pair `languageFirst`/`languageSecond`, engine, direction, mic UID, local model `turbo`/`q5`/`cohere-2.0-nano`/`cohere-2.0`, main & overlay font scale, overlay background transparency, overlay window frame `x y w h`, global shortcut combo and enabled state) and name dictionary (`UserDefaults`), Gemini API key (`Keychain`), and downloaded speech models (`~/Library/Application Support/Maju/Models`). Isolated demo mode (`--ui-demo`) reads and writes none of these (`--demo-remember-frame` writes only the overlay frame to test domain `app.maju.Maju.uidemo.frame`).
- **One-time migration from Maru**: On the real app's first launch, missing preference keys are copied from `app.maru.Maru` to `app.maju.Maju`, `~/Library/Application Support/Maru/Models` is moved to `Maju/Models` (skipped if the destination is non-empty), and Keychain item `app.maru.Maru.gemini` is migrated to `app.maju.Maju.gemini` (deleted only after the new item is saved and verified). macOS may prompt once for Keychain access and once for microphone permission under the new bundle ID.
- Spoken audio returned by Gemini Live is discarded unread without decoding or playback (`GeminiBridge`).

## 9. Architecture

Git tracks source code, SwiftPM lockfiles, master icon artwork, documentation, and representative synthetic-input UI screenshots. Build outputs (`.build/`, `dist/`), downloaded model weights, local credentials, and recordings are excluded. ([.gitignore](.gitignore))

```
Package.swift (root, macOS 26)
├─ Packages/LocalKit      ── Local worker: LocalRecognizer, LocalModels (installer), MacTranslator, WhisperEngine (whisper.cpp XCFramework), CohereEngine (FluidAudio 0.18.6 CoherePipeline, Core ML)
├─ Packages/GeminiBridge  ── Cloud worker: LiveInterpreter, WordDecision, GeminiEndpoint
├─ Sources/MajuCore       ── Scopes, CaptionStore, versioned translation, dictionary matcher, generation-fenced correction, session, overlay previous-line selector, Keychain (UI-independent, testable)
├─ Sources/MajuCapture    ── CoreAudio device enumeration/route/change notifications, AVAudioEngine capture → 16 kHz mono Float32 100 ms
├─ Sources/MajuEngines    ── LocalKit/GeminiBridge ↔ MajuCore adapters (pre-send NetworkGate enforcement)
└─ Sources/Maju           ── SwiftUI app: main window, always-on-top caption overlay, menu bar, Settings, global shortcut (Carbon exclusive registration & recorder), --self-check, isolated UI demo (--ui-demo)

Mic ─▶ MicrophoneCapture ─(ordered AsyncStream)─▶ Single pump ─▶ Active engine (Local or Live).push
Engine callbacks ─(AsyncStream)─▶ @MainActor session ─▶ CaptionStore ─▶ TranslationScheduler (local: progressive preview · full final · Live preview deadline)
                                                   └▶ CorrectionCoordinator ─▶ GeminiDecider ─▶ local re-translate ─▶ atomic apply
```

## 10. Testing

```sh
scripts/test.sh                                   # Full suite (auto-loads Swift Testing macro plugin on CLT-only Macs)
scripts/test.sh --filter MajuCoreTests            # Core tests (including progressive translation & cancel-while-loading)
scripts/test.sh --filter MajuUITests              # UI presentation, isolated demo, and global shortcut tests
scripts/test.sh --filter FourModeWireTests        # Real GeminiBridge + loopback mock server
MAJU_REAL_LOCAL=1 scripts/test.sh --filter RealLocalTests   # Real Whisper & Cohere Nano/2B (whichever are installed)
(cd Packages/LocalKit && swift test)              # LocalKit 69 tests: loopback HTTP installer, conversational auto-break, multilingual & Cohere recheck, real Whisper/Cohere
(cd Packages/GeminiBridge && swift test)          # GeminiBridge 66 tests: wire protocol, multilingual prompts, TurnLedger, loopback WS/REST, redaction
MAJU_DEMO_FROM=dist/Maju.app scripts/hotkey-check.sh /tmp/maju-hotkey              # OS-level global hotkey check (isolated demo + test-only keys)
MAJU_DEMO_FROM=dist/Maju.app scripts/shortcut-captions-check.sh /tmp/maju-captions # Shortcut-triggered overlay check (non-activating)
MAJU_DEMO_FROM=dist/Maju.app scripts/overlay-drag-check.sh /tmp/maju-overlay       # Overlay drag regions, transparency, frame persistence, compact header
```

On Command Line Tools–only setups, `swift test` may fail to find the Swift Testing macro plugin; `scripts/test.sh` passes `-load-plugin-library` automatically.
Because `GeminiEndpoint.override` is process-wide, all tests touching GeminiBridge run inside a cross-suite async lock (`Endpoints.exclusive`) and point unused slots to a closed loopback port (`127.0.0.1:9`) so dummy keys never reach public Google endpoints.

OS-level isolated verification scripts:
- `scripts/hotkey-check.sh`: Tests Carbon exclusive registration, cross-process conflict detection, foreground-app focus preservation, key-repeat debouncing, Settings recorder validation (including `fn` rejection, in-app `⌘↩` rejection, macOS shortcut conflict, `esc` cancel, persistence across relaunch), and corrupt-setting recovery using test-only keys `⌃⇧F16–F19` inside `--demo-hotkey-test`.
- `scripts/shortcut-captions-check.sh`: Verifies that starting interpretation via shortcut reveals the floating caption overlay without stealing foreground focus, respects the Settings toggle, and does not disturb an already-visible overlay.
- `scripts/overlay-drag-check.sh`: Verifies inactive overlay drag zones vs. click-first controls (correction links/buttons, copy menu, font size, Start/Stop, Latest Captions, scroll thumb), live background transparency (30–95% + Reset), accessibility modes, cross-process window frame persistence, and single-row header layout (`b36cede` release binary: 67 PASS / 0 FAIL).

| Suite | Coverage |
|---|---|
| `MajuCoreTests` (132) | Scope ② exact statement & all 4 scopes (KO & EN), multilingual `LanguagePair` clamping/normalization, `AppLanguage` resolution, stable UUID interim→final, targeted removal (`CaptionStore.remove(ids:)`), late interim drop, empty-final retraction, versioned translation, dictionary boundaries/Korean particles/longest-match/grouping/span-only replacement, single-sentence 160-char context cap, correction accept/abstain/error/timeout, **cancellation during in-flight Decision or re-translation**, key deletion cancellation, simulated wire counts across 4 scopes, Live→Local immediate gate closure, zero sends after stop, direction-change late finals, failure recovery, **mid-session automatic local model reload (`LocalModelReloadTests`)**, progressive translation (`ProgressiveDraftTests`, `ProgressiveLocalTests`, `ProgressiveLiveTests`, `ProgressiveSessionTests`, `StaleNativeFinalTests`), cancel-while-loading (`SlowStartTests`), and one-time Maru→Maju migration (`LegacyMigrationTests`). |
| `FourModeWireTests` (serial + exclusive endpoint lock) | Connects **real GeminiBridge** (`LiveInterpreter` → `URLSessionWebSocketTask`, `WordDecision` → `URLSession`) to a `127.0.0.1` loopback mock server and counts serialized frames/requests per scope: ① 0 bytes; ② 3 Decision POSTs, 0 WS; ③ 1 WS, 1 setup, 9 ordered tagged audio frames, 1 `audioStreamEnd`, 0 POST; ④ ③ + 3 POSTs. Verifies zero prior utterances/audio/keys in Decision bodies, header-only auth, model IDs, zero post-switch audio arrival, mid-flight cancel, abstention/low confidence, and zero connections without a key. |
| `MajuUITests` (120) | Global shortcut rules (52 tests: `fn` rejection on regular keys vs. acceptance on function/arrow keys, corrupt key code fallback, `⌃↩` rules & macOS overlap, default `⌃⇧↩`, layout-aware display labels, key-repeat debouncing, atomic register-before-unregister, recorder state machine), bilingual KO/EN presentation & language pair dropdown rules, clear-glass ink opacity & contrast, sample-only clearing, launch argument isolation (`--demo-lang`, `--demo-pair`), in-memory demo store, synthetic engine/correction flow, consistent naming & scope statements across all windows, overlay frame persistence, and previous-line truncation/selection rules. |
| `CaptureTests` (4) | Offline rendering via real `AVAudioEngine` verifying capture callback delivery, first 100 ms chunk, stereo → 16 kHz mono / 16-bit downmix, and CoreAudio device UID/route inspection. |
| `ProgressiveWireTests` (5) | Verifies progressive translation preserves exact 4-scope wire counts over real GeminiBridge sockets ([docs/PROGRESSIVE.md](docs/PROGRESSIVE.md) §3.5). |
| `RealLocalTests` | Real Apple Translation EN↔KO, scope ② correction + real Apple re-translation atomic commit; with `MAJU_REAL_LOCAL=1`, real Whisper `turbo` and installed Cohere Nano/2B end-to-end recognition → caption → translation (plus Decision mock loopback). |
| `LocalKitTests` (69) | Loopback HTTP installer (15 tests: atomic multi-file install, 0 requests once installed, `Range` resume, server ignoring `Range`, cancel & resume, immediate retry after last waiter cancels, shared concurrent downloads, SHA-256 mismatch, HTTP 404, stat invalidation, atomic revision swap, plain-HTTP rejection, pinned catalog), conversational turn auto-breaking (adaptive soft-pause endpointing, nonstop turn rotation, text-length early breaking, multi-speaker language switching), 25/13 multilingual normalization, Cohere script/recheck/pair logic, streaming behavior, and real installed Whisper/Cohere integration tests (including rapid EN→KO→EN on real Cohere Nano & 2B). |
| `GeminiBridgeTests` (66) | Wire encoding/decoding, 25-language prompt & `TurnLedger` pair routing, `LiveInterpreter` reconnection/handover/redaction (including key redaction on thrown close errors), `WordDecision` bounded context/thresholding, and real `URLSession` loopback WebSocket & HTTP tests. |

## 11. Packaging and Signing

`scripts/package.sh`:
1. Builds `swift build -c release --arch arm64` with `-file-prefix-map` to strip absolute build paths.
   - Passes the active SDK version at link time (`scripts/sdk-link-flags.sh`: `-platform_version macos 26.0 <xcrun SDK>`) so macOS 27 renders native 27 UI rather than 26 compatibility mode, then asserts `xcrun vtool -show-build` matches the active SDK.
2. Assembles `dist/Maju.app`: strips debug symbols (`strip -S`), embeds `whisper.framework` in `Contents/Frameworks` with rpath `@executable_path/../Frameworks`, links FluidAudio statically, generates `AppIcon.icns` from the [1024 px PNG](Artwork/AppIcon.png) rendered from the [vector master](Artwork/AppIcon.svg), and bundles `Info.plist`, `PkgInfo`, `THIRD-PARTY-NOTICES.md`, and `licenses/`. Model weights are downloaded separately in Settings.
3. Normalizes all file timestamps to `SOURCE_DATE_EPOCH` (last commit time) and strips extended attributes.
4. Signs inside-out (embedded frameworks first, then the app bundle) with Hardened Runtime (`--options runtime`) and bundle identifier `app.maju.Maju`:
   - Default is **ad-hoc (`-`)**: because ad-hoc signatures lack a Team ID, Hardened Runtime library validation rejects the embedded `whisper.framework`. Ad-hoc builds therefore use `scripts/Maju.adhoc.entitlements` (adds `com.apple.security.cs.disable-library-validation`) and `--timestamp=none` for reproducibility.
   - With `MAJU_SIGN_IDENTITY="Developer ID Application: …"`, the script uses `scripts/Maju.entitlements` (microphone entitlement only — library validation remains enabled) and `--timestamp` as required for Apple notarization.
   - `scripts/dmg.sh`: wraps `scripts/package.sh`, creates a signed `.dmg` (`Maju-<version>-arm64.dmg`), submits it via `xcrun notarytool submit --wait`, staples the notarization ticket to both the `.dmg` and `.app`, verifies with `stapler validate` and `spctl`, and writes `Maju-<version>-arm64.dmg.sha256`.
5. Verifies `codesign --verify --strict`, microphone entitlement, `NSMicrophoneUsageDescription`, a clean-environment `--self-check` launch, and writes the executable SHA-256 to `dist/Maju.sha256`.
6. `scripts/package.sh --verify-repro`: cleans build artifacts, rebuilds from scratch, and compares executable SHA-256 digests across both builds.

`Info.plist` sets `CFBundleDevelopmentRegion = en` and `LSHasLocalizedDisplayName = false` (unified `Maju` app name) with an English default `NSMicrophoneUsageDescription` and Korean localization in `Resources/ko.lproj/InfoPlist.strings`. The app runs unsandboxed (shared local model folder; see `docs/LOCAL.md`). See [SECURITY.md](SECURITY.md) for signing and distribution guidance.

---

## Verification Status: Real / Simulated / Unverified

Runs completed before the Maru → Maju rename executed under the earlier bundle ID and binary names (`dist/Maru.app`, `app.maru.Maru`, `MARU_*`); commands below use the current names.

| Area | Status | Evidence |
|---|---|---|
| Root SwiftPM build (CLT only, Swift 6.4.2) | **Real** | `swift build`, `scripts/package.sh` |
| Signed `.app` execution (ad-hoc + Hardened Runtime + embedded `whisper.framework`) | **Real** | `package.sh` executes a clean-environment `--self-check` after signing (fails build on error). Confirmed a copy without the ad-hoc library validation exception exits with dyld 134. |
| UI (Main, Always-on-top overlay, Menu bar popover, Settings, Notices) | **Real rendering + synthetic captions** | macOS 27 redesign captured from isolated `--ui-demo` windows across light/dark appearances, 520–1320 pt widths, idle/running states, clear Liquid Glass over synthetic backdrops (ScreenCaptureKit), and per-process Increase Contrast / Reduce Transparency ([docs/UI-REVIEW.md](docs/UI-REVIEW.md), `docs/ui/`). Keyboard shortcuts, menus, popovers, and accessibility labels verified via AX tree. Captions are synthetic; live VoiceOver speech and system-wide accessibility toggles were not tested. |
| Language pack status (High-Fidelity installed / Low-Latency download needed) | **Real** | `--self-check` on M6; no spurious download banner. |
| Apple Translation EN↔KO & post-correction re-translation | **Real** | `RealLocalTests` |
| Whisper large-v3-turbo ASR → caption → translation | **Real (synthetic speech)** | `RealLocalTests` (`MAJU_REAL_LOCAL=1`), in-memory `AVSpeechSynthesizer` audio |
| Korean ASR → Dictionary → Decision (real GeminiBridge) → atomic correction | **Real client + mock server** | Decision response served by loopback mock server |
| 4-scope wire counts, immediate gate closure, cancel-in-flight | **Real GeminiBridge networking + mock server** | `FourModeWireTests` (counted on server socket) |
| Progressive translation (long speech advancing in-place + full final) | **Real (synthetic speech, real time)** + Live **simulated clock & loopback server** | 45 s English and 39 s Korean real-time runs through the production session with Whisper `turbo` + Apple Translation compared against prior baseline ([docs/PROGRESSIVE.md](docs/PROGRESSIVE.md)). Live preview verified on loopback server and manual clock, not against live Google servers. |
| Core session logic (fencing, revisions, restarts, failure handling) | **Simulated** (injected mock engine & wire) | `MajuCoreTests` |
| Live Google Gemini 4 Live / Decision 1 services | **Real (synthetic speech, 1 run)** | 2026-12-06. Ran real `GeminiBridge` against official endpoints with the owner's Keychain key. `RealAPITests` passed 2/2. `Packages/GeminiBridge/scripts/live-qa.sh` passed all 22 checks across one Auto-mode session (EN question → KO answer → EN negative command) and 3 Decision cases (Novara→Novera with 2-sentence spelling clue, Novara kept in 1-sentence city context, 0 requests with no usable candidates). Live human microphone input, reconnects, and mid-session direction changes were not tested against Google. Full report: [docs/GEMINI-LIVE-QA.md](docs/GEMINI-LIVE-QA.md). |
| Global shortcut (`⌃⇧↩`, Settings recorder) | **Real OS registration & key delivery + test-only keys + synthetic session** | Passed 64/64 (2 skipped while user's live Maju held `⌃⇧↩`) on release build 67 (`452cd96`) and 66/66 on `3251cbd` via `scripts/hotkey-check.sh`. Verified real Carbon exclusive registration/unregistration, cross-process conflict detection, foreground focus preservation, repeat debouncing, Settings recorder rejections, persistence across relaunch, and corrupt key code recovery. Not tested with physical hardware key repeat, live mic session start, VoiceOver, or Karabiner/non-exclusive hotkeys. |
| Microphone capture & device switching | **Partially verified** | Real CoreAudio device enumeration/route/formats plus offline `AVAudioEngine` tap rendering in `CaptureTests`. Re-signed apps may re-prompt for macOS microphone permission. |
| Language pack download sheet | **Unverified** | Already installed on the test Mac, so the system download sheet did not appear. |
| Cohere Transcribe 2.0 Nano & 2B installation (production installer) | **Real** | Installed and SHA-256 verified from pinned Hugging Face revisions into `Maju/Models` (Nano 60.7 s, 2B 405.6 s), including one killed-and-resumed download ([docs/COHERE.md](docs/COHERE.md)). |
| Cohere live ASR → caption → Apple Translation & model comparison | **Real (synthetic speech, real time)** | 2 runs each of Whisper `turbo`, Nano, and 2B via `maju-translation-bench --model`, plus offline sandbox verification without Whisper installed ([docs/COHERE.md](docs/COHERE.md)). |
| Model download UI (progress / cancel / resume buttons) | **Partially verified** | Installer verified against real Hugging Face and loopback HTTP tests; UI inspected only in isolated demo mode. |
| Bilingual UI (English / Korean) & unified `Maju` app name | **Real rendering + unit tests** | Verified live language switching and English/Korean rendering in isolated demo screenshots (`--demo-lang=en\|ko`), unit tests (`MajuCoreTests`, `MajuUITests`), and packaged `dist/Maju.app` (`Info.plist` + `ko.lproj`). |
| Multilingual pairs (25 languages on Whisper & Gemini Live, 13 on Cohere) | **Unit-tested + real OS/library capability check; real audio verified on EN↔KO only** | Empirically verified all 25 languages against macOS `LanguageAvailability` and `whisper_lang_id` and 13 languages against FluidAudio `CohereAsrConfig.Language`, plus unit tests across `LocalKit`, `GeminiBridge`, `MajuCore`, and `MajuUITests`. Real-audio end-to-end speech streaming has been verified on **English ↔ Korean** only; non-EN/KO live audio has not yet been tested. |
| Mid-session automatic local model reload | **Simulated (`LocalModelReloadTests`) + real app build** | Verified stop → unload → reload → restart sequencing and failure handling via injected mock engines; switching models mid-speech on a real microphone has not been benchmarked. |
| Conversational turn auto-breaking (rapid / multi-speaker speech) | **Unit-tested + real Cohere Nano/2B (synthetic speech)** | Verified adaptive soft-pause endpointing, nonstop turn rotation, early character-cap breaks, and multi-speaker auto language switching in `LocalKitTests` (`StreamingTests`, plus real Core ML Cohere Nano & 2B rapid EN→KO→EN with 420 ms gaps in `CohereIntegrationTests`). |
| Developer ID signing & notarization | **Real** | Signed `dist/Maju.app` and `dist/Maju-*-arm64.dmg` with `Developer ID Application` (Hardened Runtime, library validation enabled, `--timestamp`), notarized via `xcrun notarytool` (`Accepted`), stapled (`xcrun stapler validate`), and verified `accepted (source=Notarized Developer ID)` via `spctl`. |

## Known Limitations

- Both Cohere models mis-transcribed Korean `"쉰"` (50) as `"10"` or `"쉬운"` on the test samples (Whisper `turbo` transcribed `"50"`). When Auto mode produces non-EN/KO script on short Korean replies, Maju re-decodes in EN/KO and drops non-EN/KO outputs ([docs/COHERE.md](docs/COHERE.md) §3).
- Only one processing engine runs at a time (Local *or* Live). Both share the same ordered microphone capture stream interface.
- The overlay's always-on-top behavior uses SwiftUI `windowLevel(.floating)`; visibility over full-screen spaces depends on macOS settings.
- Progressive previews are drafts: clause-level previews may reword upon final full-utterance translation, and short finals settle 0.1–0.35 s later because they always re-translate the complete sentence. Live previews require the server to emit input transcriptions during speech ([docs/PROGRESSIVE.md](docs/PROGRESSIVE.md) §5).
- Correction handles only candidates registered in the Name Dictionary; out-of-dictionary ASR errors are left untouched.
- On Macs where `⌃↩` is enabled in macOS Keyboard Shortcuts (`CopySymbolicHotKeys`), recording `⌃↩` is rejected until the user disables that system shortcut in System Settings (Maju never modifies system shortcuts).
- Global shortcuts work only while Maju is running (no login item installed) and are not delivered during Secure Input (password fields). Only macOS shortcuts and *exclusive* registrations by other apps can be detected as conflicts; non-exclusive global hotkeys, app-local shortcuts, or remappers may both react. Releasing a conflicting shortcut in another app requires clicking **Check Again**.
- Ad-hoc signed builds trigger Gatekeeper warnings on other Macs; public binary distribution requires Developer ID signing and Apple notarization.

## Security

See [SECURITY.md](SECURITY.md) for vulnerability reporting instructions, security and privacy guarantees, Keychain QA precautions, and Developer ID signing requirements for public binary releases.

## License

Maju is licensed under the [Apache License 2.0](LICENSE).

Third-party code, icon attribution, and separately downloaded model sources and licenses are listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) and [licenses/](licenses/).
