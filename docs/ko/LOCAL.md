[English](../LOCAL.md) · **한국어**

# 마주 로컬 엔진 — LocalKit

> 이 문서의 측정과 검사는 앱 이름이 마루(Maru)이던 때 실행했습니다. 명령, 경로, 식별자, 표본 문장은 현재 이름(`maju`·`Maju`·`MAJU_`·`app.maju.Maju`·‘마주’)으로 바꿔 적었습니다. 당시 실행에서는 `maru`·`Maru`·`MARU_`·`app.maru.Maru`·‘마루’였고, 인용한 인식 결과와 확인 창 문구도 그 이름이었습니다.

> Cohere Transcribe 2.0 Nano·2B(Core ML, FluidAudio) 선택형 모델의 설치·인식 경로·측정은 [COHERE.md](COHERE.md)에 있습니다. 이 문서는 Whisper(whisper.cpp) 모델을 다룹니다.

Maju의 오프라인 경로입니다. whisper.cpp(Metal GPU)로 영어·한국어 음성을 받아쓰고, macOS 내장 Apple Translation으로 EN↔KO 번역합니다. 인식과 번역은 네트워크 없이 동작하며, 네트워크는 모델을 처음 설치할 때만 씁니다.

- 패키지: `Packages/LocalKit` (product/module `LocalKit`, swift-tools-version 6.2, macOS 26+)
- 기본 모델: **`turbo` = whisper large-v3-turbo (F16)**. `q5` = 같은 모델의 q5_0 양자화본. 자동 다운그레이드는 없습니다.
- 모델 위치: `~/Library/Application Support/Maju/Models` (이 Mac의 모든 마주 빌드가 공유. 이전 이름 마루의 `Maru/Models`는 앱을 처음 실행할 때 이 위치로 옮김)
- 이 문서의 수치는 모두 **이 Mac(Apple M6, 32 GB, macOS 27.2.1, Command Line Tools 전용 Swift 6.4.2)** 에서 실제 Metal 인식기와 실제 Apple Translation으로 측정했습니다. 입력은 `say`로 만든 **합성 음성**입니다(아래 "검증되지 않은 것" 참고).

## 요약 — 기본값과 근거

| | turbo (기본) | q5 |
|---|---|---|
| 파일 / 상주 메모리 | 1.62 GB | 0.57 GB |
| 5 s 문장 디코드(웜, Metal) | 약 0.37–0.45 s + EN/KO 감지 0.30 s | 약 0.35–0.41 s + 감지 0.33 s |
| 스트리밍 웜 중앙값 (실행 B, 최종 코드): 첫 interim / EOS→final / EOS→번역 자막, 자동 언어 | 1.14 s / 1.26 s / 1.71 s | 1.19 s / 1.24 s / 1.61 s |
| 같은 값, 고정 방향 | 0.83 s / 1.25 s / 1.58 s | 0.83 s / 1.18 s / 1.53 s |
| 같은 값, 자동 콜드(프로세스 첫 디코드·첫 번역) | 1.13 s / 1.27 s / 1.65 s | 1.14 s / 1.26 s / 1.63 s |
| 원문 핵심어 누락 (실행 B, 표본 27개 중) | ko-names의 제미니, 3회 모두 (그 외 이름·숫자·부정·"네"는 모두 정답) | 같음 |
| 관찰된 숫자 오류 | 없음 | "쉰 개"(50) → "5개" (오프라인 5 s 디코드 4/4회), 긴 영어 창 하나에서 구두점·대소문자 소실 (실행 A·B 모두) |

- **기본값은 turbo**입니다. 이 M6에서 q5는 인코더 연산량이 같아 디코드가 빨라지지 않았고, 스트리밍 중앙값 차이(−0.05–+0.1 s)는 회차 간 흔들림 범위 안입니다. 반면 q5에서만 수량 오류("쉰 개"→"5개")가 반복됐습니다. q5는 디스크·메모리가 1 GB 적게 필요할 때 사용자가 명시적으로 고르는 선택지이며, 자동으로 바뀌지 않습니다.
- EOS→final의 대부분은 **보수적 끝점 대기 0.8 s**입니다. 실제 디코드는 0.35–0.5 s입니다. 번역 자막은 Apple Translation 호출 0.06–1.8 s(중앙값 약 0.3 s)가 더해집니다.
- 모든 수치는 `say` 합성 음성을 **실시간 속도로 push**해 잰 값입니다. 실제 사람 목소리와 실제 마이크로는 아직 재지 않았습니다(§8).


## 1. 고정한 업스트림 (핀·다이제스트)

