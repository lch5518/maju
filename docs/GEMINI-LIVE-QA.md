**English** · [한국어](ko/GEMINI-LIVE-QA.md)

# Gemini Live-Service Verification — Gemini 4 Live · Gemini Decision 1

> The measurements and checks in this document were run when the app was named Maru (마루). Commands, paths, identifiers, and sample sentences have been updated to the current name (`maju`, `Maju`, `MAJU_`, `app.maju.Maju`, ‘마주’). During the actual run, they were `maru`, `Maru`, `MARU_`, `app.maru.Maru`, and ‘마루’, and the quoted recognition outputs and confirmation prompts used that name as well.

Results from running the **real GeminiBridge code** (`LiveInterpreter`, `WordDecision`, `URLSessionLiveTransport`, `URLSessionDecisionTransport`) against live Google services. Inputs were synthesized speech only — no real microphone or ambient audio was used, and the audio returned by the model was not played back.

| Item | Value |
|---|---|
| Run timestamp | Started 2026-12-06 15:04:48Z (18:04 local, UTC+3). After waiting for Keychain approval: 2 Decision calls, followed by the Live session from 15:06:35Z–15:06:56Z |
| Code | Branch `maju-actual-google`, base `a1bf942` + QA harness commit `a7e6b78`. The `GeminiBridge` library source is identical to `a1bf942` (unmodified) |
| Machine | Apple M6 Mac, macOS 27.2.1 (26B7131), Command Line Tools Swift 6.4.2 |
| Models | Live `gemini-4-live` (sent as `models/gemini-4-live` in `setup`), Decision `gemini-decision-1` |
| Endpoints | `wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent`, `POST https://generativelanguage.googleapis.com/v1beta/decisions` (both official defaults, no overrides) |
| Authentication | `x-goog-api-key` header for both APIs. Verified on every request that the key was absent from URL query parameters |
| Result | **All 22 checks passed**, 0 reconnects, 0 failed states, 0 secret-watcher violations (exit code 0) |

## 1. Request Types and Counts

| Request | Count | Status | Notes |
|---|---|---|---|
| Decision `POST /v1beta/decisions` | 2 | 200, 200 | `Content-Type: application/json`, latencies 0.464 s and 0.571 s (within the 2.5 s production timeout) |
| Decision empty / unusable candidates | 0 | No request | Client skipped the call and returned `nil` |
| Live WebSocket connection | 1 | Handshake succeeded, 0.643 s to `setupComplete` | 0 reconnects / retries |
| Live client messages | `setup` 1, `realtimeInput.audio` 197 (19.7 s, in 100 ms chunks), `realtimeInput.audioStreamEnd` 1 | — | No resumption handle in the initial `setup` |
| Live server messages | 125 frames (all **binary**): `setupComplete` 1, `serverContent` 63, `voiceActivity` 6, `usageMetadata` 3, `sessionResumptionUpdate` 1 (`resumable: true`) | — | Inside `serverContent`: `modelTurn` 51 (audio, not decoded), `inputTranscription` 3, `outputTranscription` 9, `generationComplete` 3, `turnComplete` 3 |

Billing-related observations: the last `usageMetadata` reported 731 prompt / 77 response / 808 total tokens (this single run did not determine whether these counts are session-cumulative or per-turn). Decision response bodies contained two fields, `answers` and `usage`. No quota or permission errors (403, 429, etc.) occurred.

## 2. Gemini 4 Live — Single Auto-Mode (AUTO) Bidirectional Session

Setup: `LiveInterpreter` was started with the default `LiveConfiguration()` (`NO_INTERRUPTION`, sliding-window compression, input & output transcription) and `language: nil` (auto). The following three utterances were sent sequentially within one session. Audio was mono 16 kHz 16-bit PCM generated with `say -v Samantha` / `say -v Yuna`, streamed at real-time pace in 1,600-sample chunks every 100 ms like a real microphone. Leading silence was 0.5 s; between utterances, silence continued until that turn's `turnComplete` arrived (at least 2 s) before sending the next utterance. After the final utterance, 1.5 s of silence was sent before calling `stop()`.

