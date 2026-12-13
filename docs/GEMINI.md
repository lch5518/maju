**English** · [한국어](ko/GEMINI.md)

# GeminiBridge — Gemini 4 Live Interpretation · Gemini Decision 1 Word Decision

The cloud engine for the Maju app. It is a standalone SwiftPM library located at `Packages/GeminiBridge`, with product and module name `GeminiBridge`. It runs on macOS 14 or later and has no external dependencies. The root SwiftPM app links it via `.package(path: "Packages/GeminiBridge")`.

| Item | Value |
|---|---|
| Live model ID | `gemini-4-live` (sent as `models/gemini-4-live` in `setup`) |
| Decision model ID | `gemini-decision-1` (`model` field in the request body) |
| Live endpoint | `wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent` |
| Decision endpoint | `POST https://generativelanguage.googleapis.com/v1beta/decisions` |
| Authentication | `x-goog-api-key` header for both APIs. The key is never placed in the URL |
| Input audio | Mono 16 kHz Float32 → 16-bit little-endian PCM in 100 ms chunks, `audio/pcm;rate=16000`, base64 |

## 1. Public Interface

The shared contract is implemented as-is. The items marked as additions below were added for testing and integration convenience and are all optional.

```swift
public struct LiveUpdate: Sendable, Equatable {          // Equatable & public init are additions
    public let id: UUID, source: String, translation: String, language: String, isFinal: Bool
}
public actor LiveInterpreter {
    public init()
    public init(configuration: LiveConfiguration)                                    // addition
    public init(transport: any LiveTransport, configuration: LiveConfiguration = .init()) // addition: mock injection
    public func start(key: String, language: String?,
                      onUpdate: @escaping @Sendable (LiveUpdate) -> Void,
                      onStatus: @escaping @Sendable (String) -> Void) async throws
    public func start(key:language:onUpdate:onStatusChange: @escaping @Sendable (LiveStatus) -> Void) async throws // addition
    public func push(_ samples: [Float]) async
    public func setLanguage(_ language: String?) async
    public func stop() async
}
public enum WordDecision {
    public static func choose(key: String, context: String, original: String, replacements: [String]) async throws -> String?
    public static func choose(key:context:original:replacements:options: WordDecisionOptions,
                              transport: any DecisionTransport = URLSessionDecisionTransport.shared) async throws -> String? // addition
}
public enum GeminiEndpoint { public static func override(live: URL?, rest: URL?) }  // addition: loopback tests only
public enum GeminiModel { public static let live = "gemini-4-live", decision = "gemini-decision-1" }
public enum LiveStatus  // .description = Korean status string passed to onStatus, isTerminal = stopped/failed
public enum GeminiBridgeError: Error, Equatable  // typed errors that never carry keys, audio, or transcript text
```

Language identifiers are `"en"`, `"ko"`, and `nil` (auto). Values such as `en-US` and `ko_KR` are normalized and accepted; all other values are treated as auto.

### Behavioral Contract
- `start` connects, sends `setup`, and returns once `setupComplete` is received. On failure, it throws `GeminiBridgeError`. If the key is empty, it throws `missingKey` without making any network call. Transient errors are retried once.
- `push` does not wait on the network. Audio is buffered in a bounded log, and a single pump sends chunks in order.
- `setLanguage` also works mid-session (see Section 4 below).
- `stop` flushes remaining audio and sends `audioStreamEnd`. It waits for remaining translations only within a single deadline, `stopGrace` (default 1 s). Afterward, it emits all rows as finalized (`isFinal`) and closes the socket. No callback is ever invoked after `stop` returns. Even if socket writes stall, this deadline is never exceeded.
- Rows are replaced by `id`. If a late input transcription that clearly belongs to an already-finalized row arrives after finalization, a row with the same `id` and `isFinal == true` may be emitted again.
- Return value of `WordDecision.choose`:
  - Returns the adopted replacement **exactly as passed in**.
  - Returns `nil` (abstains) if the original text is kept or if confidence is below the threshold.
  - If there are no usable candidates, returns `nil` **without sending a request**.
  - Transport errors, HTTP errors, and timeouts throw `GeminiBridgeError`.

## 2. Official References

Official documentation consulted directly on 2026-12-06 during this work. All field names in code follow the sources below.

