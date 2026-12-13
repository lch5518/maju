[English](../COHERE.md) · **한국어**

# Cohere Transcribe 2.0 로컬 모델 — 선택형 음성 인식

> 이 문서의 측정과 검사는 앱 이름이 마루(Maru)이던 때 실행했습니다. 명령, 경로, 식별자, 표본 문장은 현재 이름(`maju`·`Maju`·`MAJU_`·`app.maju.Maju`·‘마주’)으로 바꿔 적었습니다. 당시 실행에서는 `maru`·`Maru`·`MARU_`·`app.maru.Maru`·‘마루’였고, 인용한 인식 결과와 확인 창 문구도 그 이름이었습니다.

Whisper large-v3-turbo는 그대로 기본값이고, 설정 › 로컬 모델에서 **Cohere Transcribe 2.0 Nano**와 **Cohere Transcribe 2.0 (2B)**를
고를 수 있습니다. 둘 다 이 Mac의 Core ML(Neural Engine)에서 돌고, 번역(Apple 번역)·자막 저장소·진행형 번역·교정·네 가지 네트워크 범위는
Whisper와 같은 경로를 씁니다. "2B"는 매개변수 수이고, 내려받는 파일은 4.26 GB입니다.

## 결과 요약 (2026-12-08, Apple M6 · macOS 27.2.1 · Swift 6.4.2 release, `say` 합성 음성, 실제 시간)

- **실시간 자막은 Nano가 가장 빠르고, 2B가 가장 느립니다.** 긴 발화에서 첫 원문은 Nano 0.56–0.59 s, Whisper 1.12–1.24 s,
  2B 1.19–1.56 s였습니다. 번역이 바뀌는 간격 중앙값은 Nano 0.52–0.53 s, Whisper 0.59–0.66 s, 2B 0.97–1.43 s였습니다.
  발화 끝에서 전체 번역까지는 Nano 2.36–2.97 s, Whisper 2.93–3.48 s, 2B 3.54–4.56 s였습니다.
- **한국어 수량 "쉰"은 Whisper만 맞혔습니다.** 긴 한국어 표본의 "검토 후에는 쉰 개만"을 Cohere 두 모델은 2회 모두 "10개만"으로
  적었고(이전 오프라인 시험과 같은 오류), 번역도 "Only 10"이 됐습니다. Whisper는 "50개만"이었습니다. 짧은 표본에서는 Nano가
  "쉬운 개만"("easy dogs")으로 적었고, 2B는 "쉰 개만"을 맞게 적었지만 Apple 번역이 "Only six"로 옮겼습니다.
- **단독 "네"**: 두 Cohere 모델 모두 자동 모드 원출력은 "で"/"ね" 같은 일본어였고, EN/KO 재확인으로 "네."(번역 "Yes.")가 됐습니다.
  영어 "Yes."는 처음부터 영어로 받아 적어 재확인하지 않았습니다. 고정 방향(한→영, 영→한)은 재확인 없이 바로 맞았습니다.
- **메모리·불러오기**: 측정 프로세스의 phys_footprint 최대값은 Whisper 1.99 GB, Nano 0.10 GB, 2B 0.26 GB였습니다(Neural Engine
  쪽 메모리는 이 값에 들어가지 않을 수 있음). Cohere는 새 실행 파일이나 새 모델 위치에서 처음 불러올 때 Core ML 준비로 Nano 29–35 s,
  2B 16–23 s(+ 첫 디코드 4–8 s)가 걸렸고, 같은 실행 파일로 다시 불러오면 Nano 0.2 s, 2B 0.2 s + 첫 디코드 3–9 s였습니다.
  앱에서는 미리 올리기(prewarm)와 "불러오는 중" 상태가 이 시간을 맡습니다.
- 기본값은 그대로 Whisper large-v3-turbo입니다. 이 표본에서 2B는 한국어 원문 글자 오류율이 가장 낮았지만(0.060) 자막이 가장 느렸고,
  Nano는 가장 빠르고 가볍지만 한국어 수사에 약했습니다.

### 긴 발화, 자동 방향, 100 ms 실제 시간 입력 (같은 프로세스에서 2회: 1회차 / 2회차)

