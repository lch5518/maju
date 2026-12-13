[English](../GEMINI-LIVE-QA.md) · **한국어**

# Gemini 실서비스 검증 — Gemini 4 Live · Gemini Decision 1

> 이 문서의 측정과 검사는 앱 이름이 마루(Maru)이던 때 실행했습니다. 명령, 경로, 식별자, 표본 문장은 현재 이름(`maju`·`Maju`·`MAJU_`·`app.maju.Maju`·‘마주’)으로 바꿔 적었습니다. 당시 실행에서는 `maru`·`Maru`·`MARU_`·`app.maru.Maru`·‘마루’였고, 인용한 인식 결과와 확인 창 문구도 그 이름이었습니다.

실제 Google 서비스에 **실제 GeminiBridge 코드**(`LiveInterpreter`, `WordDecision`, `URLSessionLiveTransport`, `URLSessionDecisionTransport`)를 연결해 돌린 결과입니다. 입력은 합성 음성뿐입니다. 실제 마이크나 주변 소리는 쓰지 않았고, 모델이 돌려준 음성은 재생하지 않았습니다.

| 항목 | 값 |
|---|---|
| 실행 시각 | 2026-12-06 15:04:48Z 시작 (현지 18:04, UTC+3). Keychain 승인 대기 뒤 Decision 2건, Live 세션은 15:06:35Z–15:06:56Z |
| 코드 | 브랜치 `maju-actual-google`, 기준 `a1bf942` + 검수 도구 커밋 `a7e6b78`. GeminiBridge 라이브러리 소스는 `a1bf942`와 같습니다(수정 없음) |
| 기기 | Apple M6 Mac, macOS 27.2.1 (26B7131), Command Line Tools Swift 6.4.2 |
| 모델 | Live `gemini-4-live`(setup에는 `models/gemini-4-live`), Decision `gemini-decision-1` |
| 엔드포인트 | `wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent`, `POST https://generativelanguage.googleapis.com/v1beta/decisions` (모두 공식 기본값이고 override 없음) |
| 인증 | 두 API 모두 `x-goog-api-key` 헤더. URL query에 키가 없음을 요청마다 확인했습니다 |
| 결과 | **22개 검사 모두 통과**, 재연결 0회, 실패 상태 0회, 비밀 감시 위반 0건(종료 코드 0) |

## 1. 요청 종류와 횟수

| 요청 | 횟수 | 상태 | 비고 |
|---|---|---|---|
| Decision `POST /v1beta/decisions` | 2 | 200, 200 | `Content-Type: application/json`, 지연 0.464 s · 0.571 s(제품 시간 상한 2.5 s 안) |
| Decision 후보 없음·쓸 수 없는 후보 | 0 | 요청 없음 | 클라이언트가 보내지 않고 `nil` 반환 |
| Live WebSocket 연결 | 1 | handshake 성공, `setupComplete`까지 0.643 s | 재연결·재시도 0회 |
| Live 클라이언트 메시지 | `setup` 1, `realtimeInput.audio` 197(19.7 s, 100 ms 단위), `realtimeInput.audioStreamEnd` 1 | — | 첫 setup에 resumption handle 없음 |
| Live 서버 메시지 | 125 프레임(모두 **binary**), `setupComplete` 1, `serverContent` 63, `voiceActivity` 6, `usageMetadata` 3, `sessionResumptionUpdate` 1(`resumable: true`) | — | `serverContent` 안: `modelTurn` 51(음성, 디코딩 안 함), `inputTranscription` 3, `outputTranscription` 9, `generationComplete` 3, `turnComplete` 3 |

과금 관련 관찰: 마지막 `usageMetadata`는 prompt 731 / response 77 / total 808 토큰이었습니다(세션 누적인지 턴 단위인지는 이 실행만으로 가리지 않았습니다). Decision 응답 본문에는 `answers`와 `usage` 두 필드가 있었습니다. 한도·권한 오류(403, 429 등)는 나오지 않았습니다.