| Source | Details Used |
|---|---|
| https://aistudio.google.com/docs/models/gemini-4-live | Model code `gemini-4-live`, 131,072 input / 65,536 output tokens, mid-session `contextUpdate` support |
| https://aistudio.google.com/api-reference/live (and `/api-reference/live/bidi-generate-content`) | WSS endpoint; `setup`, `realtimeInput.audio`, `audioStreamEnd`, `clientContent`; server messages `setupComplete`, `serverContent` (`inputTranscription`, `interimInputTranscription`, `outputTranscription`, `turnComplete`, `generationComplete`, `interrupted`), `goAway.timeLeft`, `sessionResumptionUpdate.newHandle/resumable`, `voiceActivity`; `realtimeInputConfig.activityHandling = NO_INTERRUPTION`; `setup.model` format `models/{model}` |
| https://aistudio.google.com/docs/live-api/capabilities | Native audio models support **only the AUDIO response modality**, and text is obtained via output audio transcription. Input is 16-bit LE PCM with 16 kHz as the default. Supported languages include `en` and `ko` |
| https://aistudio.google.com/docs/live-api/session-management | Without compression, audio-only sessions are limited to 15 minutes and connections to ~10 minutes; resumption handles remain valid for 2 hours; settings other than the model can be changed upon resume; `contextUpdate` WebSocket shape `{"contextUpdate":{"systemInstruction":{...}}}`; `contextWindowCompression.slidingWindow` |
| https://aistudio.google.com/docs/live-api/live-translate | `translationConfig` for the dedicated translation model `gemini-4-live-translate`. Because Maju uses `gemini-4-live` with a system prompt as instructed, this field is not sent |
| https://aistudio.google.com/docs/decisions-api.md (and `/docs/models/gemini-decision-1`) | `POST /v1beta/decisions`, `x-goog-api-key`, `model`/`input`/`questions`, `type:"choice"`, `instructions`, `criteria` (option ID → description), response `answers[key].choice/confidence/probabilities`. Supports 2–255 options; option keys are 1–128 characters, sorted in UTF-8 byte order, with ties broken in favor of the alphabetically first key. There is no abstain field; the docs recommend a client-side threshold. Timeout is undocumented |
| https://aistudio.google.com/docs/rate-limits | Live TPM (Free 65k), Decision RPM/TPM (Free 200/50k) |
| github.com/googleapis/go-genai `live.go` | The official Go SDK sets `header.Set("x-goog-api-key", apiKey)` on the WebSocket upgrade request and does not put the key in the URL, and parses server frames as JSON regardless of frame type (text/binary). Basis for choosing header authentication as the default |

## 3. Live Interpretation Behavior

### Wire Format
- First message (`setup`):
  ```json
  {"setup":{"model":"models/gemini-4-live",
    "generationConfig":{"responseModalities":["AUDIO"]},
    "systemInstruction":{"parts":[{"text":"…"}]},
    "realtimeInputConfig":{"activityHandling":"NO_INTERRUPTION"},
    "inputAudioTranscription":{},"outputAudioTranscription":{},
    "sessionResumption":{} | {"handle":"…"},
    "contextWindowCompression":{"slidingWindow":{}}}}
  ```
- Audio is sent in the form `{"realtimeInput":{"audio":{"data":"<base64>","mimeType":"audio/pcm;rate=16000"}}}` in 100 ms chunks (1,600 samples, 3,200 bytes). Floats are clamped to `[-1, 1]`, multiplied by 32,767, and rounded. `NaN` is converted to 0. Byte order is little-endian regardless of host endianness.
- Server frames are parsed as JSON for both text and binary frames.
- **Returned audio is discarded.** `serverContent.modelTurn` is not declared in the decoding structs, so the 24 kHz audio is never decoded, stored, or played back.
- Source text comes from `inputAudioTranscription` (`interimInputTranscription`, `inputTranscription`), and translations come from `outputAudioTranscription`.

### System Prompt
`InterpreterPrompt.systemInstruction(direction:)` builds the prompt according to the direction:
- `en`: translates English to Korean.
- `ko`: translates Korean to English.
- `nil`: decides the direction per utterance (bidirectional).

Common rules apply to all directions:
- Translate questions as questions without answering them.
- Preserve negation accurately (`not`/`never`/안/못/없다/아니다).
- Preserve numbers, quantities, units, dates, and prices verbatim.
- Preserve proper nouns.
- Do not add commentary, greetings, or summaries.
- Produce no output for noise or unintelligible input.

### Row (Turn) Assembly — `TurnLedger`
The only ordering guarantees stated in the official documentation are:
- `inputTranscription` arrives independently with no ordering guarantee.
- `interimInputTranscription` is a frequently changing provisional hypothesis.
- A turn's `outputTranscription` arrives before `generationComplete` or `interrupted`, followed by `turnComplete`.

