**English** · [한국어](ko/PROGRESSIVE.md)

# Progressive Translation — Advancing Long Utterances in Place

> The measurements and checks in this document were run when the app was named Maru (마루). Commands, paths, identifiers, and sample sentences have been updated to the current name (`maju`, `Maju`, `MAJU_`, `app.maju.Maju`, '마주' / Maju). During the original runs, they were `maru`, `Maru`, `MARU_`, `app.maru.Maru`, and '마루' (Maru), and quoted recognition outputs and confirmation dialog text also used that name.

This document describes how translations keep advancing on the same caption row (same UUID) during continuous long speech—even without punctuation, pauses, or silence—and the evidence behind it.
Code: `Sources/MajuCore/ProgressiveDraft.swift` (pure planning), `Sources/MajuCore/TranslationScheduler.swift` (async work & Live deadlines), `Sources/MajuCore/CaptionStore.swift` (`applyPreview`, tracking Live translation origin). Harness: `Sources/maju-translation-bench`.

## 1. Rules

### Local Processing — In-Progress Row
- **Before:** Whenever the source hypothesis changed, the **entire accumulated source text** was translated sequentially (one in-flight request per caption, advancing to the latest on completion). Near the end of a 45 s utterance, a single translation took over 1.5 s, leaving on-screen translation updates stalled for just as long (measured on this Mac: Apple Translation takes ~0.13 s + 11 ms per English word, 18 ms per Korean word/eojeol; sending concurrent calls to the same session barely speeds this up).
- **Now:** The hypothesis is split into words and committed from the front in **clause/sentence units**:
  - **Commit condition:** Words up to a boundary (`. ? !`, or `, ; :`) match **between the previous hypothesis and the current hypothesis** (normalized: lowercase, letters/digits/question marks only), and more words have arrived after the boundary. Units containing numbers, negation, or dates must remain stable across **three hypotheses**.
  - A trailing period at the end of a hypothesis is not treated as a boundary (Whisper partials often append a period at the end).
  - Comma boundaries require a minimum length (3 English words, 2 Korean eojeols) and must not split numbers, dates, negations, or auxiliary verbs (never splitting inside `"Thursday, March 15th, at 10"`, and never splitting when the next word is `not`/`않`/`마세요`, etc.).
  - When a tail grows long without punctuation (≥ 14 English words, ≥ 8 Korean eojeols), it commits before `but`/`so`/`because`/`and`+subject or after Korean clause endings such as `-는데`/`-지만`/`-니까`/`-습니다`. If none exist, and only for very long tails (≥ 26 English words, ≥ 16 Korean eojeols), it splits at a stable word boundary (excluding positions next to articles, prepositions, or numbers). **All splits are preview-only**; finalization always re-translates the full utterance, so nothing is permanently split and no new row is created.
- Committed units are translated once and reused (cached translations are reused verbatim for the same source text); **only the changing tail** is re-translated.
- The tail is translated **with the immediately preceding committed unit included as context** (when that unit is ≤ 24 English words or ≤ 14 Korean eojeols). Assembly uses `"translations of units 0..<k-1 + translation starting from unit k-1"`, so the context unit is never shown twice. Measured example (Apple Translation): translating `"We only need fifty after the Orion review."` alone yields `"…오십만만 필요합니다"` ("…only five hundred thousand…"), whereas prepending the prior sentence `"Please don't ship fifteen units yet."` as context yields `"…오십 개만 필요합니다"` ("…only fifty units are needed", matching the full-utterance translation).
- Only one translation runs at a time per caption (coalesced); upon completion, the next task is chosen from the latest state (any untranslated committed unit preceding the tail → then the tail). When no displayable combination exists yet (initial preview, or start of a Live preview), everything from the first untranslated unit to the end is translated in one shot so it appears right away. Units committed while a Live row is not previewing are coalesced into a single unit so that when previewing begins, it catches up in one or two calls.
- Comparison normalization (`MeaningText`) ignores case, punctuation, whitespace, and thousands-separator commas, but **preserves meaning-changing numeric punctuation** (`1.5 ≠ 15`, `−15 ≠ 15`, `10:30 ≠ 1030`, `3-5 ≠ 35`, `50% ≠ 50`; `"15." = "15"`, `"12,000" = "12000"`). Thus if `1.5` in a committed clause is revised to `15`, that clause's cached translation is invalidated; likewise, a change solely in numeric punctuation in a Live translation counts as a new Live translation.
- Trailing words at the end of the tail whose meaning could flip when followed by a negation or number (Korean `"-지"`/`"-지는"`, English auxiliary verbs, trailing number/date words) are held back from the preview until the next word arrives. `"열다섯 개는 보내지"` ("fifteen units, don't send [incomplete]") translates only `"열다섯 개는"` (avoiding showing the opposite meaning such as `"I've still sent fifteen"` before `"보내지 마세요"` arrives); `"We only need fifteen"` → `"We only need"`.
- Displayed sentences are built only from **non-overlapping assemblies**: translations of committed units `0..<k` + a tail translation continuing from `k`. The display updates only when a newer assembly is ready, so slow translations leave the previous text intact (no reverting to blank or rolling back), and the same source span is never translated twice on screen.
- If ASR revises an already-committed earlier clause (its normalized words change), cached translations from that clause onward (including the tail) are discarded and re-translated; the currently displayed sentence stays on screen in the meantime. If the auto-detected language changes, everything is discarded.
- Previews are applied exclusively through `CaptionStore.applyPreview`. Because it does not increment `translatedRevision`, a preview is never treated as the "current translation" (`isTranslationCurrent`).