## 2. Gemini 4 Live — 자동(AUTO) 양방향 세션 1회

설정: `LiveInterpreter`에 `LiveConfiguration()` 기본값(`NO_INTERRUPTION`, sliding window 압축, 입력·출력 전사)을 쓰고 `language: nil`(자동)로 시작했습니다. 하나의 세션에 다음 세 발화를 차례로 보냈습니다. 음성은 `say -v Samantha` / `say -v Yuna`로 만든 mono 16 kHz 16-bit PCM이고, 실제 마이크처럼 100 ms마다 1600샘플씩 실시간 속도로 보냈습니다. 앞에 0.5 s 무음을 두었고, 발화 사이에는 무음을 계속 보내다가 그 턴의 `turnComplete`가 온 뒤(최소 2 s) 다음 발화를 보냈습니다. 마지막 발화 뒤에는 1.5 s 무음을 더 보내고 `stop()`을 불렀습니다.

| # | 보낸 문장 (음성) | 길이 | 확정 원문 (`inputTranscription`, 그대로) | 번역 (`outputTranscription` 조각 → 행) | 행 언어 |
|---|---|---|---|---|---|
| U1 | "Can we move the delivery to Thursday?" (Samantha) | 2.17 s | `Can we move the delivery to Thursday?` | `배송을 목요일로 ` + `변경할` + ` 수 있을까요?` → **배송을 목요일로 변경할 수 있을까요?** | `en` |
| U2 | "네, 오전에만 가능해요." (Yuna) | 1.94 s | `네, 오전애만 가능해요.` | `Yes, it is ` + `only available` + ` in the morning.` → **Yes, it is only available in the morning.** | `ko` |
| U3 | "Don't ship fifteen units yet." (Samantha) | 1.88 s | `Don't ship 15 units yet.` | `아직 15개를 ` + `배송하지` + ` 마세요.` → **아직 15개를 배송하지 마세요.** | `en` |

검사 항목(모두 통과):
- 발화마다 `inputTranscription`이 와서 원문이 확정되었고 행이 `isFinal == true`가 되었습니다. 세 발화가 서로 다른 세 행이 되었고, 행은 모두 3개였습니다. 실행 뒤 도구의 `L1.distinctRows` 검사를 강화해 이제는 행 수가 발화 수와 같아야 통과합니다(추가 행이 있으면 실패). 저장된 이번 실행은 행이 정확히 3개라서 새 조건으로도 통과합니다. 재실행은 하지 않았습니다.
- 발화마다 `outputTranscription`이 와서 번역이 채워졌습니다.
- 방향: U1·U3은 행 언어 `en`이고 번역이 한글입니다. U2는 행 언어 `ko`이고 번역이 영어입니다. 자동 모드에서 발화마다 방향을 바꿨습니다.
- 의미:
  - U1은 질문이 질문으로 남았고("…수 있을까요?") 답하지 않았습니다. 목요일이 유지되었습니다.
  - U2는 오전 한정("only … in the morning")이 유지되었습니다.
  - U3은 부정("하지 마세요")과 수량 15가 유지되었습니다. "yet"도 "아직"으로 옮겼습니다.
- 상태 문구는 `Gemini 4 Live 연결 중…` → `실시간 통역 중 (자동: 영어↔한국어)` → `통역 중지됨` 세 개뿐이었습니다.

발화가 끝난 시점부터 잰 시간(초):

| # | 첫 확정 원문 | 첫 번역 조각 | `turnComplete` | 행 확정(`isFinal`) |
|---|---|---|---|---|
| U1 | 1.18 | 1.18 | 3.96 | 4.70 |
| U2 | 1.01 | 1.01 | 3.51 | 4.21 |
| U3 | 0.89 | 0.90 | 3.98 | 4.68 |