Matching these guarantees, a pure state machine builds rows with the following rules:
- **Interim updates replace.** The screen displays "committed input + latest interim tail". Both cumulative hypotheses and tail-only hypotheses are handled. When a final fragment arrives, the corresponding prefix is trimmed from the interim tail.
- **Translation routing:** translations are routed to the oldest row whose response has not finished. Even if output arrives before input, a row is created and the later input attaches to it.
- **Late final input:** handles cases where final input arrives after translation has started or after `turnComplete`. If that row has no committed input yet or still has an interim tail, that row is updated. The grace window is 2.5 s. Empty rows opened for the next speaker are prevented from stealing the previous row's late final input. When the server provides `startOffset`/`endOffset` or `voiceActivity.audioOffset`, assignment is exact by audio interval.
- **Rapid back-and-forth:** because `NO_INTERRUPTION` is set, the next speaker starting to talk does not interrupt the previous translation. When `ACTIVITY_START` arrives, a new row is opened only if the previous row is already translating or finished; if the model has not started responding yet, input continues in the same turn.
- A `turnComplete` following `interrupted` is consumed by that turn so it does not erroneously complete the next row.
- **Finalization:** after `turnComplete`, the ledger waits 0.7 s for late input before marking the row `isFinal`. A row with neither input nor output for 12 s is closed. At most 32 rows are kept in memory, and text is truncated at 4,000 characters.
- **Intentional repetition is preserved.** Consecutive identical fragments such as `"No, no, no."` are not deduplicated.
- How `language` is determined:
  - In a fixed direction, it uses that direction's language; however, rows whose translation has not started are re-tagged with the new language when the direction changes.
  - In auto mode, it uses the server's `languageCode`; if absent, it decides based on the Hangul/Latin character ratio; if still indeterminate, it uses the opposite of the translation's language.

### Reconnection, Replay, and Generation Guarding
- `sessionResumption` is enabled. Only `newHandle` values where `resumable == true` are stored.
- When the connection drops (retryable close code or network error):
  1. The connection generation counter is incremented so all receive, send, and timer results from the previous connection are discarded.
  2. Rows whose response has already finished are finalized immediately.
  3. Still-open rows **keep the same `id`** and freeze their currently displayed text.
  4. Reconnection retries with exponential backoff (starting at 0.5 s, capped at 8 s, up to 6 attempts) using the stored handle. After two failed attempts, it attempts a fresh session without a handle.
- **Bounded backlog:** only the most recent 8 s of audio are retained.
  - On reconnect, audio is replayed starting from where the open row began (by offset if available, or by estimation otherwise).
  - If there is no open row, at most 2 s since the last `turnComplete` are replayed.
  - Audio exceeding 8 s during an outage is dropped and reported via the `audioDropped` status.
- **Distinguishing replay from intentional repetition:** if replayed audio causes an already-finalized sentence to be re-transcribed, it is dropped. This applies when inside the replay window and within the replayed interval (when offsets are present), and the text is contained in a recently finalized sentence. Re-transcription of an open row is merged with the frozen text via `compose` (prefix match, containment, and overlap merging) so the same row updates without duplication. The same sentence spoken after the replay window or outside the replayed interval starts a new row.
- **`goAway`:**
  - If no translation is in progress, the client immediately swaps to a replacement connection using the handle.
  - If a translation is in progress, it waits until `turnComplete`, or until `timeLeft − 1 s`, and then swaps.
- Non-retryable errors: authentication failures (1008 / `"API key"`, HTTP 401/403), quota errors, and invalid requests (1007, 400). In these cases the client immediately enters the `failed` state and stops; `start` can be called again later.