| 항목 | 출처 | 고정값 |
|---|---|---|
| whisper.cpp 바이너리 | GitHub 릴리스 `ggml-org/whisper.cpp` **b5454** = 안정 태그 **v1.9.5**와 같은 커밋 `d1be6fde11ac6e0407606b4e42fe72d34add8037` | `whisper-b5454-xcframework.zip`, SHA-256 `e57f8c48933000acabc13bb913fbe82805d483a2deff692cc6738836bd92393b` (SwiftPM `binaryTarget` checksum, GitHub 자산 digest와 동일) |
| turbo 가중치 | Hugging Face `ggerganov/whisper.cpp` 커밋 `5359861c739e955e79d9a303bcbc70fb988958b1` | `ggml-large-v3-turbo.bin`, 1,624,555,275 B, SHA-256 `1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69` |
| q5 가중치 | 같은 HF 커밋 | `ggml-large-v3-turbo-q5_0.bin`, 574,041,195 B, SHA-256 `394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2` |

- 최신 안정 태그는 v1.9.6(2026-11-23)이지만 그 커밋으로 빌드된 공식 XCFramework가 없습니다. 그래서 **태그 커밋과 바이너리 커밋이 일치하는 v1.9.5 / b5454**를 택했습니다. (b5907은 v1.9.6 직전 다른 커밋의 프리릴리스입니다.)
- 모델 URL은 `…/resolve/<커밋>/<파일>` 형태로 리비전까지 고정합니다. 설치기는 크기와 SHA-256을 확인한 뒤에만 원자적으로 옮깁니다.

## 2. 패키징 — 링크·임베드·서명

`whisper.framework`는 공식 **동적** 프레임워크(ad-hoc 서명, universal arm64/x86_64)이고 `GGML_METAL_EMBED_LIBRARY`로 빌드되어 Metal 셰이더 *소스*가 바이너리에 들어 있습니다. 그래서 `.metallib` 리소스, Xcode, Metal 툴체인 모두 필요 없습니다. 실행 시 셰이더를 컴파일합니다.

- `swift build` / `swift run`: 그대로 동작합니다. SwiftPM이 `.build/<config>/whisper.framework`를 실행 파일 옆에 두고 `@loader_path` rpath를 넣습니다.
- `.app` 번들(UI 담당, 실제 적용·검증됨):
  1. `cp -R .build/<config>/whisper.framework Maju.app/Contents/Frameworks/`
  2. `install_name_tool -add_rpath @executable_path/../Frameworks Maju.app/Contents/MacOS/Maju`
  3. framework를 먼저 서명한 뒤 앱을 서명합니다. Developer ID 배포 시 같은 identity와 `--options runtime --timestamp`를 씁니다. ad-hoc + Hardened Runtime 조합에서는 Team ID가 달라 library validation이 framework를 거부하므로, ad-hoc 빌드에만 `com.apple.security.cs.disable-library-validation`을 넣습니다.
- 빌드 부트스트랩: 첫 `swift build` 때 65.8 MB XCFramework를 GitHub에서 받습니다(체크섬 고정).
- 비샌드박스 앱을 전제합니다. 모델 폴더를 다른 마주 빌드와 공유하기 때문입니다.
- **종료 안전성**: 캐시된 whisper 컨텍스트가 살아 있는 채로 프로세스가 끝나면 ggml의 정적 Metal 디바이스 소멸자가 `GGML_ASSERT([rsets->data count] == 0)`로 SIGABRT(exit 134)를 냈습니다(QA 재현). LocalKit은 첫 모델 로드 때 `atexit` 훅을 등록합니다. 이 훅은 진행 중 디코드를 abort하고 끝나기를 기다린 뒤 컨텍스트를 해제합니다. atexit는 LIFO이므로 framework의 정적 소멸자보다 먼저 실행됩니다. `stop()` 후 종료와 **듣는 중 `exit(0)`** 모두 exit 0으로 확인했습니다(`maju-local-bench stop`, `quit-while-listening`). UI에 별도 종료 훅은 필요 없습니다.

### 콜드/웜 로드 (실측)

| 상황 | 모델 로드 | 비고 |
|---|---|---|
| 이 Mac에서 처음 로드(설치 직후 첫 실행) | turbo 8.25 s | 임베디드 Metal 소스 런타임 컴파일 (`compile_all` 라이브러리 약 30개) |
| 이름이 바뀐 새 실행 파일(앱 업데이트에 해당) | turbo 6.79 s | macOS Metal 셰이더 캐시는 실행 파일 단위 → 새 바이너리는 다시 콜드 |
| 같은 실행 파일 재실행 (셰이더 캐시 웜) | turbo 0.53–1.57 s, q5 0.24–0.28 s | 모델 파일은 OS 페이지 캐시에 있을 가능성 큼 (디스크 콜드는 sudo purge가 필요해 측정 안 함) |
| 같은 프로세스 stop→start | 0 ms | `EngineCache`가 컨텍스트 유지 |
| 첫 Apple Translation 호출 | 1.5 s | 세션 생성 + 번역 데몬 웜업, 이후 0.06–1.8 s |