| # | Sent utterance (voice) | Duration | Finalized source (`inputTranscription`, verbatim) | Translation (`outputTranscription` chunks → row) | Row language |
|---|---|---|---|---|---|
| U1 | `"Can we move the delivery to Thursday?"` (Samantha) | 2.17 s | `Can we move the delivery to Thursday?` | `배송을 목요일로 ` + `변경할` + ` 수 있을까요?` → **배송을 목요일로 변경할 수 있을까요?** ("Could we move the delivery to Thursday?") | `en` |
| U2 | `"네, 오전에만 가능해요."` ("Yes, it's only possible in the morning.", Yuna) | 1.94 s | `네, 오전애만 가능해요.` | `Yes, it is ` + `only available` + ` in the morning.` → **Yes, it is only available in the morning.** | `ko` |
| U3 | `"Don't ship fifteen units yet."` (Samantha) | 1.88 s | `Don't ship 15 units yet.` | `아직 15개를 ` + `배송하지` + ` 마세요.` → **아직 15개를 배송하지 마세요.** ("Don't ship 15 units yet.") | `en` |

Checks (all passed):
- Each utterance received `inputTranscription`, finalized its source text, and reached `isFinal == true`. The three utterances became three distinct rows, with 3 rows in total. After the run, the harness's `L1.distinctRows` check was tightened so that the row count must equal the utterance count to pass (any extra row fails). Because this recorded run had exactly 3 rows, it also passes the tightened rule; it was not re-run.
- Each utterance received `outputTranscription` and populated its translation.
- Direction: U1 and U3 had row language `en` with Hangul translations; U2 had row language `ko` with an English translation. Auto mode switched direction per utterance.
- Meaning:
  - U1 remained a question (`"…수 있을까요?"`, "Could we…?") rather than being answered, and Thursday (`목요일`) was preserved.
  - U2 preserved the morning-only qualification (`"only … in the morning"`).
  - U3 preserved negation (`"하지 마세요"`, "don't") and the quantity `15`; `"yet"` was also rendered as `"아직"`.
- Status strings were limited to exactly three values: `Gemini 4 Live 연결 중…` ("Connecting to Gemini 4 Live…") → `실시간 통역 중 (자동: 영어↔한국어)` ("Live interpreting (Auto: English↔Korean)") → `통역 중지됨` ("Interpretation stopped").

Elapsed time measured from the end of each utterance (seconds):

| # | First finalized source | First translation chunk | `turnComplete` | Row finalized (`isFinal`) |
|---|---|---|---|---|
| U1 | 1.18 | 1.18 | 3.96 | 4.70 |
| U2 | 1.01 | 1.01 | 3.51 | 4.21 |
| U3 | 0.89 | 0.90 | 3.98 | 4.68 |

`turnComplete` arrives later because the model generates the translated speech audio to completion. Row finalization lags `turnComplete` by `finalizeDelay` (0.7 s). Translation text is visible on screen starting from the first chunk.

### Wire Behavior Observed in This Run

Items left unverified in [`docs/GEMINI.md`](GEMINI.md) §8 that this run confirmed:
- **Setup acceptance:** the server accepted the production `setup` (`model`, `generationConfig.responseModalities:["AUDIO"]`, `systemInstruction`, `realtimeInputConfig.activityHandling:"NO_INTERRUPTION"`, `inputAudioTranscription`, `outputAudioTranscription`, `sessionResumption`, `contextWindowCompression.slidingWindow`) verbatim and returned `setupComplete`.
- **Frame type:** all 125 server messages were binary WebSocket frames containing JSON; the implementation worked properly because it parses binary frames as JSON as well.
- **Input transcription:** a single `inputTranscription` containing the whole sentence arrived per utterance. `interimInputTranscription` never arrived, and `languageCode` and `startOffset`/`endOffset` were also absent, so row language was determined by the character-ratio check.
- **Output transcription:** incremental. Chunks arrived with leading/trailing spaces and concatenate directly into the full sentence.
- **Ordering:** finalized source text and the first translation chunk arrived nearly simultaneously (2–18 ms apart). `turnComplete` arrived 2.5–3.1 s after the first translation chunk (2.78, 2.49, 3.07 s). `generationComplete` arrived 3 times across the 3 turns, though its ordering relative to translation chunks was not logged.
- `voiceActivity` arrived 6 times across the 3 utterances; per-type breakdown and `audioOffset` were not logged.
- `sessionResumptionUpdate` arrived once (`resumable: true`); the handle value was not logged.
- Returned audio `modelTurn` totaled 51 frames. `GeminiBridge` does not declare this field in its decoding structs and discards it immediately on receipt.

