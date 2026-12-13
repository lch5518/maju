**English** · [한국어](ko/LOCAL.md)

# Maju Local Engine — LocalKit

> The measurements and checks in this document were run when the app was named Maru (마루). Commands, paths, identifiers, and sample sentences have been updated to the current name (`maju`, `Maju`, `MAJU_`, `app.maju.Maju`, ‘마주’). During the original runs, these were `maru`, `Maru`, `MARU_`, `app.maru.Maru`, and ‘마루’, and the quoted recognition outputs and confirmation dialog text also used that name.

> Installation, recognition pipeline, and measurements for the optional Cohere Transcribe 2.0 Nano and 2B (Core ML, FluidAudio) models are in [COHERE.md](COHERE.md). This document covers the Whisper (whisper.cpp) models.

This is Maju's offline path. It transcribes English and Korean speech with whisper.cpp (Metal GPU) and translates EN↔KO with macOS's built-in Apple Translation. Both recognition and translation run without network access; the network is only used when installing models for the first time.

- Package: `Packages/LocalKit` (product/module `LocalKit`, swift-tools-version 6.2, macOS 26+)
- Default model: **`turbo` = whisper large-v3-turbo (F16)**. `q5` = q5_0 quantized variant of the same model. There is no automatic downgrade.
- Model location: `~/Library/Application Support/Maju/Models` (shared across all Maju builds on this Mac; `Maru/Models` from the previous name Maru is migrated here on first app launch)
- All figures in this document were measured on **this Mac (Apple M6, 32 GB, macOS 27.2.1, Command Line Tools–only Swift 6.4.2)** using the real Metal recognizer and real Apple Translation. Inputs are **synthesized speech** generated with `say` (see "Unverified / Limitations" below).

## Summary — Default and Rationale

| | turbo (default) | q5 |
|---|---|---|
| File / resident memory | 1.62 GB | 0.57 GB |
| 5 s sentence decode (warm, Metal) | ~0.37–0.45 s + EN/KO detect 0.30 s | ~0.35–0.41 s + detect 0.33 s |
| Streaming warm median (Run B, final code): first interim / EOS→final / EOS→translated caption, auto language | 1.14 s / 1.26 s / 1.71 s | 1.19 s / 1.24 s / 1.61 s |
| Same, fixed direction | 0.83 s / 1.25 s / 1.58 s | 0.83 s / 1.18 s / 1.53 s |
| Same, auto cold (first decode & first translation in process) | 1.13 s / 1.27 s / 1.65 s | 1.14 s / 1.26 s / 1.63 s |
| Source keyword misses (Run B, out of 27 samples) | "제미니" (Gemini) in `ko-names`, all 3 passes (all other names, numbers, negations, and "네" ["yes"] correct) | Same |
| Observed numeric errors | None | "쉰 개" (50) → "5개" (5) (4/4 offline 5 s decodes); loss of punctuation and capitalization in one long English window (both Run A and Run B) |

- **The default is `turbo`.** On this M6, `q5` has the same encoder compute so decoding is not faster, and the streaming median difference (−0.05 to +0.1 s) is within run-to-run variance. Meanwhile, a quantity error ("쉰 개" [fifty] → "5개" [5]) repeated only on `q5`. `q5` is an explicit user option when 1 GB less disk and memory is needed, and is never switched to automatically.
- Most of EOS→final is the **conservative 0.8 s endpoint wait**. Actual decoding takes 0.35–0.5 s. Translated captions add an Apple Translation call of 0.06–1.8 s (median ~0.3 s).
- All numbers were measured by pushing `say`-synthesized speech **at real-time pace**. Real human voices and real microphones have not been measured yet (§8).


## 1. Pinned Upstreams (Pins & Digests)

| Item | Source | Pinned Value |
|---|---|---|
| whisper.cpp binary | GitHub release `ggml-org/whisper.cpp` **b5454** = same commit `d1be6fde11ac6e0407606b4e42fe72d34add8037` as stable tag **v1.9.5** | `whisper-b5454-xcframework.zip`, SHA-256 `e57f8c48933000acabc13bb913fbe82805d483a2deff692cc6738836bd92393b` (SwiftPM `binaryTarget` checksum, identical to GitHub asset digest) |
| turbo weights | Hugging Face `ggerganov/whisper.cpp` commit `5359861c739e955e79d9a303bcbc70fb988958b1` | `ggml-large-v3-turbo.bin`, 1,624,555,275 B, SHA-256 `1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69` |
| q5 weights | Same HF commit | `ggml-large-v3-turbo-q5_0.bin`, 574,041,195 B, SHA-256 `394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2` |

- The latest stable tag is v1.9.6 (2026-11-23), but there is no official XCFramework built from that commit. We therefore selected **v1.9.5 / b5454, where the tag commit and binary commit match**. (b5907 is a prerelease from a different commit just before v1.9.6.)
- Model URLs are pinned down to the revision in the form `…/resolve/<commit>/<file>`. The installer moves files atomically only after verifying both size and SHA-256.

## 2. Packaging — Linking, Embedding, Signing

`whisper.framework` is an official **dynamic** framework (ad-hoc signed, universal arm64/x86_64) built with `GGML_METAL_EMBED_LIBRARY`, so the Metal shader *source* is embedded in the binary. As a result, `.metallib` resources, Xcode, and the Metal toolchain are all unnecessary; shaders are compiled at runtime.

- `swift build` / `swift run`: works out of the box. SwiftPM places `.build/<config>/whisper.framework` next to the executable and adds an `@loader_path` rpath.
- `.app` bundle (handled by UI, applied and verified):
  1. `cp -R .build/<config>/whisper.framework Maju.app/Contents/Frameworks/`
  2. `install_name_tool -add_rpath @executable_path/../Frameworks Maju.app/Contents/MacOS/Maju`
  3. Sign the framework first, then sign the app. For Developer ID distribution, use the same signing identity with `--options runtime --timestamp`. Under ad-hoc + Hardened Runtime, library validation rejects the framework because Team IDs differ, so add `com.apple.security.cs.disable-library-validation` to ad-hoc builds only.
