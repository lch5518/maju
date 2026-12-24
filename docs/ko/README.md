<div align="center">

<img src="../../Artwork/AppIcon.png" alt="마주 앱 아이콘" width="112" height="112">

# 마주 (Maju)

**macOS 네이티브 다국어 실시간 대면 통역 앱.**<br>
온디바이스 Whisper · Cohere 음성 인식 + Apple 번역, 항상 위 Liquid Glass 자막 창, 선택형 Gemini Live.

<p>
  <a href="https://github.com/lch5518/maju/releases/tag/v0.1.2"><img alt="Version" src="https://img.shields.io/badge/version-v0.1.2-4A1033?style=flat-square"></a>
  <img alt="Platform" src="https://img.shields.io/badge/macOS-26.0%2B-1D1D1F?style=flat-square&logo=apple&logoColor=white">
  <img alt="Arch" src="https://img.shields.io/badge/Apple_Silicon-arm64-537F18?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6.2%2B-F05138?style=flat-square&logo=swift&logoColor=white">
  <img alt="Notarized" src="https://img.shields.io/badge/Apple-Notarized-007AFF?style=flat-square&logo=apple&logoColor=white">
  <a href="../../LICENSE"><img alt="License" src="https://img.shields.io/badge/license-Apache--2.0-blue?style=flat-square"></a>
</p>

<p>
  <a href="https://github.com/lch5518/maju/releases/download/v0.1.2/Maju-0.1.2-arm64.dmg">
    <img alt="Maju v0.1.2 macOS 다운로드 (.dmg)" src="https://img.shields.io/badge/Download_Maju_v0.1.2-%28.dmg%29-1D1D1F?style=for-the-badge&logo=apple&logoColor=white">
  </a>
</p>

<p>
  <a href="../../README.md">English</a> ·
  <strong>한국어</strong> ·
  <a href="https://github.com/lch5518/maju/releases/tag/v0.1.2">릴리스 노트</a> ·
  <a href="GUIDE.md">상세 가이드</a> ·
  <a href="../../SECURITY.md">보안 정책</a>
</p>

</div>

---

<p align="center">
  <img src="../ui/main-light.png" alt="Maju 메인 통역 창 (영어-한국어 실시간 통역)" width="820">
</p>

<p align="center">
  <img src="../ui/overlay-clear-light.png" alt="밝은 문서·색·어두운 배경 위의 항상 위 Liquid Glass 자막 창" width="820">
</p>

<table>
  <tr>
    <td align="center" width="33%"><img src="../ui/menu-light.png" alt="메뉴 막대 팝오버"><br><sub><b>메뉴 막대 팝업</b> (좌·우클릭)</sub></td>
    <td align="center" width="33%"><img src="../ui/settings-light.png" alt="일반 설정 및 언어 전환"><br><sub><b>설정 · 한/영 실시간 전환</b></sub></td>
    <td align="center" width="33%"><img src="../ui/settings-light-models.png" alt="로컬 모델 관리자"><br><sub><b>로컬 모델 관리</b></sub></td>
  </tr>
</table>

<sub>모든 스크린샷은 합성 자막을 사용하는 격리 <code>--ui-demo</code> 빌드에서 촬영했습니다.</sub>

---

## 핵심 특징

- **기본 100% 오프라인** — 로컬 음성 인식(`whisper.cpp` Metal / Cohere Core ML)과 Apple 번역이 Mac 안에서만 돌아가며, API 키도 외부 전송도 필요 없습니다.
- **25개 언어 양방향 통역** — 툴바 드롭다운에서 `A ↔ B` 조합을 자유롭게 선택합니다(Whisper·Gemini Live 25개, Cohere Transcribe 2.0 13개). `⌘1` / `⌘2` / `⌘3`으로 자동·고정 방향을 즉시 바꿉니다.
- **항상 위 Liquid Glass 자막 창** — 상단 이전 번역 고정 줄, 배경 투명도 조절(30–95%), 위치·크기 자동 기억을 지원합니다.
- **추가 권한 없는 전역 단축키** — 다른 앱을 쓰는 중에도 `⌃⇧↩` 한 번으로 포커스를 빼앗지 않고 통역을 시작/정지합니다(Carbon 독점 등록, 접근성·입력 모니터링 권한 불필요).
- **대화형 자동 턴 분할** — 말이 빠르거나 여러 사람이 이어 말할 때 5.5초 이후 360 ms 짧은 쉼표나 길이 기준(문장 끝 약 110자 / 강제 약 170자)에서 자동으로 줄을 나누고, 언어가 바뀌면 즉시 새 자막 줄로 전환합니다.
- **선택형 클라우드 & 이름 사전 교정** — 필요하면 Gemini 4 Live로 전환하거나, 음성은 Mac에 둔 채 사전에 등록한 단어가 든 한 문장(최대 160자)만 Gemini Decision 1으로 교정해 로컬에서 다시 번역합니다.