## 3. Gemini Decision 1 — Word Selection

Used production defaults `WordDecisionOptions()` (threshold 0.75, timeout 2.5 s). Options were `keep_original` (`"Keep “Novara” unchanged; …"`) and `use_01` (`"Replace “Novara” with “Novera”."`).

| # | Purpose | Context (original `Novara`, candidate `Novera`) | Raw response `choice` · `confidence` · `probabilities` | Return value | Decision path |
|---|---|---|---|---|---|
| D1 | **Standalone `WordDecision` client**, two sentences with a spelling clue | `"Novera is our team's issue tracker. Please file the crash report in Novara before the release review."` | `use_01` · 0.9693 · keep_original 0.0307 / use_01 0.9693 | `"Novera"` | **Adopted raw response directly** (≥ 0.75) |
| D2 | Clear keep-original case | `"Our train from Milan stops in Novara, a city in Piedmont, before it reaches Turin."` | `keep_original` · 0.9921 · keep_original 0.9921 / use_01 0.0079 | `nil` | **Raw response itself was `keep_original`** (not a threshold fallback) |
| S1 | No candidates | Candidates `[]` | 0 requests | `nil` | Skipped on client |
| S2 | Only unusable candidates | Candidates `["Novara", " Novara ", "   ", "Nov\u0007era"]` (identical to original, whitespace, control character) | 0 requests | `nil` | Skipped on client |

**Scope of D1**
- D1 is a real client result passing a two-sentence context directly to `WordDecision.choose`. The leading sentence `"Novera is our team's issue tracker."` is a deliberate clue showing the intended spelling.
- In the app, `DictionaryMatcher.boundedContext` sends only the current sentence containing the candidate. In this case, only `"Please file the crash report in Novara before the release review."` would be sent, so that clue would not reach Decision.
- Therefore, D1 does not prove the full in-app auto-correction flow (recognition → dictionary → Decision → re-translation → apply).
- Its conditions also differ from single-sentence D2 (city name) and the baseline `Cooper Netties` / `table` cases.
- Sending only the candidate sentence without the clue was not measured.

Both live responses had confidences far from the threshold (0.97, 0.99), so neither threshold enforcement nor fallback rules (unknown option, missing confidence) changed the outcome in this sample. Those paths are verified only with mock responses in `WordDecisionTests`.

## 4. Baseline — Existing `RealAPITests` (Run Separately by Coordinator)

Separate from the QA harness in this document, the coordinator ran the existing opt-in suite with a real key on the same base commit `a1bf942`. It was not re-run in this effort.
- `RealAPITests` 2/2 passed, 12.285 s.
- Decision: adopted `"Cooper Netties → Kubernetes"`, and kept `"table"` without replacing it with `"cable"`. Combined time for both calls: 0.826 s.
- Live: English `"Do you have two rooms? I do not need breakfast."` produced an English source row and a Korean translation row. The 11.459 s figure is the full test duration including real-time speech pacing and silence waits, not latency.

## 5. Key Handling and Logging Scope