UI는 로컬 엔진이 선택돼 있으면 앱 시작 때 `LocalModels.prewarm(.turbo)`를 호출해 이 콜드 비용을 가릴 수 있습니다(동시 `start`와 한 번의 로드로 합쳐짐).


## 3. 모델 설치 — `LocalModels`

- `installed(_:)`: 해시를 다시 계산하지 않는 동기 검사입니다. 고정 크기와 검증 기록 `.<파일>.verified.json`(sha256, size, mtime)이 모두 일치해야 true입니다.
- `install(_:)`: 같은 경로에 고정 크기 파일이 이미 있으면 SHA-256을 확인해 **채택**합니다(다시 받지 않음). 없으면 고정 URL에서 받아 크기와 SHA-256을 확인하고 원자적으로 이동합니다. 같은 모델을 동시에 설치하려는 호출은 한 번의 다운로드로 합쳐지며, 다른 모델은 건드리지 않습니다.
- 실측: 공유 폴더의 두 파일을 채택하는 데 turbo 0.7 s, q5 0.3 s가 걸렸습니다. `MAJU_MODELS_DIR`을 스크래치 폴더로 돌려 **실제 다운로드 경로**도 확인했습니다(turbo 159.8 s, q5 60.1 s, 고정 URL, SHA-256 일치).
- **다운그레이드 없음**: 요청한 모델이 없으면 `start`는 `LocalKitError.modelNotInstalled(model)`을 던집니다. whisper.cpp가 Metal 백엔드를 보고하지 않으면 `metalUnavailable`을 던집니다. q5나 CPU로 바꿔 실행하지 않습니다(테스트 `missingModelNeverDowngrades`).

## 4. 스트리밍 인식 — `LocalRecognizer`

마이크 오디오(모노 16 kHz Float32)는 `push`로 순서대로 들어옵니다. `push`는 GPU를 기다리지 않습니다.

- **VAD**: 20 ms 프레임 에너지에 적응형 잡음 바닥을 씁니다(onset은 바닥 +10 dB, 유지는 +6 dB, 절대 하한 −55 dBFS). 60 ms 연속 유성음이면 발화가 열리고 **400 ms pre-roll**로 첫 음소를 보존합니다. **보수적 끝점**은 무음 800 ms이며, 끝에는 250 ms post-roll을 남깁니다. 120 ms 미만 클릭은 버립니다.
- **정상 잡음 거부**: 열린 발화의 최근 1.5 s 에너지 범위가 6 dB 미만이면 선풍기·에어컨 같은 정상 잡음으로 봅니다. 그 수준을 새 바닥으로 삼고, 그 앞에 실제 말소리가 있으면 그 부분만 끝점 처리합니다. 디지털 무음 뒤에 −49 dBFS 팬 잡음이 이어진 실측에서 거부 전에는 whisper가 "안녕하세요."를 환각했고, 거부 후에는 자막이 0건이었습니다.
- **partial**: 열린 창 전체를 약 0.5 s마다 다시 디코드합니다(첫 partial은 발화 시작 후 0.45 s). 최신 요청 하나만 남기고(coalesce), final 디코드가 큐에 있으면 partial을 건너뛰거나 진행 중인 것을 abort합니다.
- **자막 계약**: 끊김 없는 발화 하나에 **UUID 하나**가 붙습니다. partial은 그때까지의 **누적 전체 텍스트**이므로 같은 행을 교체하면 됩니다. final은 끝점이나 `stop()`에서 **정확히 한 번** 옵니다. source가 빈 final은 그 partial 행을 철회한다는 뜻입니다. `language`는 원문 언어 `"en"`/`"ko"`이며 whisper는 항상 *transcribe*만 하고 translate는 하지 않습니다.
- **슬라이딩 창**: 18 s 넘게 끊김 없이 이어지면 최근 4 s 중 가장 조용한 100 ms 지점에서 내부 창을 자르고, 다음 창은 그 앞 **1 s를 겹쳐** 다시 디코드합니다. 내부 창의 결과는 같은 UUID의 partial로 누적될 뿐 final을 만들지 않으므로, Decision이 일찍 트리거되지 않습니다. 안전 상한으로 120 s를 넘은 외부 발화는 final로 닫습니다.
- **중복 제거(경계 전용)**: 새 창 앞부분이 이전 창 끝과 겹치는 단어열만 지웁니다. 잘린 첫 단어 1개는 건너뛰어도 되고, 4단어 이상이면 1단어 불일치를 허용합니다. 한국어는 조사 차이를 허용합니다. 겹침 길이로 맞는 후보가 여럿이면(경계의 "thank you, thank you"처럼 실제 반복이 있을 때) **겹침 시간 × 이 창의 발화 속도 + ½ 단어**에 가장 가까운 후보를 고릅니다. 연속된 다른 발화 사이(예: "Yes." 다음 "Yes.")나 창 내부의 반복은 지우지 않습니다. 4회를 넘는 연속 반복(디코더 루프)만 4회로 자릅니다.
- **언어**: `start(language: nil)`이면 EN/KO 자동입니다. whisper 언어 확률을 en과 ko로만 제한해 비교합니다. 1 s 이상 오디오에서 한쪽 비중이 85 % 이상이고 절대 확률이 0.5 이상이면 그 판정을 발화 단위로 재사용합니다. 신뢰도가 낮을 때(단독 "네"는 en 0.054 / ko 0.040)에는 **ko와 en으로 둘 다 디코드**해 내용 토큰 확률, 문자 체계 일치, 단독 글자·숫자 패널티로 고릅니다. 이 처리로 "D"/"0" 대신 "네."가 나옵니다. `"en"`/`"ko"`는 고정 방향이며 `setLanguage`는 다음 디코드부터 적용됩니다.
- **환각 필터**: `[BLANK_AUDIO]`, 효과음 괄호, ♪를 지웁니다. 방송 크레딧류("시청해주셔서 감사합니다", "Thanks for watching")가 발화 전체일 때만 버립니다. "you"/"thank you" 같은 약한 문구는 whisper의 no-speech 확률이 높고 짧을 때만 버립니다. 실제 짧은 응답("네", "Yes.", "감사합니다")은 대상에서 뺐습니다.
- **bounded backlog**: 디코드 대기 오디오는 최대 60 s이고, 넘치면 가장 오래된 창부터 버립니다. 닫혀야 할 발화는 그래도 final을 받습니다(테스트 `backlogIsBoundedAndEveryCaptionStillCloses`).
- **stop**: 진행 중 발화를 flush해 final을 보내고, 대기 중 디코드를 비운 뒤 반환합니다. 반환 후에는 콜백이 없고 `push`는 무시됩니다. 로드된 모델은 캐시에 남아 재시작이 즉시 됩니다(0 ms). 모델을 바꾸면 이전 컨텍스트를 먼저 해제합니다.
- **결정적 디코드**: 3 s 미만 창은 temperature fallback 없이 greedy로만 디코드합니다. 한 단어 응답("네", p≈0.36)은 평균 log-prob이 −1 아래라 fallback이 매번 무작위로 다시 샘플링했고, 같은 오디오가 "네." 또는 "0."으로 바뀌었습니다(실행 A). 긴 창은 루프 방지를 위해 fallback(0.2 단계, best_of 3)을 유지합니다. partial은 감지된 최선 언어로 한 번만, fallback 없이 디코드합니다.
- `audio_ctx`(인코더 길이 축소)는 끕니다. 실측에서 turbo가 완전히 깨진 문장을 내놓았고, whisper.cpp는 이 값을 state에 남겨 다음 언어 감지에도 영향을 줍니다.

