**English** · [한국어](ko/UI-REVIEW.md)

# UI Review (UI-REVIEW)

Maju's four surfaces (main window, always-on-top caption window, menu bar popover, and Settings) were rebuilt with a single component vocabulary aligned with the macOS 27 design system (Apple macOS 27 UI Kit, HIG, Liquid Glass).

Representative screenshots from the earlier build (`docs/ui/`) still display the previous app name, Maru (‘마루’). Commands, paths, and identifiers in this document use the current name; pre-rename runs used `dist/Maru.app`, `app.maru.Maru.uidemo`, and `MARU_` environment variables. To keep repository size down, `docs/ui/` retains only 5 representative screenshots (`main-light.png`, `overlay-clear-light.png`, `menu-light.png`, `settings-light.png`, `settings-light-models.png`); all other inspection scenes and run logs can be regenerated using the scripts in §5.6.
This document records the rationale, design, what was actually verified, and what remains unverified.

- Baseline: `587a729` (previous UI) → `4716f1f` `8c42b97` `dadd36b` `2b5e3ef` `331757d`, followed by the commit switching the caption window to clear glass on top of `5e18414` (§3.3, §3.7), then the commit adding the single-line previous translation to the caption window on top of `913a57f` (§3.3.1), then the commit collapsing the caption window header to a single row and remembering position/size on top of `2af8944` (§3.3, §3.3.2)
- Environment: macOS 27.2, Swift 6.4.2 (Command Line Tools), SDK 27.2, Retina display (screenshots are 2px = 1pt)
- Scope: `Sources/Maju` (SwiftUI app), `Tests/MajuUITests`, `scripts/`. `MajuCapture`, `MajuEngines`, `LocalKit`, and `GeminiBridge` were not modified. `MajuCore` gained only one pure rule for selecting the previous translation line (`OverlayCaptions`, §3.3.1); store and session behavior remain unchanged.
- All screenshots are real windows from the isolated demo (`--ui-demo`). Only synthesized scripts are used; no real audio or user settings are touched.

## 1. What Was Wrong and What Changed

| Problem in previous UI (`587a729`) | What changed |
|---|---|
| Two custom-drawn rows (control bar and scope card) below the OS title bar | A single system **window toolbar**. Items are rendered by the system in macOS 27 Liquid Glass |
| Large teal button, small gray button, and black direction pill all styled differently | Start/Stop uses `.glassProminent` (system accent, system red while interpreting), Direction uses a system segmented control, and remaining items are toolbar glass buttons |
| Scope card (colored border), radio buttons in Settings, and four scope tiles in Settings all had different visual styles | Privacy shown as **one sentence** (bottom bar); Settings uses macOS 27 grouped forms (label left, control right); four-scope comparison uses a uniform list-row layout |
| Circled numbers ①②③④ appeared redundantly across names, copy, and notes | Removed circled numbers from the UI and kept only scope names (numbers remain in documentation tables) |
| All captions had the same weight and large size, with blue/green bars and colored text per language | Placed the spoken language (`"영어"` / `"한국어"`, "English" / "Korean") in a left gutter column and grouped consecutive turns from the same side. Translation in medium, source in secondary regular. No colored bars or dividers |
| Caption window used a dark slab and custom buttons, looking like a separate app | Same controls and caption typography as the main window. The entire window is a **single sheet of clear Liquid Glass** so the desktop shows through, preserving contrast via a dimming scrim, opaque light text, and a text halo (originally an opaque reading surface, §3.3) |
| Fast speech caused the prior turn's translation to vanish immediately in the caption window; previous captions stayed large but scrolled out of view once the current caption grew | Pinned the immediately preceding finished translation to a **compact single line at the top** (outside the scroll area), keeping only the current caption large (§3.3.1) |
| Custom hard-coded hex color tokens | System semantic colors (label, text background, accent, link, system red/orange). Only one custom value remains: secondary text |

No decorative copy, badges, or fake controls were added. Demo and sample banners appear only in those modes.

## 2. One Component Vocabulary

Every choice uses the same name and the same control type everywhere.

| Choice | Control | Main Window | Menu Bar Popover | Caption Window | Settings | Menu Bar "Interpret" (`통역`) Menu |
|---|---|---|---|---|---|---|
| Start / Stop Interpreting (`통역 시작` / `통역 정지`) | Prominent button (`mic.fill` / `stop.fill`) | Left of toolbar | Full width at top | Right of control row | — | ⌘↩ |
| Direction: Auto Detect · English → Korean · Korean → English (`자동 감지` · `영어 → 한국어` · `한국어 → 영어`) | Segmented control | Center of toolbar (compact: `자동` · `영 → 한` · `한 → 영`) | Full width | Status string | General › Interpreting (`일반 › 통역`) | ⌘1 / ⌘2 / ⌘3 |
| Processing Engine: Local (This Mac) · Gemini Live (`로컬 (이 Mac)` · `Gemini Live`) | Pop-up menu | Toolbar "Interpreter Options" (`통역 옵션`) menu | Row | Scope name | General › Interpreting (`일반 › 통역`) | Item (no shortcut) |
| Gemini Correction (`Gemini 교정`) | Switch (checkmark inside menus) | "Interpreter Options" (`통역 옵션`) | Row | Scope name | General › Interpreting (`일반 › 통역`) | Item |
| Microphone (`마이크`) | Pop-up menu | "Interpreter Options" › Microphone (`통역 옵션` › `마이크`), current device in bottom bar | Row | — | General › Input (`일반 › 입력`) | — |
| Network Scope (`네트워크 범위`) | One sentence `Name: exact copy` | Bottom bar + ⓘ comparison | Below group | Status string (full sentence in tooltip & VoiceOver) | General › Interpreting (`일반 › 통역`), Privacy (`개인정보`) | — |
| Caption Window (`자막 창`) | Toggle (`pip`) | Toolbar | "Show/Close Caption Window" (`자막 창 보기/닫기`) | — | — | ⇧⌘K |