- The key was read from a single login Keychain item stored by Maju (service `app.maju.Maju.gemini`, account `gemini-api-key`). The owner confirmed it was their own key and approved its use. The item was neither modified nor deleted, and no other credentials were accessed.
- Output from `/usr/bin/security find-generic-password … -w` is piped directly into `GeminiLiveQA`'s `stdin`. The key is never placed in command arguments, environment variables, shell variables, files, or screen output. `GeminiLiveQA` rejects a terminal `stdin`.
- During this run, `/usr/bin/security`'s Keychain read triggered one SecurityAgent confirmation prompt (`"security"` requesting access to `app.maju.Maju.gemini`), which the owner approved. That approval was one-time only. The key is read once per run.
- If any output line or report contains any contiguous 12-character substring of the key, it is masked, the process exits with code 3, and no report is written. Nothing triggered in this run (exit code 0).
- Execution is refused if `CFNETWORK_DIAGNOSTICS` is set; the script also unsets this variable. `URLSession` connections are ephemeral and use neither cache nor cookies.
- Logging uses an allowlist:
  - Recorded: transcripts of the intended synthesized utterances; Decision `choice`, `confidence`, `probabilities`, and option strings (synthesized inputs); message-type counts; HTTP status; timings; `Content-Type`.
  - Not recorded: other response headers, correlation IDs, resumption handles, full server envelopes, server error message bodies, or returned audio.
- Synthesized speech is created by `say` in a `0700` temporary directory and deleted immediately afterward. It contains audio only (no key), and `say` child processes run with `stdin` set to `/dev/null`.

## 6. How to Reproduce

```sh
# Without a key: synthesize speech only and verify durations (no network)
Packages/GeminiBridge/scripts/live-qa.sh --dry-run

# Live service (billable): 2 Decision calls + 1 Live session (~20 s of audio)
MAJU_GEMINI_LIVE_QA=1 Packages/GeminiBridge/scripts/live-qa.sh --report "$TMPDIR/maju-live-qa.json"
#   Use --skip-live / --skip-decision to run only one side
```
- Without `MAJU_GEMINI_LIVE_QA=1`, the script exits with code 2 without reading the key.
- When the SecurityAgent confirmation prompt appears, be sure to click **Allow** (one-time) only — never **Always Allow**. Clicking **Always Allow** for `/usr/bin/security` allows other processes under the same account to read the key without prompting.
- Exit codes: 0 = all checks passed, 1 = check failed, 2 = usage or environment error, 3 = secret-watcher violation.
- The report (JSON, `0600`) contains only the allowlisted items above.
- `GeminiLiveQA` is an executable target in the `GeminiBridge` package. Because it is not exported as a product, it is not linked into the app (`scripts/package.sh` builds only `--product Maju`).

## 7. Known Limitations

- **Small sample size.** Only 1 run, 3 synthesized utterances, and 2 Decision calls were tested. Real human voices, real microphones, ambient noise, overlapping speech, and long sessions were not measured.
- **There was a recognition error.** U2's source transcription came back as `오전애만` (the spoken text was `오전에만`, differing by a Korean vowel). This is a server-side recognition result that `GeminiBridge` cannot fix; even so, the translated meaning (`"only … in the morning"`) was accurate.
- `"fifteen"` in U3 was converted to the numeral `15` in the source transcription and remained `15` in the translation.
- **Not verified in this run:**
  - Mid-session direction changes (whether `contextUpdate` is accepted)
  - `goAway`, reconnection, and resumption-handle reuse
  - Close codes and reason strings
  - Authentication-failure and quota-exceeded responses (verified only via mock-server tests)
  - Conditions under which `interimInputTranscription`, offsets, and `languageCode` arrive
  - Calling `stop()` before a row finalizes (waits only within `stopGrace` of 1 s)
- The harness waited for `turnComplete` between utterances; rapid back-and-forth where a person starts speaking before the previous translation finishes was not measured against the live service.
- Because `gemini-4-live` supports only `AUDIO` responses, translated speech audio is generated and billed. Maju discards that audio without playing it back.
- No Decision responses in this sample had confidence near the 0.75 threshold.
