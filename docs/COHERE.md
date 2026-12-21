**English** · [한국어](ko/COHERE.md)

# Cohere Transcribe 2.0 Local Models — Optional Speech Recognition

> The measurements and checks in this document were run when the app was named Maru (마루). Commands, paths, identifiers, and sample sentences have been updated to the current name (`maju`, `Maju`, `MAJU_`, `app.maju.Maju`, '마주' / Maju). During the original runs, they were `maru`, `Maru`, `MARU_`, `app.maru.Maru`, and '마루' (Maru), and quoted recognition outputs and confirmation dialog text also used that name.

Whisper large-v3-turbo remains the default (25 languages), and you can select **Cohere Transcribe 2.0 Nano** or **Cohere Transcribe 2.0 (2B)** under Settings › Local Models. Both run on this Mac via Core ML (Neural Engine), support **13 languages** for on-device translation (English, Korean, Japanese, Chinese, Spanish, French, German, Italian, Portuguese, Dutch, Polish, Arabic, Vietnamese — 14 Cohere ASR languages excluding Greek `el`, which Apple Translation does not support), and share the same pipeline as Whisper for translation (Apple Translation), the caption store, progressive translation, correction, and all four network scopes. "2B" refers to the parameter count; the download size is 4.26 GB.

## Summary of Results (2026-12-08, Apple M6 · macOS 27.2.1 · Swift 6.4.2 release, `say` synthesized speech, real-time)

- **Nano is the fastest for live captions, and 2B is the slowest.** On long utterances, time to first source text was 0.56–0.59 s for Nano, 1.12–1.24 s for Whisper, and 1.19–1.56 s for 2B. The median interval between translation updates was 0.52–0.53 s for Nano, 0.59–0.66 s for Whisper, and 0.97–1.43 s for 2B. End-of-speech to full translation took 2.36–2.97 s for Nano, 2.93–3.48 s for Whisper, and 3.54–4.56 s for 2B.
- **Only Whisper recognized the Korean numeral "쉰" (50) accurately.** For "검토 후에는 쉰 개만" ("only fifty after the review") in the long Korean sample, both Cohere models transcribed "10개만" in both runs (the same error observed in earlier offline tests), producing the translation "Only 10". Whisper transcribed "50개만". In the short sample, Nano transcribed "쉬운 개만" ("easy dogs"), while 2B correctly transcribed "쉰 개만", though Apple Translation mistranslated it as "Only six".
- **Standalone "네" ("yes"):** In auto-detect mode, both Cohere models initially produced Japanese output such as "で"/"ね", which EN/KO recheck resolved to "네." (translated as "Yes."). English "Yes." was transcribed in English from the start without triggering a recheck. Fixed directions (KO→EN, EN→KO) got it right immediately without recheck.
- **Memory & loading:** Peak `phys_footprint` of the benchmark process was 1.99 GB for Whisper, 0.10 GB for Nano, and 0.26 GB for 2B (Neural Engine memory may not be fully included in this figure). When first loaded from a new binary or a new model path, Core ML preparation for Cohere took 29–35 s for Nano and 16–23 s (+ 4–8 s for the first decode) for 2B; subsequent loads from the same binary took 0.2 s for Nano and 0.2 s + 3–9 s first decode for 2B. In the app, prewarming and the "Loading" ("불러오는 중") state cover this time.
- Whisper large-v3-turbo remains the default. On these samples, 2B achieved the lowest Korean source character error rate (0.060) but had the slowest captions, while Nano was the fastest and lightest but weak on Korean numerals.

### Long Utterances, Auto Direction, 100 ms Real-Time Input (2 Runs in the Same Process: Run 1 / Run 2)

Path: production `InterpreterSession` → `LocalEngineAdapter` (selected model) → `CaptionStore` → `TranslationScheduler` → installed Apple Translation.
The displayed translation slot was recorded every 5 ms. Model loading and Cohere's first decode finished before the session started and are excluded from the latencies below.
Run 1's first translation includes the process's first Apple Translation call (cold session).

