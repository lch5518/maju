# 제3자 구성 요소와 모델 고지

마루(Maru) 앱 번들에 들어가는 코드와 아이콘, 사용자가 설정에서 내려받는 음성 인식 모델의 출처·라이선스입니다.
`scripts/package.sh` 가 이 파일과 `licenses/` 의 원문을 `Maru.app/Contents/Resources/` 에 함께 넣습니다.

## 앱에 포함되는 코드

| 구성 요소 | 판 | 라이선스 | 원문 |
|---|---|---|---|
| whisper.cpp (`whisper.framework`, Metal) | 공식 XCFramework `b5454` (SHA-256 고정) | MIT, © The ggml authors | [licenses/whisper.cpp-LICENSE.txt](licenses/whisper.cpp-LICENSE.txt) |
| FluidAudio (`CoherePipeline`, Core ML 음성 인식) | 0.18.6 정확히 고정 (커밋 c95fd7a2), 패키지 특성(trait) 모두 끔 | Apache License 2.0, © FluidInference | [licenses/FluidAudio-LICENSE.txt](licenses/FluidAudio-LICENSE.txt) |
| fastcluster (FluidAudio 가 함께 컴파일하는 C++ 코드) | FluidAudio 0.18.6 에 포함된 판 | BSD 2-Clause, © 2011 Daniel Müllner, © Google Inc. | [licenses/fastcluster-LICENSE.txt](licenses/fastcluster-LICENSE.txt) |

FluidAudio 는 NeMo 텍스트 처리(Rust 바이너리)·TTS·화자 분리 특성을 끈 채로 빌드합니다(`traits: []`). 마루는 FluidAudio 의
모델 다운로더를 쓰지 않습니다.

## 앱 아이콘

‘마주’의 두 말풍선은 Phosphor Icons의 `chat-teardrop-fill`을 서로 마주 보게 배치한 것입니다.
© 2023 Phosphor Icons. [원본 심볼](https://github.com/phosphor-icons/core/blob/2b75f3ad12b420c9504ef05df8d2564a28f8500e/assets/fill/chat-teardrop-fill.svg) · [MIT 라이선스](licenses/Phosphor-Icons-LICENSE.txt)

## 사용자가 내려받는 모델 (앱에 포함하지 않음)

| 모델 | 받는 곳 (고정 리비전) | 라이선스 |
|---|---|---|
| Whisper large-v3-turbo (GGML F16, q5_0) | huggingface.co/ggerganov/whisper.cpp @ 5359861c | MIT (OpenAI Whisper 가중치, whisper.cpp 변환) |
| Cohere Transcribe 2.0 Nano (Core ML, INT8 인코더 + FP16 디코더) | huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml @ 574e8aac, `q8/` | Apache License 2.0 (원본 CohereLabs/cohere-transcribe-2.0-nano, Core ML 변환 FluidInference) |
| Cohere Transcribe 2.0 (2B, Core ML FP16) | huggingface.co/FluidInference/cohere-transcribe-2.0-coreml @ 7768a33b, `f16/` | Apache License 2.0 (원본 CohereLabs/cohere-transcribe-2.0, Core ML 변환 FluidInference) |

모델 파일은 `~/Library/Application Support/Maru/Models` 에 설치되며, 파일마다 고정된 크기와 SHA-256 을 확인합니다
(Packages/LocalKit/Sources/LocalKit/LocalModels.swift).