## 5. 번역 — `MacTranslator`

- `TranslationSession(installedSource:target:preferredStrategy:)`로 **이미 설치된 팩만** 씁니다. 다운로드는 UI의 `.translationTask(source:target:preferredStrategy: .highFidelity)` + `prepareTranslation()`이 맡습니다.
- **전략을 명시하는 이유(실측)**: Apple의 기본 전략은 실행 파일 `LC_BUILD_VERSION`에 기록된 SDK 버전에 따라 달라집니다. CLT `swift build`는 SDK 26.0을 기록하고 그때 기본값은 `.lowLatency`입니다. SDK 27.2 링크 바이너리는 `.highFidelity`가 기본입니다. 이 Mac에는 EN↔KO **highFidelity 팩만** 설치되어 있어, 기본값을 쓰면 SwiftPM 바이너리에서 모든 번역이 `notInstalled`로 실패했습니다(QA가 `vtool`로 SDK 필드만 바꿔 독립 재현). 지금은 `.highFidelity` → `.lowLatency` 순으로 설치 여부를 확인해 설치된 쪽을 `installed`와 `translate`에 똑같이 씁니다.
- **단독 긍정 응답 보정(실측 후 적용)**: Apple은 ko→en에서 단독 "네"를 "you", 단독 "예"를 "old times"로 번역합니다("네."는 "Yes."로 정상). Apple 번역을 먼저 호출해 팩 오류가 그대로 드러나게 한 뒤, **발화 전체**가 네/예/넵/넹/응(반복형 포함)일 때만 "Yes."(질문형은 "Yes?", 두 번이면 "Yes, yes.")로 바꿉니다. "네, 맞아요."→"Yes, that's right.", "네 개만 보내 주세요."→"Please send only four.", "오전에만 가능해요."→"It's only possible in the morning."처럼 다른 문장은 Apple 결과를 그대로 둡니다.
- **요일 가드(좁게)**: Apple이 "…hold 15 Navara units until Thursday…"를 "수요일까지…"로 번역한 사례가 실측됐습니다(QA). 다음 조건을 모두 만족할 때만 번역의 요일을 원문 요일로 바꿉니다. 원문과 번역에 명시적 요일이 각각 정확히 하나이고 서로 다를 것. 원문 요일이 직접 날짜로 쓰였을 것(영어는 until/by/on/to… 뒤나 문두, 한국어는 까지/에/로/부터… 앞). 양쪽 모두 상대 날짜 표현(the day before/after, days, 전날, 다음 날, 하루, 이틀, ~일 전/후…)이 없을 것. 상대 날짜는 다른 요일이 맞는 번역이기 때문입니다. 회귀 테스트로 보장합니다.