### Status Strings (`onStatus`)
| `LiveStatus` | Example string (Korean UI output) |
|---|---|
| `connecting` | `Gemini 4 Live 연결 중…` ("Connecting to Gemini 4 Live…") |
| `live` | `실시간 통역 중 (영어→한국어)` / `(한국어→영어)` / `(자동: 영어↔한국어)` ("Live interpreting (English→Korean)" / "(Korean→English)" / "(Auto: English↔Korean)") |
| `reconnecting` | `연결 끊김 — 재연결 중 (1/6): 연결이 닫혔습니다 (1011: …).` ("Disconnected — reconnecting (1/6): connection closed (1011: …).") |
| `resumed` | `재연결됨 — 세션 이어서 통역 중 (…)` / `재연결됨 — 새 세션으로 통역 중 (…)` ("Reconnected — resuming session (…)" / "Reconnected — interpreting in a new session (…)") |
| `handover` | `서버 세션 교체 중…` ("Handing over server session…") |
| `directionChanged` | `통역 방향 변경: 한국어→영어` ("Interpretation direction changed: Korean→English") |
| `audioDropped` | `네트워크 지연으로 오디오 2.0초를 건너뛰었습니다` ("Skipped 2.0s of audio due to network delay") |
| `stopped` | `통역 중지됨` ("Interpretation stopped") |
| `failed` | `연결 실패: API 키가 거부되었습니다.` ("Connection failed: API key was rejected."), etc. |

Close reasons sent by the server are truncated to 120 characters, and any embedded key is masked with `•••`.

## 4. Mid-Session Direction Changes
- The default mechanism sends a new system prompt via Gemini 4 Live's `contextUpdate`, without interrupting audio.
- If the server rejects it within 5 seconds (1007/1003 close or invalid request), that session automatically falls back to a **resumed reconnect carrying a new `setup`**. According to the documentation, settings other than the model can be changed upon resume. This fallback was added because the documentation conflicts between stating that "settings cannot be changed mid-connection" and documenting `contextUpdate` support.
- Reconnect-based switching can also be selected from the start via `LiveConfiguration.directionChange = .reconnect`.
- Any `setup` sent on reconnect or retry always carries the current direction.

## 5. Decision 1 Word Decision
- Request example:
  ```json
  {"model":"gemini-decision-1",
   "input":"Live speech-recognition transcript excerpt (…⟦ ⟧):\n…the ⟦Cooper Netties⟧ cluster…\n\nQuestioned span: “Cooper Netties”",
   "questions":{"word":{"type":"choice","instructions":"…Choose keep_original unless…",
     "criteria":{"keep_original":"Keep “Cooper Netties” unchanged…","use_01":"Replace “Cooper Netties” with “Kubernetes”."}}}}
  ```
- The **keep-original option** is `keep_original`. Because options are sorted in UTF-8 byte order, it precedes `use_NN`, so ties resolve in favor of keeping the original text.
- **Only relevant text is sent, with strict bounds.** Up to 240 characters around the first occurrence of the original text are sliced on word boundaries and marked with `⟦ ⟧`. If the original text does not appear in the context, only the trailing 240 characters are sent. At most 8 candidates are sent, each up to 64 characters long. Candidates containing control characters, matching the original text, or duplicating another candidate are removed.
- **No call is made when there are no candidates.**
- **Threshold:** a replacement is adopted only when `choice` is `use_NN` and `confidence` (falling back to `probabilities[choice]` if absent) is at least 0.75.
- **Time cap:** the entire request is bounded to 2.5 s (combining `URLRequest.timeoutInterval` with a non-blocking timeout race). Exceeding it throws `GeminiBridgeError.timedOut`.
- On errors, only documented error codes (`safety`, `RESOURCE_EXHAUSTED`, etc.) and the HTTP status are preserved; the server's `message` field is discarded because it may echo words from the input.
- `WordDecisionOptions` lets callers adjust the threshold, timeout, context length, and candidate count.

## 6. Privacy & Security
- Keys are sent only in the `x-goog-api-key` header, so keys are not exposed even if URLs appear in `URLSession` diagnostics or `URLError`.
- The library contains zero calls to `print`/`NSLog`/`os_log`/`Logger` (verified with `grep`). Keys, audio, and words are never logged anywhere.
- Transport errors are described without URLs (`Redactor.describe`). Associated values on error types never contain keys or transcript text.
- Sessions are ephemeral and do not use URL cache or cookie storage.
- `GeminiEndpoint.override`:
  - Exists so in-process tests can run the real encoders and transports against local mocks.
  - Accepts **loopback hosts only** (`127.0.0.1`, `::1`, `localhost`). Any other URL is ignored and the defaults remain unchanged.
  - Never persisted and has no user-visible setting. Protected by a lock.
  - Read once when creating a connection or request.
  - Passing `nil` restores the defaults.
- The app-scoped Keychain is handled by the UI layer. The library never accesses any credential store.
- There are two live-API test harnesses:
  - `RealAPITests`: reads only an already-set `GEMINI_API_KEY` or `GOOGLE_API_KEY` and never prints its value.
  - The live-service QA tool `GeminiLiveQA` (`scripts/live-qa.sh`): `/usr/bin/security` reads Maju's single Keychain item and pipes it to `stdin`. The key never appears in arguments, environment variables, files, or output, and all output and reports are scanned for key substrings. See [GEMINI-LIVE-QA.md](GEMINI-LIVE-QA.md) §5 for details.