경로: 제품 `InterpreterSession` → `LocalEngineAdapter`(선택한 모델) → `CaptionStore` → `TranslationScheduler` → 설치된 Apple 번역.
화면 번역 칸을 5 ms마다 기록했습니다. 모델 불러오기와 Cohere 첫 디코드는 세션 전에 끝냈고 아래 지연에 넣지 않았습니다.
1회차의 첫 번역에는 프로세스의 첫 Apple 번역 호출(차가운 세션)이 들어 있습니다.

| 지표 | Whisper turbo 영어 | Nano 영어 | 2B 영어 | Whisper turbo 한국어 | Nano 한국어 | 2B 한국어 |
|---|---|---|---|---|---|---|
| 줄 수 (같은 UUID) | 1 / 1 | 1 / 1 | 1 / 1 | 1 / 1 | 1 / 1 | 1 / 1 |
| 첫 원문 | 1.14 / 1.19 s | **0.58 / 0.59 s** | 1.19 / 1.56 s | 1.24 / 1.12 s | **0.56 / 0.59 s** | 1.21 / 1.56 s |
| 첫 원문 (낱말 2개 이상) | 1.14 / 1.19 s | 0.58 / 0.59 s | 1.19 / 1.56 s | 2.33 / 2.02 s | 1.59 / 1.60 s | 2.71 / 2.50 s |
| 첫 번역 | 3.06 / 1.37 s | 2.13 / 0.78 s | 2.61 / 1.91 s | 1.62 / 1.26 s | 0.97 / 0.75 s | 1.67 / 1.78 s |
| 번역 안 바뀐 최대 간격 (시작 포함) | 3.06 / 1.55 s | 2.13 / 1.24 s | 2.61 / 3.09 s | 2.55 / 2.56 s | 1.58 / 1.55 s | 2.77 / 2.87 s |
| 같은 값, 첫 번역 이후 | 1.77 / 1.55 s | 1.32 / 1.24 s | 1.92 / 3.09 s | 2.55 / 2.56 s | 1.58 / 1.55 s | 2.77 / 2.87 s |
| 변화 간격 중앙값 | 0.65 / 0.66 s | 0.53 / 0.53 s | 0.97 / 1.17 s | 0.64 / 0.59 s | 0.52 / 0.53 s | 1.17 / 1.43 s |
| 발화 중 번역 변화 횟수 | 57 / 61 | 74 / 73 | 42 / 36 | 47 / 53 | 65 / 61 | 30 / 28 |
| 끝 → 최종 원문 | 1.48 / 1.38 s | 1.03 / 1.10 s | 1.81 / 2.00 s | 1.37 / 1.32 s | 1.00 / 0.96 s | 1.86 / 2.84 s |
| 끝 → 최종 전체 번역 | 3.48 / 3.22 s | 2.82 / 2.97 s | 3.71 / 4.48 s | 2.93 / 3.11 s | 2.36 / 2.36 s | 3.54 / 4.56 s |
| 빈칸으로 돌아감 · 버린 창 · 꼬리 누락 | 0 · 0 · 없음 | 0 · 0 · 없음 | 0 · 0 · 없음 | 0 · 0 · 없음 | 0 · 0 · 없음 | 0 · 0 · 없음 |
| 중간 / 창 디코드 | 79·87 / 3 | 90·90 / 3 | 45·39 / 3 | 70·72 / 3 | 77·77 / 3 | 35·32 / 3 |
| 가장 긴 디코드 한 번 | 0.89 / 0.69 s | 0.31 / 0.32 s | 1.45 / 1.46 s | 0.75 / 0.71 s | 0.35 / 0.36 s | 1.61 / 1.75 s |
| 원문 오류율 (영어 WER, 한국어 CER) | 0.110 / 0.097 | 0.076 / 0.076 | 0.076 / 0.076 | 0.074 / 0.074 | 0.079 / 0.079 | **0.060 / 0.060** |
| 최종 = 같은 원문 직접 전체 번역 | 예 | 예 | 예 | 예 | 예 | 예 |