## 6. 벤치마크 방법

- **표본(공유 EN/KO 세트)**: `maju-local-bench`의 `Samples.conversation`에 있습니다. `say -v Samantha`(en_US)와 `say -v Yuna`(ko_KR)를 `--data-format=LEF32@16000` WAV로 **파일에 직접** 합성합니다(스피커 재생 없음). 내용은 영어 질문 ↔ 한국어 답(같은 일정), 단독 "네."와 "Yes.", 사람·프로젝트 이름(Yuna, Maju, Daniel, Gemini Whisper, Orion, 김민준), 날짜·시간(3월 15일 목요일 오전 10시, December 6th), 부정, 수량 함정(fifteen vs fifty, 열다섯 vs 쉰), 오전 문장입니다.
- **스트리밍 측정**: 실제 `LocalRecognizer`(Metal)에 100 ms 청크를 **실시간 속도**로 push합니다. 앞 0.8 s와 뒤 1.2 s, 그리고 음성 전체에 −62 dBFS 백색 잡음(조용한 방 + 마이크 대역)을 섞었습니다. final과 번역이 나올 때까지 잡음은 계속 흐릅니다. 콜백 시각은 벽시계로 기록합니다.
  - *첫 interim* = 발화 시작(첫 −45 dBFS 프레임이 "말해진" 시각) → 첫 partial 콜백
  - *첫 interim 번역* = 같은 시작 → 첫 partial의 `MacTranslator` 결과
  - *EOS→final* = 발화 끝(마지막 −45 dBFS 프레임) → final 콜백 (끝점 대기 0.8 s 포함)
  - *EOS→번역 자막* = 발화 끝 → final의 `MacTranslator.translate` 반환 (= 최종 번역 자막이 뜨는 시점)
  - partial과 final은 UI처럼 바로 Apple Translation에 보냅니다(동시 호출 가능).
- **회차**: 모델마다 새 프로세스를 띄우고, `auto-cold`(첫 표본이 프로세스의 첫 디코드·첫 번역), `auto-warm`, `fixed-warm`(표본 언어로 `setLanguage`) 순서로 돌립니다. 셰이더 캐시는 웜 상태입니다(진짜 첫 실행 비용은 위 콜드 표 참고).
- **정확도**: WER(영어, 단어)와 CER(한국어, 공백·문장부호 제외)은 **글자 그대로** 비교합니다. 그래서 "fifteenth"→"15th", "열다섯"→"15" 같은 정상적인 숫자 표기도 오류로 셉니다. 대신 이름·숫자·부정 **핵심어 검사**는 허용 표기(15/fifteenth, 열다섯/15 …)를 함께 받습니다.

## 7. 결과 — 실행 A (커밋 8cab434 빌드, 2026-12-06, 실제 Metal + 실제 Apple Translation, 합성 음성)

### 7.1 단계별 중앙값 (범위), ms

| 모델 | 회차 | 첫 interim | 첫 interim 번역 | EOS→final | EOS→번역 자막 | 원문 핵심어 누락 |
|---|---|---|---|---|---|---|
| turbo | auto-cold | 1252 (1118–1460) | 1430 (1295–3028) | 1384 (1221–2747) | 2065 (1652–4853) | 제미니 |
| turbo | auto-warm | 1212 (1131–1590) | 1531 (1237–2607) | 1342 (1173–1850) | 1865 (1669–2780) | 네(ko-yes→en), 제미니 |
| turbo | fixed-warm | 837 (814–913) | 1112 (855–1584) | 1242 (1135–1629) | 1635 (1363–2515) | 네("0."), 제미니 |
| q5 | auto-cold | 1142 (1127–1427) | 1396 (1188–1606) | 1223 (1134–1798) | 1694 (1382–2183) | 제미니 |
| q5 | auto-warm | 1121 (1117–1427) | 1320 (1156–1646) | 1229 (1116–1943) | 1609 (1300–2140) | 네(ko-yes→en), 제미니 |
| q5 | fixed-warm | 824 (808–831) | 1004 (861–1874) | 1192 (1143–1256) | 1533 (1306–1895) | 제미니 |