- Build bootstrap: the first `swift build` downloads the 65.8 MB XCFramework from GitHub (checksum-pinned).
- Assumes a non-sandboxed app, since the model folder is shared with other Maju builds.
- **Shutdown safety**: If the process exited while a cached whisper context was still alive, ggml's static Metal device destructor threw `GGML_ASSERT([rsets->data count] == 0)` causing SIGABRT (exit 134) (reproduced by QA). LocalKit registers an `atexit` hook on first model load. The hook aborts any in-progress decode, waits for it to finish, and frees the context. Because `atexit` runs LIFO, it executes before the framework's static destructors. Both exiting after `stop()` and **`exit(0)` while listening** were confirmed to exit 0 (`maju-local-bench stop`, `quit-while-listening`). No separate shutdown hook is needed in the UI.

### Cold/Warm Load (Measured)

| Scenario | Model Load | Notes |
|---|---|---|
| First load on this Mac (first run right after install) | turbo 8.25 s | Runtime compilation of embedded Metal source (`compile_all`, ~30 libraries) |
| New executable with a different name (equivalent to an app update) | turbo 6.79 s | macOS Metal shader cache is per executable → a new binary is cold again |
| Relaunch of the same executable (shader cache warm) | turbo 0.53–1.57 s, q5 0.24–0.28 s | Model file is likely in the OS page cache (disk-cold requires `sudo purge` and was not measured) |
| Same-process stop→start | 0 ms | `EngineCache` retains the context |
| First Apple Translation call | 1.5 s | Session creation + translation daemon warm-up; subsequent calls 0.06–1.8 s |

When the local engine is selected, the UI can call `LocalModels.prewarm(.turbo)` at app launch to hide this cold cost (it coalesces with a concurrent `start` into a single load).


## 3. Model Installation — `LocalModels`

- `installed(_:)`: synchronous check that does not rehash the file. Returns `true` only if both the pinned file size and the verification receipt `.<file>.verified.json` (sha256, size, mtime) match.
- `install(_:)`: if a file of the pinned size already exists at the same path, verifies SHA-256 and **adopts** it (without re-downloading). Otherwise downloads from the pinned URL, verifies size and SHA-256, and moves it atomically. Concurrent install calls for the same model coalesce into a single download and leave other models untouched.
- Measured: adopting the two files in the shared folder took 0.7 s for turbo and 0.3 s for q5. The **actual download path** was also verified by pointing `MAJU_MODELS_DIR` to a scratch folder (turbo 159.8 s, q5 60.1 s, pinned URLs, SHA-256 matched).
- **No downgrade**: if the requested model is missing, `start` throws `LocalKitError.modelNotInstalled(model)`. If whisper.cpp does not report a Metal backend, it throws `metalUnavailable`. It never falls back to q5 or CPU (test `missingModelNeverDowngrades`).

## 4. Streaming Recognition — `LocalRecognizer`

Microphone audio (mono 16 kHz Float32) is pushed sequentially via `push`. `push` never blocks waiting on the GPU.

- **VAD**: uses 20 ms frame energy with an adaptive noise floor (onset at floor +10 dB, hold at +6 dB, absolute lower bound −55 dBFS). 60 ms of continuous voiced audio opens an utterance, with a **400 ms pre-roll** to preserve the initial phoneme. **Conservative endpointing** requires 800 ms of silence and keeps a 250 ms post-roll at the end. Clicks shorter than 120 ms are discarded.
- **Stationary noise rejection**: if the most recent 1.5 s of an open utterance has an energy range under 6 dB, it is treated as stationary noise such as a fan or air conditioner. That level becomes the new noise floor, and if real speech preceded it, only that portion is endpointed. In a real measurement where −49 dBFS fan noise followed digital silence, whisper hallucinated "안녕하세요." ("Hello.") before rejection, and produced 0 captions after rejection.
- **Partials**: re-decodes the entire open window roughly every 0.5 s (first partial 0.45 s after utterance onset). Coalesces to keep only the latest request; if a final decode is queued, skips the partial or aborts an in-progress one.
- **Caption contract**: each continuous utterance gets **one UUID**. Partials carry the **cumulative full text** so far, so the consumer simply replaces the same row. A final arrives **exactly once** at endpointing or `stop()`. A final with an empty source retracts that partial row. `language` is the source language `"en"`/`"ko"`, and whisper always *transcribes* and never translates.
- **Sliding window**: if speech continues uninterrupted past 18 s, an internal window is cut at the quietest 100 ms point within the last 4 s, and the next window re-decodes with a **1 s overlap** before that cut. Internal window results accumulate as partials under the same UUID without producing a final, so Decision is not triggered early. As a safety cap, an outer utterance exceeding 120 s is closed as final.
- **Deduplication (boundary-only)**: strips only word sequences at the start of the new window that overlap the end of the previous window. Up to 1 clipped first word may be skipped, and 1 word mismatch is allowed for overlaps of 4+ words. Korean allows particle differences. When multiple overlap lengths match (real repetition across the boundary, such as "thank you, thank you"), selects the candidate closest to **overlap duration × this window's speaking rate + ½ word**. Repetitions across consecutive separate utterances (e.g., "Yes." followed by "Yes.") or within a single window are never stripped. Only consecutive repetitions exceeding 4 times (decoder loops) are capped at 4.
- **Language**: `start(language: nil)` enables EN/KO auto detection. Whisper language probabilities are restricted to `en` and `ko` and compared. On ≥ 1 s of audio, if one side accounts for ≥ 85% share and ≥ 0.5 absolute probability, that decision is reused for the utterance. When confidence is low (standalone "네" ["yes"] gives en 0.054 / ko 0.040), **decodes with both `ko` and `en`** and chooses using content-token probability, script consistency, and a penalty for standalone single letters or digits. This produces "네." instead of "D"/"0". `"en"`/`"ko"` sets a fixed direction, and `setLanguage` applies starting from the next decode.
- **Hallucination filter**: strips `[BLANK_AUDIO]`, sound-effect brackets, and ♪. Broadcast credits ("시청해주셔서 감사합니다" ["Thank you for watching"], "Thanks for watching") are dropped only when they make up the entire utterance. Weak phrases like "you"/"thank you" are dropped only when short and whisper's no-speech probability is high. Real short responses ("네" ["yes"], "Yes.", "감사합니다" ["thank you"]) are excluded.
- **Bounded backlog**: pending decode audio is capped at 60 s; when exceeded, the oldest windows are dropped first. Utterances that need to close still receive their final (test `backlogIsBoundedAndEveryCaptionStillCloses`).
- **Stop**: flushes any open utterance to emit its final, drains pending decodes, and returns. After returning, no callbacks fire and `push` is ignored. The loaded model remains cached so restart is instant (0 ms). Switching models frees the previous context first.
- **Deterministic decode**: windows shorter than 3 s decode greedily without temperature fallback. One-word responses ("네", p ≈ 0.36) have average log-prob below −1, so fallback randomly resampled every time and the same audio alternated between "네." and "0." (Run A). Longer windows keep fallback (0.2 steps, best_of 3) to prevent loops. Partials decode once in the best detected language without fallback.
- `audio_ctx` (reduced encoder length) is disabled. In measurements, `turbo` output completely garbled sentences with it, and whisper.cpp leaves this value in state where it also affects subsequent language detection.