꼬리 누락은 마지막 문장("…next Monday at 9:30", "…모두 감사합니다")이 최종 원문에 있는지로 봤습니다. 버린 창은 대기열 상한으로
디코드하지 못한 창의 수입니다.

### 원문 대 번역 정확도 (긴 표본, 두 회차 같음)

| 항목 | Whisper turbo | Nano | 2B |
|---|---|---|---|
| 영어: 3월 15일 목요일 오전 10시, 15/50, "do not ship", Daniel·Yuna·Minjun·Orion, $12,000, 4월, 월요일 9:30 | 원문·번역 모두 있음 ("10am", "9.30" 표기) | 모두 있음 | 모두 있음 |
| 한국어 날짜·시각 "3월 15일 목요일 오전 10시" | 원문·번역 있음 | 있음 | 있음 |
| 한국어 "열다섯 개를 보내지 마세요" (15·부정) | "15개를 보내지 마세요" → "do not send 15" | 같음 | 같음 |
| 한국어 **"쉰 개만"** | **"50개만" → "only 50"** | "10개만" → "Only 10" (오류) | "10개만" → "only 10" (오류) |
| 한국어 "만 이천 달러" | "12000달러" → "$12,000" | "12,000달러" → "$12,000" | 원문 "만 이천 달러"(맞음) → 번역 "2,000 thousand dollars"(Apple 번역 오류) |
| 한국어 이름 | "민준" → "민주", "제미니 위스퍼 빌드" → "이재민이 위스퍼필드" | 같음("위스퍼 필드") | 같음 |

### 짧은 대화 9개 (자동 / 고정 방향, 중앙값, 1회)

| | Whisper turbo | Nano | 2B |
|---|---|---|---|
| 첫 원문 (자동 / 고정) | 1.10 / 0.81 s | 1.08 / **0.58 s** | 1.20 / 1.14 s |
| 첫 번역 (자동 / 고정) | 1.28 / 0.94 s | 1.26 / 0.76 s | 1.88 / 1.30 s |
| 끝 → 최종 원문 (자동 / 고정) | 1.26 / 1.22 s | 0.99 / 0.98 s | 1.55 / 1.55 s |
| 끝 → 전체 번역 (자동 / 고정) | 1.51 / 1.49 s | 1.27 / 1.27 s | 1.78 / 1.80 s |
| 단독 "네." / "Yes." | 네.→Yes. / Yes.→네. | 같음 (자동: 재확인 1회) | 같음 (자동: 재확인 1회) |
| "오리온 검토 후에 쉰 개만 필요해요." | "50개만" → "Only 50" | "쉬운 개만" → "only easy dogs" | "쉰 개만" → "Only six" (Apple 번역 오류) |
| 줄 수 · 빈칸 | 모두 1 · 0 | 모두 1 · 0 | 모두 1 · 0 |

Nano의 자동 방향 한국어 첫 원문(약 1.1 s)은 고정 방향(0.58 s)보다 늦습니다. 0.5 s 안팎의 짧은 첫 중간 결과를 Cohere가 일본어 등으로
적으면 보이지 않고 다음 결과를 기다리기 때문입니다.

### 짧은 응답의 자동 언어 판정과 EN/KO 재확인 (실제 모델, 합성 25개, `maju-local-bench recheck`)

| 입력 (목소리) | Nano 자동 원출력 → 화면 | 2B 자동 원출력 → 화면 |
|---|---|---|
| 한국어 네(3 목소리)·응·좋아요·네 맞아요·네 네 (Yuna, Eddy, Flo; 7개) | で, ね, ね, うん, しょうがない, ね、まじゃよ, でで → **7개 모두 올바른 한국어** | で。, ね, ね, うん, そうよ, ね、馬じゃよ, ね、ね → **7개 모두 올바른 한국어** |
| 한국어 "아니요." | 아니요. (재확인 없음) | 같음 |
| 한국어 "예." | Yeah. (영어로 적힘, 재확인 대상 아님) | 같음 |
| 영어 Yes(2)·No·Okay·Yeah·Sure·Nay | 모두 영어 그대로 (재확인 없음, 한국어로 바뀐 것 없음) | 같음 |
| 일본어·중국어 문장, 프랑스어 문장, 일본어 "いいえ" | 재확인 → **둘 다 버림** (줄 없음) | 같음 |
| 일본어 "はい" | 재확인 → 영어 "Hi." | 같음 |
| 스페인어 "Sí, claro." | 재확인 → 버림 | 재확인 → 영어 "See, claro." |
| 프랑스어 "Oui, merci.", 독일어 "Ja, genau.", 중국어 "是的" | ASCII 라틴으로 적혀 영어로 보임 ("Should it?") | 같음 ("Shit.") |

