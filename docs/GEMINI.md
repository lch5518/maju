# GeminiBridge — Gemini 4 Live 통역 · Gemini Decision 1 단어 결정

Maru 앱의 클라우드 엔진입니다. 독립 SwiftPM 라이브러리이며 위치는 `Packages/GeminiBridge`, product와 module 이름은 `GeminiBridge`입니다. macOS 14 이상에서 동작하고 외부 의존성은 없습니다. 루트 SwiftPM 앱이 `.package(path: "Packages/GeminiBridge")`로 링크합니다.

| 항목 | 값 |
|---|---|
| Live 모델 ID | `gemini-4-live` (setup에는 `models/gemini-4-live`로 전송) |
| Decision 모델 ID | `gemini-decision-1` (요청 본문의 `model` 필드) |
| Live 엔드포인트 | `wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent` |
| Decision 엔드포인트 | `POST https://generativelanguage.googleapis.com/v1beta/decisions` |
| 인증 | 두 API 모두 `x-goog-api-key` 헤더. URL에는 키를 넣지 않음 |
| 입력 오디오 | mono 16 kHz Float32 → 100 ms 단위 16-bit little-endian PCM, `audio/pcm;rate=16000`, base64 |

## 1. 공개 인터페이스

공유 계약은 그대로 구현했습니다. 굵게 표시한 항목은 테스트와 통합 편의를 위해 추가한 것이며 모두 선택 사항입니다.

```swift
public struct LiveUpdate: Sendable, Equatable {          // Equatable·public init은 추가 사항
    public let id: UUID, source: String, translation: String, language: String, isFinal: Bool
}
public actor LiveInterpreter {
    public init()
    public init(configuration: LiveConfiguration)                                    // 추가
    public init(transport: any LiveTransport, configuration: LiveConfiguration = .init()) // 추가: mock 주입
    public func start(key: String, language: String?,
                      onUpdate: @escaping @Sendable (LiveUpdate) -> Void,
                      onStatus: @escaping @Sendable (String) -> Void) async throws
    public func start(key:language:onUpdate:onStatusChange: @escaping @Sendable (LiveStatus) -> Void) async throws // 추가
    public func push(_ samples: [Float]) async
    public func setLanguage(_ language: String?) async
    public func stop() async
}
public enum WordDecision {
    public static func choose(key: String, context: String, original: String, replacements: [String]) async throws -> String?
    public static func choose(key:context:original:replacements:options: WordDecisionOptions,
                              transport: any DecisionTransport = URLSessionDecisionTransport.shared) async throws -> String? // 추가
}
public enum GeminiEndpoint { public static func override(live: URL?, rest: URL?) }  // 추가: loopback 테스트 전용
public enum GeminiModel { public static let live = "gemini-4-live", decision = "gemini-decision-1" }
public enum LiveStatus  // .description = onStatus에 전달되는 한국어 문구, isTerminal = stopped/failed
public enum GeminiBridgeError: Error, Equatable  // 키·오디오·전사 텍스트를 담지 않는 타입 오류
```

언어 식별자는 `"en"`, `"ko"`, `nil`(자동)입니다. `en-US`, `ko_KR` 같은 값도 정규화해서 받고, 그 밖의 값은 자동으로 취급합니다.