## 5. Translation — `MacTranslator`

- Uses `TranslationSession(installedSource:target:preferredStrategy:)` to use **only already-installed packs**. Downloads are handled by the UI's `.translationTask(source:target:preferredStrategy: .highFidelity)` + `prepareTranslation()`.
- **Why the strategy is explicit (measured)**: Apple's default strategy depends on the SDK version stamped in the executable's `LC_BUILD_VERSION`. CLT `swift build` stamps SDK 26.0, where the default is `.lowLatency`. Binaries linked with SDK 27.2 default to `.highFidelity`. Because this Mac has only the EN↔KO **highFidelity pack** installed, using the default caused all translations in SwiftPM binaries to fail with `notInstalled` (independently reproduced by QA by patching only the SDK field with `vtool`). We now check availability in `.highFidelity` → `.lowLatency` order and use the installed strategy identically for both `installed` and `translate`.
- **Standalone affirmative correction (applied after measurement)**: In ko→en, Apple translates standalone "네" ("yes") as "you" and standalone "예" ("yes") as "old times" ("네." with a period translates normally as "Yes."). Apple Translation is still called first so pack errors surface as-is, and the result is replaced with "Yes." ("Yes?" for question forms, "Yes, yes." if doubled) **only when the entire utterance** is 네/예/넵/넹/응 (including repeated forms). Other sentences such as "네, 맞아요." → "Yes, that's right.", "네 개만 보내 주세요." → "Please send only four.", and "오전에만 가능해요." → "It's only possible in the morning." keep Apple's output unchanged.
- **Weekday guard (narrow)**: Measured a case where Apple translated "…hold 15 Navara units until Thursday…" as "수요일까지…" ("until Wednesday…") (QA). Replaces the weekday in the translation with the source weekday only when all of the following hold: both source and translation contain exactly one explicit weekday and they differ; the source weekday is used as a direct date (in English, after `until`/`by`/`on`/`to`… or at sentence start; in Korean, before `까지`/`에`/`로`/`부터`…); and neither side contains a relative-date expression (`the day before`/`after`, `days`, `전날` [day before], `다음 날` [next day], `하루` [one day], `이틀` [two days], `~일 전`/`후` [~ days before/after]…), because a different weekday is the correct translation for relative dates. Enforced by regression tests.

## 6. Benchmark Methodology

- **Samples (shared EN/KO set)**: defined in `Samples.conversation` in `maju-local-bench`. Synthesized **directly to files** as `--data-format=LEF32@16000` WAV using `say -v Samantha` (en_US) and `say -v Yuna` (ko_KR) (no speaker playback). Contents cover English questions ↔ Korean replies (same schedule), standalone "네." ("Yes.") and "Yes.", people and project names (Yuna, Maju, Daniel, Gemini Whisper, Orion, 김민준 [Kim Minjun]), dates/times (3월 15일 목요일 오전 10시 [Thursday, March 15 at 10 AM], December 6th), negations, quantity traps (`fifteen` vs `fifty`, `열다섯` [15] vs `쉰` [50]), and a morning sentence.
- **Streaming measurement**: pushes 100 ms chunks into the real `LocalRecognizer` (Metal) **at real-time pace**. Mixes −62 dBFS white noise (quiet room + microphone band) into 0.8 s leading silence, 1.2 s trailing silence, and the entire speech segment. Noise continues streaming until final and translation arrive. Callback times are recorded by wall clock:
  - *First interim* = speech onset (when the first −45 dBFS frame is "spoken") → first partial callback
  - *First interim translated* = same onset → `MacTranslator` result for the first partial
  - *EOS→final* = end of speech (last −45 dBFS frame) → final callback (includes the 0.8 s endpoint wait)
  - *EOS→translated caption* = end of speech → `MacTranslator.translate` return for the final (= when the final translated caption appears)
  - Partials and finals are sent straight to Apple Translation just like in the UI (concurrent calls allowed).
- **Passes**: launches a fresh process per model and runs `auto-cold` (first sample is the process's first decode and first translation), `auto-warm`, and `fixed-warm` (`setLanguage` set to the sample's language) in order. Shader cache is warm (see the cold load table above for true first-run cost).
- **Accuracy**: WER (English, word-level) and CER (Korean, excluding spaces and punctuation) compare **literally**. As a result, normal numeric formatting like `"fifteenth"` → `"15th"` or `"열다섯"` → `"15"` counts as an error. Instead, the **keyword check** for names, numbers, and negations accepts valid equivalents (`15`/`fifteenth`, `열다섯`/`15`, …).