### 점검

| 점검 | 결과 |
|---|---|
| 제품 설치기로 실제 설치 (이 Mac의 `~/Library/Application Support/Maju/Models`) | Nano 529,794,507 B 60.7 s, 2B 4,255,175,806 B 405.6 s (약 10.5 MB/s). 파일 11개씩 모두 해시 일치, `shasum -a 256`으로 다시 확인. 사용자 모델 선택(turbo)은 그대로 |
| 실제 내려받기 중단 → 이어받기 | 임시 폴더로 Nano를 받다가 20 s에 프로세스 강제 종료(파일 4개 확인 + 153.6 MB 부분). 다시 실행하니 154.9 MB를 재사용하고 44 s에 완료·검증 |
| 네트워크 차단(sandbox-exec) + Whisper 없는 모델 폴더 | 두 Cohere 모델 모두 짧은 대화 18개가 차단 없는 실행과 같은 문장·같은 지연으로 끝남 (Apple 번역 포함) |
| 설치되지 않은 모델 | 시작이 "로컬 모델(…)이 설치되지 않았습니다…"로 끝나고 아무것도 받지 않음(네트워크 차단 상태에서도 같은 결과) |
| 조용한 입력 (−62 dBFS 방 잡음 20 s) | 두 모델 모두 줄 0, 디코드 0 |
| 모델 전환 Nano → 2B → Nano, 2B → Nano → 2B (세션마다 "네.") | 모두 시작·인식("네.") 성공, 캐시에는 마지막 모델 하나. 2B로 바꾼 시작은 5.4–10.3 s(첫 디코드 포함), Nano로는 0.4 s |
| 모델을 불러오는 중 정지 | 기다리지 않고 취소, 오류 표시 없음, 바로 다시 시작 가능 (`SlowStartTests`). Live 연결 시작은 이전처럼 끝난 뒤 정지 |

![설정 › 로컬 모델 (격리 데모, 릴리스 바이너리)](../ui/settings-light-models.png)


## 1. 모델과 설치

| | Whisper large-v3-turbo (기본) | Cohere 2.0 Nano | Cohere 2.0 (2B) |
|---|---|---|---|
| 런타임 | whisper.cpp · Metal GPU | FluidAudio 0.18.6 `CoherePipeline` · Core ML (`.cpuAndNeuralEngine`) | 같음 |
| 매개변수 · 정밀도 | 809M · F16 | 450M · INT8 인코더 + FP16 디코더 (`q8/`) | 2B · FP16 (`f16/`) |
| 내려받기 (실제 파일 합계) | 1.62 GB (1 파일) | **530 MB** (529,794,507 B, 11 파일) | **4.26 GB** (4,255,175,806 B, 11 파일) |
| 고정 리비전 | ggerganov/whisper.cpp @ 5359861c | FluidInference/cohere-transcribe-2.0-nano-coreml @ 574e8aac | FluidInference/cohere-transcribe-2.0-coreml @ 7768a33b |
| 설치 위치 | `Models/ggml-large-v3-turbo.bin` | `Models/cohere-transcribe-2.0-nano-coreml-q8-574e8aa/` | `Models/cohere-transcribe-2.0-coreml-f16-7768a33/` |

- 받는 파일은 `CoherePipeline.loadModels(…, decoderVariant: .v3)`가 읽는 것뿐입니다: 컴파일된 인코더(`cohere_encoder.mlmodelc`),
  v3 캐시 외부 디코더(`cohere_decoder_cache_external_v3.mlmodelc`), `vocab.json`. `.mlpackage`·정렬 헤드·v2 인코더는 받지 않습니다.