| Metric | Whisper turbo EN | Nano EN | 2B EN | Whisper turbo KO | Nano KO | 2B KO |
|---|---|---|---|---|---|---|
| Rows (same UUID) | 1 / 1 | 1 / 1 | 1 / 1 | 1 / 1 | 1 / 1 | 1 / 1 |
| First source | 1.14 / 1.19 s | **0.58 / 0.59 s** | 1.19 / 1.56 s | 1.24 / 1.12 s | **0.56 / 0.59 s** | 1.21 / 1.56 s |
| First source (≥ 2 words) | 1.14 / 1.19 s | 0.58 / 0.59 s | 1.19 / 1.56 s | 2.33 / 2.02 s | 1.59 / 1.60 s | 2.71 / 2.50 s |
| First translation | 3.06 / 1.37 s | 2.13 / 0.78 s | 2.61 / 1.91 s | 1.62 / 1.26 s | 0.97 / 0.75 s | 1.67 / 1.78 s |
| Max gap without translation update (incl. start) | 3.06 / 1.55 s | 2.13 / 1.24 s | 2.61 / 3.09 s | 2.55 / 2.56 s | 1.58 / 1.55 s | 2.77 / 2.87 s |
| Same, after first translation | 1.77 / 1.55 s | 1.32 / 1.24 s | 1.92 / 3.09 s | 2.55 / 2.56 s | 1.58 / 1.55 s | 2.77 / 2.87 s |
| Median update interval | 0.65 / 0.66 s | 0.53 / 0.53 s | 0.97 / 1.17 s | 0.64 / 0.59 s | 0.52 / 0.53 s | 1.17 / 1.43 s |
| Translation updates during speech | 57 / 61 | 74 / 73 | 42 / 36 | 47 / 53 | 65 / 61 | 30 / 28 |
| EOS → final source | 1.48 / 1.38 s | 1.03 / 1.10 s | 1.81 / 2.00 s | 1.37 / 1.32 s | 1.00 / 0.96 s | 1.86 / 2.84 s |
| EOS → final full translation | 3.48 / 3.22 s | 2.82 / 2.97 s | 3.71 / 4.48 s | 2.93 / 3.11 s | 2.36 / 2.36 s | 3.54 / 4.56 s |
| Reverted to blank · dropped windows · tail missing | 0 · 0 · No | 0 · 0 · No | 0 · 0 · No | 0 · 0 · No | 0 · 0 · No | 0 · 0 · No |
| Partial / window decodes | 79·87 / 3 | 90·90 / 3 | 45·39 / 3 | 70·72 / 3 | 77·77 / 3 | 35·32 / 3 |
| Longest single decode | 0.89 / 0.69 s | 0.31 / 0.32 s | 1.45 / 1.46 s | 0.75 / 0.71 s | 0.35 / 0.36 s | 1.61 / 1.75 s |
| Source error rate (EN WER, KO CER) | 0.110 / 0.097 | 0.076 / 0.076 | 0.076 / 0.076 | 0.074 / 0.074 | 0.079 / 0.079 | **0.060 / 0.060** |
| Final = direct full translation of same source | Yes | Yes | Yes | Yes | Yes | Yes |

Tail missing checks whether the final sentence ("…next Monday at 9:30", "…모두 감사합니다" ["…thank you everyone"]) appears in the final source text. Dropped windows is the number of windows left undecoded due to the queue cap.

### Source vs. Translation Accuracy (Long Samples, Identical Across Both Runs)

| Item | Whisper turbo | Nano | 2B |
|---|---|---|---|
| English: Thursday, March 15 at 10 AM, 15/50, "do not ship", Daniel · Yuna · Minjun · Orion, $12,000, April, Monday 9:30 | All present in source & translation (formatted "10am", "9.30") | All present | All present |
| Korean date/time "3월 15일 목요일 오전 10시" (Thu, Mar 15, 10 AM) | Present in source & translation | Present | Present |
| Korean "열다섯 개를 보내지 마세요" (15, negation: "do not send 15") | "15개를 보내지 마세요" → "do not send 15" | Same | Same |
| Korean **"쉰 개만"** ("only 50") | **"50개만" → "only 50"** | "10개만" → "Only 10" (error) | "10개만" → "only 10" (error) |
| Korean "만 이천 달러" ("$12,000") | "12000달러" → "$12,000" | "12,000달러" → "$12,000" | Source "만 이천 달러" (correct) → translation "2,000 thousand dollars" (Apple Translation error) |
| Korean names | "민준" (Minjun) → "민주", "제미니 위스퍼 빌드" ("Gemini Whisper build") → "이재민이 위스퍼필드" | Same ("위스퍼 필드") | Same |