## 7. Results — Run A (commit 8cab434 build, 2026-12-06, real Metal + real Apple Translation, synthesized speech)

### 7.1 Stage Medians (Range), ms

| Model | Pass | First interim | First interim translated | EOS→final | EOS→translated caption | Source keyword misses |
|---|---|---|---|---|---|---|
| turbo | auto-cold | 1252 (1118–1460) | 1430 (1295–3028) | 1384 (1221–2747) | 2065 (1652–4853) | 제미니 |
| turbo | auto-warm | 1212 (1131–1590) | 1531 (1237–2607) | 1342 (1173–1850) | 1865 (1669–2780) | 네 (ko-yes→en), 제미니 |
| turbo | fixed-warm | 837 (814–913) | 1112 (855–1584) | 1242 (1135–1629) | 1635 (1363–2515) | 네 ("0."), 제미니 |
| q5 | auto-cold | 1142 (1127–1427) | 1396 (1188–1606) | 1223 (1134–1798) | 1694 (1382–2183) | 제미니 |
| q5 | auto-warm | 1121 (1117–1427) | 1320 (1156–1646) | 1229 (1116–1943) | 1609 (1300–2140) | 네 (ko-yes→en), 제미니 |
| q5 | fixed-warm | 824 (808–831) | 1004 (861–1874) | 1192 (1143–1256) | 1533 (1306–1895) | 제미니 |

- **Aggregation rule**: Medians in this table and the summary table are the standard median of the 9 samples per pass (5th value); when there is an even count (first interim), the average of the two middle values. The single "warm medians" line printed by the harness (turbo 913/1280/1801 ms, q5 831/1209/1565 ms) pools all 18 samples from `auto-warm` and `fixed-warm` and takes the **upper median** (`sorted[count/2]`), so those values differ. Raw data is in §§7.2–7.3.
- **Samples with an observed first interim**: in warm passes, 17 of 18 per model (standalone "네" in `auto-warm` finishes before 0.45 s and emits only a final with no partial). In `auto-cold`, 7 of 9 for turbo ("네" ["yes"], "오전에만 가능해요" ["Only available in the morning"]), 8 of 9 for q5. Samples without an interim are excluded from the median.
- Fixed direction skips EN/KO detection (1 encoder pass, ~0.3 s), making first interim ~0.35 s faster.
- The long tail in `auto-cold` (turbo `ko-morning` 2747 ms, `en-yes` 2186 ms) occurred when a short utterance's partial held the GPU for ~1 s with detection + dual decode, delaying the final. **After** this run, partials were changed to decode once in the best detected language.
- Both cases where standalone "네" ("yes") failed (`en` detection in `auto-warm`, `"0."` in `fixed-warm`) were caused by whisper **temperature fallback**. One-word responses have average log-prob below −1, so random resampling happened on every run. **After** this run, windows under 3 s were locked to greedy decoding, and re-running the same audio across 20 noise seeds confirmed `"네."` 20/20 and `"네네."` 20/20 (with detection enabled) (§7.4).
- Translation latency outliers (`ko-names` 4.85 s, first interim translation 3.0 s) were due to slow Apple Translation calls themselves. Re-translating the same sentence takes 0.3–0.4 s.

### 7.2 Per-Sample — turbo

| model | pass | sample | lang | first interim | first interim translated | EOS→final | EOS→translated | WER/CER | missing (source) | missing (translation) |
|---|---|---|---|---|---|---|---|---|---|---|
| turbo | auto-cold | en-question | en | 1118 | 1323 | 1237 | 1689 | 0.25 | — | — |
| turbo | auto-cold | ko-yes | ko | — | — | 1835 | 2274 | 0.00 | — | — |
| turbo | auto-cold | ko-reply | ko | 1460 | 1683 | 1250 | 1652 | 0.00 | — | — |
| turbo | auto-cold | en-negation | en | 1147 | 1430 | 1221 | 1728 | 0.14 | — | — |
| turbo | auto-cold | ko-negation | ko | 1258 | 1318 | 1384 | 2065 | 0.19 | — | — |
| turbo | auto-cold | en-names | en | 1214 | 1295 | 1249 | 1995 | 0.06 | — | 다니엘, 위스퍼 |
| turbo | auto-cold | ko-names | ko | 1252 | 3028 | 1430 | 4853 | 0.15 | 제미니 | gemini |
| turbo | auto-cold | en-yes | en | 1268 | 2015 | 2186 | 2448 | 0.00 | — | — |
| turbo | auto-cold | ko-morning | ko | — | — | 2747 | 3745 | 0.00 | — | — |
| turbo | auto-warm | en-question | en | 1590 | 2607 | 1686 | 2780 | 0.25 | — | — |
| turbo | auto-warm | ko-yes | en | — | — | 1850 | 2070 | 1.00 | 네 | yes |
| turbo | auto-warm | ko-reply | ko | 1428 | 1710 | 1288 | 1731 | 0.00 | — | — |
| turbo | auto-warm | en-negation | en | 1131 | 1439 | 1173 | 1669 | 0.14 | — | — |
| turbo | auto-warm | ko-negation | ko | 1206 | 1316 | 1301 | 1894 | 0.19 | — | — |
| turbo | auto-warm | en-names | en | 1168 | 1237 | 1255 | 2059 | 0.00 | — | 다니엘, 위스퍼 |
| turbo | auto-warm | ko-names | ko | 1258 | 1566 | 1342 | 1865 | 0.15 | 제미니 | gemini |
| turbo | auto-warm | en-yes | en | 1209 | 1496 | 1564 | 1779 | 0.00 | — | — |
| turbo | auto-warm | ko-morning | ko | 1214 | 1615 | 1382 | 1798 | 0.00 | — | — |
| turbo | fixed-warm | en-question | en | 837 | 1112 | 1257 | 1891 | 0.25 | — | — |
| turbo | fixed-warm | ko-yes | ko | 913 | 1157 | 1242 | 1444 | 1.00 | 네 | yes |
| turbo | fixed-warm | ko-reply | ko | 857 | 1431 | 1629 | 2515 | 0.00 | — | — |
| turbo | fixed-warm | en-negation | en | 848 | 1584 | 1172 | 2048 | 0.14 | — | — |
| turbo | fixed-warm | ko-negation | ko | 826 | 1069 | 1261 | 1635 | 0.19 | — | — |
| turbo | fixed-warm | en-names | en | 814 | 855 | 1216 | 1801 | 0.00 | — | 다니엘, 위스퍼 |
| turbo | fixed-warm | ko-names | ko | 830 | 1070 | 1280 | 1635 | 0.15 | 제미니 | gemini |
| turbo | fixed-warm | en-yes | en | 824 | 1021 | 1187 | 1378 | 0.00 | — | — |
| turbo | fixed-warm | ko-morning | ko | 850 | 1131 | 1135 | 1363 | 0.00 | — | — |