### 동작 계약
- `start`는 연결하고 `setup`을 보낸 뒤 `setupComplete`를 받으면 반환합니다. 실패하면 `GeminiBridgeError`를 던집니다. 키가 비어 있으면 네트워크 호출 없이 `missingKey`를 던집니다. 일시적인 오류는 한 번만 재시도합니다.
- `push`는 네트워크를 기다리지 않습니다. 오디오는 상한이 있는 로그에 쌓이고, 단일 pump가 순서대로 전송합니다.
- `setLanguage`는 세션 도중에도 동작합니다(아래 4절).
- `stop`은 남은 오디오와 `audioStreamEnd`를 보냅니다. 남은 번역은 `stopGrace`(기본 1초)라는 하나의 마감 시한 안에서만 기다립니다. 그 뒤 모든 행을 확정(final)으로 내보내고 소켓을 닫습니다. 반환한 뒤에는 콜백이 한 번도 실행되지 않습니다. 소켓 쓰기가 멈춰 있어도 이 시한을 넘기지 않습니다.
- 행은 `id`로 교체합니다. 행이 확정된 뒤 그 행에 속한 것이 분명한 늦은 입력 전사가 도착하면, 같은 `id`로 `isFinal == true`인 행을 다시 보낼 수 있습니다.
- `WordDecision.choose`의 반환값:
  - 채택한 교체어를 **넘겨받은 문자열 그대로** 반환합니다.
  - 원문을 유지하거나 신뢰도가 기준 미만이면 `nil`을 반환합니다(기권).
  - 쓸 수 있는 후보가 없으면 **요청을 보내지 않고** `nil`을 반환합니다.
  - 전송·HTTP 오류나 시간 초과는 `GeminiBridgeError`로 던집니다.

## 2. 공식 근거

이 작업에서 2026-12-06에 직접 조회한 공식 문서입니다. 코드의 필드명은 모두 아래 출처를 따릅니다.

| 출처 | 사용한 내용 |
|---|---|
| https://aistudio.google.com/docs/models/gemini-4-live | 모델 코드 `gemini-4-live`, 입력 131,072 / 출력 65,536 토큰, 세션 도중 `contextUpdate` 지원 |
| https://aistudio.google.com/api-reference/live (및 `/api-reference/live/bidi-generate-content`) | WSS 엔드포인트, `setup`·`realtimeInput.audio`·`audioStreamEnd`·`clientContent`, 서버 메시지 `setupComplete`·`serverContent`(`inputTranscription`, `interimInputTranscription`, `outputTranscription`, `turnComplete`, `generationComplete`, `interrupted`)·`goAway.timeLeft`·`sessionResumptionUpdate.newHandle/resumable`·`voiceActivity`, `realtimeInputConfig.activityHandling = NO_INTERRUPTION`, `setup.model` 형식 `models/{model}` |
| https://aistudio.google.com/docs/live-api/capabilities | native audio 모델은 **AUDIO 응답 modality만** 지원하고, 텍스트는 output audio transcription으로 얻음. 입력은 16-bit LE PCM이며 16 kHz가 기본. 지원 언어에 `en`·`ko` 포함 |
| https://aistudio.google.com/docs/live-api/session-management | 압축 없이 audio-only 세션은 15분, 연결은 약 10분, resumption handle은 2시간 유효, resume 시 모델 외 설정 변경 가능, `contextUpdate` WebSocket 형태 `{"contextUpdate":{"systemInstruction":{...}}}`, `contextWindowCompression.slidingWindow` |
| https://aistudio.google.com/docs/live-api/live-translate | 전용 번역 모델 `gemini-4-live-translate`의 `translationConfig`. Maru는 지시대로 `gemini-4-live`와 시스템 프롬프트를 사용하므로 이 필드는 보내지 않음 |
| https://aistudio.google.com/docs/decisions-api.md (및 `/docs/models/gemini-decision-1`) | `POST /v1beta/decisions`, `x-goog-api-key`, `model`/`input`/`questions`, `type:"choice"`, `instructions`, `criteria`(옵션ID→설명), 응답 `answers[key].choice/confidence/probabilities`. 옵션은 2~255개, 옵션 키는 1~128자이고 UTF-8 바이트순으로 정렬되며 동률이면 알파벳순 첫 키. 기권 필드는 없으며, 문서는 클라이언트 쪽 임계값 사용을 권장. timeout은 문서에 없음 |
| https://aistudio.google.com/docs/rate-limits | Live TPM(Free 65k), Decision RPM/TPM(Free 200/50k) |
| github.com/googleapis/go-genai `live.go` | 공식 Go SDK는 WebSocket upgrade 요청에 `header.Set("x-goog-api-key", apiKey)`를 넣고 URL에 키를 넣지 않음. 서버 프레임을 종류(text/binary)와 무관하게 JSON으로 해석. 헤더 인증을 기본으로 정한 근거 |

