# Third-Party Components and Model Notices

Sources and licenses for the code and icon bundled into the Maju macOS app, as well as the speech-recognition models users download separately in Settings.
`scripts/package.sh` copies this file and the full license texts in `licenses/` into `Maju.app/Contents/Resources/`.

## Code Bundled in the App

| Component | Version | License | Full Text |
|---|---|---|---|
| whisper.cpp (`whisper.framework`, Metal) | Official XCFramework `b5454` (SHA-256 pinned) | MIT, © The ggml authors | [licenses/whisper.cpp-LICENSE.txt](licenses/whisper.cpp-LICENSE.txt) |
| FluidAudio (`CoherePipeline`, Core ML ASR) | Exact pin `0.18.6` (commit `c95fd7a2`), all package traits disabled | Apache License 2.0, © FluidInference | [licenses/FluidAudio-LICENSE.txt](licenses/FluidAudio-LICENSE.txt) |
| fastcluster (C++ dependency compiled by FluidAudio) | Version bundled in FluidAudio `0.18.6` | BSD 2-Clause, © 2011 Daniel Müllner, © Google Inc. | [licenses/fastcluster-LICENSE.txt](licenses/fastcluster-LICENSE.txt) |

FluidAudio is built with NeMo text processing (Rust binaries), TTS, and speaker diarization traits disabled (`traits: []`). Maju does not use FluidAudio's model downloader.

## App Icon

Maju's two facing speech bubbles are composed from Phosphor Icons' `chat-teardrop-fill` glyph.
© 2023 Phosphor Icons. [Source Glyph](https://github.com/phosphor-icons/core/blob/2b75f3ad12b420c9504ef05df8d2564a28f8500e/assets/fill/chat-teardrop-fill.svg) · [MIT License](licenses/Phosphor-Icons-LICENSE.txt)

## Models Downloaded by the User (Not Bundled in the App)

| Model | Source (Pinned Revision) | License |
|---|---|---|
| Whisper large-v3-turbo (GGML F16, q5_0) | `huggingface.co/ggerganov/whisper.cpp` @ `5359861c` | MIT (OpenAI Whisper weights, whisper.cpp conversion) |
| Cohere Transcribe 2.0 Nano (Core ML, INT8 encoder + FP16 decoder) | `huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml` @ `574e8aac`, `q8/` | Apache License 2.0 (upstream `CohereLabs/cohere-transcribe-2.0-nano`, Core ML conversion by FluidInference) |
| Cohere Transcribe 2.0 (2B, Core ML FP16) | `huggingface.co/FluidInference/cohere-transcribe-2.0-coreml` @ `7768a33b`, `f16/` | Apache License 2.0 (upstream `CohereLabs/cohere-transcribe-2.0`, Core ML conversion by FluidInference) |

Model files are installed under `~/Library/Application Support/Maju/Models`, and every file is verified against its pinned byte size and SHA-256 digest (`Packages/LocalKit/Sources/LocalKit/LocalModels.swift`).