### 7.3 Per-Sample — q5

| model | pass | sample | lang | first interim | first interim translated | EOS→final | EOS→translated | WER/CER | missing (source) | missing (translation) |
|---|---|---|---|---|---|---|---|---|---|---|
| q5 | auto-cold | en-question | en | 1139 | 1379 | 1199 | 1627 | 0.25 | — | — |
| q5 | auto-cold | ko-yes | ko | — | — | 1798 | 2183 | 0.00 | — | — |
| q5 | auto-cold | ko-reply | ko | 1427 | 1606 | 1223 | 1545 | 0.00 | — | — |
| q5 | auto-cold | en-negation | en | 1127 | 1358 | 1150 | 1572 | 0.14 | — | — |
| q5 | auto-cold | ko-negation | ko | 1168 | 1239 | 1247 | 1694 | 0.19 | — | — |
| q5 | auto-cold | en-names | en | 1131 | 1188 | 1178 | 1799 | 0.06 | — | 다니엘, 위스퍼 |
| q5 | auto-cold | ko-names | ko | 1166 | 1598 | 1278 | 1779 | 0.15 | 제미니 | gemini |
| q5 | auto-cold | en-yes | en | 1141 | 1413 | 1543 | 1784 | 0.00 | — | — |
| q5 | auto-cold | ko-morning | ko | 1143 | 1412 | 1134 | 1382 | 0.00 | — | — |
| q5 | auto-warm | en-question | en | 1118 | 1388 | 1209 | 1928 | 0.25 | — | — |
| q5 | auto-warm | ko-yes | ko | — | — | 1943 | 2140 | 1.00 | 네 | yes |
| q5 | auto-warm | ko-reply | ko | 1427 | 1646 | 1229 | 1565 | 0.00 | — | — |
| q5 | auto-warm | en-negation | en | 1131 | 1364 | 1182 | 1637 | 0.14 | — | — |
| q5 | auto-warm | ko-negation | ko | 1123 | 1161 | 1233 | 1547 | 0.19 | — | — |
| q5 | auto-warm | en-names | en | 1117 | 1156 | 1178 | 1645 | 0.06 | — | 다니엘, 위스퍼 |
| q5 | auto-warm | ko-names | ko | 1118 | 1326 | 1252 | 1554 | 0.15 | 제미니 | gemini |
| q5 | auto-warm | en-yes | en | 1123 | 1281 | 1467 | 1609 | 0.00 | — | — |
| q5 | auto-warm | ko-morning | ko | 1119 | 1313 | 1116 | 1300 | 0.00 | — | — |
| q5 | fixed-warm | en-question | en | 808 | 979 | 1193 | 1564 | 0.25 | — | — |
| q5 | fixed-warm | ko-yes | ko | 822 | 968 | 1170 | 1306 | 0.00 | — | — |
| q5 | fixed-warm | ko-reply | ko | 821 | 966 | 1217 | 1533 | 0.00 | — | — |
| q5 | fixed-warm | en-negation | en | 828 | 1034 | 1143 | 1484 | 0.14 | — | — |
| q5 | fixed-warm | ko-negation | ko | 824 | 861 | 1224 | 1526 | 0.19 | — | — |
| q5 | fixed-warm | en-names | en | 825 | 1004 | 1168 | 1895 | 0.00 | — | 다니엘, 위스퍼 |
| q5 | fixed-warm | ko-names | ko | 823 | 1027 | 1256 | 1595 | 0.15 | 제미니 | gemini |
| q5 | fixed-warm | en-yes | en | 826 | 1019 | 1192 | 1447 | 0.00 | — | — |
| q5 | fixed-warm | ko-morning | ko | 831 | 1874 | 1144 | 1657 | 0.00 | — | — |

### 7.4 Short Responses (post-fix build, same window as streaming final: 0.4 s noise pre-roll + utterance + 0.25 s post-roll)

| Utterance | Auto (EN/KO) | Fixed ko | Fixed en |
|---|---|---|---|
| 네. ("Yes.") | [ko] 네. | 네. | "." (fails when forced to English) |
| 예. / 응. / 아니요. / 좋아요. / 맞아요. ("Yes / Yeah / No / Sounds good / That's right") | [ko] all correct | All correct | Yeah / Um / No / 좋아요 / Right |
| 네네. ("Yes, yes.") | [ko] 네네. | 네네. | Yes. |
| 네 개요. ("Four of them.") | [ko] 4개요. | 4개요. | 4개 |
| Yes. / No. / Okay. / Sure. / Thanks. | [en] all correct | 예 / no / 오케이 / Sure / 감사합니다 | All correct |
| Fifteen. | [en] 15. | 15. | 15. |