`turnComplete`가 늦게 오는 이유는 모델이 번역 음성을 끝까지 생성하기 때문입니다. 행 확정은 `turnComplete` 뒤 `finalizeDelay` 0.7 s만큼 더 늦습니다. 번역 텍스트는 첫 조각부터 화면에 보입니다.

### 이 실행에서 관찰한 와이어 동작

`docs/GEMINI.md` §8에서 미확인으로 남겼던 항목 중 이번 실행으로 확인된 것들입니다.
- **setup 수락**: 제품 setup(`model`, `generationConfig.responseModalities:["AUDIO"]`, `systemInstruction`, `realtimeInputConfig.activityHandling:"NO_INTERRUPTION"`, `inputAudioTranscription`, `outputAudioTranscription`, `sessionResumption`, `contextWindowCompression.slidingWindow`)을 그대로 받아 `setupComplete`를 돌려주었습니다.
- **프레임 종류**: 서버 메시지 125개가 모두 binary WebSocket 프레임이었습니다. 이 안에 JSON이 들어 있으며, 구현이 binary도 JSON으로 읽기 때문에 정상 동작했습니다.
- **입력 전사**: 발화마다 `inputTranscription` 한 번에 문장 전체가 왔습니다. `interimInputTranscription`은 한 번도 오지 않았습니다. `languageCode`, `startOffset`/`endOffset`도 없었습니다. 그래서 행 언어는 문자 비율 판정으로 정해졌습니다.
- **출력 전사**: 증분형입니다. 조각에 앞뒤 공백이 붙어 오고, 이어 붙이면 문장이 됩니다.
- **순서**: 확정 원문과 첫 번역 조각이 거의 동시에(2–18 ms 차이) 왔습니다. `turnComplete`는 첫 번역 조각보다 2.5–3.1 s 뒤에 왔습니다(2.78, 2.49, 3.07 s). `generationComplete`는 턴 3개에 모두 3번 왔지만, 번역 조각과의 상대 순서는 기록하지 않았습니다.
- `voiceActivity`는 발화 3개에 모두 6번 왔습니다. 종류별 내역과 `audioOffset`은 기록하지 않았습니다.
- `sessionResumptionUpdate`는 1번(`resumable: true`) 왔습니다. handle 값은 기록하지 않았습니다.
- 반환 음성 `modelTurn`은 51프레임이었습니다. GeminiBridge는 디코딩 구조체에 이 필드를 선언하지 않아 받는 즉시 버립니다.

## 3. Gemini Decision 1 — 단어 선택

제품 기본값 `WordDecisionOptions()`(임계값 0.75, 시간 상한 2.5 s)를 썼습니다. 옵션은 `keep_original`("Keep “Novara” unchanged; …")과 `use_01`("Replace “Novara” with “Novera”.")입니다.

| # | 목적 | 컨텍스트 (원문 `Novara`, 후보 `Novera`) | 원시 응답 `choice` · `confidence` · `probabilities` | 반환값 | 판정 경로 |
|---|---|---|---|---|---|
| D1 | **WordDecision 클라이언트 단독**, 철자 단서를 넣은 두 문장 | "Novera is our team's issue tracker. Please file the crash report in Novara before the release review." | `use_01` · 0.9693 · keep_original 0.0307 / use_01 0.9693 | `"Novera"` | **원시 응답을 그대로 채택**(0.75 이상) |
| D2 | 유지가 분명함 | "Our train from Milan stops in Novara, a city in Piedmont, before it reaches Turin." | `keep_original` · 0.9921 · keep_original 0.9921 / use_01 0.0079 | `nil` | **원시 응답 자체가 `keep_original`**(임계값 대체 아님) |
| S1 | 후보 없음 | 후보 `[]` | 요청 0건 | `nil` | 클라이언트 생략 |
| S2 | 쓸 수 없는 후보만 있음 | 후보 `["Novara", " Novara ", "   ", "Nov\u0007era"]`(원문과 같음·공백·제어문자) | 요청 0건 | `nil` | 클라이언트 생략 |