---

## 지원 환경

| 항목 | 지원 범위 | 비고 |
|---|---|---|
| **하드웨어** | Apple Silicon (M 시리즈) | M6 MacBook Pro에서 개발·벤치마크 |
| **운영체제** | macOS **26.0+** | Apple 번역 전략 API 사용을 위해 **26.4+** 권장 (macOS 27.2.1 검증) |
| **배포 형식** | Developer ID 서명 · Apple 공증 `.dmg` | Gatekeeper 경고 없이 실행 (`arm64`, Hardened Runtime) |
| **소스 빌드** | Swift **6.2+** · macOS 26.4+ SDK | Command Line Tools만으로 빌드 가능 (Swift 6.4.2 검증) |
| **앱 표시 언어** | English · 한국어 | macOS 언어 자동 따름 · 설정에서 재시작 없이 즉시 전환 |
| **네트워크** | 선택 | 최초 모델·언어 팩 내려받기와 선택형 Gemini 기능에만 사용 |
| **미지원** | Intel Mac · Windows · iOS/iPadOS | Metal·Core ML·AppKit·Apple 번역 기반 ([아키텍처](GUIDE.md#9-구조)) |

<details>
<summary><b>지원 통역 언어 목록 (Whisper · Gemini Live 25개 / Cohere 13개)</b></summary>

<br>

- **Whisper (`turbo` / `q5`) · Gemini Live — 25개 언어:**  
  `en` `ko` `ja` `zh` `es` `fr` `de` `it` `pt` `nl` `pl` `ar` `vi` `ru` `hi` `id` `th` `tr` `uk` `da` `fi` `he` `ms` `no` `sv`
- **Cohere Transcribe 2.0 (`Nano` / `2B`) — 13개 언어:**  
  `en` `ko` `ja` `zh` `es` `fr` `de` `it` `pt` `nl` `pl` `ar` `vi` *(그리스어 `el`은 Apple 번역 미지원으로 제외)*

> 실제 음성 스트리밍 종단 간 검증은 **영어↔한국어**에서 완료했습니다. 나머지 언어 쌍은 macOS `LanguageAvailability`, `whisper_lang_id`, FluidAudio `CohereAsrConfig.Language`, 단위 테스트로 검증했으며 [다국어 피드백 이슈 양식](../../.github/ISSUE_TEMPLATE/language_feedback.yml)으로 실사용 제보를 받고 있습니다.

</details>

---

## 로컬 모델 및 성능 비교

모델은 **설정 › 로컬 모델**에서 HTTPS 고정 리비전 + 스트리밍 SHA-256 검증 + HTTP `Range` 이어받기로 내려받습니다. 통역 중에 다른 모델을 고르면 이전 모델을 자동으로 정지·해제한 뒤 새 모델로 재시작합니다.

### 모델 구성

| 모델 | 저장 ID | 런타임 | 용량 / 매개변수 | 언어 | 추천 용도 |
|---|---|---|---|---|---|
| **Whisper large-v3-turbo** ⭐ | `turbo` | `whisper.cpp` · Metal GPU | **1.62 GB** · 809M (F16) | **25개** | **기본값** — 정확도·한국어 수량 균형 |
| **Whisper large-v3-turbo q5** | `q5` | `whisper.cpp` · Metal GPU | **574 MB** · 809M (`q5_0`) | **25개** | 25개 언어 유지 + 디스크/RAM 약 1 GB 절약 |
| **Cohere Transcribe 2.0 Nano** | `cohere-2.0-nano` | FluidAudio · Core ML (NE) | **530 MB** · 450M (INT8/FP16) | 13개 | 가장 빠른 반응·가벼운 실시간 자막 |
| **Cohere Transcribe 2.0 (2B)** | `cohere-2.0` | FluidAudio · Core ML (NE) | **4.26 GB** · 2B (FP16) | 13개 | 긴 한국어 발화 최저 글자 오류율(CER) |

### 실측 성능 비교 (Apple M6 · macOS 27.2.1)

`say` 합성 음성을 100 ms 실시간 조각으로 제품 세션 + Apple 번역(`.highFidelity`)에 통과시켜 측정했습니다.

#### 긴 발화 (영어 45 s · 한국어 39 s, 자동 방향, 2회)

| 지표 | Whisper `turbo` (기본) | Cohere `Nano` | Cohere `2B` |
|---|---|---|---|
| **첫 원문 표시** | 1.12–1.24 s | **0.56–0.59 s** | 1.19–1.56 s |
| **번역 갱신 간격 중앙값** | 0.59–0.66 s | **0.52–0.53 s** | 0.97–1.43 s |
| **발화 끝 → 전체 최종 번역** | 2.93–3.48 s | **2.36–2.97 s** | 3.54–4.56 s |
| **원문 오류율** (EN WER / KO CER) | 0.097–0.110 / 0.074 | **0.076** / 0.079 | **0.076** / **0.060** |
| **프로세스 최대 메모리**\* | 1.99 GB | **0.10 GB**\* | 0.26 GB\* |
| **재실행(웜) 로드** | 0.53–1.57 s | **~0.2 s** | ~0.2 s (+첫 디코드 3–9 s) |
| **한국어 `"쉰"` (50) 인식** | ✅ `"50개만"` | ❌ `"10개만"` | ❌ `"10개만"` |

#### 짧은 대화 9개 (웜 중앙값, 자동 / 고정 방향)

| 지표 | Whisper `turbo` | Whisper `q5` | Cohere `Nano` | Cohere `2B` |
|---|---|---|---|---|
| **첫 원문** (자동 / 고정) | 1.10 / 0.81 s | 1.19 / 0.83 s† | 1.08 / **0.58 s** | 1.20 / 1.14 s |
| **발화 끝 → 최종 번역** (자동 / 고정) | 1.51 / 1.49 s | 1.61 / 1.53 s† | **1.27 / 1.27 s** | 1.78 / 1.80 s |
| **단독 `"네."` / `"Yes."`** | ✅ 통과 | ✅ 통과 | ✅ 통과 (자동 재확인) | ✅ 통과 (자동 재확인) |
| **오프라인 5 s `"쉰 개만"` (50)** | ✅ 정확 | ❌ `"5개만"` (4/4회) | ❌ `"쉬운 개만"` | ⚠️ `"쉰 개만"` → *"Only six"*‡ |

<sub>
\* Core ML Neural Engine 메모리는 프로세스 <code>phys_footprint</code>에 모두 잡히지 않을 수 있습니다.<br>
† Whisper <code>q5</code> 수치는 <a href="LOCAL.md">LOCAL.md</a> §7B 실행 B 기준입니다(같은 9개 표본에서 <code>turbo</code> 실행 B는 첫 중간 1.14 / 0.83 s, 발화 끝 → 번역 1.71 / 1.58 s).<br>
‡ Apple 번역 자체가 한글 <code>"쉰 개만"</code>을 <i>"Only six"</i>로 오역하며, 숫자 <code>"50개"</code>는 <i>"Only 50"</i>으로 정상 번역합니다.<br>
회차별 원자료·콜드 로드 시간·재현 명령: <a href="LOCAL.md">LOCAL.md</a> · <a href="COHERE.md">COHERE.md</a>.
</sub>

---

## 네 가지 네트워크 범위

Live → 로컬 전환, 정지, 교정 끄기, 키 삭제는 **첫 `await` 전에 동기적으로 `NetworkGate`를 닫아** 진행 중인 요청을 즉시 취소합니다.

| | 범위 | 이 Mac 밖으로 나가는 것 | API 키 |
|---|---|---|---|
| ① | **완전 로컬** | 없음 — 음성과 텍스트 모두 이 Mac에서 처리 | 불필요 |
| ② | **로컬 + Gemini 교정** | 음성은 로컬 유지 · 사전 후보가 든 **현재 한 문장(≤ 160자)만** 전송 | 필요 |
| ③ | **Gemini Live** | 16 kHz 모노 PCM 오디오 스트림 (100 ms 단위) | 필요 |
| ④ | **Gemini Live + 교정** | ③ + ②의 교정용 텍스트 | 필요 |

자막은 메모리에만 보관(최근 200줄)하며 오디오·대화 기록·로그를 디스크에 저장하지 않습니다.

---

## 사용 기술

| 영역 | 기술 / 라이브러리 | 역할 |
|---|---|---|
| **언어 · UI** | Swift 6.2 · SwiftUI · AppKit | macOS 26+ 네이티브 UI, Liquid Glass 자막 창, 메뉴 막대 팝업, 한/영 실시간 전환 |
| **로컬 음성 인식 (Metal)** | [`whisper.cpp`](https://github.com/ggml-org/whisper.cpp) `v1.9.5` (`b5454`) | 공식 XCFramework(SHA-256 고정), 내장 Metal 셰이더 |
| **로컬 음성 인식 (Core ML)** | [`FluidAudio`](https://github.com/FluidInference/FluidAudio) `0.18.6` (정확 고정) | Neural Engine용 `CoherePipeline` (`traits: []` — ASR만 포함) |
| **로컬 번역** | Apple Translation (`Translation.framework`) | 오프라인 양방향 `.highFidelity` 번역 및 진행형 미리보기 |
| **오디오 · 언어 판정** | `AVAudioEngine` · CoreAudio · `NaturalLanguage` | 16 kHz 모노 100 ms 캡처, 장치 전환, 같은 문자 언어 쌍 판별 |
| **전역 단축키** | Carbon `RegisterEventHotKey` | 독점 시스템 단축키(`⌃⇧↩`), 추가 macOS 권한 불필요 |
| **클라우드 (선택)** | Gemini 4 Live (WebSocket) · Gemini Decision 1 (REST) | 실시간 음성 통역 및 고유명사 교정(`x-goog-api-key` 헤더 전송) |
| **보안 · 패키징** | macOS Keychain · `codesign` · `notarytool` | Hardened Runtime, 라이브러리 검증 활성, Apple 공증·Staple `.dmg` |

---

## 빠른 시작

### 방법 1 — 공증된 DMG 내려받기 (권장)

1. **[`Maju-0.1.2-arm64.dmg`](https://github.com/lch5518/maju/releases/download/v0.1.2/Maju-0.1.2-arm64.dmg)** 내려받기 *(~8 MB · Apple 공증 완료)*
2. DMG를 열고 **Maju**를 **응용 프로그램(Applications)**으로 끌어다 놓습니다.
3. 첫 실행 후 **설정 › 로컬 모델**에서 인식 모델을, **설정 › 언어 팩**에서 번역 언어 팩을 받습니다.
4. 이후 새 버전은 **Maju › 업데이트 확인…** 또는 상단 배너에서 클릭 한 번으로 자동 업데이트할 수 있습니다(설치 전 SHA-256 · Apple Developer ID 서명 검증).

<sub>무결성 확인(선택): <code>shasum -a 256 -c Maju-0.1.2-arm64.dmg.sha256</code></sub>

### 방법 2 — 소스에서 직접 빌드

```sh
git clone https://github.com/lch5518/maju.git
cd maju
scripts/package.sh
open dist/Maju.app
```

<details>
<summary><b>단축키</b></summary>

<br>

| 단축키 | 동작 |
|---|---|
| `⌃⇧↩` | **다른 앱에서** 통역 시작 / 정지 (전역, 설정 › 단축키에서 변경 가능) |
| `⌘↩` | 통역 시작 / 정지 (앱 내) |
| `⌘1` / `⌘2` / `⌘3` | 자동 감지 / `A → B` / `B → A` |
| `⌃⇧K` | **다른 앱에서** 항상 위 자막 창 열기 / 닫기 (전역, 설정 › 단축키에서 변경 가능) |
| `⌘+` / `⌘−` / `⌘0` | 메인 창 글자 크기 (`⌘0` 초기화) |
| `⌥⌘+` / `⌥⌘−` | 자막 창 글자 크기 |
| `⌘↓` | 최신 자막으로 이동 |
| `⇧⌘⌫` | 자막 지우기 (메모리만) |

</details>

<details>
<summary><b>개발 실행 · 데모 모드 · 테스트</b></summary>

<br>

```sh
swift run Maju                                              # 번들 없이 개발 실행
dist/Maju.app/Contents/MacOS/Maju --self-check              # 언어 팩·모델·마이크·키체인 점검
scripts/ui-demo.sh --demo-lang=ko --demo-appearance=light   # 격리 UI 데모 (마이크·네트워크 없음)
scripts/test.sh                                             # 루트 테스트 (280개)
(cd Packages/LocalKit && swift test)                        # LocalKit (69개)
(cd Packages/GeminiBridge && swift test)                    # GeminiBridge (66개)
```

공증 배포용 DMG는 `MAJU_SIGN_IDENTITY="…" MAJU_NOTARY_PROFILE="…" scripts/dmg.sh`로 생성합니다.

</details>

---

## 구조

```text
Mic ─▶ MajuCapture (16 kHz mono, 100 ms) ─▶ 단일 펌프 ─▶ 활성 엔진 (LocalKit | GeminiBridge)
                                                                       │
CaptionStore (메모리 전용, 버전 관리) ◀─ InterpreterSession (@MainActor) ◀┘
  ├─▶ TranslationScheduler  (진행형 미리보기 · 최종 전체 번역 · Live 2초 미리보기)
  └─▶ CorrectionCoordinator (사전 매칭 · ≤160자 문장 · 로컬 재번역 · 원자 적용)
```

---

## 문서

| 문서 | 내용 |
|---|---|
| **[상세 가이드](GUIDE.md)** · [English](../GUIDE.md) | 상세 사용법, 전역 단축키 규칙, 자막 동작, 패키징 및 전체 검증 매트릭스 |
| **[로컬 엔진 (Whisper)](LOCAL.md)** · [English](../LOCAL.md) | 고정 리비전, SHA-256, 스트리밍 VAD, `turbo` vs `q5` 벤치마크 |
| **[Cohere Transcribe 2.0](COHERE.md)** · [English](../COHERE.md) | Core ML 구성, 13개 언어 분기, 재확인 로직, 3개 모델 비교 |
| **[진행형 번역](PROGRESSIVE.md)** · [English](../PROGRESSIVE.md) | 절 확정·무효화 규칙, Live 2초 미리보기 마감 |
| **[Gemini Live · Decision](GEMINI.md)** · [실서비스 QA](GEMINI-LIVE-QA.md) | 프로토콜 설계 및 실서비스 QA 리포트 |
| **[UI 검수](UI-REVIEW.md)** · [English](../UI-REVIEW.md) | macOS 27 Liquid Glass 설계 근거, 대비 계산, 데모 캡처 |
| **[SECURITY.md](../../SECURITY.md)** | 취약점 비공개 제보 절차, 키체인·헤더 설계, 서명 정책 |
| **[THIRD-PARTY-NOTICES.md](../../THIRD-PARTY-NOTICES.md)** | 내장 라이브러리, 아이콘 출처, 내려받는 모델 라이선스 |

> **검증 범위 안내**: 전체 **407개 테스트**가 통과했고 **Developer ID 서명·Apple 공증**은 실제 환경에서 완료했습니다. 종단 간 실시간 음성 스트리밍은 합성 음성 기반 **영어↔한국어**(+ Google Gemini 실서비스 1회)에서 검증했으며, 실제 사람 목소리/마이크·타 언어 쌍 실음성·Intel/Windows는 미검증입니다. 전체 표는 [상세 가이드](GUIDE.md#검증-상태-실제--시뮬레이션--미검증)에서 확인할 수 있습니다.

---

## 라이선스

[Apache License 2.0](../../LICENSE)으로 배포합니다. 제3자 고지 및 모델 라이선스는 [THIRD-PARTY-NOTICES.md](../../THIRD-PARTY-NOTICES.md)와 [`licenses/`](../../licenses/)를 참고하세요.