## 3. Live 통역 동작

### 와이어 포맷
- 첫 메시지(`setup`):
  ```json
  {"setup":{"model":"models/gemini-4-live",
    "generationConfig":{"responseModalities":["AUDIO"]},
    "systemInstruction":{"parts":[{"text":"…"}]},
    "realtimeInputConfig":{"activityHandling":"NO_INTERRUPTION"},
    "inputAudioTranscription":{},"outputAudioTranscription":{},
    "sessionResumption":{} | {"handle":"…"},
    "contextWindowCompression":{"slidingWindow":{}}}}
  ```
- 오디오는 `{"realtimeInput":{"audio":{"data":"<base64>","mimeType":"audio/pcm;rate=16000"}}}` 형태이며 100 ms(1600샘플, 3200바이트)씩 보냅니다. Float는 [-1, 1]로 clamp한 뒤 ×32767 하고 반올림합니다. NaN은 0으로 바꿉니다. 바이트 순서는 호스트와 무관하게 little-endian입니다.
- 서버 프레임은 text와 binary를 모두 JSON으로 해석합니다.
- **반환 오디오는 버립니다.** `serverContent.modelTurn`은 디코딩 구조체에 선언하지 않았습니다. 그래서 24 kHz 오디오는 디코딩·저장·재생 어느 것도 되지 않습니다.
- 원문은 `inputAudioTranscription`(`interimInputTranscription`·`inputTranscription`)에서, 번역은 `outputAudioTranscription`에서 가져옵니다.

### 시스템 프롬프트
`InterpreterPrompt.systemInstruction(direction:)`가 방향에 따라 프롬프트를 만듭니다.
- `en`: 영어를 한국어로 번역합니다.
- `ko`: 한국어를 영어로 번역합니다.
- `nil`: 발화마다 양방향으로 판단합니다.

모든 방향에 공통 규칙이 붙습니다.
- 질문은 질문으로 옮기고 답하지 않습니다.
- 부정(not/never/안/못/없다/아니다)을 정확히 보존합니다.
- 숫자·개수·단위·날짜·가격을 그대로 보존합니다.
- 고유명사를 보존합니다.
- 해설·인사·요약을 넣지 않습니다.
- 잡음이나 불명확한 입력에는 출력하지 않습니다.

### 행(turn) 구성 — `TurnLedger`
공식 문서가 밝힌 순서 보장은 다음뿐입니다.
- `inputTranscription`은 독립적으로 오며 순서 보장이 없습니다.
- `interimInputTranscription`은 자주 바뀌는 임시 가설입니다.
- 한 턴의 `outputTranscription`은 `generationComplete`나 `interrupted`보다 먼저 오고, 그 뒤에 `turnComplete`가 옵니다.