- **집계 규칙**: 이 표와 요약 표의 중앙값은 회차별 9개 표본의 일반 중앙값(5번째 값)입니다. 값이 짝수 개면(첫 interim) 가운데 두 값의 평균입니다. 하네스가 출력하는 "warm medians" 한 줄(turbo 913/1280/1801 ms, q5 831/1209/1565 ms)은 auto-warm과 fixed-warm 18개를 합친 **위쪽 중앙값**(`sorted[count/2]`)이라 값이 다릅니다. 원자료는 §7.2–7.3 표입니다.
- **첫 interim이 관측된 표본 수**: 웜 회차는 모델마다 18개 중 17개입니다(auto-warm의 단독 "네"는 0.45 s 전에 끝나 partial 없이 final만 옴). auto-cold는 turbo 9개 중 7개(네, 오전에만 가능해요), q5 9개 중 8개입니다. interim이 없는 표본은 중앙값에서 빠집니다.
- 고정 방향은 EN/KO 감지(인코더 1회, 약 0.3 s)를 건너뛰므로 첫 interim이 약 0.35 s 빠릅니다.
- auto-cold의 긴 꼬리(turbo ko-morning 2747 ms, en-yes 2186 ms)는 짧은 발화의 partial이 감지 + 이중 디코드로 GPU를 약 1 s 잡고 있다가 final을 늦춘 경우입니다. 이 실행 **뒤에** partial은 감지 결과의 최선 언어로 한 번만 디코드하도록 고쳤습니다.
- 단독 "네"가 실패한 두 경우(auto-warm의 en 판정, fixed-warm의 "0.")의 원인은 whisper **temperature fallback**입니다. 한 단어 응답은 평균 log-prob이 −1 아래라 매번 무작위 재샘플링이 일어났습니다. 이 실행 **뒤에** 3 s 미만 창은 greedy 고정으로 바꿨고, 같은 오디오를 잡음 시드 20개로 돌려 "네." 20/20, "네네." 20/20(감지 사용 시)을 확인했습니다(§7.4).
- 번역 지연의 이상치(ko-names 4.85 s, 첫 interim 번역 3.0 s)는 Apple Translation 호출 자체가 늦어진 경우입니다. 같은 문장을 다시 번역하면 0.3–0.4 s가 걸립니다.

### 7.2 표본별 — turbo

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

### 7.3 표본별 — q5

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

### 7.4 짧은 응답 (수정 후 빌드, 스트리밍 final과 같은 창: 잡음 pre-roll 0.4 s + 발화 + post-roll 0.25 s)

| 발화 | 자동(EN/KO) | 고정 ko | 고정 en |
|---|---|---|---|
| 네. | [ko] 네. | 네. | "." (영어로 강제 시 실패) |
| 예. / 응. / 아니요. / 좋아요. / 맞아요. | [ko] 모두 정답 | 모두 정답 | Yeah / Um / No / 좋아요 / Right |
| 네네. | [ko] 네네. | 네네. | Yes. |
| 네 개요. | [ko] 4개요. | 4개요. | 4개 |
| Yes. / No. / Okay. / Sure. / Thanks. | [en] 모두 정답 | 예 / no / 오케이 / Sure / 감사합니다 | 모두 정답 |
| Fifteen. | [en] 15. | 15. | 15. |

자동 모드 14/14(숫자 표기 포함)입니다. 잡음 시드 20개 반복: "네." 자동 20/20, 고정 ko 20/20. "Yes." 20/20. 고정 방향을 **반대 언어**로 두면 짧은 응답은 번역되거나 깨집니다(예: 영어 고정에 "맞아요."→"Right."). 이것은 whisper의 성질이며, 고정 방향은 화자 언어가 확실할 때만 쓰는 것이 맞습니다.

### 7.5 긴 발화·무음·정지 (실행 A)

| 시험 | 결과 |
|---|---|
| 영어 45.4 s 연속(문장 사이 쉼 < 0.8 s), turbo | 외부 UUID **1개**, final **1개**, 내부 창 3개, 경계 중복 3-gram **0**, WER 0.097(대부분 숫자 표기), "Thank you. Thank you all" 반복 보존. 원문 대비 벽시계 +2.3 s(끝점 + 마지막 창 디코드) |
| 한국어 39.0 s 연속, turbo | UUID 1개, final 1개, 창 3개, CER 0.097, "네 네 모두 감사합니다" 반복 보존. **경계 중복 1건**: "1초 미만이면 초 미만이면" — 새 창 첫 단어가 잘려 "1초"→"초"로 디코드됨. 이 실행 뒤에 "잘린 첫 단어 = 이전 단어의 접미사" 규칙을 추가했고(다음 단어 일치 필요), 회귀 테스트로 고정 |
| 같은 두 개, q5 | 같은 구조. 영어 한 창에서 구두점·대문자 소실("daniel is updating the gemini whisper build and he said…") |
| 45 s 무음: 방 잡음 20 s → 디지털 0 10 s → −53 dBFS 팬 잡음 15 s | 자막 **0건**(팬 구간은 정상 잡음 거부로 버림). 정상 잡음 거부 전 통합 테스트에서는 −49 dBFS 팬 잡음에서 "안녕하세요." 환각 → 거부 후 0건 |
| 발화 60 % 지점에서 `stop()` | 363 ms 만에 반환. 반환 **전**에 final "Hi Yuna, can we move the Maju demo to Thursday?" 도착, 반환 후 콜백 0, 재시작 0 ms |
| 듣는 중 `exit(0)` / stop 후 종료 | 둘 다 exit 0 (수정 전 QA 재현: SIGABRT 134) |
| 디코드 지연 0.6 s인 가짜 백엔드로 burst push (단위 테스트) | 대기 상한 6 s에서 창 폐기, 화면에 나온 모든 행이 final 정확히 1개 |