Shared implementations live in `Sources/Maju/ControlsViews.swift` (`StartStopButton`, `DirectionPicker`, `EnginePicker`, `CorrectionToggle`, `MicrophonePicker`, `InterpreterOptionsMenu`, `ScopeStatement`, `ScopeRow`, `OverlayToggle`). Only sizing varies by placement.

## 3. Per-Screen Design

### 3.1 Main Window
```
●●●  [● 통역 시작]  마주 통역        [ 자동 감지 | 영어 → 한국어 | 한국어 → 영어 ]        [⧉] [☰⌄]
                    대기
 ──────────────────────────────── (content scrolls underneath toolbar) ────────────────────────────────
 영어     좋은 아침입니다. 오늘 와 주셔서 감사합니다.
          Good morning. Thanks for coming in today.

 한국어   I set up a new Kubernetes cluster yesterday.
          어제 Kubernetes 클러스터를 새로 올렸어요.  ✓ 교정 1건
 ────────────────────────────────────────────────────────────────────────────────────────
 [🔒] 완전 로컬: 음성과 텍스트 모두 이 Mac에서 처리 · 아무것도 전송하지 않음 ⓘ        🎙 MacBook Pro 마이크 ▂▃
```
*(UI labels shown above: `통역 시작` = Start Interpreting, `마주 통역` = Maju Interpreting, `대기` = Idle, `자동 감지 | 영어 → 한국어 | 한국어 → 영어` = Auto Detect | English → Korean | Korean → English, `영어`/`한국어` = English/Korean, `✓ 교정 1건` = ✓ 1 correction, `완전 로컬: 음성과 텍스트 모두 이 Mac에서 처리 · 아무것도 전송하지 않음` = Fully Local: both audio and text processed on this Mac · nothing sent, `MacBook Pro 마이크` = MacBook Pro Microphone.)*

- **Toolbar** (`MainToolbar`): Start/Stop is kept separate so it does not merge with the shared glass background (`sharedBackgroundVisibility(.hidden)`). The subtitle beside the title displays state (`"대기"` ["Idle"], `"통역 중 · 엔진 상태"` ["Interpreting · engine state"]).
- **Minimum width 520pt**: hides the window title and shortens direction labels so Start/Stop and all three directions remain in the toolbar. Accessibility labels keep the full names.
- **Interpreter Options (`통역 옵션`) menu**: Processing Engine (radio), Gemini Correction (checkmark; disabled with a one-line reason when no key is saved), Microphone (submenu), Settings….
- **Bottom bar** (`PrivacyBar`, `safeAreaBar`): one sentence stating what currently leaves this Mac. Scope ② copy is kept verbatim (`"로컬 + Gemini 교정: 음성은 이 Mac에서 처리 · 교정용 텍스트만 Google에 전송"`, "Local + Gemini Correction: audio processed on this Mac · only text for correction sent to Google"). ⓘ opens the four-scope comparison popover. The right side shows the active input device and (while interpreting) the input level meter. At narrow widths it wraps into two rows without truncating the sentence.
- **Notices** (`NoticeStack`): errors, pre-start readiness prompts (models, key, language packs, microphone permission), and demo/sample banners appear as glass bars below the toolbar only when relevant. Only the icon uses semantic color (red/orange); text stays in primary label color. For sample captions, `"표본 지우기"` ("Clear Samples") sits on the same row.
- Empty state uses the system `ContentUnavailableView`, showing only the next action and `"대화 내용과 오디오는 저장하지 않습니다."` ("Conversations and audio are never saved.").

