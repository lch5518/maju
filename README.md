# 마루 (Maru) — 영어 ↔ 한국어 대면 통역

마주 앉은 두 사람의 대화를 macOS 네이티브 SwiftUI 앱으로 실시간 통역합니다.
번역문은 크게, 원문은 작게 보여 주며 자막 창은 항상 다른 창 위에 떠 있습니다.
화면과 문서는 한국어를 먼저 씁니다.

- **로컬 처리**: Whisper large-v3-turbo(whisper.cpp, Metal)로 인식하고 Apple 번역으로 번역합니다. API 키가 없어도 동작하며 아무것도 전송하지 않습니다.
- **Gemini 4 Live 처리**: 음성을 Google로 보내 인식과 번역을 함께 받습니다.
- **Gemini Decision 1 교정**(처리 엔진과 따로 켜고 끔): 짧은 이름 사전에 있는 후보만 Gemini에 물어 원문을 고칩니다. 고친 원문은 이 Mac에서 다시 번역합니다.

> 검증 범위: 무엇을 실제로 돌려 봤고 무엇이 모의·미검증인지는 [검증 상태](#검증-상태-실제--시뮬레이션--미검증)에 구분해 두었습니다.

---

## 1. 실행

### 요구 사항
| 항목 | 값 |
|---|---|
| Mac | Apple silicon (M6 MacBook Pro에서 개발·검증) |
| macOS | 26.0 이상. 검증은 macOS 27.2.1(26B7131)에서 했습니다. Apple 번역 전략 API는 26.4 이상에서 씁니다. |
| 도구 | Swift 6.2 이상 툴체인. **Xcode 없이 Command Line Tools만으로 빌드됩니다** (검증: Swift 6.4.2). |
| 네트워크 | 첫 빌드 때 whisper.cpp XCFramework(65.8 MB, 체크섬 고정)를 받고, 모델 설치 때 모델 파일을 받습니다. 그 뒤 로컬 처리는 오프라인으로 동작합니다. |

### 개발 실행
```sh
swift build
swift run Maru                 # 번들 없이 실행 (마이크 권한은 실행한 터미널 앱에 귀속)
```

### 앱 번들 만들기 (권장)
```sh
scripts/package.sh             # → dist/Maru.app (ad-hoc 서명, Hardened Runtime)
open dist/Maru.app
dist/Maru.app/Contents/MacOS/Maru --self-check   # 실제 준비 상태 출력 후 종료
```
`--self-check`는 다음을 실제 시스템 값으로 출력합니다: 언어 팩(전략별), 로컬 모델 설치 여부, 입력 장치와 경로, 마이크 권한, Keychain에 키 항목이 있는지 여부. 키 값은 출력하지 않습니다.
`--demo-captions`는 화면 검수용 플래그입니다. 표본 자막 4줄(최종 3줄 중 교정된 단어 1개, 인식 중인 줄 1개)을 메모리에 넣습니다. 표본이 남아 있는 동안 툴바 아래 안내 줄에 "표본 자막 · 실제 인식 결과 아님"이 계속 보입니다. 같은 줄의 "표본 지우기"는 표본 줄만 지우고, 그 사이 실제 통역으로 들어온 자막은 남깁니다. 모든 자막 지우기는 ⇧⌘⌫로 따로 합니다.

### 화면 검수용 격리 데모
```sh
scripts/ui-demo.sh --demo-appearance=light --demo-size=520x760 --demo-scope=2   # 한 장면 띄우기
scripts/ui-shots.sh /tmp/maru-shots                                              # 장면별 창 캡처
scripts/ui-interact.sh /tmp/maru-interact                                        # 키보드·메뉴·팝오버·접근성 트리 검수
MARU_DEMO_FROM=dist/Maru.app scripts/ui-shots.sh /tmp/maru-shots                 # 패키지한 릴리스 바이너리로 캡처
```
- `scripts/ui-demo.sh`는 번들 식별자 `app.maru.Maru.uidemo`로 `.build/ui-demo/MaruUIDemo.app`을 만들어 `--ui-demo`로 실행합니다.
- 데모는 합성 대본, 합성 입력, 합성 번역만 씁니다. 마이크, 음성 인식 모델, 네트워크, Keychain을 쓰지 않습니다.
- 설정은 메모리에만 두고 메뉴 막대 아이콘도 넣지 않습니다. 툴바 아래에 "화면 미리보기 · 합성 자막 · 마이크 꺼짐" 알약이 늘 보입니다.
- 인자는 `--demo-scope=1…4`, `--demo-direction=auto|en-ko|ko-en`, `--demo-appearance=light|dark`, `--demo-size=WxH`, `--demo-running`, `--demo-overlay`, `--demo-menu`, `--demo-settings`, `--demo-settings-tab=general|models|packs|gemini|dictionary|privacy` 등입니다(`Sources/Maru/LaunchOptions.swift`).
  - 검수용: `--demo-activate`(창을 활성 모양으로), `--demo-backdrop`(자막 창 뒤에 흰 문서·색·어두운 배경 창을 띄워 유리 효과 확인), `--demo-reduce-transparency`(이 데모 프로세스에서만 투명도 줄이기. 시스템 설정은 바꾸지 않음)
  - `scripts/ui-interact.sh`는 데모 프로세스에만 키 입력과 접근성 동작을 보냅니다(다른 앱에는 보내지 않음).
  - 값은 `=`로 붙여 씁니다. 따로 떨어진 인자는 AppKit이 열 파일로 보고 첫 창을 열지 않습니다.
- 설계 의도, 대비 계산, 실제 스크린샷과 검증 범위는 **[docs/UI-REVIEW.md](docs/UI-REVIEW.md)** 에 있습니다.

### 사용법
| 동작 | 방법 |
|---|---|
| 연속 통역 시작/정지 | 메인 창 툴바 왼쪽 **통역 시작 / 통역 정지**(대기는 시스템 강조색, 통역 중은 빨강), ⌘↩, 메뉴 막대 창, 자막 창 조작 줄(늘 보임). 메뉴 "통역" › 통역 시작 |
| 방향 | 툴바 가운데 세그먼트 **자동 감지 / 영어 → 한국어 / 한국어 → 영어**(좁은 창에서는 자동 / 영 → 한 / 한 → 영). ⌘1 / ⌘2 / ⌘3. 실행 중에도 바로 반영됩니다. |
| 처리 엔진 | 툴바 **통역 옵션**(슬라이더 기호) › 처리 엔진 **로컬 (이 Mac) / Gemini Live**, 메뉴 "통역", 메뉴 막대 창, 설정 › 일반. 실행 중에 바꾸면 이전 엔진을 멈추고 새 엔진으로 즉시 바꿉니다. 실수로 전송되지 않도록 단축키는 두지 않았습니다. |
| 교정 | 통역 옵션 › **Gemini 교정**, 메뉴 "통역", 메뉴 막대 창, 설정 › 일반 (키가 저장되어 있어야 켤 수 있음) |
| 지금 무엇이 전송되나 | 메인 창 아래 막대의 한 문장(예: "로컬 + Gemini 교정: 음성은 이 Mac에서 처리 · 교정용 텍스트만 Google에 전송"). ⓘ는 네 범위 비교 |
| 마이크 | 통역 옵션 › 마이크, 메뉴 막대 창, 설정 › 일반 › 입력. 지금 듣는 장치와 (통역 중) 입력 레벨은 아래 막대 오른쪽, 실제 입력 경로(예: `내장 · 48 kHz · 1채널 → 16 kHz 모노`)는 도움말과 설정에 있습니다. |
| 항상 위 자막 창 | 툴바 **자막 창** 버튼 또는 ⇧⌘K(열기/닫기). 최근 자막 2개를 보여 주고, 길면 스크롤할 수 있습니다. 글자 크기는 창의 가−/가+ 버튼이나 ⌥⌘− / ⌥⌘+로 조절합니다. |
| 메인 창 글자 크기 | ⌘+ / ⌘− / ⌘0(보기 메뉴) 또는 설정 › 일반. 창 너비에 따라서도 커집니다. |
| 교정 전/후 | 원문에서 밑줄 친 파란 단어를 누르거나, 원문 옆 **교정 N건** 버튼(키보드로도 접근 가능)을 누르면 교정 전/후 단어와 번역이 보입니다. |
| 지난 자막 읽기 | 위로 스크롤하면 새 자막이 와도 끌어내리지 않습니다. **최신 자막으로**(⌘↓)를 누르면 다시 따라갑니다. 오른쪽 클릭으로 번역이나 원문을 복사할 수 있습니다. |
| 자막 지우기 | ⇧⌘⌫ (메모리에서만 지움. 처음부터 저장하지 않음) |

### 화면
macOS 27 디자인 체계(UI Kit, HIG, Liquid Glass)에 맞춰 모든 창이 같은 컨트롤을 같은 이름으로 씁니다.
- **툴바**(시스템 Liquid Glass): 통역 시작/정지, 방향 세그먼트, 자막 창, 통역 옵션. 제목 옆 부제목이 상태(대기 / 통역 중)입니다. 최소 폭 520pt에서도 시작/정지와 세 방향이 툴바에 남습니다.
- **자막**: 번역은 크게(창 너비에 따라 22–40pt), 원문은 그 아래 작게 보조색으로. 말한 쪽("영어"/"한국어")은 왼쪽 열(좁으면 번역 위)에 말하는 쪽이 바뀔 때만 보이고, 같은 쪽이 이어 말한 자막은 가깝게 묶입니다.
  - 인식 중인 줄은 번역이 회색이고 원문 끝에 "인식 중…"이 붙습니다. 글자 크기와 자리는 최종이 되어도 바뀌지 않습니다.
- **아래 막대**: 지금 무엇이 이 Mac 밖으로 나가는지 한 문장과 듣는 장치.
- 준비·오류 안내는 있을 때만 툴바 아래에 뜹니다. 자막 창은 같은 유리 조작 줄과 불투명한 읽는 면을 씁니다.
- 밝은 모양과 어두운 모양 모두 글자 대비가 4.5:1 이상입니다(계산은 [docs/UI-REVIEW.md](docs/UI-REVIEW.md) §3.7).

![메인 창 (격리 데모, 밝은 모양)](docs/ui/main-light.png)

---

## 2. 네 가지 네트워크 범위

범위는 **처리 엔진(로컬/Gemini Live)** 과 **교정 토글**의 조합으로 정해집니다. 메인 창 아래 막대와 메뉴 막대 창에는 "이름: 화면 문구" 한 문장이 그대로 나오고, 자막 창에는 이름만 나오며 전체 문장은 도움말과 VoiceOver에 있습니다. 화면에는 번호(①–④)를 쓰지 않습니다(아래 표의 번호는 문서용). 네 범위 비교는 아래 막대 ⓘ 팝오버, 설정 › 일반, 설정 › 개인정보에서 볼 수 있습니다.

| | 이름 | 화면 문구 (그대로) | 전송되는 것 | 키 |
|---|---|---|---|---|
| ① | 완전 로컬 | 음성과 텍스트 모두 이 Mac에서 처리 · 아무것도 전송하지 않음 | 없음 | 불필요 |
| ② | 로컬 + Gemini 교정 | **음성은 이 Mac에서 처리 · 교정용 텍스트만 Google에 전송** | 사전 후보가 들어 있는 **현재 최종 발화의 그 문장만**(생략 기호 포함 최대 160자), 원문 표현, 후보 표준형 | 필요 |
| ③ | Gemini Live | 음성을 Google Gemini Live로 전송 · 인식과 번역을 Google에서 처리 | 마이크 오디오 (16 kHz 모노 PCM, 100 ms 단위) | 필요 |
| ④ | Gemini Live + 교정 | 음성을 Google Gemini Live로 전송 · 교정용 텍스트도 Google에 전송 | ③ + ②의 교정 텍스트 | 필요 |

범위를 좁히면 **같은 호출 안에서 즉시** 막힙니다.
- **Live → 로컬로 전환, 정지, 종료 실패**: 오디오 펌프의 엔진 슬롯과 네트워크 게이트(`NetworkGate`)가 첫 `await` 전에 닫힙니다. 그 뒤의 오디오 조각은 소켓에 도착하지 않으며, 통합 테스트에서 태그 번호로 확인했습니다.
- **교정 끄기, 키 삭제**: 세대(generation)를 올리고 진행 중인 Decision 요청과 로컬 재번역 작업을 모두 취소합니다. 이미 돌아온 응답이나 재번역 중이던 결과도 적용하지 않습니다. 어댑터(`GeminiDecider`)는 전송 직전과 응답 직후에 게이트를 다시 확인합니다.

## 3. 로컬 모델 (Whisper)

| 모델 | 설명 | 모델 파일 크기 | 기본 |
|---|---|---|---|
| `turbo` | Whisper **large-v3-turbo**, 전체 정밀도(F16) | 1.62 GB | ✅ 기본값 |
| `q5` | 같은 모델의 q5_0 양자화본 | 574 MB | |

### 두 모델 비교 (이 M6 실측 — 최종 코드, 실행 B)

출처는 LocalKit 벤치마크 하네스(`maru-local-bench stream`)의 실행 B입니다. 최종 LocalKit 코드(c5f50d1)에서 측정했으며, 회차별 표와 표본별 원자료는 **[docs/LOCAL.md](docs/LOCAL.md) §7B**("결과 — 실행 B")에 있습니다. 같은 문서의 "요약 — 기본값과 근거" 표도 실행 B 기준입니다. 실제 Metal 인식기와 실제 Apple 번역(고품질)을 썼습니다. 입력은 `say` 합성 음성 9개입니다:
- 영어 4개: 질문, 부정, 이름, "Yes."
- 한국어 5개: "네.", 답변, 부정, 이름, 오전 문장

음성에는 −62 dBFS 잡음을 섞었고, 100 ms 조각을 실시간 속도로 흘렸습니다.
- **집계 규칙**: 표의 값은 회차별 9개 표본의 일반 중앙값입니다. 첫 중간 결과는 자동 감지에서 단독 "네"에 중간 결과가 없어 8개의 중앙값입니다. 하네스가 따로 출력하는 "warm medians" 한 줄(turbo 876 / 1254 / 1680 ms, q5 845 / 1215 / 1582 ms)은 두 웜 회차 18개를 합친 위쪽 중앙값이라 값이 다릅니다.

| 항목 | `turbo` (기본) | `q5` |
|---|---|---|
| 모델 파일 크기 | 1.62 GB | 0.57 GB |
| 첫 중간 결과 (웜, 자동 감지 / 고정 방향) | 1.14 s / 0.83 s | 1.19 s / 0.83 s |
| 발화 끝 → 최종 원문 (자동 / 고정) | 1.26 s / 1.25 s | 1.24 s / 1.18 s |
| 발화 끝 → 번역 자막 (자동 / 고정) | 1.71 s / 1.58 s | 1.61 s / 1.53 s |
| 핵심어 누락 (웜 18발화, 원문 / 번역) | 2 / 6 | 2 / 6 |
| 수량 — 스트리밍 원문 인식 (§7B) | fifteen / fifty / 열다섯 / 쉰 → 15 / 50 / 15 / 50, 부정 유지 | 같음 |
| 수량 — 오프라인 5초 디코드 원문 (§7.6) | 오류 관찰 없음 | **"쉰 개만" → "5개만"** (4/4회) |
| 고유명사 | "제미니 위스퍼 빌드" → "재민이 위스퍼필드"(모든 회차). 번역 "Gemini Whisper" → "제미니 휘퍼" | 같음 |
| 단독 "네" (실제 출력) | 모든 회차 "네." → "Yes." | 모든 회차 "네." → "Yes." |

- **모델 파일 크기와 메모리**: 1.62 GB와 0.57 GB는 디스크의 모델 파일 크기입니다. 실행 중 프로세스가 차지하는 메모리는 이보다 큽니다. 예를 들어 turbo를 미리 올린 Maru 앱 프로세스의 RSS는 실행 12초 뒤 약 1.9 GB였습니다(`ps` 실측).
- **수량은 세 경우를 구분합니다** (docs/LOCAL.md §7.6):
  1. 스트리밍 원문 인식에서는 두 모델 모두 "쉰"을 "50"으로 적었고, 원문과 번역의 핵심어 검사도 통과했습니다(§7B 표본별 표의 ko-negation, 누락 없음). 하네스 원출력에서 번역은 "오리온 검토 후에 50개만 필요해요." → "…Only 50 are needed after Orion's review."였습니다.
  2. q5만 오프라인 5초 디코드에서 "쉰 개만"을 "5개만"으로 적었습니다(4/4회).
  3. Apple 번역 자체의 실패는 이와 별개입니다. 숫자 대신 한글 "쉰"이 들어간 문장 "쉰 개만 필요해요"를 단독으로 번역하면 "Only six are needed"가 나옵니다. 인식이 "50개"로 적으면 "Only 50"으로 정상입니다. 이 Apple 오류는 보정하지 않습니다(§8).

- 실행 A(이전 빌드, §7)에서는 단독 "네"가 "0."이나 영어로 바뀌는 실패가 있었습니다. 3초 미만 창을 greedy로 고정한 뒤 잡음 시드 20개에서 "네." 20/20을 얻었고(§7.4), 실행 B에서도 모든 회차가 정답이었습니다(§7B).
- **기본값 turbo**: 요청 사양인 large-v3-turbo 전체(F16) 모델입니다. 실행 B에서 두 모델의 지연 차이는 0.1 s 이하이고 회차 간 흔들림 범위 안입니다. 핵심어 누락도 같습니다. 오프라인 디코드의 수량 오류는 q5에서만 반복됐습니다. q5는 디스크와 메모리를 약 1 GB 아끼고 싶을 때 설정 › 로컬 모델에서 직접 고르는 선택지이며, 자동으로 바뀌지 않습니다.
- 두 모델이 공통으로 틀리는 고유명사(예: 제미니 → 재민이)는 이름 사전과 Gemini 교정(②④)이 다루는 경우입니다.
- 아직 재지 않은 것: 실제 사람 목소리와 실제 마이크, 다른 Mac 기종(docs/LOCAL.md §8).

- 설정 › **로컬 모델**에서 두 모델 각각의 실제 설치 상태를 보고, 내려받고, 사용할 모델을 고릅니다. 모델 파일은 고정 리비전이며 SHA-256으로 검증합니다.
- 저장 위치: `~/Library/Application Support/Maru/Models` (설정에서 **Finder에서 보기**)
- 요청한 모델이 없으면 다른 모델이나 CPU로 대신하지 않습니다. 시작 전에 배너로 설치를 안내합니다.
- 로컬 엔진이 선택되어 있으면 앱을 켤 때와 모델·엔진을 바꿀 때 `LocalModels.prewarm`으로 모델을 미리 올립니다. 새로 빌드한 앱의 첫 로드는 Metal 셰이더 컴파일로 약 7–8초 걸리고, 그 뒤로는 turbo 0.5–1.6초, q5 약 0.25초입니다(docs/LOCAL.md §2). 미리 올려 두면 이 시간이 시작 버튼을 누른 뒤의 대기에서 빠집니다.
- 모델 출처(고정 리비전과 SHA-256), 인식 동작, 전체 벤치마크 방법은 **[docs/LOCAL.md](docs/LOCAL.md)** 를 참고하세요.

## 4. Apple 번역 언어 팩

- 로컬 번역(①②)과 교정 뒤 재번역(②④)은 Apple Translation으로 **이 Mac 안에서** 합니다.
- 설정 › **언어 팩**에서 영어→한국어와 한국어→영어의 실제 상태를 **전략별로** 보여 줍니다. 상태는 *설치됨 (고품질)*, *설치됨 (저지연)*, *내려받기 필요*, *지원되지 않음* 중 하나입니다.
- **언어 팩 내려받기**는 `translationTask` + `prepareTranslation()`으로 macOS 시스템 다운로드 창을 띄웁니다. 고품질(`.highFidelity`) 전략을 명시합니다.
  - 이유: 전략을 지정하지 않으면 실행 파일에 기록된 SDK 값에 따라 기본값이 저지연이 됩니다. 그러면 이미 설치된 고품질 팩이 있어도 "내려받기 필요"로 보이고 저지연 팩을 따로 받게 됩니다. 이 M6에서 실제로 이렇게 동작하는 것을 확인했습니다.

## 5. Gemini API 키

- 설정 › **Gemini**에서 입력합니다. 로그인 Keychain에 앱 전용 일반 암호로 저장합니다(서비스 `app.maru.Maru.gemini`, 계정 `gemini-api-key`, 레이블 "Maru – Gemini API 키").
- 저장한 키는 화면에 다시 보이지 않고 로그에도 남지 않으며, 상태는 "Keychain 에 저장됨"으로만 표시합니다. 시작할 때마다 읽고 앱 메모리에 따로 보관하지 않습니다.
- Live 연결에서는 WebSocket 업그레이드 헤더 `x-goog-api-key`로 보내고 URL에는 넣지 않습니다. Decision에서도 같은 헤더를 씁니다.
- 키가 없으면 ③④는 시작하지 않고, 교정 스위치는 꺼진 채 비활성화됩니다. ①은 키 없이 동작합니다.
- 발급: <https://aistudio.google.com/apikey>
- ad-hoc 서명 앱은 다시 빌드할 때마다 코드 서명이 바뀝니다. 그래서 macOS가 Keychain 접근을 다시 물을 수 있습니다.

## 6. 짧은 이름 사전과 교정

설정 › **이름 사전**에서 *표준형*과 *변형*(쉼표로 구분)을 등록합니다. 예: `Kubernetes` ← `쿠버네티스, 큐버네티스`.

1. **최종 원문에서만** 변형을 찾습니다. 중간 결과는 교정하지 않습니다.
   - 라틴 문자는 단어 경계를 지키며 대소문자를 구분하지 않습니다.
   - 한글은 앞 경계를 지키고, 뒤에 붙는 조사(은/는/이/가/를/에서/으로 …)만 허용합니다. 예: `마루는`은 일치, `산마루`·`마루타`는 불일치.
   - 겹치면 긴 쪽이 우선이고, 이미 표준형이면 후보에서 뺍니다.
2. 같은 원문 표현과 같은 후보 집합을 한 그룹으로 묶어, 그룹마다 Decision 요청을 1건 보냅니다(자막당 최대 4건). **후보 표준형만** 보냅니다.
3. 문맥은 **후보가 들어 있는 현재 발화의 그 문장**만 보냅니다. 후보를 가운데에 두고 생략 기호까지 포함해 160자 이내로 자릅니다. 이전 발화는 보내지 않습니다.
4. 기권(`keep_original`), 낮은 확신도(0.75 미만), 후보 밖 답, 오류, 시간 초과에서는 **원문을 그대로 둡니다**.
5. 채택되면 **일치한 위치만** 바꿉니다. 같은 글자가 다른 곳에 있어도 일치하지 않은 곳은 그대로 둡니다. 그다음 **이 Mac에서 다시 번역**하고, 원문과 번역을 **같은 자막(같은 UUID)에 한 번에** 적용합니다. 그 사이 원문이 바뀌었거나 교정이 꺼졌으면 버립니다.
6. 바뀐 단어를 누르면 교정 전/후를 볼 수 있습니다.

## 7. 자막 동작

- 엔진이 보낸 UUID 하나가 자막 한 줄입니다. 중간 결과는 같은 줄을 갱신하고, 최종 결과로 확정합니다. 최종 뒤에 늦게 온 중간 결과는 무시합니다. 원문이 빈 최종 결과는 아직 최종이 아닌 그 줄을 철회합니다.
- 번역은 원문 버전(revision)으로 관리합니다. 자막당 번역은 한 번에 하나만 돌리고, 그동안 원문이 바뀌면 끝난 뒤 최신 버전으로 다시 번역합니다. 최종 자막에는 최종 원문 버전의 번역만 씁니다.
- Live 번역이 비어 있거나 늦게 오면 최종 자막만 로컬 번역으로 보완합니다. 이후 Live 번역이 오면 그것을 씁니다.
- 자막 언어는 엔진이 그 발화에 대해 보고한 en/ko를 따릅니다. 방향을 바꾼 직후에 늦게 도착한 이전 발화도 원래 언어대로 번역합니다.

## 8. 개인정보

- **저장하지 않음**: 대화 기록(원문·번역)은 메모리에만 두며(최근 200줄), 오디오 파일은 만들지 않고, 인식·번역 내용을 로그로 남기지 않습니다. 화자 구분이나 음성 출력(스피커 재생)도 하지 않습니다.
- **저장함**: 설정(엔진, 방향, 마이크 UID, 모델 선택, 자막 글자 크기: 메인 창·자막 창)과 이름 사전(UserDefaults), Gemini 키(Keychain), 모델 파일. 격리 데모(`--ui-demo`)는 이 중 아무것도 읽거나 쓰지 않습니다.
- Live가 돌려주는 오디오는 디코드하거나 재생하지 않습니다(GeminiBridge).

## 9. 구조

```
Package.swift (루트, macOS 26)
├─ Packages/LocalKit      ── 로컬 워커: LocalRecognizer, LocalModels, MacTranslator (whisper.cpp XCFramework)
├─ Packages/GeminiBridge  ── 클라우드 워커: LiveInterpreter, WordDecision, GeminiEndpoint
├─ Sources/MaruCore       ── 범위·자막 저장소·버전 번역·사전 매칭·세대 펜싱 교정·세션·Keychain (UI 비의존, 테스트 가능)
├─ Sources/MaruCapture    ── CoreAudio 장치 목록/경로/변경 감지, AVAudioEngine 캡처 → 16 kHz 모노 Float32 100 ms
├─ Sources/MaruEngines    ── LocalKit/GeminiBridge ↔ MaruCore 어댑터 (전송 직전 게이트 확인)
└─ Sources/Maru           ── SwiftUI 앱: 메인 창, 항상 위 자막 창, 메뉴 막대, 설정, --self-check, 격리 화면 데모(--ui-demo)

마이크 ─▶ MicrophoneCapture ─(AsyncStream, 순서 보존)─▶ 단일 펌프 ─▶ 현재 엔진(Local 또는 Live).push
엔진 콜백 ─(AsyncStream)─▶ @MainActor 세션 ─▶ CaptionStore ─▶ TranslationScheduler (로컬 번역)
                                              └▶ CorrectionCoordinator ─▶ GeminiDecider ─▶ 재번역 ─▶ 원자 적용
```

## 10. 테스트

```sh
scripts/test.sh                                   # 전체 (CLT 환경에서 Swift Testing 매크로 플러그인 자동 지정)
scripts/test.sh --filter MaruCoreTests            # 코어 55개
scripts/test.sh --filter MaruUITests              # 화면 표현·격리 데모 33개
scripts/test.sh --filter FourModeWireTests        # 실제 GeminiBridge + 루프백 서버
MARU_REAL_LOCAL=1 scripts/test.sh --filter RealLocalTests   # 실제 Whisper(설치된 경우)
```
Command Line Tools만 있으면 `swift test`가 Swift Testing 매크로 플러그인을 찾지 못하는 경우가 있습니다. 그래서 `scripts/test.sh`가 `-load-plugin-library`를 붙입니다.
`GeminiEndpoint.override`는 프로세스 전역 설정입니다. 그래서 GeminiBridge를 쓰는 모든 테스트는 스위트를 가로지르는 비동기 잠금(`Endpoints.exclusive`) 안에서만 돕니다. 쓰지 않는 칸과 테스트 사이 상태는 닫힌 루프백 포트(127.0.0.1:9)를 가리키게 해서, 더미 키가 공개 Google 엔드포인트로 나가지 않습니다. 전체 `MARU_REAL_LOCAL=1 scripts/test.sh`는 연속 4회 통과했습니다(통합 12 + 코어 54). macOS 27 화면 재설계 뒤 `scripts/test.sh`는 화면 33 + 통합 12 + 코어 55로 통과했습니다.

| 스위트 | 내용 |
|---|---|
| `MaruCoreTests` (55) | ② 문구 일치와 네 범위, 안정 UUID 중간→최종, 지정한 자막만 지우기(`CaptionStore.remove(ids:)`, 나머지 색인 유지), 늦은 중간 결과 무시, 빈 최종 결과로 철회, 버전 번역(합치기·오래된 결과 거부), 사전 경계·조사·겹침·후보 병합·일치 위치만 교체, 문맥은 현재 문장만이고 상한은 생략 기호 포함, 교정 채택·기권·오류·시간 초과, **Decision 대기 중이나 재번역 중에 끄면 적용 안 함**, 키 삭제 시 취소. 세션: **시뮬레이션 선 위 네 범위 요청 수**, Live→로컬 즉시 차단, 정지 후 전송 0, 방향 전환 뒤 늦은 최종, Live 종료 실패 → 대기 상태 → 재시작, 입력 끊김, 반복 시작/정지 |
| `FourModeWireTests` (5, 직렬 + 스위트 간 단일 잠금) | **실제 GeminiBridge**(`LiveInterpreter`→`URLSessionWebSocketTask`, `WordDecision`→`URLSession`)를 `GeminiEndpoint.override`로 127.0.0.1 모의 서버에 연결합니다. 서버 소켓에서 받은 직렬화 프레임과 요청을 범위별로 셉니다. ① 0바이트. ② Decision POST 3건, WS 0. ③ WS 1, setup 1, 오디오 9(태그 1…9 순서), audioStreamEnd 1, POST 0. ④ ③과 POST 3. 모든 Decision 본문에 이전 발화 표식이나 오디오, 키가 없음. 헤더 키와 모델 ID. Live→로컬 전환 뒤 소켓 도착 0. 응답 대기 중 끄기. 기권과 낮은 확신도. 키가 없으면 접속 0 |
| `MaruUITests` (33) | 표본 지우기는 표본 줄만 지우고 그 사이 들어온 실제 자막은 남김. 실행 인자(인자가 없으면 실제 앱 그대로, `--demo-*`는 `--ui-demo` 없이는 무시). 메모리 설정 저장소가 `UserDefaults.standard`를 바꾸지 않음. 데모 `AppModel`: 마이크 없음, Keychain 저장·삭제 거부, 키 없음이면 Live 시작 안 함. 합성 엔진: 같은 UUID로 인식 중 → 최종, 고정 방향 언어만. 합성 ② 세션에서 교정과 재번역이 같은 자막에 적용됨. 자막 표현(인식 중·번역 중·최종·실패, 실패하면 이전 중간 번역 숨김, 말한 쪽 이름). ② 문구가 번호 없이 "이름: 문구" 한 문장에 그대로 들어감, 네 범위 전송 설명이 서로 다름. 방향 이름(좁은 창 이름 포함)과 단축키, 시작/정지 이름이 모든 창에서 같음. 검수 인자(`--demo-activate`, `--demo-reduce-transparency`)는 `--ui-demo` 없이는 무시. 글자 크기와 배치 기준. 새 자막 따라가기 규칙(내용이 늘어도 유지, 위로 올리면 해제, 다시 내리면 재개) |
| `CaptureTests` (3) | 48 kHz 스테레오(인터리브와 비인터리브) → 16 kHz 모노 1600샘플 조각(길이·다운믹스 값), 16비트 정수 다운믹스, 실제 CoreAudio 입력 장치 목록·UID·경로 |
| `RealLocalTests` | 실제 Apple 번역 영↔한. ② 교정 + **실제 Apple 재번역** 원자 적용. `MARU_REAL_LOCAL=1`이면 **실제 Whisper turbo**로 합성 영어 음성 → 최종 자막 → 실제 한국어 번역, 합성 한국어 "쿠버네티스" → 사전 → GeminiBridge(모의 서버) → "Kubernetes" → 실제 재번역 |

## 11. 패키징과 서명

`scripts/package.sh`
1. `swift build -c release --arch arm64`로 빌드합니다. `-file-prefix-map`으로 절대 경로를 지웁니다.
   - 링크 단계에 실제 SDK 버전을 적습니다(`scripts/sdk-link-flags.sh`: `-platform_version macos 26.0 <xcrun SDK>`). SwiftPM(CLT)은 배포 대상 26.0 패키지의 `LC_BUILD_VERSION` sdk 를 26.0으로 적어, macOS 27에서도 26 호환 모양으로 그려지기 때문입니다. 검증 단계에서 `xcrun vtool -show-build` 결과(minos 26.0, sdk 27.2)가 사용한 SDK와 같은지 확인합니다.
2. 번들을 조립합니다: 실행 파일을 `strip -S`하고, `whisper.framework`를 `Contents/Frameworks`에 넣고 rpath `@executable_path/../Frameworks`를 추가합니다. 그 밖에 `Info.plist`, `PkgInfo`, 그리고 코드로 그린 `AppIcon.icns`를 넣습니다.
3. 모든 파일 시각을 `SOURCE_DATE_EPOCH`(마지막 커밋 시각)로 맞추고 확장 속성을 지웁니다.
4. 서명은 안쪽부터 합니다: 프레임워크를 먼저, 앱을 나중에. Hardened Runtime(`--options runtime`)을 켜고 `--timestamp=none`, 식별자는 `app.maru.Maru`입니다.
   - 기본은 **ad-hoc**입니다(`-`). 이 Mac에는 개발자 인증서가 없습니다. ad-hoc에는 Team ID가 없어서 Hardened Runtime 라이브러리 검증이 내장 `whisper.framework`를 거부합니다(실측). 그래서 ad-hoc일 때만 `com.apple.security.cs.disable-library-validation`을 더합니다(`scripts/Maru.adhoc.entitlements`).
   - `MARU_SIGN_IDENTITY="Developer ID Application: …"`이면 `scripts/Maru.entitlements`(마이크 entitlement만)를 씁니다. 이 경우 공증(notarization)은 따로 하세요.
5. 검증합니다: `codesign --verify --strict`, 마이크 entitlement, `NSMicrophoneUsageDescription`, 실행 파일 SHA-256(`dist/Maru.sha256`).
6. `scripts/package.sh --verify-repro`: 빌드 산출물을 지우고 처음부터 다시 빌드한 뒤, 같은 후처리와 서명을 거친 실행 파일의 SHA-256을 비교합니다.

`Info.plist`의 개인정보 문구(`NSMicrophoneUsageDescription`)는 한국어입니다. 앱은 샌드박스 없이 동작합니다(모델 폴더 공유, LocalKit 문서 참고).

---

## 검증 상태: 실제 / 시뮬레이션 / 미검증

| 항목 | 상태 | 근거 |
|---|---|---|
| 루트 SwiftPM 빌드 (CLT만, Swift 6.4.2) | **실제** | `swift build`, `scripts/package.sh` |
| 서명된 `.app` 실행 (ad-hoc + Hardened Runtime + whisper.framework 내장) | **실제** | `package.sh`가 서명 뒤 깨끗한 환경에서 번들 `--self-check`를 실행합니다(실패하면 중단). 라이브러리 검증 예외를 뺀 사본은 dyld 134로 실패하는 것을 확인했습니다. |
| 화면 (메인, 항상 위 자막 창, 메뉴 막대 창, 설정, 준비·오류 안내) | **실제 렌더링 + 합성 자막** | macOS 27 재설계. 별도 번들 식별자로 띄운 격리 데모(`--ui-demo`)를 활성 창으로 캡처했습니다. 밝은/어두운 모양, 520–1320pt 폭, 대기/통역 중, 자막 창은 흰 문서·색·어두운 배경 창 위와 투명도 줄이기(데모 프로세스 환경 값)로 찍었습니다([docs/UI-REVIEW.md](docs/UI-REVIEW.md), `docs/ui/`). 키보드 단축키·통역 옵션 메뉴·팝오버는 데모에 키 입력과 접근성 동작을 보내 확인했고, 접근성 이름은 접근성 트리로 확인했습니다. 실행 파일 sdk 27.2 기록을 확인했습니다. 자막 내용은 실제 인식 결과가 아닙니다. VoiceOver로 실제로 읽어 보는 것과 시스템 전체 투명도 줄이기·대비 높이기는 하지 않았습니다. |
| 언어 팩 상태 (고품질 설치됨 / 저지연 내려받기 필요) | **실제** | 이 M6에서 `--self-check`, 다운로드 배너 없음 |
| Apple 번역 영↔한, 교정 후 재번역 | **실제** | `RealLocalTests` |
| Whisper large-v3-turbo 인식 → 자막 → 번역 | **실제 (합성 음성)** | `RealLocalTests` (`MARU_REAL_LOCAL=1`), AVSpeechSynthesizer 음성을 메모리에서만 사용 |
| 한국어 인식 → 사전 → Decision(GeminiBridge 실제 코드) → 원자 교정 | **실제 클라이언트 + 모의 서버** | Decision 응답은 루프백 모의 서버 |
| 네 범위 요청 수, 즉시 제한, 응답 대기 중 끄기 | **실제 GeminiBridge 네트워크 코드 + 모의 서버** | `FourModeWireTests` (소켓에서 계수) |
| 세션 로직 전반 (펜싱, 버전, 재시작, 실패 처리) | **시뮬레이션** (주입한 가짜 엔진과 가짜 선) | `MaruCoreTests` |
| 실제 Google Gemini 4 Live / Decision 1 서비스 | **실제 (합성 음성, 1회)** | 2026-12-06. 소유자가 자기 키로 확인하고 사용을 승인한 앱 Keychain 항목으로 실제 GeminiBridge 코드를 공식 엔드포인트에 연결했습니다. 기존 `RealAPITests`는 2/2 통과했습니다. 실서비스 검수 도구(`Packages/GeminiBridge/scripts/live-qa.sh`)로 자동 모드 세션 하나에 영어 질문 → 한국어 답 → 영어 부정 명령을 합성 음성으로 보냈고, 22개 검사가 모두 통과했습니다(확정 원문, 번역, 방향, 질문, 오전 한정, 부정, 15). Decision은 세 경우를 확인했습니다. (1) 올바른 철자 단서 문장을 함께 넣은 두 문장 컨텍스트에서 WordDecision 클라이언트가 Novara→Novera 교체를 채택했습니다. 앱은 후보가 든 한 문장만 보내므로 이것은 화면 자동 교정 전체 흐름의 증명이 아닙니다. (2) 한 문장짜리 도시 이름 Novara는 원시 응답 그대로 유지되었습니다. (3) 후보가 없으면 요청을 보내지 않았습니다. 실제 마이크·사람 목소리, 재연결, 세션 도중 방향 변경은 실서비스에서 확인하지 않았습니다. 자세한 기록: [docs/GEMINI-LIVE-QA.md](docs/GEMINI-LIVE-QA.md) |
| 실제 마이크 캡처 (AVAudioEngine, 장치 선택, 분리 시 재연결) | **부분 검증** | 장치 목록, 경로, 형식은 실제로 확인했습니다. 실제 마이크로 녹음하는 경로는 이 세션에서 TCC 권한 창을 누를 수 없어 확인하지 못했습니다. 16 kHz 변환 로직은 단위 테스트(`CaptureTests`)로 확인합니다. |
| 언어 팩 내려받기 시트 | **미검증** | 이 Mac에는 이미 설치되어 있어 시트가 뜨지 않았습니다 |
| 모델 내려받기 UI | **부분 검증** | 두 모델 모두 이미 설치되어 있어 실제 상태 표시만 확인했습니다 |
| Developer ID 서명과 공증 | **미검증** | 인증서가 없습니다 |

## 알려진 제한

- 처리 엔진은 한 번에 하나입니다(로컬 *또는* Live). 두 엔진은 같은 마이크 스트림을 같은 순서와 형식으로 받는 인터페이스를 씁니다.
- 자막 창의 "항상 위"는 SwiftUI `windowLevel(.floating)`을 씁니다. 전체 화면 앱 위에 보이는지는 macOS 설정에 따라 다릅니다.
- 교정 결정은 사전에 등록한 후보만 다룹니다. 사전에 없는 오인식은 고치지 않습니다.
- ad-hoc 서명 빌드를 다른 Mac에서 열면 Gatekeeper 경고가 나옵니다(배포하려면 Developer ID 서명과 공증이 필요).