- 파일마다 크기와 SHA-256을 고정했습니다(큰 파일은 Git LFS SHA-256, 작은 JSON/MIL은 같은 리비전의 Git blob id를 확인한 뒤 해시).
  `LocalModels` (Packages/LocalKit/Sources/LocalKit/LocalModels.swift).
- **설치기** (`LocalModels.install`, 제품 코드):
  - HTTPS만 받습니다(테스트의 127.0.0.1 서버만 예외). 받는 동안 바이트를 그대로 SHA-256에 넣어, 몇 GB를 다시 읽어 해시하지 않습니다.
    해시는 백그라운드 전송 큐에서만 계산하고, UI가 보는 `installed`는 기록 파일과 `stat` 몇 번뿐입니다(해시·네트워크 없음).
  - 숨은 준비 폴더(`.이름.partial`)에 파일별로 받아 크기·해시를 확인하고 `.progress.json`에 적습니다. 모두 확인되면 검증 기록을 쓰고
    폴더를 **한 번의 rename**으로 제자리에 옮깁니다(이전 폴더가 있으면 옆으로 옮긴 뒤 지움). 모델 폴더는 완전한 이전 판이거나
    완전한 새 판이지, 섞이지 않습니다.
  - 실패·취소: 확인된 파일과 받던 파일의 `.part`를 남깁니다. 다시 받으면 확인된 파일은 건너뛰고 `.part`는 `Range` 요청으로
    이어 받습니다(서버가 범위를 무시하면 그 파일만 처음부터). 앱은 "이어서 받기 (N 받음)"로 보여 줍니다.
  - 같은 모델을 동시에 설치하면 한 번만 받고 진행률을 함께 받습니다. 한 호출자가 취소하면 그 호출자만 기다림을 멈추고, 남은
    호출자가 없을 때만 전송을 멈춥니다. 마지막 호출자가 취소한 직후 다시 받으면 멈추는 중인 작업에 끼지 않고, 그 작업이
    부분 파일을 남기고 완전히 멈춘 뒤 새 작업이 이어 받습니다(같은 준비 폴더에 쓰는 작업은 늘 하나). 디스크 여유가 남은 바이트 + 256 MB보다 적으면 시작하지 않습니다.
  - 설치된 모델은 다시 확인할 때 네트워크를 쓰지 않습니다. 모델을 불러올 때도 로컬 경로만 읽고, FluidAudio의 다운로더는
    쓰지 않습니다.
- Whisper 설치 형식(파일 + `.파일.verified.json`)과 저장값 `"turbo"`/`"q5"`는 이전 빌드와 같아, 이미 설치한 Whisper 모델과
  고른 모델이 그대로 유효합니다. 새로 설치한 앱의 기본값은 여전히 turbo입니다.

## 2. 실시간 인식 경로

- 같은 `LocalRecognizer`를 씁니다: 에너지 VAD, 400 ms 앞 여유, 800 ms 끝점, 약 0.5 s마다 커지는 창의 중간 결과,
  18 s 넘는 발화는 1 s 겹치는 창으로 나눠 같은 줄(UUID)에 이어 붙이기, 최종 1회, 빈 최종으로 철회. `push`는 추론을 기다리지 않고,
  창 디코드 대기열은 오디오 60 s로 묶여 있으며, 중간 결과는 창 디코드가 밀려 있으면 건너뜁니다. 정지는 남은 창을 디코드한 뒤
  돌아옵니다.
- Cohere 호출: `CoherePipeline.transcribe(audio:models:language:transcriptMode: .verbatim)`. 고정 방향은 `.english`/`.korean`,
  자동은 **명시적으로 `nil`**(생략하면 영어). 중간 결과 취소는 디코더 단계 사이의 작업 취소로 합니다.
- 모델을 불러온 직후 1 s 잡음으로 한 번 디코드해 기기 특수화를 미리 끝냅니다(이전 시험에서 2B 첫 호출 8.2 s). 이 시간은 "불러오는 중"
  상태에 들어가고, 정지를 누르면 시작을 기다리지 않고 취소합니다(불러오기는 뒤에서 끝나 다음 시작에 씀). Gemini Live 연결 시작은
  이전처럼 끝난 뒤 정지합니다.