### 9 Short Dialogues (Auto / Fixed Direction, Median, 1 Run)

| | Whisper turbo | Nano | 2B |
|---|---|---|---|
| First source (auto / fixed) | 1.10 / 0.81 s | 1.08 / **0.58 s** | 1.20 / 1.14 s |
| First translation (auto / fixed) | 1.28 / 0.94 s | 1.26 / 0.76 s | 1.88 / 1.30 s |
| EOS → final source (auto / fixed) | 1.26 / 1.22 s | 0.99 / 0.98 s | 1.55 / 1.55 s |
| EOS → full translation (auto / fixed) | 1.51 / 1.49 s | 1.27 / 1.27 s | 1.78 / 1.80 s |
| Standalone "네." ("Yes.") / "Yes." | 네.→Yes. / Yes.→네. | Same (auto: 1 recheck) | Same (auto: 1 recheck) |
| "오리온 검토 후에 쉰 개만 필요해요." ("We only need 50 after the Orion review.") | "50개만" → "Only 50" | "쉬운 개만" → "only easy dogs" | "쉰 개만" → "Only six" (Apple Translation error) |
| Rows · blank | All 1 · 0 | All 1 · 0 | All 1 · 0 |

Nano's auto-direction first Korean source (about 1.1 s) is slower than fixed direction (0.58 s). This happens because when Cohere transcribes a short ~0.5 s initial partial in Japanese or another non-EN/KO script, it is suppressed and the app waits for the next result.

### Auto Language Detection and EN/KO Recheck on Short Responses (Real Models, 25 Synthesized Samples, `maju-local-bench recheck`)

| Input (voices) | Nano raw auto output → displayed | 2B raw auto output → displayed |
|---|---|---|
| Korean 네 ("yes", 3 voices) · 응 ("yeah") · 좋아요 ("sounds good") · 네 맞아요 ("yes, that's right") · 네 네 ("yes, yes") (Yuna, Eddy, Flo; 7 samples) | で, ね, ね, うん, しょうがない, ね、まじゃよ, でで → **All 7 correct Korean** | で。, ね, ね, うん, そうよ, ね、馬じゃよ, ね、ね → **All 7 correct Korean** |
| Korean "아니요." ("No.") | 아니요. (no recheck) | Same |
| Korean "예." ("Yes.") | Yeah. (transcribed as English, not eligible for recheck) | Same |
| English Yes (2) · No · Okay · Yeah · Sure · Nay | All remained English (no recheck, none switched to Korean) | Same |
| Japanese/Chinese sentences, French sentences, Japanese "いいえ" ("no") | Recheck → **both discarded** (no row) | Same |
| Japanese "はい" ("yes") | Recheck → English "Hi." | Same |
| Spanish "Sí, claro." | Recheck → discarded | Recheck → English "See, claro." |
| French "Oui, merci.", German "Ja, genau.", Chinese "是的" | Transcribed in ASCII Latin, treated as English ("Should it?") | Same ("Shit.") |

### Checks

| Check | Result |
|---|---|
| Real install via production installer (`~/Library/Application Support/Maju/Models` on this Mac) | Nano 529,794,507 B in 60.7 s, 2B 4,255,175,806 B in 405.6 s (~10.5 MB/s). All 11 files per model matched hashes, re-verified with `shasum -a 256`. Existing user model selection (`turbo`) unchanged |
| Real interrupted download → resume | Killed process at 20 s while downloading Nano to a temp folder (4 verified files + 153.6 MB partial). Re-running reused 154.9 MB and finished/verified in 44 s |
| Network blocked (`sandbox-exec`) + model folder without Whisper | For both Cohere models, all 18 short dialogues finished with the exact same text and latencies as unblocked runs (including Apple Translation) |
| Uninstalled model | Start failed with "로컬 모델(…)이 설치되지 않았습니다…" ("Local model (…) is not installed…") and downloaded nothing (same result with network blocked) |
| Quiet input (−62 dBFS room noise, 20 s) | 0 rows, 0 decodes for both models |
| Model switching Nano → 2B → Nano, 2B → Nano → 2B ("네." per session) | All starts and recognitions ("네.") succeeded; only the last model remained in cache. Starting after switching to 2B took 5.4–10.3 s (including first decode); switching to Nano took 0.4 s |
| Stop while loading model | Cancelled without waiting, no error shown, immediately restartable (`SlowStartTests`). Live connection startup still stops after completing, as before |