이 사실에 맞춰 순수 상태 머신을 두고 다음 규칙으로 행을 만듭니다.
- **interim은 교체합니다.** 화면에는 "확정된 입력 + 최신 interim 꼬리"를 표시합니다. 누적형 가설과 꼬리만 오는 가설을 모두 처리합니다. final 조각이 오면 interim에서 그만큼 앞부분을 잘라냅니다.
- **번역 라우팅**: 번역은 아직 응답이 끝나지 않은 가장 오래된 행으로 갑니다. 입력보다 출력이 먼저 와도 행이 생기고, 뒤늦게 온 입력이 그 행에 붙습니다.
- **늦은 final 입력**: 번역이 시작되었거나 `turnComplete`가 지난 뒤에 final 입력이 오는 경우를 다룹니다. 해당 행이 아직 확정 입력이 없거나 interim이 남아 있으면 그 행을 갱신합니다. 지연 창은 2.5초입니다. 다음 화자 때문에 생긴 빈 행이 이전 행의 늦은 final을 가져가지 않게 막습니다. 서버가 `startOffset`/`endOffset`이나 `voiceActivity.audioOffset`을 주면 오디오 구간으로 정확히 배정합니다.
- **빠른 주고받기**: `NO_INTERRUPTION`이라 다음 화자가 말을 시작해도 이전 번역이 끊기지 않습니다. `ACTIVITY_START`가 오면 이전 행이 번역 중이거나 끝났을 때만 새 행을 엽니다. 모델이 아직 답하기 전이라면 같은 턴으로 이어 붙입니다.
- `interrupted` 뒤에 오는 `turnComplete`는 그 턴의 몫으로 소비합니다. 그래서 다음 행을 잘못 완료시키지 않습니다.
- **확정 시점**: `turnComplete` 후 0.7초 동안 늦은 입력을 기다린 뒤 `isFinal`로 만듭니다. 입력도 출력도 없이 12초가 지난 행은 닫습니다. 메모리에는 최대 32행만 두고, 텍스트는 4000자에서 자릅니다.
- **의도적 반복은 유지합니다.** "No, no, no."처럼 연속으로 같은 조각이 와도 중복 제거를 하지 않습니다.
- `language`가 정해지는 방법:
  - 고정 방향이면 그 방향의 언어입니다. 단, 번역이 시작되지 않은 행은 방향을 바꿀 때 새 언어로 다시 표시합니다.
  - 자동이면 서버의 `languageCode`를 쓰고, 없으면 한글/라틴 문자 비율로 판단하고, 그래도 없으면 번역문의 반대 언어로 정합니다.

### 재연결·replay·generation 방어
- `sessionResumption`이 켜져 있습니다. `resumable == true`인 `newHandle`만 저장합니다.
- 연결이 끊기면(재시도 가능한 close code, 네트워크 오류):
  1. 연결 generation을 올려 이전 연결의 수신·송신·타이머 결과를 모두 버립니다.
  2. 응답이 끝난 행은 즉시 확정합니다.
  3. 아직 열린 행은 **같은 id를 유지한 채** 현재 표시 텍스트를 고정(freeze)합니다.
  4. 지수 backoff(0.5초에서 시작해 8초 상한, 6회)로 handle과 함께 재연결합니다. 두 번 실패하면 handle 없이 새 세션으로 시도합니다.
- **상한 있는 backlog**: 최근 8초 오디오만 보관합니다.
  - 재연결하면 열린 행이 시작된 지점부터 다시 보냅니다. 위치는 offset이 있으면 offset으로, 없으면 추정으로 정합니다.
  - 열린 행이 없으면 마지막 `turnComplete` 이후 최대 2초만 다시 보냅니다.
  - 끊긴 동안 8초를 넘은 오디오는 버리고 `audioDropped` 상태를 표시합니다.
- **replay와 의도적 반복 구분**: 다시 보낸 오디오가 이미 확정된 문장을 다시 전사하면 버립니다. 조건은 replay 창 안이고 다시 보낸 구간 안이며(offset이 있을 때), 텍스트가 최근 확정 문장에 포함되는 경우입니다. 열린 행의 재전사는 고정해 둔 텍스트와 `compose`(앞부분 일치·포함·겹침 병합)로 합칩니다. 그래서 중복 없이 같은 행을 갱신합니다. replay 창이 지난 뒤나 다시 보낸 구간 밖의 같은 문장은 새 행입니다.
- **`goAway`**:
  - 번역이 진행 중이 아니면 즉시 handle로 교체 연결합니다.
  - 진행 중이면 `turnComplete`까지, 또는 `timeLeft − 1초`까지 기다렸다가 교체합니다.
- 재시도하지 않는 오류: 인증(1008·"API key", HTTP 401/403), 할당량, 잘못된 요청(1007, 400). 이 경우 즉시 `failed` 상태를 표시하고 멈춥니다. 다시 `start`할 수 있습니다.