## 7. Testing and Verification Evidence

How to run:
```sh
Packages/GeminiBridge/scripts/test.sh                 # = swift test (+ CLT workaround)
Packages/GeminiBridge/scripts/test.sh --sanitize=thread
Packages/GeminiBridge/scripts/live-qa.sh --dry-run    # verify synthesized speech for live QA only (no key, no network)
MAJU_GEMINI_LIVE_QA=1 Packages/GeminiBridge/scripts/live-qa.sh   # live Google calls (billable), docs/GEMINI-LIVE-QA.md §6
```
This machine has only Command Line Tools without Xcode (Swift 6.4.2, macOS 27.2.1). SwiftPM in this environment cannot locate the Swift Testing macro plugin on its own, so the script passes `-Xswiftc -load-plugin-library -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib`. Because XCTest is not included in CLT, Swift Testing is used.

**Results (2026-12-06, at commit time):**
- `Test run with 64 tests in 6 suites passed`. 62 ran and passed; the 2 real-API tests were skipped because no key was set.
- All 5 consecutive runs passed.
- Thread Sanitizer runs also passed with 0 warnings.
- Follow-up fix (test fixture synchronization):
  - The mock server registers a connection before the client sends `setup`, so reconnect tests that read `setup` immediately after `server.connection(1)` occasionally saw it empty. Repeating `LiveInterpreterTests` up to 150 times on the pre-fix tree reproduced a failure on the handle check at `:86`; the subsequent `resumed(sessionKept: true)` check passed, confirming the library did not drop the handle.
  - Those 4 tests now wait for `setup` arrival using `connectionAfterSetup`.
  - The socket-closure assertion after `stop()` was also updated to wait for asynchronous teardown.
  - No library code was changed.
  - Post-fix results: 300 iterations of `LiveInterpreterTests`, 40 iterations of the full offline suite, and 10 iterations under Thread Sanitizer all passed with 0 failures and 0 TSan warnings.

| Suite | Coverage |
|---|---|
| `WireTests` (11) | Re-parses actual serialized payloads as JSON to verify `setup` fields and the absence of forbidden fields. Audio frame bytes (LE, clamping, rounding, `NaN`), 100 ms re-chunking, `audioStreamEnd`, `contextUpdate`. Server message decoding (text & binary), discarding returned audio, duration parsing. Language normalization, text-merging rules, redaction, error mapping |
| `TurnLedgerTests` (16) | Interim replacement, final fragments and hypothesis tails, same-row updates for late finals after output/completion, input arriving after output, rapid back-and-forth (preserving prior captions), preventing empty new rows from stealing prior late finals, preserving intentional repetition, offset-based assignment, `interrupted`→`turnComplete` consumption, preserving `id` on reconnect with replay deduplication while allowing repetition after the window expires, offset-based replay detection, clean re-translation without duplication after mid-translation drop, re-tagging on direction change, automatic language detection, stale cleanup and memory cap, `finalizeAll` |
| `LiveInterpreterTests` (21) | Verified with a stateful mock server (per-connection transmit logs, handle issuance, connection stall/failure injection, server close, send stall). `setup` ordering and header key verification, audio ordering, 1011 drop followed by handle resume, backlog replay, row `id` preservation, and replay deduplication, backlog cap during outage (10/30 chunks) and `audioDropped`, `goAway` handover (immediate and after translation completes) with old-connection frames ignored, `contextUpdate` direction change, reconnect mode, and fallback on rejection, no retry and no key leak on 1008 auth rejection, typed error on handshake 403, single retry on transient error, no connection when key is missing, timeout when `setup` receives no response, status reporting and row preservation after 3 reconnect attempts are exhausted, `stop` wait cap (no response and stalled socket) with no callbacks afterward, absence of key in sent frames, status strings, and URLs |
| `WordDecisionTests` (8) | Zero requests for empty, whitespace-only, identical-to-original, or control-character candidates. Actual request payload (path `/v1beta/decisions`, headers, body keys, `criteria`, deduplication & trimming, timeout). Context cap and marking, 8-candidate cap. Threshold, `keep_original`, unknown option, and `probabilities` fallback. Shortened 0.2 s timeout (instead of 2.5 s) completes within 1 s. 400 `safety`, 429, 403, malformed JSON, missing key, Korean terms |
| `LoopbackTests` (6, serialized) | Spins up real `127.0.0.1` WebSocket and HTTP servers via `Network.framework` and points `GeminiEndpoint.override` at them to verify **the real `URLSessionLiveTransport` and `URLSessionDecisionTransport`**. Upgrade header `x-goog-api-key`, `setup`, 3 audio frames, transcription→row, 1008 close → `failed` with no reconnect, 1011 close → resume with handle `loop-1`, handshake 403 → `authenticationFailed`, refused port, deallocation of failed connection objects (instance count returns to 0), Decisions `POST` request line, headers, and body, 400 error |
| `RealAPITests` (2, opt-in) | Runs only when `GEMINI_API_KEY` or `GOOGLE_API_KEY` is set. Verifies Decision adopting `"Cooper Netties"` → `"Kubernetes"` and abstaining on `"table"` → `"cable"`. For Live, streams 16 kHz English speech synthesized with macOS `say` at real-time pace and verifies a Korean translation row is produced |