![Settings › Local Models (isolated demo, release binary)](ui/settings-light-models.png)


## 1. Models and Installation

| | Whisper large-v3-turbo (Default) | Cohere 2.0 Nano | Cohere 2.0 (2B) |
|---|---|---|---|
| Runtime | whisper.cpp · Metal GPU | FluidAudio 0.18.6 `CoherePipeline` · Core ML (`.cpuAndNeuralEngine`) | Same |
| Parameters · precision | 809M · F16 | 450M · INT8 encoder + FP16 decoder (`q8/`) | 2B · FP16 (`f16/`) |
| Download (actual file total) | 1.62 GB (1 file) | **530 MB** (529,794,507 B, 11 files) | **4.26 GB** (4,255,175,806 B, 11 files) |
| Pinned revision | ggerganov/whisper.cpp @ 5359861c | FluidInference/cohere-transcribe-2.0-nano-coreml @ 574e8aac | FluidInference/cohere-transcribe-2.0-coreml @ 7768a33b |
| Install location | `Models/ggml-large-v3-turbo.bin` | `Models/cohere-transcribe-2.0-nano-coreml-q8-574e8aa/` | `Models/cohere-transcribe-2.0-coreml-f16-7768a33/` |

- Only the files read by `CoherePipeline.loadModels(…, decoderVariant: .v3)` are downloaded: the compiled encoder (`cohere_encoder.mlmodelc`), the v3 cache-external decoder (`cohere_decoder_cache_external_v3.mlmodelc`), and `vocab.json`. `.mlpackage`, alignment heads, and the v2 encoder are not downloaded.
- Size and SHA-256 are pinned for every file (Git LFS SHA-256 for large files; small JSON/MIL files hashed after verifying their Git blob ID at the same revision). See `LocalModels` (`Packages/LocalKit/Sources/LocalKit/LocalModels.swift`).
- **Installer** (`LocalModels.install`, production code):
  - Accepts HTTPS only (except for the `127.0.0.1` server in tests). Bytes are streamed directly into SHA-256 while downloading, avoiding a multi-gigabyte re-read for hashing. Hashing runs only on the background transfer queue, and `installed` checked by the UI reads only the verification record plus a few `stat` calls (no hashing or network access).
  - Downloads file by file into a hidden staging directory (`.<name>.partial`), verifying size and hash and recording progress in `.progress.json`. Once every file is verified, it writes the verification record and moves the directory into place with **a single rename** (moving any previous directory aside before deleting it). The model directory is always either a complete old version or a complete new version—never mixed.
  - Failure / cancellation: Verified files and the in-progress `.part` file are kept. Resuming skips verified files and continues `.part` via HTTP `Range` requests (if the server ignores ranges, only that file restarts from byte 0). The app displays "Resume download (N downloaded)" ("이어서 받기 (N 받음)").
  - Concurrent installs of the same model share a single download and receive shared progress updates. If one caller cancels, only that caller stops waiting; the transfer is aborted only when no callers remain. If a download starts again right after the last caller cancels, it does not interfere with the stopping task; it waits until that task leaves its partial files and exits cleanly before resuming (at most one writer to a staging directory at a time). Downloads refuse to start if free disk space is less than remaining bytes + 256 MB.
  - Re-checking an installed model uses no network. Loading a model also reads only from local paths and never uses FluidAudio's downloader.
- The Whisper install format (file + `.<file>.verified.json`) and stored preference values (`"turbo"`/`"q5"`) match previous builds, so already-installed Whisper models and user selections remain valid. The default for fresh installs remains `turbo`.

## 2. Real-Time Recognition Pipeline