### 7.6 이름·숫자·의미 오류 기록

| 출처 | 원문(합성) | 결과 | 비고 |
|---|---|---|---|
| ASR turbo·q5 | 제미니 위스퍼 빌드 | 재민이 위스퍼필드 | 한국어 고유명사, 모든 회차 |
| ASR turbo·q5 | 다니엘이 제미니 위스퍼 빌드를 | 다니엘 이재민이 위스퍼필드를 | 긴 한국어 |
| ASR turbo·q5 | 민준 | 민주 | 긴 한국어 |
| ASR q5만 | 쉰 개만 | 5개만 | 오프라인 디코드 4/4, 스트리밍에서는 50개 |
| ASR (QA 독립 표본) | Novera | Navara | 영어 고유명사 |
| ASR (QA 독립 표본) | 네 개만 보내 주세요 | 내게만 보내주세요 | 수량이 "나에게만"으로 바뀜 — 의미 오류 |
| ASR 정상 | fifteen / fifty / 열다섯 / 쉰 | 15 / 50 / 15 / 50 | 숫자로 표기, 부정(don't, 마세요, 않았다) 모두 유지 |
| Apple ko→en | 단독 "네" / "예" | you / old times | **보정됨** → "Yes." |
| Apple ko→en | 쉰 개만 필요해요 | Only six are needed | ASR이 "50개"로 쓰면 "Only 50"으로 정상 |
| Apple en→ko | …until Thursday… | 수요일까지 (QA) | **좁은 요일 가드로 보정** → 목요일까지 |
| Apple en→ko | Whisper / Daniel | 휘퍼 / 대니얼 | "대니얼"은 정상 음차, "휘퍼"는 오류(미보정) |
| Apple ko→en | 제미니 위스퍼(ASR이 재민이 위스퍼필드로 씀) | Jae-min's Whisper Field | ASR 오류가 번역으로 전파 — UI 사전 교정 대상 |

## 7B. 결과 — 실행 B (최종 코드 c5f50d1, 같은 조건·같은 표본, 모델마다 새 프로세스)

실행 A 이후 바꾼 것은 세 가지입니다. 3 s 미만 창의 temperature fallback을 껐고, partial은 단일 디코드로 했고, 경계 중복 제거에 잘린 첫 단어 규칙을 넣었습니다. 집계 규칙은 §7.1과 같습니다(9개 중앙값, 짝수면 가운데 평균). 첫 interim은 웜 회차에서 모델마다 18개 중 17개(auto의 단독 "네"는 partial 없음), auto-cold에서 9개 중 8개 관측됐습니다.

| 모델 | 회차 | 첫 interim | 첫 interim 번역 | EOS→final | EOS→번역 자막 | 원문 핵심어 누락 |
|---|---|---|---|---|---|---|
| turbo | auto-cold | 1127 (1122–1809) | 1344 (1169–2475) | 1273 (1124–1781) | 1652 (1336–2720) | 제미니 |
| turbo | auto-warm | 1139 (1110–1215) | 1360 (1187–1732) | 1263 (1133–1842) | 1711 (1365–2012) | 제미니 |
| turbo | fixed-warm | 831 (820–876) | 1037 (860–1080) | 1250 (1169–1318) | 1580 (1351–2253) | 제미니 |
| q5 | auto-cold | 1135 (1128–1183) | 1348 (1167–1412) | 1256 (1149–1934) | 1634 (1552–2349) | 제미니 |
| q5 | auto-warm | 1190 (1121–1730) | 1363 (1241–1955) | 1235 (1186–1862) | 1610 (1520–2027) | 제미니 |
| q5 | fixed-warm | 830 (826–845) | 1017 (868–1075) | 1181 (1115–1249) | 1525 (1290–1967) | 제미니 |

- 단독 "네"는 두 모델·모든 회차에서 "네." → "Yes."였습니다(실행 A에서는 6회 중 3회 실패). 자동 모드의 "네"는 EN/KO 감지 신뢰도가 낮아 이중 디코드를 하므로 EOS→final이 1.78–1.93 s로 가장 깁니다. 고정 방향에서는 1.18 s입니다.
- 실행 A의 긴 꼬리(ko-morning 2.75 s, en-yes 2.19 s)는 사라졌습니다. 해당 값은 각각 1.12–1.43 s, 1.18–1.57 s입니다.
- 번역 핵심어 누락은 모든 회차에서 같습니다. en-names의 "다니엘"은 Apple이 "대니얼"로 음차한 것이라 실제로는 정상이고, "위스퍼"는 Apple의 "휘퍼" 오류입니다. ko-names의 "gemini"는 ASR이 "재민이"로 쓴 오류가 번역으로 전파된 것입니다.

#### 표본별 — turbo (실행 B)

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

#### 표본별 — q5 (실행 B)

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

#### 긴 발화·짧은 응답·무음 (실행 B)

| 시험 | turbo | q5 |
|---|---|---|
| 영어 45.4 s 연속 | UUID 1, final 1, 창 3, 경계 중복 0, WER 0.097 | 같음, 한 창에서 구두점·대소문자 소실 |
| 한국어 39.0 s 연속 | UUID 1, final 1, 창 3, **경계 중복 0**(실행 A의 "초 미만이면" 중복 해결), CER **0.074**(A: 0.097), "네 네 모두 감사합니다" 보존 | 같음 |
| 짧은 응답 14종 자동(§7.4 표) | 14/14 (숫자 표기 4개요·15. 포함) | — |
| 잡음 시드 20개: 네. / 네네. / Yes. | — | 자동·고정 모두 20/20 |
| 무음·디지털 0·팬 잡음 45 s | 자막 0건 | — |

## 8. 검증되지 않은 것 / 한계

- **실제 사람 목소리·실제 마이크**: 모든 수치는 `say` 합성 음성 + 합성 잡음입니다. 실제 화자, 억양, 겹치는 말, 반향, 원거리 마이크, AGC가 있는 입력에서는 아직 재지 않았습니다. 앱 경로의 실제 마이크 시험은 UI 쪽 범위입니다.
- 다른 Mac(메모리가 작은 기종, Intel)에서는 재지 않았습니다. universal 바이너리라 x86_64 slice가 있지만 Metal 성능은 모릅니다.
- **디스크 콜드**(OS 페이지 캐시 비움)는 측정하지 않았습니다. sudo purge가 필요합니다.
- 1시간 이상 연속 세션의 메모리 추이, 배터리·발열, 다른 GPU 작업과의 경합은 측정하지 않았습니다.
- Developer ID 서명·공증 번들은 검증하지 않았습니다. ad-hoc 번들 경로는 UI가 검증했습니다.
- 경계 중복 제거는 경계에서 실제 반복과 겹침 재전사를 시간 추정으로 구분합니다. 반복 주기가 1단어("no no no")이고 추정이 0.5단어 이상 틀리면 반복 하나가 더해지거나 빠질 수 있습니다(가짜 오디오 7개 정렬에서는 모두 정확).
- 자동 언어 판정은 EN/KO 두 언어로 제한합니다. 다른 언어 음성은 둘 중 하나로 전사되거나 번역됩니다.
- 정상 잡음 거부는 1.5 s 동안 에너지 범위가 6 dB 미만인 길게 끄는 모음이나 허밍도 잡음으로 볼 수 있습니다.
- 요일 가드와 "네" 보정 외의 Apple Translation 오류(쉰→six, 휘퍼)는 고치지 않습니다.


## 9. 테스트 실행

```sh
# LocalKit 단독 (단위 + 실제 Metal/번역 통합). Command Line Tools만 있는 Mac에서는
# Swift Testing 매크로 플러그인 경로를 명시해야 합니다(없으면 "TestingMacros not found").
swift test --package-path Packages/LocalKit \
  -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
# 통합 테스트는 turbo가 설치돼 있을 때만 돕니다. 끄려면 MAJU_SKIP_INTEGRATION=1.

# 근거 하네스 (release 권장)
swift build --package-path Packages/LocalKit -c release
B=Packages/LocalKit/.build/release/maju-local-bench
$B install                     # 공유 폴더 모델 채택/다운로드 + SHA-256 기록
$B samples /tmp/maju-samples   # say Samantha/Yuna → 16 kHz WAV (재생 없음)
$B stream turbo /tmp/maju-samples out.md   # 실시간 페이스 스트리밍 + 번역 지연/정확도 표
$B long turbo /tmp/maju-samples            # 45 s/39 s 연속 발화 (슬라이딩 창)
$B silence turbo; $B stop turbo /tmp/maju-samples; $B quit-while-listening turbo /tmp/maju-samples
$B rtf q5 /tmp/maju-samples; $B translate
$B short turbo /tmp/maju-samples; $B ne turbo /tmp/maju-samples   # 짧은 응답 표 / 잡음 시드 20개 반복
```

환경 변수: `MAJU_MODELS_DIR`(모델 폴더 재지정, DEBUG 빌드·테스트용), `MAJU_WHISPER_LOG=1`(whisper/ggml 로그 출력), `MAJU_LANG_DEBUG=1`(EN/KO 확률과 이중 디코드 점수 출력).