Auto mode scored 14/14 (including numeric formatting). Across 20 noise seeds: "네." auto 20/20, fixed ko 20/20; "Yes." 20/20. Setting fixed direction to the **opposite language** causes short responses to be translated or garbled (e.g., "맞아요." under fixed English → "Right."). This is a property of whisper; fixed direction should only be used when the speaker's language is known.

### 7.5 Long Utterances, Silence, and Stop (Run A)

| Test | Result |
|---|---|
| English 45.4 s continuous (pauses between sentences < 0.8 s), turbo | **1** outer UUID, **1** final, 3 internal windows, **0** boundary duplicate 3-grams, WER 0.097 (mostly numeric formatting), `"Thank you. Thank you all"` repetition preserved. Wall clock +2.3 s over audio end (endpointing + final window decode) |
| Korean 39.0 s continuous, turbo | 1 UUID, 1 final, 3 windows, CER 0.097, `"네 네 모두 감사합니다"` ("Yes, yes, thank you all") repetition preserved. **1 boundary duplicate**: `"1초 미만이면 초 미만이면"` ("if under 1 second, under second") — the new window's first word was clipped and decoded as `"1초"` → `"초"`. After this run, added a "clipped first word = suffix of previous word" rule (requiring the next word to match) and locked it with a regression test |
| Same two, q5 | Same structure. Loss of punctuation and capitalization in one English window (`"daniel is updating the gemini whisper build and he said…"`) |
| 45 s silence: 20 s room noise → 10 s digital zero → 15 s −53 dBFS fan noise | **0** captions (fan segment discarded by stationary noise rejection). In an integration test prior to stationary noise rejection, −49 dBFS fan noise hallucinated `"안녕하세요."` ("Hello.") → 0 captions after rejection |
| `stop()` at 60% into utterance | Returned in 363 ms. Final `"Hi Yuna, can we move the Maju demo to Thursday?"` arrived **before** return; 0 callbacks after return; 0 ms restart |
| `exit(0)` while listening / exit after stop | Both exit 0 (pre-fix QA repro: SIGABRT 134) |
| Burst push against mock backend with 0.6 s decode latency (unit test) | Windows dropped at 6 s backlog cap; every row shown on screen still received exactly 1 final |

### 7.6 Log of Name, Number, and Semantic Errors

| Origin | Source (Synthesized) | Output | Notes |
|---|---|---|---|
| ASR turbo & q5 | 제미니 위스퍼 빌드 ("Gemini Whisper build") | 재민이 위스퍼필드 ("Jae-min's Whisper Field") | Korean proper noun, all passes |
| ASR turbo & q5 | 다니엘이 제미니 위스퍼 빌드를 ("Daniel … the Gemini Whisper build") | 다니엘 이재민이 위스퍼필드를 | Long Korean |
| ASR turbo & q5 | 민준 ("Minjun") | 민주 ("Minju") | Long Korean |
| ASR q5 only | 쉰 개만 ("only fifty") | 5개만 ("only 5") | 4/4 offline decodes; 50개 in streaming |
| ASR (independent QA sample) | Novera | Navara | English proper noun |
| ASR (independent QA sample) | 네 개만 보내 주세요 ("Please send only four") | 내게만 보내주세요 ("Please send only to me") | Quantity turned into "only to me" — semantic error |
| ASR normal | fifteen / fifty / 열다섯 / 쉰 | 15 / 50 / 15 / 50 | Formatted as digits; all negations (`don't`, `마세요`, `않았다`) preserved |
| Apple ko→en | Standalone "네" / "예" ("yes") | you / old times | **Corrected** → "Yes." |
| Apple ko→en | 쉰 개만 필요해요 ("We only need fifty") | Only six are needed | When ASR writes "50개", translates normally as "Only 50" |
| Apple en→ko | …until Thursday… | 수요일까지 ("until Wednesday") (QA) | **Corrected by narrow weekday guard** → 목요일까지 ("until Thursday") |
| Apple en→ko | Whisper / Daniel | 휘퍼 ("Whiper") / 대니얼 ("Daniel") | "대니얼" is a valid transliteration; "휘퍼" is an error (uncorrected) |
| Apple ko→en | 제미니 위스퍼 (transcribed by ASR as 재민이 위스퍼필드) | Jae-min's Whisper Field | ASR error propagated into translation — target for UI dictionary correction |

## 7B. Results — Run B (final code c5f50d1, same conditions & samples, fresh process per model)

Three changes were made after Run A: temperature fallback was disabled for windows under 3 s, partials were switched to single decode, and the clipped-first-word rule was added to boundary deduplication. Aggregation rules match §7.1 (median of 9 samples, midpoint average for even counts). First interim was observed in 17 of 18 samples per model in warm passes (standalone "네" in `auto` has no partial) and 8 of 9 in `auto-cold`.

| Model | Pass | First interim | First interim translated | EOS→final | EOS→translated caption | Source keyword misses |
|---|---|---|---|---|---|---|
| turbo | auto-cold | 1127 (1122–1809) | 1344 (1169–2475) | 1273 (1124–1781) | 1652 (1336–2720) | 제미니 |
| turbo | auto-warm | 1139 (1110–1215) | 1360 (1187–1732) | 1263 (1133–1842) | 1711 (1365–2012) | 제미니 |
| turbo | fixed-warm | 831 (820–876) | 1037 (860–1080) | 1250 (1169–1318) | 1580 (1351–2253) | 제미니 |
| q5 | auto-cold | 1135 (1128–1183) | 1348 (1167–1412) | 1256 (1149–1934) | 1634 (1552–2349) | 제미니 |
| q5 | auto-warm | 1190 (1121–1730) | 1363 (1241–1955) | 1235 (1186–1862) | 1610 (1520–2027) | 제미니 |
| q5 | fixed-warm | 830 (826–845) | 1017 (868–1075) | 1181 (1115–1249) | 1525 (1290–1967) | 제미니 |