- Uses the same `LocalRecognizer`: energy VAD, 400 ms pre-roll, 800 ms endpointing (plus conversational auto-breaking in the live app: after 5.5 s, a 360 ms pause closes the turn; nonstop speech rotates into a fresh caption row by 10 s or when live text reaches ~110 chars at a sentence end / ~170 chars hard cap, keeping 1 s overlap de-duplication across the boundary), growing-window partials roughly every 0.5 s, one final result per turn, and retraction via an empty final. In Auto mode, Cohere is never locked to a single language across partials or split windows, and a detected language switch starts a fresh caption row immediately. `push` never blocks on inference, the window decode queue is bounded to 60 s of audio, and partials are skipped when window decodes fall behind. Stopping returns after decoding any remaining windows.
- Cohere invocation: `CoherePipeline.transcribe(audio:models:language:transcriptMode: .verbatim)`. Fixed direction passes the selected Cohere language (any of the 13 supported languages); auto passes **`nil` explicitly** (omitting it defaults to English). Partial cancellation uses task cancellation between decoder steps.
- Immediately after loading a model, a single decode on 1 s of noise finishes device specialization up front (first call on 2B took 8.2 s in earlier tests). This time is included in the "Loading" ("불러오는 중") state, and pressing Stop cancels without waiting for startup to complete (loading finishes in the background for the next start to reuse). Gemini Live connection startup still stops after completing, as before.
- Other models are not prewarmed while interpreting is active (so two models are never loaded into memory alongside the running engine's model). Selecting a different local model while interpreting automatically stops and releases the previous model before loading and restarting with the newly selected one.

### Out-of-Pair Output & Language Detection (e.g., Standalone "네" → "で")

Cohere 2.0 chooses among 14 languages on its own and does not report the language it chose. In auto mode for any selected pair `A ↔ B`, the language is inferred from the output's script (and, for same-script pairs such as English ↔ French or German ↔ Spanish, Apple's `NLLanguageRecognizer` constrained to the two active languages).

1. For distinct-script pairs (such as English ↔ Korean), script counts identify the active language (e.g., Hangul dominant → Korean; ASCII Latin only → English; digits/punctuation only → inconclusive). For same-script pairs, `NLLanguageRecognizer` picks between `A` and `B`.
2. Any output whose script matches **neither language in the active pair** (e.g., Kana, Hanzi/Kanji, Cyrillic, Greek, Arabic, or accented Latin during an English ↔ Korean session):
   - Partial results are not displayed (the app waits for the next result from that window).
   - For final results, the same audio is re-transcribed using one encoder pass + two greedy decodes forced with `<|langA|>` and `<|langB|>` (`CohereRecheck.choosePair`), choosing whichever has the higher mean **model token probability** (softmax of decoder logits). If the chosen candidate is not written in that language's script or its mean probability is below 0.5, **both are discarded and no row is displayed** (out-of-pair speech or noise).
   - This decode follows the exact same rules as `CoherePipeline`'s 2.0 greedy loop (no penalties or n-gram blocking, v3 static cache), and a real-model test verifies that it produces the exact same text as fixed-language `transcribe` (`recheckLoopMatchesThePipeline`). This separate loop is only used because `CoherePipeline` does not expose probabilities.
3. No specific phrases or words are hardcoded. Whisper's no-speech probability and token-probability filters apply only to Whisper results; for Cohere results, only text rules such as empty text and broadcast caption credits apply (no fabricated scores).
4. Whisper is never used for this recheck. Behavior is identical when only Cohere models are installed, and Whisper is not loaded even if installed.
5. Note on verification scope: the 25-sample recheck table and real-audio latency tables above were measured on **English ↔ Korean** (2026-12-08). Generalized 13-language pair routing and `CohereRecheck.choosePair` are verified via unit tests (`CohereLogicTests`); live audio across non-EN/KO pairs has not yet been benchmarked.

## 3. Limitations

- Auto-detection treats **other languages transcribed in ASCII Latin** (e.g., French "Oui, merci.", German "Ja, genau.") as English, since script alone cannot distinguish them. They are not switched to Korean.
- Other languages that auto-detection initially transcribes in Korean (Hangul) appear as Korean rows.
- Standalone "예." ("Yes.") is transcribed as "Yeah." (English) by Nano in auto mode. Because it is transcribed as English, it is not rechecked (and translates to "네").
- Measurements used `say` synthesized speech. Human voices, real microphones, and noisy environments were not measured.
- 2B sometimes writes numbers as Korean words ("만 이천 달러" [twelve thousand dollars], "사월" [April]), which Apple Translation can mistranslate ("2,000 thousand dollars"). Recognition output is not post-edited.
- Cohere models take tens of seconds on first load from a new binary (app update) or new model path. Even on warm reloads, 2B's first decode takes 3–9 s (while interpreting is in use, the model stays cached, so stop/start is fast).
- Memory figures reflect `phys_footprint` of the benchmark process and may not capture all Neural Engine memory.
- Run counts are 2 per model/language (long utterances) and 1 (18 short dialogues). Run 1's first translation includes a cold Apple Translation session.