### 상태 문구(`onStatus`)
| LiveStatus | 문구 예 |
|---|---|
| connecting | `Gemini 4 Live 연결 중…` |
| live | `실시간 통역 중 (영어→한국어)` / `(한국어→영어)` / `(자동: 영어↔한국어)` |
| reconnecting | `연결 끊김 — 재연결 중 (1/6): 연결이 닫혔습니다 (1011: …).` |
| resumed | `재연결됨 — 세션 이어서 통역 중 (…)` / `재연결됨 — 새 세션으로 통역 중 (…)` |
| handover | `서버 세션 교체 중…` |
| directionChanged | `통역 방향 변경: 한국어→영어` |
| audioDropped | `네트워크 지연으로 오디오 2.0초를 건너뛰었습니다` |
| stopped | `통역 중지됨` |
| failed | `연결 실패: API 키가 거부되었습니다.` 등 |

서버가 보낸 close 사유는 120자로 줄이고, 키가 들어 있으면 `•••`로 가립니다.

## 4. 세션 도중 방향 변경
- 기본 방식은 Gemini 4 Live의 `contextUpdate`로 새 시스템 프롬프트를 보내는 것입니다. 오디오가 끊기지 않습니다.
- 서버가 5초 안에 거부하면(1007/1003 close 또는 invalid request) 그 세션에서는 자동으로 **새 setup을 실은 resume 재연결**로 바꿉니다. 문서상 resume 때 모델 외 설정은 바꿀 수 있습니다. 문서에서 "연결 중 설정 변경 불가"라는 문장과 `contextUpdate` 지원이 서로 어긋나 이런 대비책을 두었습니다.
- `LiveConfiguration.directionChange = .reconnect`로 처음부터 재연결 방식을 쓸 수도 있습니다.
- 재연결·재시도 때 보내는 setup은 언제나 현재 방향을 담습니다.

## 5. Decision 1 단어 결정
- 요청 예시:
  ```json
  {"model":"gemini-decision-1",
   "input":"Live speech-recognition transcript excerpt (…⟦ ⟧):\n…the ⟦Cooper Netties⟧ cluster…\n\nQuestioned span: “Cooper Netties”",
   "questions":{"word":{"type":"choice","instructions":"…Choose keep_original unless…",
     "criteria":{"keep_original":"Keep “Cooper Netties” unchanged…","use_01":"Replace “Cooper Netties” with “Kubernetes”."}}}}
  ```
- **원문 유지 옵션**은 `keep_original`입니다. 옵션은 UTF-8 바이트순으로 정렬되므로 `use_NN`보다 앞서고, 동률이면 원문이 이깁니다.
- **관련 텍스트만, 상한 있게 보냅니다.** 원문이 처음 나오는 위치 주변 240자를 단어 경계에서 자르고 `⟦ ⟧`로 표시합니다. 원문이 컨텍스트에 없으면 최근 꼬리 240자만 보냅니다. 후보는 최대 8개이고 각 64자 이하입니다. 제어문자가 든 후보, 원문과 같은 후보, 중복 후보는 뺍니다.
- **후보가 없으면 호출하지 않습니다.**
- **임계값**: `choice`가 `use_NN`이고 `confidence`(없으면 `probabilities[choice]`)가 0.75 이상일 때만 채택합니다.
- **시간 상한**: 요청 전체를 2.5초로 제한합니다(`URLRequest.timeoutInterval`과 비대기 race를 함께 씀). 넘기면 `GeminiBridgeError.timedOut`을 던집니다.
- 오류에서는 문서화된 code(`safety`, `RESOURCE_EXHAUSTED` 등)와 HTTP status만 남깁니다. 서버의 `message`는 버립니다. 서버 메시지에 단어가 들어 있을 수 있기 때문입니다.
- `WordDecisionOptions`로 임계값, timeout, 컨텍스트 길이, 후보 수를 조정할 수 있습니다.