**D1의 범위**
- D1은 `WordDecision.choose`에 두 문장 컨텍스트를 직접 넣은 실제 클라이언트 결과입니다. 앞 문장 "Novera is our team's issue tracker."는 올바른 철자를 일부러 알려 주는 단서입니다.
- 앱에서는 `DictionaryMatcher.boundedContext`가 후보가 들어 있는 현재 문장만 보냅니다. 이 경우라면 "Please file the crash report in Novara before the release review."만 가므로, 이 단서는 Decision에 전달되지 않습니다.
- 따라서 D1은 앱 화면의 자동 교정 전체 흐름(인식 → 사전 → Decision → 재번역 → 적용)을 증명하지 않습니다.
- 한 문장만 보낸 D2(도시 이름)나 기준선의 Cooper Netties·table 사례와도 조건이 다릅니다.
- 단서 없이 후보 문장 하나만 보냈을 때의 결과는 재지 않았습니다.

두 실제 응답 모두 확신도가 임계값에서 멀었습니다(0.97, 0.99). 그래서 이번 표본에서는 임계값이나 대체 규칙(모르는 옵션, 확신도 없음)이 결과를 바꾼 경우가 없었습니다. 그런 경로는 `WordDecisionTests`의 모의 응답으로만 검증되어 있습니다.

## 4. 기준선 — 기존 `RealAPITests` (상위 작업자가 별도로 실행)

이 문서의 검수 도구와는 따로, 코디네이터가 같은 기준 커밋 `a1bf942`에서 기존 opt-in 스위트를 실제 키로 실행한 결과입니다. 이 작업에서는 다시 돌리지 않았습니다.
- `RealAPITests` 2/2 통과, 12.285 s.
- Decision: "Cooper Netties → Kubernetes" 채택, "table"을 "cable"로 바꾸지 않고 유지. 두 건 합쳐 0.826 s.
- Live: 영어 "Do you have two rooms? I do not need breakfast."에서 영어 원문과 한국어 번역 행이 나왔습니다. 11.459 s는 실시간 속도 음성과 무음 대기를 포함한 테스트 시간이며 지연 시간이 아닙니다.

## 5. 키 처리와 기록 범위

- 키는 Maju가 저장한 로그인 Keychain 항목(서비스 `app.maju.Maju.gemini`, 계정 `gemini-api-key`) 하나에서만 읽었습니다. 소유자가 자기 키임을 확인하고 사용을 승인했습니다. 항목은 바꾸거나 지우지 않았고, 다른 자격 증명은 열지 않았습니다.
- `/usr/bin/security find-generic-password … -w`의 출력이 파이프로 곧바로 `GeminiLiveQA`의 stdin에 들어갑니다. 키는 명령 인수, 환경 변수, 셸 변수, 파일, 화면 출력 어디에도 놓이지 않습니다. `GeminiLiveQA`는 터미널 stdin을 거부합니다.
- 이번 실행에서 `/usr/bin/security`의 Keychain 읽기 때 SecurityAgent 확인 창("security"가 `app.maju.Maju.gemini` 사용 요청)이 한 번 떴고, 소유자가 승인했습니다. 앞선 승인은 1회용이었습니다. 키는 실행당 한 번만 읽습니다.
- 출력되는 모든 줄과 보고서는 키의 12자 연속 구간 하나라도 들어 있으면 가리고, 종료 코드 3으로 끝나며, 보고서를 쓰지 않습니다. 이번 실행에서는 걸린 것이 없었습니다(종료 코드 0).
- `CFNETWORK_DIAGNOSTICS`가 설정되어 있으면 실행을 거부합니다. 스크립트도 이 변수를 지웁니다. URLSession 연결은 ephemeral이고 cache와 cookie를 쓰지 않습니다.
- 기록은 허용 목록 방식입니다.
  - 남기는 것: 의도한 합성 발화의 전사, Decision의 `choice`·`confidence`·`probabilities`와 옵션 문구(합성 입력), 메시지 종류별 개수, HTTP 상태, 시간, `Content-Type`.
  - 남기지 않는 것: 다른 응답 헤더, 상관 ID, resumption handle, 서버 envelope 전체, 서버 오류 메시지 본문, 반환 음성.