- 통역 중에는 다른 모델을 미리 올리지 않습니다(실행 중 엔진이 쥔 모델과 둘이 함께 메모리에 오르지 않도록). 고른 모델은 다음 시작부터 씁니다.

### 영어·한국어가 아닌 출력 (단독 "네" → "で")

Cohere 2.0은 14개 언어 중에서 언어를 스스로 고르고 언어를 알려 주지 않습니다. 자동 모드 출력의 글자 체계로 판단합니다.

1. 한글이 있고(가나·한자·악센트 라틴보다 많음) → 한국어, ASCII 라틴만 → 영어, 숫자·문장부호만 → 근거 없음.
2. 그 밖(가나, 한자, 키릴, 그리스, 아랍, 악센트 라틴)은 **영어도 한국어도 아님**:
   - 중간 결과는 보이지 않습니다(그 창의 다음 결과를 기다림).
   - 최종은 같은 오디오를 인코더 한 번 + `<|en|>`·`<|ko|>` 두 번의 greedy 디코드로 다시 받아 적고(`CohereRecheck`), **모델 자신의
     토큰 확률**(디코더 logits의 softmax) 평균이 높은 쪽을 고릅니다. 고른 쪽이 그 언어의 글자(한국어: 한글 50% 이상, 영어: ASCII
     라틴)로 쓰여 있지 않거나 평균 확률이 0.5 미만이면 **둘 다 버리고 줄을 보이지 않습니다**(영어·한국어가 아닌 말, 잡음).
   - 이 디코드는 `CoherePipeline`의 2.0용 greedy 루프와 같은 규칙(벌점·n-gram 차단 없음, v3 정적 캐시)이고, 고정 언어
     `transcribe`와 같은 문장을 내는지 실제 모델 테스트로 확인합니다(`recheckLoopMatchesThePipeline`). `CoherePipeline`은 확률을
     내주지 않아 이 루프만 따로 씁니다.
3. 특정 문장이나 단어를 코드에 넣지 않았습니다. Whisper의 무음 확률·토큰 확률 기반 필터는 Whisper 결과에만 쓰고, Cohere 결과에는
   빈 문장·방송 자막 문구 같은 글자 규칙만 씁니다(점수를 지어내지 않음).
4. Whisper는 이 재확인에 쓰지 않습니다. Cohere 모델만 설치돼 있어도 같은 동작이고, Whisper가 설치돼 있어도 불러오지 않습니다.

## 3. 한계

- 자동 감지가 **ASCII 라틴으로 쓴 다른 언어**(예: 프랑스어 "Oui, merci.", 독일어 "Ja, genau.")는 영어로 봅니다. 글자만으로는
  구별할 수 없어서입니다. 한국어로 바꾸지는 않습니다.
- 자동 감지가 처음부터 한국어(한글)로 적은 다른 언어는 한국어 줄로 보입니다.
- 단독 "예."를 Nano 자동 모드는 "Yeah."(영어)로 적습니다. 영어로 받아 적힌 것이므로 재확인하지 않습니다(번역은 "네").
- 측정은 `say` 합성 음성입니다. 사람 목소리·실제 마이크·잡음 환경은 재지 않았습니다.
- 2B는 숫자를 한국어 낱말("만 이천 달러", "사월")로 적는 일이 있고, Apple 번역이 이를 틀리게 옮길 수 있습니다("2,000 thousand dollars").
  인식 결과를 고치지 않습니다.
- Cohere 모델은 새 실행 파일(앱 업데이트)이나 새 모델 위치에서 처음 불러올 때 수십 초가 걸립니다. 2B는 다시 불러올 때도 첫 디코드에
  3–9 s가 걸립니다(통역 중에는 모델을 캐시에 두므로 정지·시작은 빠름).