- Standalone "네" ("yes") was `"네."` → `"Yes."` across both models and all passes (3 of 6 failed in Run A). In auto mode, "네" has low EN/KO detection confidence and triggers dual decode, making its EOS→final the longest at 1.78–1.93 s; in fixed direction it is 1.18 s.
- The long tail from Run A (`ko-morning` 2.75 s, `en-yes` 2.19 s) disappeared; the corresponding values are now 1.12–1.43 s and 1.18–1.57 s.
- Translation keyword misses are identical across all passes. `"다니엘"` in `en-names` is actually fine because Apple transliterated it as `"대니얼"`, while `"위스퍼"` is Apple's `"휘퍼"` error. `"gemini"` in `ko-names` is the ASR `"재민이"` error propagating into translation.

#### Per-Sample — turbo (Run B)

| model | pass | sample | lang | first interim | first interim translated | EOS→final | EOS→translated | WER/CER | missing (source) | missing (translation) |
|---|---|---|---|---|---|---|---|---|---|---|
| turbo | auto-cold | en-question | en | 1124 | 1301 | 1218 | 1614 | 0.25 | — | — |
| turbo | auto-cold | ko-yes | ko | — | — | 1781 | 2138 | 0.00 | — | — |
| turbo | auto-cold | ko-reply | ko | 1122 | 1284 | 1239 | 1551 | 0.00 | — | — |
| turbo | auto-cold | en-negation | en | 1129 | 1346 | 1161 | 1503 | 0.14 | — | — |
| turbo | auto-cold | ko-negation | ko | 1125 | 1169 | 1307 | 1900 | 0.19 | — | — |
| turbo | auto-cold | en-names | en | 1131 | 1602 | 1721 | 2720 | 0.00 | — | 다니엘, 위스퍼 |
| turbo | auto-cold | ko-names | ko | 1809 | 2475 | 1273 | 1912 | 0.15 | 제미니 | gemini |
| turbo | auto-cold | en-yes | en | 1123 | 1640 | 1496 | 1652 | 0.00 | — | — |
| turbo | auto-cold | ko-morning | ko | 1129 | 1341 | 1124 | 1336 | 0.00 | — | — |
| turbo | auto-warm | en-question | en | 1110 | 1319 | 1264 | 1739 | 0.25 | — | — |
| turbo | auto-warm | ko-yes | ko | — | — | 1842 | 2012 | 0.00 | — | — |
| turbo | auto-warm | ko-reply | ko | 1126 | 1380 | 1239 | 1592 | 0.00 | — | — |
| turbo | auto-warm | en-negation | en | 1215 | 1732 | 1187 | 1749 | 0.14 | — | — |
| turbo | auto-warm | ko-negation | ko | 1127 | 1187 | 1263 | 1711 | 0.19 | — | — |
| turbo | auto-warm | en-names | en | 1146 | 1202 | 1212 | 1787 | 0.00 | — | 다니엘, 위스퍼 |
| turbo | auto-warm | ko-names | ko | 1183 | 1503 | 1271 | 1631 | 0.15 | 제미니 | gemini |
| turbo | auto-warm | en-yes | en | 1139 | 1347 | 1514 | 1694 | 0.00 | — | — |
| turbo | auto-warm | ko-morning | ko | 1138 | 1373 | 1133 | 1365 | 0.00 | — | — |
| turbo | fixed-warm | en-question | en | 820 | 1035 | 1250 | 1750 | 0.25 | — | — |
| turbo | fixed-warm | ko-yes | ko | 831 | 1029 | 1176 | 1351 | 0.00 | — | — |
| turbo | fixed-warm | ko-reply | ko | 829 | 1037 | 1254 | 1580 | 0.00 | — | — |
| turbo | fixed-warm | en-negation | en | 831 | 1046 | 1169 | 1514 | 0.14 | — | — |
| turbo | fixed-warm | ko-negation | ko | 824 | 860 | 1264 | 1595 | 0.19 | — | — |
| turbo | fixed-warm | en-names | en | 825 | 1041 | 1307 | 2253 | 0.00 | — | 다니엘, 위스퍼 |
| turbo | fixed-warm | ko-names | ko | 832 | 1016 | 1318 | 1680 | 0.15 | 제미니 | gemini |
| turbo | fixed-warm | en-yes | en | 868 | 1051 | 1212 | 1405 | 0.00 | — | — |
| turbo | fixed-warm | ko-morning | ko | 876 | 1080 | 1185 | 1433 | 0.00 | — | — |

#### Per-Sample — q5 (Run B)