- 합성 음성은 `say`가 0700 권한 임시 폴더에 만들고 바로 지웁니다. 오디오일 뿐 키는 들어가지 않으며, `say` 자식 프로세스의 stdin은 `/dev/null`입니다.

## 6. 재현 방법

```sh
# 키 없이: 합성 음성만 만들어 길이를 확인 (네트워크 없음)
Packages/GeminiBridge/scripts/live-qa.sh --dry-run

# 실제 서비스 (과금됨): Decision 2건 + Live 세션 1회(약 20 s 오디오)
MAJU_GEMINI_LIVE_QA=1 Packages/GeminiBridge/scripts/live-qa.sh --report "$TMPDIR/maju-live-qa.json"
#   --skip-live / --skip-decision 으로 한쪽만 실행
```
- `MAJU_GEMINI_LIVE_QA=1`이 없으면 키를 읽지 않고 종료 코드 2로 끝납니다.
- SecurityAgent 확인 창이 뜨면 반드시 **허용(1회)**만 누르고 **항상 허용**은 누르지 마세요. `/usr/bin/security`를 항상 허용하면 같은 계정의 다른 프로세스도 확인 없이 키를 읽을 수 있습니다.
- 종료 코드: 0 = 모든 검사 통과, 1 = 검사 실패, 2 = 사용법이나 환경 오류, 3 = 비밀 감시 위반.
- 보고서(JSON, 0600)에는 위 허용 목록만 들어 있습니다.
- `GeminiLiveQA`는 GeminiBridge 패키지의 실행 타깃입니다. 제품(product)으로 내보내지 않으므로 앱에 링크되지 않습니다(`scripts/package.sh`는 `--product Maju`만 빌드합니다).

## 7. 알려진 한계

- **표본이 작습니다.** 실행은 1회이고, 합성 음성 3문장과 Decision 2건뿐입니다. 실제 사람 목소리, 실제 마이크, 잡음, 겹치는 발화, 긴 세션은 재지 않았습니다.
- **인식 오류가 있었습니다.** U2의 원문 전사는 `오전애만`이었습니다(보낸 문장은 `오전에만`). 서버 쪽 인식 결과이며 GeminiBridge가 고칠 수 있는 부분이 아닙니다. 그래도 번역의 의미("only … in the morning")는 맞았습니다.
- U3의 "fifteen"은 원문 전사에서 숫자 `15`로 바뀌었습니다. 번역에도 `15`로 남았습니다.
- **이번 실행에서 확인하지 않은 것**:
  - 세션 도중 방향 변경(`contextUpdate` 수락 여부)
  - `goAway`·재연결·resumption handle 재사용
  - close code와 사유 문구
  - 인증 실패·한도 초과 응답(모의 서버 테스트로만 검증)
  - `interimInputTranscription`·offset·`languageCode`가 오는 조건
  - 행 확정 전에 `stop()`을 부르는 경우(stopGrace 1 s 안에서만 기다림)
- 발화 사이에 `turnComplete`를 기다렸습니다. 사람이 번역이 끝나기 전에 다음 말을 시작하는 빠른 주고받기는 실서비스에서 재지 않았습니다.
- `gemini-4-live`는 AUDIO 응답만 지원하므로 번역 음성이 생성되고 과금됩니다. Maju는 그 음성을 재생하지 않고 버립니다.
- Decision에서 임계값(0.75) 근처의 확신도는 이번 표본에 없었습니다.