## 6. 개인정보·보안
- 키는 `x-goog-api-key` 헤더로만 보냅니다(`LiveConfiguration.keyPlacement`의 기본값 `.header`). URLSession 진단 정보나 URLError에 URL이 실려도 키가 노출되지 않습니다. 문서의 raw 예제처럼 `?key=`가 필요하면 `.query`를 고를 수 있습니다.
- 라이브러리에는 `print`/`NSLog`/`os_log`/`Logger` 호출이 하나도 없습니다(`grep`으로 확인). 키, 오디오, 단어를 어디에도 기록하지 않습니다.
- 전송 오류는 URL을 빼고 설명합니다(`Redactor.describe`). 오류 타입의 연관값에는 키도 전사 텍스트도 넣지 않습니다.
- 세션은 ephemeral이며 URL cache와 cookie storage를 쓰지 않습니다.
- `GeminiEndpoint.override`:
  - 같은 프로세스의 테스트에서 실제 encoder와 transport를 로컬 mock으로 돌리기 위한 기능입니다.
  - **loopback 호스트**(`127.0.0.1`, `::1`, `localhost`)만 받습니다. 다른 URL은 무시하고 기본값을 유지합니다.
  - 저장되지 않으며 사용자에게 보이는 설정도 없습니다. lock으로 보호됩니다.
  - 연결이나 요청을 만들 때 그 시점의 값을 한 번 읽습니다.
  - `nil`을 넘기면 기본값으로 돌아갑니다.
- 앱 전용 Keychain은 UI 담당입니다. 라이브러리는 자격 증명 저장소를 찾지 않습니다.
- 실제 API 테스트는 두 가지입니다.
  - `RealAPITests`: 이미 설정된 `GEMINI_API_KEY`나 `GOOGLE_API_KEY`만 읽고 값을 출력하지 않습니다.
  - 실서비스 검수 도구 `GeminiLiveQA`(`scripts/live-qa.sh`): Maru의 Keychain 항목 하나를 `/usr/bin/security`가 읽어 파이프로 stdin에 넘깁니다. 키는 인수·환경 변수·파일·출력에 놓이지 않고, 출력과 보고서는 키 조각 검사를 거칩니다. 자세한 내용은 [GEMINI-LIVE-QA.md](GEMINI-LIVE-QA.md) §5에 있습니다.

## 7. 테스트와 검증 증거

실행 방법:
```sh
Packages/GeminiBridge/scripts/test.sh                 # = swift test (+ CLT 환경 우회)
Packages/GeminiBridge/scripts/test.sh --sanitize=thread
Packages/GeminiBridge/scripts/live-qa.sh --dry-run    # 실서비스 검수용 합성 음성만 확인 (키·네트워크 없음)
MARU_GEMINI_LIVE_QA=1 Packages/GeminiBridge/scripts/live-qa.sh   # 실제 Google 호출(과금), docs/GEMINI-LIVE-QA.md §6
```
이 머신에는 Xcode 없이 Command Line Tools만 있습니다(Swift 6.4.2, macOS 27.2.1). 이 환경의 SwiftPM은 Swift Testing 매크로 플러그인을 스스로 찾지 못합니다. 그래서 스크립트가 `-Xswiftc -load-plugin-library -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib`를 붙입니다. XCTest는 CLT에 없으므로 Swift Testing을 사용합니다.

**결과(2026-12-06, 커밋 시점):**
- `Test run with 64 tests in 6 suites passed`. 62개는 실행되어 통과했고, 실제 API 2개는 키가 없어 skip되었습니다.
- 5회 연속 실행 모두 통과했습니다.
- Thread Sanitizer 실행에서도 모두 통과했고 경고는 0건입니다.
- 후속 수정(테스트 픽스처 동기화):
  - 모의 서버가 연결을 등록하는 시점은 클라이언트가 `setup`을 보내기 전입니다. 그래서 재연결 테스트가 `server.connection(1)` 직후 `setup`을 읽으면 가끔 비어 있었습니다. 수정 전 트리에서 `LiveInterpreterTests`를 최대 150회 반복하자 `:86`의 handle 검사에서 실패가 재현되었습니다. 이후의 `resumed(sessionKept: true)` 검사는 통과했으므로 제품이 handle을 버린 것은 아닙니다.
  - 해당 테스트 4개는 이제 `connectionAfterSetup`으로 setup 수신을 기다립니다.
  - `stop()` 뒤 소켓 닫힘 확인도 비동기 teardown을 기다리도록 바꿨습니다.
  - 라이브러리 코드는 바꾸지 않았습니다.
  - 수정 뒤 결과: `LiveInterpreterTests` 300회, 전체 오프라인 스위트 40회, Thread Sanitizer 10회 반복 모두 실패 0건, TSan 경고 0건.