| model | pass | sample | lang | first interim | first interim translated | EOS→final | EOS→translated | WER/CER | missing (source) | missing (translation) |
|---|---|---|---|---|---|---|---|---|---|---|
| q5 | auto-cold | en-question | en | 1136 | 1349 | 1211 | 1634 | 0.25 | — | — |
| q5 | auto-cold | ko-yes | ko | — | — | 1934 | 2349 | 0.00 | — | — |
| q5 | auto-cold | ko-reply | ko | 1156 | 1350 | 1239 | 1566 | 0.00 | — | — |
| q5 | auto-cold | en-negation | en | 1128 | 1355 | 1149 | 1552 | 0.14 | — | — |
| q5 | auto-cold | ko-negation | ko | 1169 | 1215 | 1263 | 1595 | 0.19 | — | — |
| q5 | auto-cold | en-names | en | 1128 | 1167 | 1197 | 1649 | 0.00 | — | 다니엘, 위스퍼 |
| q5 | auto-cold | ko-names | ko | 1128 | 1346 | 1256 | 1560 | 0.15 | 제미니 | gemini |
| q5 | auto-cold | en-yes | en | 1134 | 1296 | 1513 | 1679 | 0.00 | — | — |
| q5 | auto-cold | ko-morning | ko | 1183 | 1412 | 1288 | 1723 | 0.00 | — | — |
| q5 | auto-warm | en-question | en | 1139 | 1353 | 1205 | 1620 | 0.25 | — | — |
| q5 | auto-warm | ko-yes | ko | — | — | 1862 | 2027 | 0.00 | — | — |
| q5 | auto-warm | ko-reply | ko | 1730 | 1955 | 1215 | 1529 | 0.00 | — | — |
| q5 | auto-warm | en-negation | en | 1121 | 1338 | 1186 | 1598 | 0.14 | — | — |
| q5 | auto-warm | ko-negation | ko | 1196 | 1241 | 1235 | 1559 | 0.19 | — | — |
| q5 | auto-warm | en-names | en | 1202 | 1248 | 1200 | 1677 | 0.00 | — | 다니엘, 위스퍼 |
| q5 | auto-warm | ko-names | ko | 1171 | 1408 | 1269 | 1610 | 0.15 | 제미니 | gemini |
| q5 | auto-warm | en-yes | en | 1184 | 1373 | 1571 | 1754 | 0.00 | — | — |
| q5 | auto-warm | ko-morning | ko | 1207 | 1452 | 1302 | 1520 | 0.00 | — | — |
| q5 | fixed-warm | en-question | en | 845 | 1075 | 1193 | 1582 | 0.25 | — | — |
| q5 | fixed-warm | ko-yes | ko | 826 | 990 | 1181 | 1350 | 0.00 | — | — |
| q5 | fixed-warm | ko-reply | ko | 841 | 1021 | 1249 | 1583 | 0.00 | — | — |
| q5 | fixed-warm | en-negation | en | 827 | 1036 | 1165 | 1524 | 0.14 | — | — |
| q5 | fixed-warm | ko-negation | ko | 827 | 868 | 1235 | 1552 | 0.19 | — | — |
| q5 | fixed-warm | en-names | en | 830 | 1026 | 1174 | 1967 | 0.06 | — | 다니엘, 위스퍼 |
| q5 | fixed-warm | ko-names | ko | 837 | 1017 | 1242 | 1525 | 0.15 | 제미니 | gemini |
| q5 | fixed-warm | en-yes | en | 833 | 980 | 1179 | 1320 | 0.00 | — | — |
| q5 | fixed-warm | ko-morning | ko | 829 | 1000 | 1115 | 1290 | 0.00 | — | — |

#### Long Utterances, Short Responses, and Silence (Run B)

| Test | turbo | q5 |
|---|---|---|
| English 45.4 s continuous | UUID 1, final 1, windows 3, boundary duplicates 0, WER 0.097 | Same; loss of punctuation and capitalization in one window |
| Korean 39.0 s continuous | UUID 1, final 1, windows 3, **boundary duplicates 0** (resolved Run A's `"초 미만이면"` duplicate), CER **0.074** (Run A: 0.097), `"네 네 모두 감사합니다"` preserved | Same |
| 14 short responses, auto (§7.4 table) | 14/14 (including numeric forms `4개요` and `15.`) | — |
| 20 noise seeds: `네.` / `네네.` / `Yes.` | — | 20/20 on both auto and fixed |
| Silence, digital zero, and fan noise (45 s) | 0 captions | — |

## 8. Unverified / Limitations

- **Real human voices and real microphones**: all numbers are from `say`-synthesized speech plus synthesized noise. Real speakers, accents, overlapping speech, reverberation, far-field microphones, and AGC-processed inputs have not been measured yet. Real-microphone testing on the app path falls under the UI scope.
- Not measured on other Macs (lower-memory machines or Intel). Although the binary is universal with an x86_64 slice, Metal performance there is unknown.
- **Disk-cold** loads (cleared OS page cache) were not measured; this requires `sudo purge`.
- Memory trends over 1+ hour continuous sessions, battery/thermals, and contention with other GPU workloads were not measured.
- Developer ID–signed and notarized bundles have not been verified. The ad-hoc bundle path was verified by the UI team.
- Boundary deduplication uses a time estimate to distinguish genuine repetition at the boundary from overlap re-transcription. When the repetition period is 1 word (`"no no no"`) and the estimate is off by more than 0.5 words, one repetition may be added or dropped (all 7 synthetic audio alignments were exact).
- Auto language detection is restricted to EN and KO. Speech in other languages will be transcribed or translated into one of the two.
- Stationary noise rejection may also treat a sustained vowel or humming whose energy range stays under 6 dB for 1.5 s as noise.
- Apple Translation errors other than the weekday guard and standalone `"네"` fix (`쉰` [fifty] → `six`, `휘퍼` ["Whiper"]) are not corrected.


## 9. Running Tests

```sh
# LocalKit standalone (unit + real Metal/translation integration). On Macs with only
# Command Line Tools, pass the Swift Testing macro plugin path explicitly (otherwise "TestingMacros not found").
swift test --package-path Packages/LocalKit \
  -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
# Integration tests run only when turbo is installed. Set MAJU_SKIP_INTEGRATION=1 to disable.

# Evidence harness (release recommended)
swift build --package-path Packages/LocalKit -c release
B=Packages/LocalKit/.build/release/maju-local-bench
$B install                     # Adopt/download models in shared folder + write SHA-256 receipt
$B samples /tmp/maju-samples   # say Samantha/Yuna → 16 kHz WAV (no playback)
$B stream turbo /tmp/maju-samples out.md   # Real-time paced streaming + translation latency/accuracy table
$B long turbo /tmp/maju-samples            # 45 s / 39 s continuous speech (sliding window)
$B silence turbo; $B stop turbo /tmp/maju-samples; $B quit-while-listening turbo /tmp/maju-samples
$B rtf q5 /tmp/maju-samples; $B translate
$B short turbo /tmp/maju-samples; $B ne turbo /tmp/maju-samples   # Short-response table / 20-noise-seed repeat
```

Environment variables: `MAJU_MODELS_DIR` (override model folder, for DEBUG builds and tests), `MAJU_WHISPER_LOG=1` (print whisper/ggml logs), `MAJU_LANG_DEBUG=1` (print EN/KO probabilities and dual-decode scores).