### Final Row
- Finalization **always re-translates the entire utterance in one shot, even when the final source is identical to the last hypothesis** (authoritative translation, `TranslationOrigin.local`). While this runs, the preview stays on screen with an "Updating translation" ("번역 갱신 중") label. Preview results that finish after finalization are never applied.
- Correction (`Decision`) and caption lifecycle rules are unchanged. The "translation before correction" in the correction record uses the authoritative translation if it has finished by then.

### Gemini Live — In-Progress Row
- When source text is present but there has been **no useful Live translation progress** (a new Live translation whose letters or digits changed) for 2 s, progressive previewing starts using Apple Translation on this Mac. Once started, it continues immediately on every source update.
- The deadline is an **absolute timestamp**: `"time when the source first advanced after the last translation progress + 2 s"`. Frequent source updates, repeated identical Live translations, or punctuation-only Live translation updates do not push back the deadline. A non-empty but stale accumulated Live translation does not count as progress either.
- When a genuinely new Live translation arrives, Live wins (never concatenated with the preview), and any locally requested preview started earlier is discarded (`nativeSequence` fencing). Repetitions of the same Live translation do not revert the preview. If Live stalls again while the source advances, previewing resumes after a fresh deadline.
- Final and corrected results are never overwritten by late local results. If a final row arrives with no Live translation, the full source is translated locally as a fallback (same as before).
- **Never reverting a final row to a stale Live fragment:** The store remembers the source text (`MeaningText`) covered by the last genuinely new Live translation. Because the bridge emits both accumulated source and accumulated translation even when only one side changed, if the same Live translation arrives again after the source has meaningfully advanced, it is not re-applied as the translation of the current source. Thus, if Live translates only the first clause, the source advances into a second clause, and finalization arrives on timeout/stop carrying that same first-clause translation, the UI preserves the preview (or the Live translation so far) and **runs a full-source local fallback translation**. The same applies to a late-revised final source. If a genuinely new Live translation arrives at finalization, it takes precedence over any pending fallback (discarding a late-finishing fallback); if the final carries the same Live translation with an unchanged source (aligned), the Live translation stands as-is (no translator call). For rows where the translation arrived before the input transcript, the late-arriving source is treated as the transcript of that same audio. If the fallback fails (e.g., missing language pack), the row completes with the Live translation carried by the final update (previous behavior); if there was no Live translation at finalization, it displays as failed as before.
- Previews use `TextTranslator` (Apple Translation, on-device) only. Zero Gemini audio, Google requests, or `Decision` calls are added. `Decision` still runs on final rows only, as before.
- If a language pack is missing (translator throws `notInstalled`), previewing is silently turned off for that direction and Live continues untouched (no error shown, no retry loop).
- **If the server sends neither input transcripts nor translations, no preview can be generated** (there is no source text). In real Gemini 4 Live QA (2026-12-06, [GEMINI-LIVE-QA.md](GEMINI-LIVE-QA.md)), input transcription arrived once at the end of each utterance almost simultaneously with the first translation chunk, so previews would rarely appear in such sessions. Previews help only when input transcripts stream incrementally during speech while translations lag behind.

## 2. Measurement Method