**Live Google Services (2026-12-06):**
- `RealAPITests` 2/2 passed (12.285 s, base `a1bf942`), run separately by the coordinator.
- A single run of the live-service QA tool `GeminiLiveQA` passed all 22 checks.
  - In a single auto-mode session, it sent `"Can we move the delivery to Thursday?"` (Samantha) → `"네, 오전에만 가능해요."` ("Yes, it's only possible in the morning.", Yuna) → `"Don't ship fifteen units yet."` (Samantha). Each utterance produced a distinct row with finalized source text and translation, preserving direction, question form, morning-only qualification, negation, and `15`.
  - Decision returned raw server responses directly on both calls and sent 0 requests when no usable candidates existed:
    - Replacing `Novara` → `Novera` in a two-sentence context that included a spelling-clue sentence (`use_01`, 0.97). This is a standalone `WordDecision` client result and does not prove the full in-app auto-correction flow.
    - Keeping the city name `Novara` in a single-sentence context (`keep_original`, 0.99).
  - Verbatim transcripts, responses, request counts, timings, and reproduction instructions are in [GEMINI-LIVE-QA.md](GEMINI-LIVE-QA.md). No edits to the `GeminiBridge` library code were needed.

**4-mode routing** (how the UI routes between `LocalKit` and `GeminiBridge` depending on the active mode) is verified by the UI owner in root tests. `GeminiEndpoint.override` and the loopback server approach were provided for this, and the injection points and authentication scheme were handed off to the UI implementer.

## 8. Limitations and Unverified Items
- **Scope of live Google API verification** ([GEMINI-LIVE-QA.md](GEMINI-LIVE-QA.md)):
  - Verified:
    - Full production `setup` accepted (including `activityHandling` and `contextWindowCompression`)
    - All server frames are binary JSON
    - Input transcription arrives as a single full-sentence `inputTranscription` per utterance; output transcription arrives as incremental fragments
    - Neither `interimInputTranscription`, `languageCode`, nor offsets arrived in this run
  - Not yet measured against live services:
    - Acceptance of `contextUpdate`
    - Close codes and reason strings
    - `goAway`, reconnection, and handle reuse
    - Authentication-failure and quota-exceeded responses
- Details absent from official documentation:
  - Offset string format and origin (connection-relative vs. session-relative). The implementation assumes `"1.5s"` format, connection-relative.
  - Whether `interimInputTranscription` and `outputTranscription` are cumulative or incremental. The implementation handles both formats.
  - Server frame type. The implementation handles both.
  - Conditions under which `voiceActivity` is sent
  - Minimum `goAway` lead time
  - WebSocket close-code table
- Without offsets, late-input assignment and replay detection rely on time and text heuristics. For example, if a user intentionally repeats the immediately preceding finalized sentence verbatim within a few seconds of reconnecting, it may be mistaken for a replay. When offsets arrive, detection is exact.
- Because Gemini 4 Live supports only `AUDIO` responses, translated speech audio is generated and its tokens are billed. Maju discards that audio immediately upon receipt. The dedicated `gemini-4-live-translate` model was not used, as instructed.
- `gemini-4-live` always has proactive audio enabled, so the model may not respond to some inputs. Such rows finalize after 12 s with only the source text remaining.
- Enabling compression lifts the 15-minute session limit. The ~10-minute connection lifetime is bridged with `goAway` and session resumption.