## 4. Real / Simulated / Unverified

| Item | Status |
|---|---|
| Installing both models (production installer, live Hugging Face, model folder on this Mac) | **Real** |
| Real interrupted download → resume | **Real** (1 forced kill). Resume ranges, concurrent calls, cancellation, hash mismatch, server ignoring Range, HTTPS rejection, and atomic replacement are deterministically tested against a `127.0.0.1` server (`InstallTests` 15) |
| Cohere real-time recognition → captions → Apple Translation (production session) | **Real (synthesized speech, real-time)** — tables above, `RealLocalTests.realCohereConversation` (Nano · 2B), `CohereIntegrationTests` (Nano · 2B) |
| Standalone "네" recheck, discarding other languages | **Real models** on 25 synthesized EN/KO responses; decision rules & generalized 13-language pair routing unit-tested (`CohereLogicTests`) |
| Non-EN/KO language pairs (13 supported languages) | **Unit-tested** (`CohereLogicTests`, `LanguagePair` clamping); real audio beyond EN↔KO unverified |
| Offline operation | **Real** — outbound network blocked via `sandbox-exec`, both models running from a Cohere-only model folder |
| Stop while loading model | **Simulated** (injected slow engine, `SlowStartTests`). Clicking Stop in the app during an actual first 2B load was not tested |
| Human voices, real microphones, ambient noise, other Macs | **Unverified** |

## 5. Reproduction

```sh
swift run --package-path Packages/LocalKit -c release maju-local-bench samples /tmp/maju-samples          # synthesized samples (say)
swift run --package-path Packages/LocalKit -c release maju-local-bench install cohere-2.0-nano cohere-2.0   # production installer
swift build -c release --product maju-translation-bench
B=.build/release/maju-translation-bench
for m in turbo cohere-2.0-nano cohere-2.0; do                      # fresh process per model
  $B local /tmp/maju-samples 2 --model $m --out /tmp/local-$m.json  # long EN 45 s · KO 39 s, 2 runs
  $B short /tmp/maju-samples --model $m --out /tmp/short-$m.json    # 9 short dialogues, auto & fixed
done
for m in cohere-2.0-nano cohere-2.0; do $B checks /tmp/maju-samples --model $m; done   # quiet input, model switching
$B report /tmp/local-*.json                                                             # source/translation accuracy table
# Network blocked + model folder without Whisper (clone only Cohere folders with cp -c -p -R) / empty model folder
NET='(version 1)(allow default)(deny network-outbound (remote ip))(deny network-outbound (remote tcp))(deny network-outbound (remote udp))'
MAJU_MODELS_DIR=/tmp/cohere-only sandbox-exec -p "$NET" $B short /tmp/maju-samples --model cohere-2.0-nano
MAJU_MODELS_DIR=/tmp/empty-models sandbox-exec -p "$NET" $B checks /tmp/maju-samples --model cohere-2.0
# Auto-detection & recheck evidence on short responses (WAV: 16 kHz mono, say --data-format=LEF32@16000)
swift run --package-path Packages/LocalKit -c release maju-local-bench recheck cohere-2.0-nano <dir> ko-ne-yuna en-yes-samantha …
# Tests
scripts/test.sh                                         # core, UI, integration (excluding real engines)
MAJU_REAL_LOCAL=1 scripts/test.sh                       # + real Whisper, Cohere + Apple Translation
(cd Packages/LocalKit && swift test)                     # installer, recheck, streaming + installed real Whisper/Cohere
```

When run without `--model`, `maju-translation-bench` benchmarks Whisper turbo as before (the exact commands from [docs/PROGRESSIVE.md](PROGRESSIVE.md)).