### 3.2 Caption Rows and Conversation Turns
- **Translation** (primary text): 22–40pt × scale depending on window width, medium weight. **Source**: 0.52× translation size (minimum 13pt), secondary color. Following the Translate and Meta AI references, both languages are grouped as one unit with the translation visually dominant.
- **Spoken side**: a 64pt left column in wide windows, stacked above the translation in narrow windows. Shown only when the spoken language changes, with wider spacing (translation size × 1.05). Consecutive utterances from the same side group tightly (× 0.42). No speech bubbles or fake avatars. Because there is no speaker diarization, only the spoken language is shown.
- **Recognizing**: translation switches to secondary color and link-colored `"인식 중…"` ("Recognizing…") appends to the source line. Font size and layout stay identical once finalized so lines do not jump.
- **Translating**: placeholder `"번역 중…"` ("Translating…") at the same size. **Translation failed**: red warning symbol with `"번역하지 못했습니다 (…)"` ("Translation failed (…)"). Earlier interim translations are never shown as if they were final.
- **Corrections**: changed words get a link-colored underline (clicking opens a before/after popover); a `"교정 N건"` ("N corrections") button after the source opens the same popover via keyboard and VoiceOver. While checking, `"교정 확인 중"` ("Checking corrections") appears with a small progress indicator.
- Reading width is capped at 1000pt and centered (following the Grain reference's reading width and margins). The bottom bar and notices align to the same column.
- Right-click context menu: Copy Translation, Copy Source. Scrolling up to read older lines does not yank back down; instead it shows the glass **Jump to Latest** (`최신 자막으로`, ⌘↓) button (`ScrollFollow` rules unchanged).

### 3.3 Always-on-Top Caption Window
```
╭───────────────────────────────────────────────────────────────╮  ← Entire window is a single sheet of clear glass (Glass.clear)
│ 영어  좋은 아침입니다. 오늘 와 주셔서 감사합니다.  가 가 ⧉ [■ 통역 정지] │     Desktop shows through the full panel
│ I uploaded a new Cubernetis cluster yesterday.   (current caption, white) │  ← Directly below header row (top-aligned)
│ 한국어  어제 쿠버네티스 클러스터를 새로 올렸어요.                      │
╰───────────────────────────────────────────────────────────────╯  Initial 820×160, min 460×120, remembers last position & size
```
*(UI labels shown above: `영어` = English, `좋은 아침입니다. 오늘 와 주셔서 감사합니다.` = "Good morning. Thanks for coming in today.", `가 가` = smaller/larger text, `■ 통역 정지` = Stop Interpreting, `한국어` = Korean, `어제 쿠버네티스 클러스터를 새로 올렸어요.` = "I set up a new Kubernetes cluster yesterday.")*

- **Entire window is a single sheet of clear Liquid Glass** (`Glass.clear`, `CaptionGlassSheet`). The window is transparent (`.windowStyle(.plain)`), and the glass sheet fills edge to edge so the desktop shows through the whole surface. The previous opaque reading surface (`5e18414`) was removed.
- Following Apple's guidance for clear glass, a **dark dimming scrim** sits underneath (default 20%, i.e., 80% background transparency; previously 70% default; range 30–95%, user-chosen values preserved) with light content on top. Because clear glass does not change between Light and Dark appearance, the caption window looks the same in both.
- All text and glyphs use **opaque colors** (`CaptionInk.clearGlass`): pure white for translation and status; 90% white for source, prior captions, and in-progress translations; bright blue for corrected words, `"교정 N건"` ("N corrections"), and `"인식 중…"` ("Recognizing…"); bright red for failures. System label color (85% opacity) was avoided because background colors bleed into the glyphs.
- Text has a **thin dark halo** (two-layer black shadow, radii 1.2pt and 2.5pt, `captionHalo`). Like the "Outline" style in Accessibility › Captions, strokes stay legible over bright, busy backgrounds such as white documents and photos.
- **Single header row**: previous translation line on the left (§3.3.1), with text smaller/larger, Main Window, and Start/Stop on the right of the same row. The previous status string (`"● 통역 중 · 자동 감지 · 로컬 + Gemini 교정"`, "● Interpreting · Auto Detect · Local + Gemini Correction") was removed from the visual layout. Active interpretation is shown by the Start/Stop pill (red `"통역 정지"`, "Stop Interpreting"), while status, direction, and scope are read by VoiceOver as the Start/Stop button's value (scope sentences remain visible in the main window and menu bar popover). When there is no previous translation, the header row shows only controls without reserving an empty line. Controls sit directly on the glass sheet without extra glass pills (avoiding glass-on-glass). Because this window is normally inactive—which would desaturate a system prominent button—Start/Stop keeps a matching **filled pill** (system accent / system red darkened by 18%).
- **Increase Contrast** (`colorSchemeContrast == .increased`): dimming scrim at least 62%, secondary text 94% white, 1pt border around the sheet. **Reduce Transparency**: drops glass, scrim, and text halo in favor of an opaque text background, system label colors, and a thin border—matching the earlier reading surface.
- Current caption sits immediately below the header row (large translation, small source). Short captions are **top-aligned**: previously, follow-scroll anchored short content to the bottom (`FollowingScrollView(shortContentAtBottom: true)`, `defaultScrollAnchor(.bottom, for: .alignment)`), widening the gap between the previous translation line and the current translation as the window grew taller. It now fills from the top like the main window and follows the bottom once content overflows. Scrolled captions clip inside the reading area without bleeding under the header row. Correction popovers, `.floating` window level, drag-by-background/text, edge resizing, and shortcuts are unchanged. Initial size changed from 820×260 → **820×160** (two lines of current translation + source), minimum from 460×180 → **460×120** (header row + one line of current translation + source, verified against actual caption line heights by `OverlayFrameTests`). Initial placement is centered horizontally, 40pt above the bottom of the visible screen area (the earlier doc's "top center of screen" was wrong: measurement showed SwiftUI placement coordinates use a top-left origin, so the same formula placed it at the bottom).

#### 3.3.1 Single-Line Previous Translation
During fast speech, as soon as the speaker finished, the caption switched to the next turn and the previous translation disappeared. In the prior layout (showing the 2 most recent captions in the same large font, `913a57f`), the earlier caption remained in the list, but even at the default size (820×260), follow-scroll pushed it out of view whenever the current caption wrapped past two lines or included source text.
```
│ 한국어  I set up a new Kubernetes clu…   가 가 ⧉ [■ 통역 정지] │  ← Previous translation: 16pt×scale, secondary, 1 line, same row as controls, outside scroll
│ 번역 중…                                          ← Current caption: 30pt×scale
│ 한국어  대략 두 시간 정도 걸렸는데, 데이터 확인까지 하면 세 시간이에요.  인식 중…
```
*(Korean text above: `번역 중…` = "Translating…", `대략 두 시간 정도 걸렸는데, 데이터 확인까지 하면 세 시간이에요. 인식 중…` = "It took about two hours, or three hours including data verification. Recognizing…".)*

- **What is kept** (`OverlayCaptions.select`, `MajuCore`): inspects **only the single caption immediately preceding** the current caption (the last item in the list). If that caption has a **final source and a completed translation for that source version** (`Caption.hasFinishedTranslation`), it is placed in the compact top line. If it is still recognizing, `"번역 중…"` ("Translating…"), failed, or awaiting re-translation after correction, the compact line stays empty and that caption stays large (secondary color, translation only) above the current caption. The same caption is never shown in both places. A caption undergoing correction checking already has a finished translation, so it is kept.
- **No skipping to older turns** (fixes the `bb207e7` rule): the original rule scanned backward indefinitely for "the most recent prior caption with a finished translation." As a result, when subsequent turns had failed, pending, or unfinalized Live translations, a genuine `"감사합니다."` ("Thank you.") from several turns earlier lingered in the compact line while new captions kept arriving (user-reported), and an old turn finishing late would reappear in the compact line. Now the compact line stays empty until the immediately preceding turn finishes, and late arrivals from older turns (translations, corrections, Live redeliveries) never alter the compact line (verified before and after with `--demo-late-turns`).
- **Turns are counted by caption ID.** Interims, translation updates, finalization, applied corrections, and late Live redeliveries share the same ID and do not start a new turn. While the current caption is recognizing or awaiting translation, the previous translation line stays put. If the retained caption is corrected, its translation updates in place on that same line.
- **Rule matched to real speech pipelines**:
  - Local (`LocalKit`): only one utterance is open at a time. The next utterance's interim does not arrive until the prior utterance's final emits (partials are skipped while a window decode finishes), while translation completes separately via Apple Translation afterward. Thus when the next turn starts, the preceding turn can be "final + awaiting translation"; it stays large until translation completes, then moves up to the compact line.
  - Live (`GeminiBridge` `TurnLedger`): the next speaker's utterance can open as a new row while the prior turn's translation is still streaming (or during the 0.7 s finalization grace period after translation completes), and the new row's translation only arrives after the prior response finishes. Keeping the unfinished prior turn large above the current caption (secondary color, translation only, matching the previous layout) lets the reader finish reading the incoming translation, then promotes it to the previous translation line once final. At most 2 captions are shown large.
  - Consequently, the previous translation line is always either the immediately preceding turn or empty. It never reverts to an older caption whose translation arrived late. The only exception is when an unfinalized current caption is retracted (empty final / noise), in which case the preceding caption becomes current again and the previous translation line shifts to the turn immediately before it.
- **Size and color**: 16pt × caption-window scale (min 13pt, ≤ 0.6× current translation), spoken-side label at 0.82× semibold. Color matches the source text's secondary ink (90% white + halo on clear glass, 94% in Increase Contrast, system secondary label in Reduce Transparency), so §3.7's "source" contrast figures apply identically.
- **Single line**: truncates with an ellipsis on overflow and never wraps (stays one line even at 460pt minimum width and 2.0 scale; `OverlayPreviousLineTests`). Because it sits outside the scroll area, wrapping or scrolling the current caption never obscures it.
- **Accessibility**: exposed as a single static text element reading `"이전 번역, 한국어 → 영어, (전체 번역), 사전 교정 N건"` ("Previous translation, Korean → English, (full translation), N dictionary corrections"), including any truncated portion. Ordered before the header controls and before the current caption. Hovering shows the full translation in a tooltip; right-clicking copies the translation.
- **Not persisted**: computed on the fly from the in-memory caption list with no separate state. After Clear Captions (⇧⌘⌫) or Clear Samples, it recomputes from remaining captions, disappearing when all captions are cleared.
- Main window and menu bar popover were not changed (the main window retains the full scrollable list of captions).

#### 3.3.2 Remembering Position and Size
- **Saving**: whenever the caption window moves or resizes (`NSWindow` move/resize notifications; once at the end of a live resize), only the four frame numbers are saved to `overlayFrame` (AppKit screen coordinates, `"x y width height"`). Recording runs only while the window is visible so intermediate setup frames during window creation are never saved (`OverlayFrameRecorder`, a non-hit-testing background `NSView`). Other window state (level, focus, miniaturization) is not saved.
- **Restoring**: when the window opens, SwiftUI `defaultWindowPlacement` fits the saved frame onto the current displays. Because ⇧⌘K, the toolbar, the menu, and shortcut-triggered starts (`CaptionWindow.reveal`) all go through the same `openWindow` path, close→reopen and quit→relaunch behave identically. Window restoration (`restorationBehavior(.disabled)`) stays off so the window never auto-opens at launch. If already open, starting via shortcut leaves position and size untouched, and caption updates never resize the window (`.contentMinSize` is fixed independent of caption content).
- **Display changes**: clamps the saved frame into the visible area (excluding menu bar and Dock) of the screen with the largest overlap, shrinking to fit if larger than that screen. Negative coordinates on external displays to the left or below are preserved while that display is connected. If no display intersects (external display disconnected), the saved size is preserved and the window opens bottom-centered on the primary screen. Malformed values (not four numbers, infinite/NaN, size < 1pt, or > 100,000pt) are discarded in favor of initial placement.
- **Isolation**: the demo stores frames in memory only. With `--demo-remember-frame`, it writes solely to the test domain `app.maju.Maju.uidemo.frame` to test cross-process persistence (quit → relaunch). Unit tests use an in-memory store.

### 3.4 Menu Bar Popover
Uses the same row grammar as the macOS 27 Settings kit: Start/Stop (full width) → (only when the global shortcut is registered or failed to register) one line `"다른 앱에서도 ⌃⇧↩"` ("From other apps too: ⌃⇧↩") with a **Change…** (`바꾸기…`) link → Direction segmented control → grouped rows (Processing Engine, Gemini Correction, Microphone) → one-sentence privacy statement → 1 most recent caption → menu-style actions (Open Main Window [`메인 창 열기`], Show/Close Caption Window [`자막 창 보기/닫기`] ⇧⌘K, Settings… [`설정…`] ⌘,, Quit Maju [`마주 종료`] ⌘Q). Actions highlight on hover and accept keyboard focus.

### 3.5 Settings
- Every tab uses `Form(.grouped)`: label on the left, value/control on the right (kit Popup, Toggle, Info Button, and Radio rows). Removed colored boxes, tiles, and numbers.
- General (`일반`): Interpreting (`통역`: Direction segmented control, Processing Engine pop-up, Gemini Correction switch, Network Scope row + ⓘ), Input (`입력`: Microphone pop-up, input route), Caption Text Size (`자막 글자 크기`: stepped slider, Default).
- Privacy (`개인정보`): lists all four scopes in uniform rows with a checkmark on the active scope, plus one line per scope stating what is actually transmitted.
- Shortcuts (`단축키`): "Start/Stop from other apps too" switch, shortcut field (click to record; bordered button displaying current combo), Cancel (while recording only), Default, status line (only the icon is status-colored; text uses body color to preserve 4.5:1), last-result line, rules/conflict note, and in-app ⌘↩ note. Because toggles in a grouped `Form` surfaced as unlabeled `AXCheckBox` elements (observed), explicit VoiceOver labels were attached.
- Tab icons: General `gearshape`, Shortcuts `keyboard`, Local Models `cpu`, Language Packs `character.bubble`, Gemini `key`, Name Dictionary `character.book.closed`, Privacy `hand.raised`. The demo notice appears as a single top line only in demo mode.

### 3.6 Liquid Glass Coverage
| Surface | Glass | Rationale |
|---|---|---|
| Main window toolbar items | System-drawn (`NSToolbar`) | Removed all custom-drawn chrome in favor of the standard toolbar |
| Main window Start/Stop | `.glassProminent` + semantic tint | Emphasize the single primary action |
| Notice rows, Jump to Latest | `.glassEffect` / `.glass` | Elements floating over scrollable captions |
| Entire caption window (header row + reading surface) | Single sheet of **clear glass** (`Glass.clear`) + black dimming scrim; controls directly on sheet | Floating window over the desktop where users want to see behind it |
| Menus, popovers | System | — |
| Main window translation reading surface | **None** (opaque text background) | Preserve reading contrast |

When Reduce Transparency (`accessibilityReduceTransparency`) is enabled, custom glass surfaces switch to an opaque window background with a thin border (`GlassSurface`), and the caption window switches to an opaque text background with system label colors (`CaptionGlassSheet`). System toolbars and menus are handled by the OS.

### 3.7 Color and Contrast
System colors were resolved in each actual appearance and evaluated with WCAG 2 relative luminance (`NSAppearance.performAsCurrentDrawingAppearance`). Background is text background (Light `#FFFFFF`, Dark `#1E1E1E`).

| Pair | Light | Dark | Increase Contrast (Light / Dark) |
|---|---|---|---|
| Translation (label color) | 14.9:1 | 12.2:1 | 14.9 / 12.2 |
| Source, spoken side, status (secondary text, 62% label) | 6.2:1 | 7.1:1 | 13.6 / 11.5 (82%) |
| Reference: raw system `secondaryLabelColor` | 3.9:1 | 5.9:1 | — |
| Corrected words, "N corrections", "Recognizing…" (system link color) | 5.3:1 | 5.9:1 | 5.3 / 5.9 |
| Reference: system accent blue used as text | 4.0:1 | 4.2:1 | — |
| Caption window Start/Stop white text (accent / red, 18% darkened) | 5.6 / 5.1:1 | 5.6 / 4.9:1 | — |

Translation failure text is red (3.6:1 in Light) but rendered at translation size (≥ 22pt), exceeding the 3:1 large-text threshold. Languages are distinguished by `"영어"` / `"한국어"` ("English" / "Korean") labels and layout position rather than color.
Fonts are system fonts (SF Pro for Latin, system fallback for Hangul), with nothing downloaded or bundled.

**Earlier fixed-opacity measurements for the clear-glass caption window.** The table below predates user-adjustable background transparency. Because the desktop shows through, pixels were measured from actual captures over the worst case—a **pure white background** (temporary build replacing the demo backdrop's white document card with pure white, not committed; 1× scale display). "Without halo" compares glyph vs. panel background; "with halo" compares glyph vs. the median of the immediate 1–2px surround.

| Text (over pure white background) | Previous fixed 48% scrim (panel luminance 0.18) | Increase Contrast: 62% (luminance 0.10) |
|---|---|---|
| Translation & status (white) | 4.6:1 without halo, 6.6:1 with halo | 7.2:1 without halo |
| Source, prior captions, previous translation line (90% / 94% white) | 3.4–3.6:1 without halo, 5.5–7.5:1 with halo | 5.5–6.1:1 without halo |
| Recognizing… & corrections (bright blue) | 5.6:1 with halo | 7.0:1 without halo |

Over dark or colored-gradient backgrounds, the panel background is darker and contrast is higher (demo backdrop colored tile luminance 0.04–0.14, black tile 0.03). On pure white, clear glass with the 48% black scrim yielded 4.6:1 for translations and ≥ 5.5:1 with halo for smaller source text. Under Increase Contrast, both source and translation exceeded 5.5:1 even without the halo. Failure text (bright red) is rendered at translation size (≥ 21pt, large-text threshold) and paired with a warning glyph. `ClearGlassTests` now verifies scrim strength across the full transparency range and minimum contrast under Increase Contrast.

### 3.8 Preserved Unchanged
- Bundle identifier `app.maju.Maju`, model path, Keychain entries, and preference keys (`mode`, `decision`, `direction`, `localModel`, `deviceUID`, `dictionary`, `overlayScale`, `captionScale`, `overlayTransparency`). Only one new key was added: `overlayFrame` for caption window position/size.
- Four independent controls (direction, processing engine, correction, microphone), scope-reduction fencing, and API key saving behavior (Return does not save).
- All shortcuts: ⌘↩, ⌘1/2/3, ⇧⌘K, ⇧⌘⌫, ⌘+/⌘−/⌘0, ⌥⌘+/⌥⌘−, ⌘↓.
- Minimum deployment target: macOS 26.0.

## 4. References
Because this is a native macOS app, Apple documentation served as the primary standard, while Mobbin screens were consulted only for information layout. No third-party images are committed to the repository.

| Reference | What Was Adopted |
|---|---|
| [Apple Design Resources – macOS](https://developer.apple.com/design/resources/#macos-apps), [macOS 27 UI Kit (Figma)](https://www.figma.com/community/file/1651309434229735362/macos-27) | Kit preview images reviewed by coordinator: grouped form rows (label left; value, pop-up, toggle, ⓘ right) → Settings and menu bar popover row grammar |
| [HIG – Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars) | Primary actions and frequent controls in window toolbar; SF Symbols for icons; accent color only where meaningful |
| [HIG – Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) | All features reachable via menu bar commands and keyboard; Settings in a separate window |
| [Adopting Liquid Glass](https://developer.apple.com/documentation/TechnologyOverviews/adopting-liquid-glass) | Remove custom backgrounds; prefer standard controls; apply `glassEffect` only to floating elements; group adjacent glass in one container; support Reduce Transparency |
| [Mobbin: Translate (iOS)](https://mobbin.com/screens/307c9266-a99c-4f26-9e6d-13096999092b) | Group source and translation as a single conversational unit → each caption row = translation + source block. Chat bubbles omitted as unsuitable for a Mac reading surface |
| [Mobbin: Meta AI (iOS)](https://mobbin.com/screens/eb2873d4-983a-4d92-8211-af4da5625271) | Stronger typography for primary translation alongside source → medium/large translation, regular/secondary source |
| [Mobbin: Grain (web)](https://mobbin.com/screens/d2cca56d-fc5b-4127-997f-d5cd5aabf2b3) | Recording status and Stop in the top toolbar only; constrained reading width and margins for transcript; small header for speaker → toolbar Start/Stop & status, 1000pt reading width, spoken-side column |

The Translate screen and the Grain transcript screen (another screen from the same app) were verified directly via Mobbin search during this work; the Meta AI screen followed the description reviewed by the coordinator.
Followed the `swiftui-patterns` and `liquid-glass` guidelines from `build-macos-apps` (standard structure first, semantic color only, grouped glass, inspection using `.app` bundles).

## 5. Actual Verification

### 5.1 Build and SDK
- When linking a package with deployment target 26.0, SwiftPM (CLT) writes `sdk 26.0` into the executable's `LC_BUILD_VERSION`, causing macOS 27 to render it in 26-SDK compatibility mode. `scripts/sdk-link-flags.sh` passes `-platform_version macos 26.0 <actual SDK>` at link time, and `package.sh` verifies the output.
- `scripts/package.sh` output: `xcrun vtool -show-build dist/Maju.app/Contents/MacOS/Maju` → **minos 26.0, sdk 27.2**, codesign `Runtime Version=27.2.0`, clean-environment `--self-check` passed.

### 5.2 Tests
After adding the caption window's previous translation line, `MAJU_REAL_LOCAL=1 scripts/test.sh` passed 41 UI, 13 integration, and 66 core tests (building on the 35 UI and 55 core tests confirmed during GPT review of the clear-glass merge, adding 6 UI and 11 core tests for the previous translation line). After tightening the previous translation line to look only at the immediately preceding turn, `scripts/test.sh` passed 43 UI, 13 integration (2 real Whisper skipped), and 74 core tests. After adding the global shortcut ⌃⇧↩, 84 UI (+41 shortcut tests), 13 integration, and 74 core tests passed. After pre-release review follow-ups (`fn`, malformed key codes, ⌃↩), 95 UI (+11), 13 integration, and 74 core tests passed.
- Previous translation line (core `OverlayCaptionsTests` and `OverlayCaptionsSessionTests`): in rapid EN/KO exchanges, the prior turn remains visible even while the current caption is recognizing or awaiting translation; interims, translation updates, finals, corrections, and duplicate finals do not count as new turns; corrections to the retained caption update in place; failed, empty, or interim-only finals are not retained; late older translations do not revert the line; Live overlap (an earlier turn still streaming stays large and promotes when final, and late post-final redeliveries are not new turns); retraction; clearing. Session-path tests exercise real `InterpreterSession` event handling and translation scheduling to reproduce both local (holding one translation in flight) and Live overlap, asserting the exact previous-line transition sequence `[none, A, none, C]`. Additional repro tests added when tightening to the immediately preceding turn (8 core tests): after a real `"감사합니다."` ("Thank you.") (A), when subsequent turns are failed, pending, or unfinalized Live, the compact line stays empty rather than lingering on A (19 scenes compared at once; under the old rule, 9 consecutive scenes stuck on `"A 감사합니다."`); late-finishing B/C and corrections to A do not resurrect them; after C starts, an immediately preceding B finishing late promotes while an even later A cannot displace B; consecutive turns by the same speaker; retraction while a preceding turn is pending; matching local and Live session-path repros. Running these tests against the old rule produces 17 failures (expectations on 4 pre-existing tests that locked in the old rule were also updated).
- Previous translation line (UI `OverlayPreviousLineTests`): spoken side, translation, and VoiceOver text (including correction count); selected rows in default and rapid-turn samples; font-size bounds; **very long translations at narrow widths (260pt and 432pt) match the single-line height of short translations** (verified to fail if `lineLimit(1)` is removed); `--demo-rapid-turns` and `--demo-late-turns` only take effect with `--ui-demo` and clear completely with Clear Samples; both samples leave the compact line empty because the immediately preceding turn has not finished.
- Other UI tests: opacity of text colors on clear glass, contrast on white backgrounds, verbatim inclusion of scope ② copy without circled numbers in `"Name: statement"` format, distinct transmission descriptions across all four scopes, three distinct compact direction labels for narrow windows, identical Start/Stop labels across all windows, and ensuring accessibility/activation inspection flags only take effect with `--ui-demo`.

### 5.3 Interaction (`scripts/ui-interact.sh`)
Sent keyboard input (`scripts/ui-keys.swift`, `CGEvent.postToPid`) and Accessibility actions (`scripts/ui-ax.swift`) exclusively to the demo process, and read back state from the Accessibility tree.

| Input | Result (Accessibility Tree) |
|---|---|
| Launch | `"자동 감지"` ("Auto Detect") = selected, button `"통역 시작"` ("Start Interpreting"), always-on-top caption windows = 0 |
| ⌘3, ⌘↩ | `"한국어 → 영어"` ("Korean → English") = selected, button `"통역 정지"` ("Stop Interpreting"), only Korean captions arrive and group into one turn |
| ⌘1, ⇧⌘K | `"자동 감지"` ("Auto Detect") = selected, caption window opens, always-on-top caption windows = 1 |
| ⌘↩ | Button `"통역 시작"` ("Start Interpreting") |
| Click `"통역 옵션"` ("Interpreter Options") | Menu: Processing Engine (✓ `로컬 (이 Mac)` / `Gemini Live`), ✓ `Gemini 교정`, `마이크` ▸, `설정…` |
| `"네 가지 네트워크 범위 비교"` ("Compare four network scopes") | Four-scope popover with current scope checked |
| `"사전 교정 1건, 교정 전후 보기"` ("1 dictionary correction, view before/after") | Before/after correction popover |

VoiceOver labels were verified via the Accessibility tree dump (`scripts/ui-interact.sh`): each caption row reads as one sentence (`"영어 → 한국어, 번역, 상태, 사전 교정 N건"`, "English → Korean, translation, status, N dictionary corrections"); the toolbar exposes `"통역 시작"` ("Start Interpreting"), `"항상 위 자막 창"` ("Always-on-top caption window", checkbox), `"통역 옵션"` ("Interpreter Options", menu button), and full names on all three direction buttons. Issues uncovered by this dump (duplicate direction group name, missing roles on the privacy statement, input device, and caption window status) were fixed.

### 5.4 Representative Screenshots
Five representative active-window (`--demo-activate`) captures are stored in `docs/ui/`. Previous comparison shots, detailed interaction shots, and edge-case captures can be regenerated at any time with the scripts in §5.6.

| Screen | Screenshot | Verified |
|---|---|---|
| Main window (980×720, Light) | ![Main window](ui/main-light.png) | Liquid Glass toolbar items and tinted Start button, spoken-side column, 1 correction, recognizing state, bottom bar |
| Always-on-top caption window (clear glass) | ![Caption window](ui/overlay-clear-light.png) | White document, color gradient, and dark backdrop visible through the full sheet; top single-line previous translation; white translation and 90% white source with halo; red Stop pill |
| Menu bar popover | ![Menu bar popover](ui/menu-light.png) | Grouped row layout (Processing Engine pop-up, Correction switch, Microphone pop-up), one-sentence scope, menu-style actions |
| Settings › General | ![Settings General](ui/settings-light.png) | Grouped form, Direction segmented control, Processing Engine pop-up, Correction switch, scope row + ⓘ |
| Settings › Local Models | ![Settings Local Models](ui/settings-light-models.png) | Whisper turbo/q5 and Cohere Nano/2B selection and installation state |

Additional scenes—including narrow window (520×760), empty state (520×560), wide window (1320×760), readiness/error notices, caption window in Dark / Increase Contrast / Reduce Transparency / large text / rapid turns (`--demo-rapid-turns`) / late translations (`--demo-late-turns`) / tall window (`820×420`), and the correction popover—were also verified with `scripts/ui-shots.sh` and `scripts/ui-interact.sh`.

### 5.4.1 Global Shortcut UI and OS-Level Checks (`scripts/hotkey-check.sh`)
Initially passed 66 checks (0 failed, 0 skipped) on the `3251cbd` release binary. On the post-review follow-up `452cd96` release binary (`MAJU_DEMO_FROM=dist/Maju.app`, executable SHA-256 `92ceb665e8bd6dc8…`), passed 64 checks (0 failed, 2 skipped). The 2 skipped steps were those that refrained from sending ⌃⇧↩ because a live Maju instance was already holding that combo. The isolated demo (`--demo-hotkey-test`) registers only test-only keys ⌃⇧F16–F19 (using real ⌃⇧↩ only in the optional step).

Verified states: Settings › Shortcuts (registered / occupied by another app on first launch / rejecting ⌘↩ while recording / Reset to Default failure / rejecting `fn⌃⇧J` while recording) and menu bar popover (registered / unable-to-register warning).

Caption window on shortcut start (`scripts/shortcut-captions-check.sh`, 40 passed on build 68 release binary): verified the new "Caption Window" (`자막 창`) group toggle `AXCheckBox "단축키로 통역을 시작할 때 자막 창 열기"` ("Open caption window when starting interpretation via shortcut"), along with both real Carbon `⌃⇧F18` (37 passed on debug build) and demo-pid `⌘↩` (40 passed on release build) paths.

Accessibility tree: toggle `AXCheckBox "다른 앱에서도 단축키로 시작/정지"` ("Start/stop via shortcut from other apps too"), shortcut field `AXButton "전역 단축키" = Control-Shift-F18` ("Global shortcut"), `AXButton "기본값으로 되돌리기"` ("Reset to Default"), and status reading `"Control-Shift-F18 사용 중"` ("Using Control-Shift-F18"). In the `"통역"` ("Interpret") menu, `통역 시작 ⌘↩` ("Start Interpreting ⌘↩") is followed by a disabled informational item `"다른 앱에서도: ⌃⇧F18"` ("From other apps too: ⌃⇧F18") (read via Accessibility). The check script activates the toggle, shortcut field, Default, and Check Again via Accessibility.

### 5.5 Isolation Method
- `--ui-demo`: uses only synthesized scripts, inputs, translations, and Decisions. Preferences stay in memory only; Keychain, microphone, models, and network are never touched, and no menu bar status item is installed.
- `scripts/ui-demo.sh`: packages and launches under separate bundle identifier `app.maju.Maju.uidemo`. Setting `MAJU_DEMO_FROM=dist/Maju.app` reuses the packaged release binary directly.
- Inspection flags (all active only alongside `--ui-demo`): `--demo-activate` (active window appearance), `--demo-backdrop` (places a white-document, colored, and dark backdrop window directly behind the caption window), `--demo-reduce-transparency` / `--demo-increase-contrast` (overrides Reduce Transparency / Increase Contrast in this process's SwiftUI environment only, without altering system preferences), `--demo-settings-tab=…`.
- Caption window scenes are captured with `scripts/ui-capture.swift` (ScreenCaptureKit), compositing **only windows belonging to the demo process** at their exact on-screen positions. Other apps' windows, the desktop wallpaper, and the menu bar are excluded. If a window is still fading in (translucent) or not yet fully collected, capture retries (observed: rapid back-to-back captures once produced a translucent frame). Because the caption window is typically inactive in real use, these scenes do not activate the demo app.
- The demo disables window state restoration (via registration-domain defaults so nothing is written to disk). Previously, leftover window state from a force-killed demo caused the main window not to open or ignored requested sizes.
- The user's running Maju (`app.maju.Maju`) and its preferences were never modified.

### 5.6 How to Re-Capture
```sh
scripts/package.sh                                        # dist/Maju.app (includes sdk 27.2 verification)
MAJU_DEMO_FROM=dist/Maju.app scripts/ui-shots.sh /tmp/maju-shots     # 27 scenes (caption window alone: … overlay-tall-light overlay-clear-light overlay-clear-dark overlay-clear-contrast overlay-glass-reduced overlay-previous-large overlay-rapid-turns overlay-late-turns overlay-rapid-narrow)
MAJU_DEMO_FROM=dist/Maju.app scripts/ui-interact.sh /tmp/maju-interact  # Keyboard, menus, popovers, Accessibility tree
```
When the display locks or sleeps, windows stop rendering and captures come out blank or inactive. This happened during the run, so Dark-mode main window, Settings › Privacy (Dark), and Reduce Transparency main window final shots were not included in this document (the scenes remain in `ui-shots.sh`).

## 6. What Was Not Verified
- System-wide "Reduce Transparency" and "Increase Contrast" are user preferences and were not toggled on. Both were checked only via SwiftUI environment overrides in the demo process (caption window screenshots); system-drawn toolbar and menu adaptations were not verified. Increase Contrast for the main window was verified by color math (§3.7) only.
- The caption window was not dragged or edge-resized with the physical mouse (to avoid moving the user's cursor). Synthetic drags sent to the demo process and Accessibility resize (`AXSize` is not settable) both left the window unmoved both before (`5e18414`) and after these changes. Window scene modifiers (`.plain`, `.floating`, `.windowResizability(.contentMinSize)`, `.windowBackgroundDragBehavior(.enabled)`) were untouched, while initial placement switched to saved position/size (§3.3.2). Position/size persistence was checked via Accessibility positioning (`AXPosition`) and in-process window resizing (`--demo-overlay-resize`), while physical mouse live-resize (saving once resizing ends) and multi-display layouts were verified by unit tests only.
- Caption window interactions were verified via Accessibility actions and menu shortcuts: Start/Stop (press, ⌘↩), ⇧⌘K close/open, smaller/larger text buttons, correction popover, and showing "Jump to Latest" (`최신 자막으로`) when scrolled up. Sending ⌘↓ and ⌥⌘± to an inactive app did not respond in either old or new builds (window-local shortcuts only fire when active), so Accessibility presses were used instead.
- The caption window was not re-captured on a Retina (2×) display. Pure-white backdrop measurements (§3.7) were taken on a temporary backdrop build not committed to the repo.
- Live VoiceOver speech playback and Tab traversal order with "Keyboard Navigation" enabled were not run interactively. Accessibility labels and roles were checked via the Accessibility tree, and shortcuts via keyboard events.
- The native popover chrome hanging beneath a real menu bar status icon was not captured; the demo hosts the same `MenuBarView` in a regular window.
- Real Whisper, Gemini Live, and a real microphone were not exercised (out of scope for this review). Those paths are covered by the existing passing integration tests and README §Verification Status.
- The `--demo-captions` sample banner on the real app path (1 shot in the earlier doc) was not re-captured in the new UI. It uses the same notice row component with `"표본 자막 · 실제 인식 결과 아님"` ("Sample captions · not real recognition results") and `"표본 지우기"` ("Clear Samples") (behavior covered by `MajuUITests`).
- ⌘+ is ⇧⌘= on an English keyboard layout; other keyboard layouts were not tested.
- Global shortcut: physical keypresses, hardware key auto-repeat, and interactive VoiceOver use of the recorder were not exercised. Shortcut glyphs for other keyboard layouts were verified only by transforming against installed French, German, and Korean keyboard data (unit tests) and this Mac's 2-Set Korean + ABC layouts without actually switching the active input source. First-launch registration of the real default ⌃⇧↩ was checked in the isolated demo (separate bundle identifier), and was not launched in the user's app process (`app.maju.Maju`).