| 스위트 | 검증 내용 |
|---|---|
| `WireTests` (11) | 실제 직렬화 payload를 JSON으로 다시 파싱해 setup 필드와 금지 필드 부재를 확인. 오디오 프레임 바이트(LE, clamp, 반올림, NaN), 100 ms 재청킹, `audioStreamEnd`, `contextUpdate`. 서버 메시지 디코딩(text·binary), 반환 오디오 미보관, duration 파싱. 언어 정규화, 텍스트 병합 규칙, redaction, 오류 매핑 |
| `TurnLedgerTests` (16) | interim 교체, final 조각과 가설 꼬리, 출력·완료 뒤 늦은 final의 같은 행 갱신, 출력 뒤에야 온 입력, 빠른 주고받기(이전 캡션 유지), 빈 새 행의 가로채기 방지, 의도적 반복 유지, offset 기반 배정, interrupted→turnComplete 소비, 재연결 때 id 유지와 replay 제거 후 창이 지나면 반복 허용, offset 기반 replay 판정, 번역 도중 끊김 뒤 중복 없는 재번역, 방향 변경 재표시, 자동 언어 판정, stale 정리와 메모리 상한, finalizeAll |
| `LiveInterpreterTests` (21) | 상태를 가진 mock 서버(연결별 송신 기록, handle 발급, 연결 일시정지·실패 주입, 서버 close, 송신 정지)로 검증. setup 선행과 헤더 키 확인, 오디오 순서, 1011 drop 뒤 handle resume·backlog 재전송·행 id 유지·replay 제거, 끊긴 동안 backlog 상한(10/30청크)과 `audioDropped`, goAway 교체(즉시·번역 완료 후) 후 이전 연결 프레임 무시, `contextUpdate` 방향 변경·reconnect 방식·거부 시 fallback, 1008 인증 거부 때 재시도 없음과 키 비노출, handshake 403 타입 오류, 일시 오류 1회 재시도, 키 없음 무연결, setup 응답 없음 timeout, 재연결 3회 소진 후 표시·행 보존, stop 대기 상한(응답 없음·소켓 정지)과 이후 콜백 없음, 송신 프레임·상태·URL에 키 없음 |
| `WordDecisionTests` (8) | 후보 없음·공백·원문과 같음·제어문자면 요청 0건. 실제 요청 payload(경로 `/v1beta/decisions`, 헤더, 본문 키, criteria, 중복 제거·trim, timeout). 컨텍스트 상한과 표시, 후보 8개 상한. 임계값·`keep_original`·모르는 옵션·probabilities 대체값. 2.5초 대신 0.2초로 줄인 시간 상한이 1초 안에 끝남. 400 `safety`·429·403·잘못된 JSON·키 없음, 한국어 용어 |
| `LoopbackTests` (6, 직렬) | Network.framework로 띄운 실제 127.0.0.1 WebSocket·HTTP 서버를 `GeminiEndpoint.override`로 지정해 **실제 `URLSessionLiveTransport`와 `URLSessionDecisionTransport`**를 검증. upgrade 헤더 `x-goog-api-key`, setup, 오디오 3프레임, 전사→행, 1008 close → `failed`이고 재연결 없음, 1011 close → handle `loop-1`로 resume, handshake 403 → `authenticationFailed`, 거부된 포트, 실패한 연결 객체 해제(인스턴스 수 0으로 복귀), Decisions POST 요청줄·헤더·본문, 400 오류 |
| `RealAPITests` (2, opt-in) | `GEMINI_API_KEY`나 `GOOGLE_API_KEY`가 있을 때만 실행. Decision으로 "Cooper Netties→Kubernetes 채택"과 "table→cable 기권"을 확인. Live에는 macOS `say`로 만든 16 kHz 영어 음성을 실시간 속도로 보내 한국어 번역 행이 나오는지 확인 |