- **Environment:** This Mac (Apple M6, macOS 27.2.1), Command Line Tools Swift 6.4.2, release build. The Maju app was not running during measurements.
- **Samples:** The same WAV files produced by `maju-local-bench samples` via `say` (English `en-long` 45.3 s, Korean `ko-long` 38.8 s, and 9 short dialogues). Mixed with deterministic −62 dBFS room noise and fed in **100 ms chunks at real-time speed** (0.8 s leading noise, continuous noise after speech ends).
- **Path:** Production `InterpreterSession` → `LocalEngineAdapter` (Whisper large-v3-turbo, Metal) → `CaptionStore` → `TranslationScheduler` → `MacTranslatorAdapter` (installed Apple Translation). The displayed value (the store's translation slot) was recorded every 5 ms. The legacy standalone bench translator was not used.
- **Before vs. After:** `before` = baseline commit `1dd02f6` checked out verbatim with only the same harness files added and built. `after` = this branch. Run back-to-back with the same settings, samples, and noise seeds; long utterances were run twice each (Run 1 includes the process's cold first Apple Translation call).
- **Metrics** (all measured from speech onset = timestamp when the first −45 dBFS frame is "spoken"):
  - *First translation:* First time the translation slot shows at least 2 alphanumeric/letter characters.
  - *Max gap without translation update:* Longest interval during speech between alphanumeric/letter changes in the translation slot (including onset → first change and last change → end of speech). Punctuation-only changes are not counted.
  - *EOS → final / EOS → authoritative translation:* Time from end of speech to final source text / full authoritative translation appearing on screen.
  - *Final = direct full translation:* Whether the displayed final translation matches feeding the final source text into Apple Translation in a single call afterward.
  - *Preview ≈ final:* Character similarity (1 − edit distance / length) between the preview immediately before finalization and the final translation.

Reproduction:
```sh
swift run --package-path Packages/LocalKit -c release maju-local-bench samples /tmp/maju-samples
swift build -c release --product maju-translation-bench
.build/release/maju-translation-bench local /tmp/maju-samples 2 --out /tmp/local-after.json   # 2 runs of long utterances
.build/release/maju-translation-bench short /tmp/maju-samples                                  # short utterances, auto & fixed
.build/release/maju-translation-bench live /tmp/maju-samples                                   # simulated Live timelines
.build/release/maju-translation-bench edge                                                     # controlled hypotheses
# Local recognition model selection (default turbo): --model q5|cohere-2.0-nano|cohere-2.0 — model comparison in docs/COHERE.md
# Before: git archive 1dd02f6 | tar -x -C /tmp/before; copy Sources/maju-translation-bench and add to Package.swift:
#   .executableTarget(name: "maju-translation-bench", dependencies: ["MajuCore", "MajuEngines", .product(name: "LocalKit", package: "LocalKit")])
#   then run the same commands (set MAJU_BENCH_BUILD=before to label the table)
```

## 3. Results (2026-12-08, Final Code)

### 3.1 Long Utterances, Local, Auto Language, Real-Time (Before → After, Run 1 / Run 2)

| Metric | EN 45 s Before | EN 45 s After | KO 39 s Before | KO 39 s After |
|---|---|---|---|---|
| Rows (same UUID) | 1 / 1 | 1 / 1 | 1 / 1 | 1 / 1 |
| First source (Whisper first partial) | 1.13 / 1.09 s | 1.11 / 1.09 s | 1.12 / 1.09 s | 1.09 / 1.16 s |
| First translation | 2.31 / 1.27 s | 2.17 / 1.28 s | 1.54 / 1.27 s | 1.48 / 1.31 s |
| Max gap without translation update (incl. start) | 2.74 / 2.36 s | 2.17 / 1.57 s | 2.55 / 2.58 s | 2.70 / 2.55 s |
| Same, after first translation | 2.74 / 2.36 s | **1.56 / 1.57 s** | 2.55 / 2.58 s | 2.70 / 2.55 s |
| Median update interval | 1.01 / 0.95 s | **0.58 / 0.62 s** | 0.86 / 0.97 s | **0.58 / 0.59 s** |
| Translation updates during speech | 42 / 41 | 64 / 62 | 40 / 40 | 51 / 53 |
| EOS → final source | 1.59 / 1.47 s | 1.36 / 1.33 s | 1.34 / 1.26 s | 1.32 / 1.29 s |
| EOS → authoritative translation | 4.09 / 3.88 s | **3.14 / 3.14 s** | 2.76 / 3.72 s | 3.41 / 3.03 s |
| Translator calls / source chars | 44 / 12,074 · 44 / 11,872 | 83 / 10,096 · 84 / 9,276 | 48 / 5,640 · 50 / 5,894 | 70 / 3,912 · 71 / 3,691 |
| Total translator busy time | 45.2 / 45.0 s | 41.0 / 39.6 s | 37.0 / 37.0 s | 28.4 / 29.5 s |
| Reverted to blank | 0 | 0 | 0 | 0 |
| Final = direct full translation | Yes | Yes | Yes | Yes |
| Preview ≈ final | 0.87 / 0.88 | 0.72 / 0.69 | 0.95 / 0.91 | 0.81 / 0.83 |

- **English:** Longest stall after the first translation dropped from 2.4–2.7 s → 1.6 s, median update interval dropped from 1.0 s → 0.6 s, and EOS → authoritative translation improved from 3.9–4.1 s → 3.1 s (previously, a late cumulative full translation took nearly 1.5 s, forcing the final translation to queue behind it). Roughly 20% fewer characters were translated.
- **Korean:** Median interval dropped from 0.9 s → 0.6 s, but **the max gap was unchanged** (2.55–2.70 s). The cause is recognition, not translation: in both builds, around 3.6 s into speech, Whisper emitted no new words—only editing `"주셨습니다"` → `"주셔서 감사합니다"` (identical translated meaning) and punctuation—until emitting the next word at 5.9 s. EOS → authoritative translation varied across runs (before 2.76/3.72 s, after 3.41/3.03 s; mean 3.24 → 3.22 s), so no difference can be claimed.
- **Startup effects:** Run 1's 2.2–2.3 s first translation for English comes from the process's first Apple Translation call (1.1–1.2 s cold session vs. 0.15–0.18 s warm) and is identical in both builds. The ~1.1 s to first source is Whisper's first partial (0.45 s after onset + decode) and did not change.
- **Regressions:** `Preview ≈ final` dropped from 0.87–0.95 → 0.69–0.83. Because previews are stitched from clause-level translations, wording differs more from the full-utterance translation, so finalization rewrites more of the sentence than before (final content matches direct full translation in both builds). Translator call counts increased (44–50 → 70–84; total character count and busy time decreased).

### 3.2 9 Short Utterances, Local, Auto / Fixed Direction (Median, Before → After)

| | First translation | EOS → final source | EOS → authoritative translation |
|---|---|---|---|
| Auto | 1.29 → 1.28 s | 1.24 → 1.25 s | **1.39 → 1.50 s** |
| Fixed | 0.95 → 0.93 s | 1.23 → 1.21 s | **1.25 → 1.48 s** |

- All 18 runs produced 1 row, 0 blank reverts, final = direct full translation, and 0 missed key terms (numbers, dates, negations).
- **Slower metric:** Median EOS → authoritative translation increased by 0.1–0.2 s. Previously, when the final source matched the last hypothesis (14 of 18 cases), that hypothesis's translation was reused directly as final; now, as required, finalization always re-translates the entire utterance (final → authoritative translation 0.11–0.35 s). In the meantime, the screen keeps showing the same preview alongside "Updating translation" ("번역 갱신 중"). For `"네."`/`"Yes."`, first translation is `"—"` because the translation (`"네"`) is a single character and does not reach the 2-character metric threshold.

### 3.3 Simulated Live Timelines + Real Apple Translation (Before → After)

A network-free engine (`TimelineLiveEngine`) was injected into the session, spacing source words evenly across the utterance duration and sending cumulative input transcripts every 1.2 s. Simulated Live translations were pre-translated with Apple Translation (not Gemini output). The deadline is the production 2 s value.

| Sample | Timeline | First translation | Max gap during speech | Max gap after first translation | EOS → authoritative translation | Local calls (after) |
|---|---|---|---|---|---|---|
| EN | Live translation only after speech ends | 46.1 → **3.4 s** | 45.3 → 3.4 s | — → 1.5 s | 6.0 → 6.0 s | 50 |
| EN | Stalls after first sentence (stale cumulative) | 4.8 → 3.8 s | 40.5 → **3.8 s** | 40.5 → 3.6 s | 5.5 → 5.5 s | 47 |
| EN | Repeats stalled translation verbatim every 200 ms | 4.8 → 3.7 s | 40.5 → **3.7 s** | 40.5 → 3.6 s | 5.5 → 5.5 s | 47 |
| EN | No Live translation (final local fallback) | 49.4 → **3.7 s** | 45.3 → 3.7 s | — → 1.5 s | 4.1 → 3.4 s | 51 |
| EN | Trails by 1.5 s per sentence | 4.8 → 3.4 s | 6.0 → 4.0 s | 6.0 → 4.0 s | 2.0 → 2.0 s | 23 |
| KO | Only after speech ends | 39.6 → **3.5 s** | 38.8 → 3.5 s | — → 1.3 s | 6.0 → 6.0 s | 40 |
| KO | Stalls | 6.0 → 3.7 s | 32.8 → **3.7 s** | 32.8 → 3.6 s | 5.5 → 5.5 s | 38 |
| KO | Repeats | 6.0 → 3.7 s | 32.8 → **3.7 s** | 32.8 → 3.6 s | 5.5 → 5.5 s | 38 |
| KO | None | 42.1 → **3.7 s** | 38.8 → 3.7 s | — → 1.4 s | 3.3 → 2.8 s | 42 |
| KO | Trails by 1.5 s | 6.0 → 3.4 s | 7.2 → 4.1 s | 7.2 → 4.1 s | 2.0 → 2.0 s | 18 |

- Preview first translation ≈ first input transcript (1.2 s) + 2 s deadline + 0.2 s translation. Repeated events match the stalled timeline, confirming they do not push back the deadline.
- EOS → authoritative translation is unchanged on timelines that deliver a Live final (Live final wins). When Live translations update less frequently than every 2 s—as in "Trails by 1.5 s"—previews step in between updates and alternate with Live text (per the rules: new Live translations win, and a 2 s stall triggers a preview).
- Across all timelines: 0 blank reverts, 1 row.

### 3.4 Controlled Hypotheses (Real Apple Translation, Session Path, 0.9 s per Hypothesis)

| Case | Before preview | After preview | Final (both) |
|---|---|---|---|
| "아직 열다섯 개는 보내지" ("fifteen units, don't send [incomplete]") | "I've still sent fifteen of them." (opposite meaning) | "Fifteen are still open" (trailing "보내지" held back until next word) | — |
| Final hypothesis "…보내지 마세요. 오리온 검토 후에 쉰 개만 필요해요." ("…don't send. We only need 50 after the Orion review.") | "…Only six are needed…" | "…Only six are needed…" (preceding sentence context) | "Please don't send fifteen yet. Only six are needed after Orion's review." |
| "Please don't ship fifteen units yet. We only need fifty after the" | "…오십 개만 필요합니다." ("…only fifty units are needed.") | "…오십 개만 필요합니다." (preceding sentence context) | "…오리온 리뷰 이후에는 오십 개만 필요합니다." ("…after the Orion review, only fifty units are needed.") |
| "…We only need fifteen" (trailing number) | "…열다섯 개만 필요합니다." ("…only fifteen units are needed.") | "…우리는 필요합니다" ("…we need"; trailing number held back until next word) | — |
| "…to Thursday, March" / "…March 15th" | "3월 목요일로" / "3월 15일 목요일로" | "목요일로" ("to Thursday"; date word held back until next word) | "3월 15일 목요일 오전 10시로" ("to Thursday, March 15 at 10 AM") |
| 4 hypotheses revising across comma ↔ period & clause boundaries | Full translation each time | Same sentence | Same |

- In all four cases, finalization re-translated the full utterance even when the final source matched the last hypothesis (authoritative flag `true`), replacing the preview.
- **Apple Translation's own error** (unrelated to scheduling): Both before and after translate `"아직 열다섯 개는 보내지 마세요. 오리온 검토 후에 쉰 개만 필요해요."` as `"Only **six** are needed"` (`쉰` = 50). Because finalization uses the full-utterance translation by requirement, this error remains visible. Translating the second sentence by itself yields `"only fifty dogs are needed"` (`개` [unit counter] misread as `개` [dog], observed in a build prior to adding context).

### 3.5 Behaviors Verified by Tests (Deterministic)

- `ProgressiveDraftTests` (17): two-/three-hypothesis commits, trailing period handling, date-comma protection, 3-hypothesis rule for numbers/negations, earlier-clause revision invalidation, non-overlapping clause-boundary revisions, language changes, `but`/`so` and `-는데` boundaries, temporary boundaries for very long tails, Korean numeral/negation detection, holding back trailing `"-지"`/auxiliaries/numbers, context unit cap, coalescing and catch-up.
- `ProgressiveLocalTests` · `ProgressiveLiveTests` · `ProgressiveSessionTests` · `StaleNativeFinalTests` (manual clock, 27): unit reuse, full re-translation on finals with unchanged source, short utterances, no blanking/reverting during slow translations, earlier-clause negation/number revisions, late results after clear, late previews after final, exact 2 s deadline (even with source arriving every 0.19 s), repeated or punctuation-only Live translations, new Live translation winning (discarding late local results), final Live translation, fallback when Live translation is absent, missing language pack, steady Live translations (0 local calls), deadline cancellation, session path (`Decision` only on final), no previews after stop, 5 stale-Live-fragment final cases (with/without preview, late-revised final source, new Live translation taking precedence, aligned final), output arriving before input, fallback failure, and numeric punctuation.
- `ProgressiveWireTests` (5, real `GeminiBridge` → `127.0.0.1` mock server socket): delayed Live translation → preview → Live wins (no mixing); repeated stale Live translation in scope ④ → deadline counted from first source advancement, 0 `Decision` calls during preview, 1 full-source fallback + 1 `Decision` at final; no Live translation → full fallback on stop; server sends no transcripts at all → no preview possible; **no change in socket request counts across all four scopes** (① 0 bytes; ② 3 `Decision`; ③ 1 WS · 1 setup · 18 audio · 1 `audioStreamEnd`; ④ ③ + 3 `Decision`; preview text never appears in any outbound request).
- `RealLocalTests.realProgressiveEnglish` (`MAJU_REAL_LOCAL=1`): real Whisper turbo + Apple Translation at 4× input speed. 1 row, 7 previews, final = direct full translation, 1 full-translation call.
- `PresentationTests.progressivePreview`: displays the preview + "Updating translation" ("번역 갱신 중") instead of "Translating…" ("번역 중…") while a final row awaits its full translation.

## 4. Real / Simulated / Unverified

| Item | Status |
|---|---|
| Local progressive translation (Whisper turbo + Apple Translation + production session) | **Real (synthesized speech, real-time)** — §3.1, §3.2, `RealLocalTests` |
| Preview text on controlled hypotheses | **Real Apple Translation**, simulated hypothesis sequence — §3.4 |
| Live preview timing rules | **Simulated** (manual clock, injected engine) — deterministic tests |
| Live boundaries (WebSocket frames, request counts, row structure) | **Real `GeminiBridge` client + loopback mock server** — `ProgressiveWireTests` |
| Live latency metrics | **Simulated timelines + real Apple Translation** — §3.3 (Live translation strings came from Apple Translation) |
| Missing language pack | **Simulated** (translator throwing `notInstalled`). The packs on this Mac are installed and were not deleted. |
| Real Google Gemini 4 Live | **Unverified**. Not run because no approved key usable without triggering a credential prompt was available (no Keychain confirmation dialog was triggered). In 2026-12-06 QA, input transcription arrived once at the end of each utterance almost simultaneously with the first translation chunk, so previews are expected to rarely appear in such sessions. Whether input transcripts stream incrementally during speech was not verified. |
| Human voices, real microphones, caption-window screenshots | **Unverified** (UI covered only by `CaptionPresentation` unit tests) |

## 5. Limitations

- Previews are drafts. Because they are translated clause by clause, wording can differ from the full-utterance translation (§3.1 `Preview ≈ final`) and is rewritten at finalization. Context is limited to the single immediately preceding committed unit (when short).
- A hypothesis containing only a Korean verb stem (`"열다섯 개는 보내"`) may briefly display an inverted-meaning preview (`"Send fifteen…"`) because it is impossible to know whether `"-지 마세요"` will follow. Words ending in `"-지"` are held back.
- Intervals where recognition emits no new words (§3.1 Korean at 3.6 s) cannot be shortened by translation scheduling.
- Authoritative translation for short utterances became 0.1–0.35 s slower (because full re-translation always runs).
- **Live:** Because a new Live translation wins immediately, when Live translation first begins streaming after a long preview, a shorter Live sentence may briefly appear. If Live updates less frequently than every 2 s, Live text and previews alternate. Previews carry no source-origin badge on screen (they are used only for in-progress rows).
- **Live:** When the source advances meaningfully after a repeated Live translation and finalization falls back to translating the full source locally, that row's final translation comes from Apple Translation rather than Gemini. If late input revises the source after finalization, that row stays large in the caption window until the fallback finishes (~0.2–1.5 s).
- For rows where output arrives before input transcription, only the first arriving source text is treated as the transcript for that same audio; any further source advancement after that is treated as making the Live fragment stale.