- 메모리 값은 측정 프로세스의 phys_footprint이며 Neural Engine 쪽 메모리를 다 담지 못할 수 있습니다.
- 회차는 모델·언어마다 2회(긴 발화)와 1회(짧은 대화 18개)입니다. 1회차 첫 번역에는 차가운 Apple 번역 세션이 들어 있습니다.

## 4. 실제 / 시뮬레이션 / 미검증

| 항목 | 상태 |
|---|---|
| 두 모델 설치 (제품 설치기, 실제 Hugging Face, 이 Mac의 모델 폴더) | **실제** |
| 실제 내려받기 중단 → 이어받기 | **실제** (강제 종료 1회). 이어받기 범위·동시 호출·취소·해시 불일치·서버가 범위 무시·HTTPS 거부·원자 교체는 127.0.0.1 서버로 결정적 테스트(`InstallTests` 15) |
| Cohere 실시간 인식 → 자막 → Apple 번역 (제품 세션) | **실제 (합성 음성, 실제 시간)** — 위 표, `RealLocalTests.realCohereConversation`(Nano·2B), `CohereIntegrationTests`(Nano·2B) |
| 단독 "네" 재확인, 다른 언어 버림 | **실제 모델** 25개 합성 응답, 판단 규칙은 측정값으로 단위 테스트(`CohereLogicTests`) |
| 오프라인 동작 | **실제** — `sandbox-exec`로 바깥 네트워크를 막고 Cohere만 든 모델 폴더에서 두 모델 모두 동작 |
| 모델 불러오는 중 정지 | **시뮬레이션** (느린 엔진 주입, `SlowStartTests`). 실제 2B 첫 로드 중 정지는 앱에서 누르지 않았습니다 |
| 사람 목소리·실제 마이크·소음, 다른 Mac | **미검증** |

## 5. 재현

```sh
swift run --package-path Packages/LocalKit -c release maju-local-bench samples /tmp/maju-samples          # 합성 표본 (say)
swift run --package-path Packages/LocalKit -c release maju-local-bench install cohere-2.0-nano cohere-2.0   # 제품 설치기
swift build -c release --product maju-translation-bench
B=.build/release/maju-translation-bench
for m in turbo cohere-2.0-nano cohere-2.0; do                      # 모델마다 새 프로세스
  $B local /tmp/maju-samples 2 --model $m --out /tmp/local-$m.json  # 긴 영어 45 s · 한국어 39 s, 2회
  $B short /tmp/maju-samples --model $m --out /tmp/short-$m.json    # 짧은 대화 9개, 자동·고정
done
for m in cohere-2.0-nano cohere-2.0; do $B checks /tmp/maju-samples --model $m; done   # 조용한 입력, 모델 전환
$B report /tmp/local-*.json                                                             # 원문/번역 항목 표
# 네트워크 차단 + Whisper 없는 모델 폴더 (cp -c -p -R 로 Cohere 폴더만 복제) / 빈 모델 폴더
NET='(version 1)(allow default)(deny network-outbound (remote ip))(deny network-outbound (remote tcp))(deny network-outbound (remote udp))'
MAJU_MODELS_DIR=/tmp/cohere-only sandbox-exec -p "$NET" $B short /tmp/maju-samples --model cohere-2.0-nano
MAJU_MODELS_DIR=/tmp/empty-models sandbox-exec -p "$NET" $B checks /tmp/maju-samples --model cohere-2.0
# 짧은 응답의 자동 판정·재확인 근거 (WAV: 16 kHz 모노, say --data-format=LEF32@16000)
swift run --package-path Packages/LocalKit -c release maju-local-bench recheck cohere-2.0-nano <폴더> ko-ne-yuna en-yes-samantha …
# 테스트
scripts/test.sh                                         # 코어·화면·통합 (실제 엔진 제외)
MAJU_REAL_LOCAL=1 scripts/test.sh                       # + 실제 Whisper·Cohere + Apple 번역
(cd Packages/LocalKit && swift test)                     # 설치기·재확인·스트리밍 + 설치된 실제 Whisper/Cohere
```

`maju-translation-bench`는 `--model` 없이 실행하면 이전과 같이 Whisper turbo로 잽니다(docs/PROGRESSIVE.md의 명령 그대로).