**실제 Google 서비스 (2026-12-06):**
- `RealAPITests` 2/2 통과(12.285 s, 기준 `a1bf942`)는 코디네이터가 별도로 실행했습니다.
- 실서비스 검수 도구 `GeminiLiveQA`의 실행 1회에서 22개 검사가 모두 통과했습니다.
  - 자동 모드 세션 하나에서 "Can we move the delivery to Thursday?"(Samantha) → "네, 오전에만 가능해요."(Yuna) → "Don't ship fifteen units yet."(Samantha)를 보냈습니다. 발화마다 확정 원문과 번역 행이 따로 나왔고, 방향·질문·오전 한정·부정·15가 모두 유지되었습니다.
  - Decision은 두 결과 모두 원시 응답 그대로였고, 후보가 없으면 요청 0건이었습니다.
    - 철자 단서 문장을 함께 넣은 두 문장 컨텍스트의 Novara→Novera 교체(`use_01` 0.97). WordDecision 클라이언트 단독 결과이며 앱 자동 교정 전체 흐름의 증명은 아닙니다.
    - 한 문장짜리 도시 이름 Novara 유지(`keep_original` 0.99).
  - 원문·응답·요청 수·시간 그대로의 기록과 재현 방법은 [GEMINI-LIVE-QA.md](GEMINI-LIVE-QA.md)에 있습니다. GeminiBridge 라이브러리 코드는 수정이 필요하지 않았습니다.

**4가지 모드 라우팅**(UI가 모드에 따라 LocalKit과 GeminiBridge 중 어디로 보낼지)은 UI 담당이 루트 테스트에서 확인합니다. 이를 위해 `GeminiEndpoint.override`와 loopback 서버 방식을 제공했고, 주입 지점과 인증 방식은 UI 작업자에게 전달했습니다.

## 8. 한계와 미확인 사항
- **실제 Google API 검증 범위**([GEMINI-LIVE-QA.md](GEMINI-LIVE-QA.md)):
  - 확인된 것:
    - 제품 setup 전체 수락(`activityHandling`, `contextWindowCompression` 포함)
    - 서버 프레임이 모두 binary JSON
    - 입력 전사는 발화당 `inputTranscription` 한 번에 문장 전체, 출력 전사는 증분형 조각
    - 이번 실행에서는 `interimInputTranscription`·`languageCode`·offset이 오지 않음
  - 아직 실측하지 않은 것:
    - `contextUpdate` 수락
    - close code와 사유 문구
    - `goAway`·재연결·handle 재사용
    - 인증 실패·한도 초과 응답
- 공식 문서에 없는 것들:
  - offset 문자열 형식과 기준점(연결 기준인지 세션 기준인지). 구현은 `"1.5s"` 형식, 연결 기준으로 가정했습니다.
  - `interimInputTranscription`·`outputTranscription`이 누적형인지 증분형인지. 구현은 두 형식을 모두 처리합니다.
  - 서버 프레임 종류. 구현은 둘 다 처리합니다.
  - `voiceActivity` 송신 조건
  - `goAway` 최소 시간
  - WebSocket close code 표
- offset이 없으면 늦은 입력 배정과 replay 판정은 시간·텍스트 휴리스틱에 의존합니다. 예를 들어 재연결 직후 몇 초 안에 직전 확정 문장을 사용자가 일부러 똑같이 다시 말하면 replay로 오인할 수 있습니다. offset이 오면 정확합니다.
- Gemini 4 Live는 AUDIO 응답만 지원하므로 번역 음성이 생성되고 그 토큰이 과금됩니다. Maru는 그 오디오를 받자마자 버립니다. 전용 `gemini-4-live-translate` 모델은 지시에 따라 쓰지 않았습니다.
- `gemini-4-live`는 proactive audio가 항상 켜져 있습니다. 모델이 일부 입력에 응답하지 않을 수 있습니다. 그런 행은 원문만 남은 채 12초 뒤 확정됩니다.
- 압축을 켜서 15분 세션 제한을 풀었습니다. 약 10분인 연결 수명은 `goAway`와 resume으로 넘깁니다.
