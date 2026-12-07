# 화면 검토 (UI-REVIEW)

macOS 27 디자인 체계(Apple macOS 27 UI Kit, HIG, Liquid Glass)에 맞춰 마루의 네 화면(메인 창, 항상 위 자막 창, 메뉴 막대 창, 설정)을 하나의 컴포넌트 어휘로 다시 만들었습니다.
이 문서에는 바꾼 이유와 설계, 실제로 확인한 것과 확인하지 못한 것을 적습니다.

- 기준: `587a729`(이전 화면) → `4716f1f` `8c42b97` `dadd36b` `2b5e3ef` `331757d`, 그 뒤 `5e18414` 에서 자막 창을 맑은 유리로 바꾼 커밋(§3.3, §3.7)
- 환경: macOS 27.2, Swift 6.4.2(Command Line Tools), SDK 27.2, Retina 화면이라 스크린샷 2px = 1pt
- 범위: `Sources/Maru`(SwiftUI 앱), `Tests/MaruUITests`, `scripts/`. MaruCore·MaruCapture·MaruEngines·LocalKit·GeminiBridge 는 바꾸지 않았습니다.
- 스크린샷은 모두 격리 데모(`--ui-demo`)의 실제 창입니다. 합성 대본만 쓰고 실제 오디오와 사용자 설정은 쓰지 않습니다.

## 1. 무엇이 문제였고 무엇을 바꿨나

| 이전 화면(`587a729`)의 문제 | 바꾼 것 |
|---|---|
| OS 제목 막대 아래에 직접 그린 조작 줄과 범위 카드 두 줄 | 시스템 **창 툴바** 하나. 항목은 macOS 27 Liquid Glass 로 시스템이 그립니다 |
| 청록 큰 버튼 · 작은 회색 버튼 · 검은 방향 칸이 서로 다른 모양 | 시작/정지는 `.glassProminent`(시스템 강조색, 통역 중에는 시스템 빨강), 방향은 시스템 세그먼트, 나머지는 툴바 유리 버튼 |
| 범위 카드(색 테두리) · 설정의 라디오 · 설정의 네 범위 타일이 서로 다른 모양 | 개인정보 **한 문장**(아래 막대), 설정은 macOS 27 그룹 폼(이름 왼쪽 · 컨트롤 오른쪽), 네 범위 비교는 같은 줄 모양 목록 |
| ①②③④ 번호가 이름·문구·주석에 겹쳐 나옴 | 화면에서 번호를 없애고 범위 이름만 씁니다(문서의 표에는 번호를 남김) |
| 모든 자막이 같은 굵기의 큰 글자, 언어마다 파랑/초록 막대와 글자 | 말한 쪽("영어"/"한국어")을 왼쪽 여백 열에 두고 같은 쪽이 이어 말한 자막을 묶음. 번역 medium, 원문 보조색 regular. 색 막대·구분선 없음 |
| 자막 창이 어두운 판과 자체 버튼으로 다른 화면처럼 보임 | 메인 창과 같은 조작·자막 글꼴. 창 전체가 **맑은 Liquid Glass 한 장**이라 바탕 화면이 비쳐 보이고, 흐림 층·불투명 밝은 글자·글자 테로 대비를 지킴(처음에는 불투명한 읽는 면이었음, §3.3) |
| 색을 직접 정한 hex 토큰 | 시스템 의미 색(라벨, 텍스트 바탕, 강조색, 링크색, 시스템 빨강·주황). 직접 정한 값은 보조 글자 하나 |

장식 문구, 배지, 가짜 컨트롤은 넣지 않았습니다. 데모·표본 표시는 그 경우에만 보입니다.

## 2. 하나의 컴포넌트 어휘

같은 선택은 어디서나 같은 이름, 같은 종류의 컨트롤입니다.

| 선택 | 컨트롤 | 메인 창 | 메뉴 막대 창 | 자막 창 | 설정 | 메뉴 막대 "통역" 메뉴 |
|---|---|---|---|---|---|---|
| 통역 시작 / 통역 정지 | 강조 버튼 (`mic.fill` / `stop.fill`) | 툴바 왼쪽 | 맨 위 전체 폭 | 조작 줄 오른쪽 | — | ⌘↩ |
| 방향: 자동 감지 · 영어 → 한국어 · 한국어 → 영어 | 세그먼트 | 툴바 가운데(좁으면 자동 · 영 → 한 · 한 → 영) | 전체 폭 | 상태 문구 | 일반 › 통역 | ⌘1 / ⌘2 / ⌘3 |
| 처리 엔진: 로컬 (이 Mac) · Gemini Live | 팝업 메뉴 | 툴바 "통역 옵션" 메뉴 | 줄 | 범위 이름 | 일반 › 통역 | 항목 (단축키 없음) |
| Gemini 교정 | 스위치 (메뉴 안에서는 체크) | "통역 옵션" | 줄 | 범위 이름 | 일반 › 통역 | 항목 |
| 마이크 | 팝업 메뉴 | "통역 옵션" › 마이크, 아래 막대에 현재 장치 | 줄 | — | 일반 › 입력 | — |
| 네트워크 범위 | 한 문장 `이름: 정확한 문구` | 아래 막대 + ⓘ 비교 | 그룹 아래 | 상태 문구(전체 문장은 도움말·VoiceOver) | 일반 › 통역, 개인정보 | — |
| 자막 창 | 토글 (`pip`) | 툴바 | "자막 창 보기/닫기" | — | — | ⇧⌘K |

공용 구현은 `Sources/Maru/ControlsViews.swift`(`StartStopButton`, `DirectionPicker`, `EnginePicker`, `CorrectionToggle`, `MicrophonePicker`, `InterpreterOptionsMenu`, `ScopeStatement`, `ScopeRow`, `OverlayToggle`)에 있습니다. 놓이는 곳에 따라 크기만 다릅니다.

## 3. 화면별 설계

### 3.1 메인 창
```
●●●  [● 통역 시작]  마루 통역        [ 자동 감지 | 영어 → 한국어 | 한국어 → 영어 ]        [⧉] [☰⌄]
                    대기
 ──────────────────────────────── (내용이 툴바 아래로 지나감) ────────────────────────────────
 영어     좋은 아침입니다. 오늘 와 주셔서 감사합니다.
          Good morning. Thanks for coming in today.

 한국어   I set up a new Kubernetes cluster yesterday.
          어제 Kubernetes 클러스터를 새로 올렸어요.  ✓ 교정 1건
 ────────────────────────────────────────────────────────────────────────────────────────
 [🔒] 완전 로컬: 음성과 텍스트 모두 이 Mac에서 처리 · 아무것도 전송하지 않음 ⓘ        🎙 MacBook Pro 마이크 ▂▃
```
- **툴바**(`MainToolbar`): 시작/정지는 공용 유리 바탕과 겹치지 않게 따로 둡니다(`sharedBackgroundVisibility(.hidden)`). 제목 옆 부제목에 상태("대기", "통역 중 · 엔진 상태")가 나옵니다.
- **최소 폭 520pt**: 창 제목을 숨기고 방향 이름을 줄여 시작/정지와 세 방향이 툴바에 그대로 남습니다. 접근성 이름은 전체 이름 그대로입니다.
- **통역 옵션 메뉴**: 처리 엔진(라디오), Gemini 교정(체크, 키가 없으면 끄고 이유를 한 줄로), 마이크(하위 메뉴), 설정…
- **아래 막대**(`PrivacyBar`, `safeAreaBar`): 지금 무엇이 이 Mac 밖으로 나가는지 한 문장. ② 문구는 그대로("로컬 + Gemini 교정: 음성은 이 Mac에서 처리 · 교정용 텍스트만 Google에 전송"). ⓘ는 네 범위 비교 팝오버입니다. 오른쪽은 듣는 장치와 (통역 중) 입력 레벨입니다. 좁으면 두 줄로 나뉘고 문장은 줄바꿈하며 자르지 않습니다.
- **안내**(`NoticeStack`): 오류, 시작 전 준비(모델·키·언어 팩·마이크 권한), 데모·표본 표시는 있을 때만 툴바 아래에 유리 줄로 뜹니다. 기호만 의미 색(빨강·주황)이고 글은 기본 글자색입니다. 표본 자막이면 "표본 지우기"가 같은 줄에 있습니다.
- 빈 화면은 시스템 빈 화면 구성(`ContentUnavailableView`)으로 할 일과 "대화 내용과 오디오는 저장하지 않습니다."만 보입니다.

### 3.2 자막 한 줄과 대화 차례
- **번역**(주된 글자): 창 너비에 따라 22–40pt × 배율, medium. **원문**: 번역의 0.52배(13pt 이상), 보조색. 이 순서는 Translate·Meta AI 레퍼런스처럼 두 언어를 한 덩어리로 묶고 번역을 더 강하게 둡니다.
- **말한 쪽**: 넓은 창은 왼쪽 64pt 열, 좁은 창은 번역 위. 말하는 쪽이 바뀔 때만 보이고 간격이 넓어집니다(번역 크기 × 1.05). 같은 쪽이 이어 말하면 가깝게 묶습니다(× 0.42). 말풍선이나 가짜 아바타는 쓰지 않았습니다. 화자 구분은 하지 않으므로 "말한 언어"만 표시합니다.
- **인식 중**: 번역이 보조색이 되고 원문 끝에 링크색 "인식 중…"이 붙습니다. 글자 크기와 자리는 최종이 되어도 그대로라 줄이 튀지 않습니다.
- **번역 중**: 같은 크기로 "번역 중…" 자리 표시. **번역 실패**: 빨간 경고 기호와 "번역하지 못했습니다 (…)". 앞서 받은 중간 번역을 최종처럼 보이지 않습니다.
- **교정**: 바뀐 단어는 링크색 밑줄(누르면 교정 전/후 팝오버), 원문 뒤 "교정 N건" 버튼은 키보드·VoiceOver 로도 같은 팝오버를 엽니다. 확인 중에는 "교정 확인 중"과 작은 진행 표시.
- 읽기 폭은 1000pt 로 제한하고 가운데 둡니다(Grain 레퍼런스의 읽기 폭과 여백). 아래 막대와 안내도 같은 열에 맞춥니다.
- 오른쪽 클릭: 번역 복사, 원문 복사. 위로 올려 읽으면 끌어내리지 않고 유리 버튼 **최신 자막으로**(⌘↓)를 띄웁니다(`ScrollFollow` 규칙은 그대로).

### 3.3 항상 위 자막 창
```
╭───────────────────────────────────────────────────────────────╮  ← 창 전체가 맑은 유리(Glass.clear) 한 장
│ ● 통역 중 (데모) · 자동 감지 · 완전 로컬        가 가 ⧉ [■ 통역 정지] │     바탕 화면이 판 전체로 비쳐 보임
│                                                               │
│ 좋은 아침입니다. 오늘 와 주셔서 감사합니다.        (이전 자막, 90% 흰색) │
│ I uploaded a new Cubernetis cluster yesterday.   (최신, 흰색)  │
│ 한국어  어제 쿠버네티스 클러스터를 새로 올렸어요.                      │
╰───────────────────────────────────────────────────────────────╯
```
- **창 전체가 맑은 Liquid Glass 한 장**(`Glass.clear`, `CaptionGlassSheet`)입니다. 창은 투명(`.windowStyle(.plain)`)하고, 판이 창 끝까지 덮어 바탕 화면이 판 전체로 비칩니다. 이전의 불투명한 읽는 면([before-clear-overlay](ui/before-clear-overlay.png))은 없앴습니다.
- 맑은 유리는 Apple 지침대로 **어두운 흐림 층**(검정 48%)을 깔고 그 위 내용을 밝게 씁니다. 맑은 유리는 밝은/어두운 모양에 따라 바뀌지 않으므로 자막 창도 두 모양에서 같습니다([overlay-clear-dark](ui/overlay-clear-dark.png)).
- 글자와 기호는 모두 **불투명한 색**(`CaptionInk.clearGlass`)입니다: 번역·상태 흰색, 원문·이전 자막·인식 중 번역 90% 흰색, 교정 단어·"교정 N건"·"인식 중…" 밝은 파랑, 실패 밝은 빨강. 시스템 라벨색(85% 투명)은 뒤 화면 색이 글자에 섞여 쓰지 않았습니다.
- 글자 둘레에 **얇은 어두운 테**(검정 그림자 두 겹, 반경 1.2·2.5pt, `captionHalo`)를 둡니다. 손쉬운 사용 › 자막의 "가장자리" 스타일과 같은 방식으로, 흰 문서·사진처럼 밝고 복잡한 바탕에서도 획이 바탕과 섞이지 않습니다.
- 조작 줄(상태 · 글자 작게/크게 · 메인 창 · 시작/정지)은 따로 유리 알약을 두지 않고 같은 판 위에 바로 놓습니다(유리 위에 유리를 겹치지 않음). 시작/정지는 이 창이 보통 비활성 창이라 시스템 강조 버튼이면 색이 빠지므로 같은 모양의 **채운 알약**(시스템 강조색/빨강을 18% 어둡게)을 그대로 씁니다.
- **대비 높이기**(`colorSchemeContrast == .increased`): 흐림 층 62%, 보조색 94% 흰색, 판 둘레 1pt 테두리([overlay-clear-contrast](ui/overlay-clear-contrast.png)). **투명도 줄이기**: 유리·흐림 층·글자 테 없이 불투명한 텍스트 바탕, 시스템 글자색, 얇은 테두리([overlay-glass-reduced](ui/overlay-glass-reduced.png)) — 이전 읽는 면과 같은 색입니다.
- 최근 자막 2개, 최신이 아래. 이전 자막은 번역만, 보조색. 넘치면 스크롤하고, 스크롤한 자막은 읽는 영역 안에서 잘려 조작 줄 아래로 넘어가지 않습니다([overlay-clear-large](ui/overlay-clear-large.png)). 교정 팝오버([interact-overlay-correction](ui/interact-overlay-correction.png)), 창 레벨 `.floating`, 처음 위치(화면 위 가운데), 배경 끌기, 최소 460×180, 단축키는 그대로입니다.

### 3.4 메뉴 막대 창
macOS 27 설정 키트와 같은 줄 모양: 시작/정지(전체 폭) → 방향 세그먼트 → 묶인 줄(처리 엔진 · Gemini 교정 · 마이크) → 개인정보 한 문장 → 최근 자막 1개 → 메뉴 항목처럼 보이는 동작(메인 창 열기, 자막 창 보기/닫기 ⇧⌘K, 설정… ⌘,, 마루 종료 ⌘Q). 마우스를 올리면 강조되고 키보드 초점을 받습니다.

### 3.5 설정
- 모든 탭이 `Form(.grouped)`: 이름 왼쪽, 값·컨트롤 오른쪽(키트의 Popup, Toggle, Info Button, Radio 줄). 색 상자, 타일, 번호를 없앴습니다.
- 일반: 통역(방향 세그먼트, 처리 엔진 팝업, Gemini 교정 스위치, 네트워크 범위 줄 + ⓘ), 입력(마이크 팝업, 입력 경로), 자막 글자 크기(눈금 슬라이더, 기본).
- 개인정보: 네 범위를 같은 줄 모양으로 나열하고 현재 범위에 체크. 범위마다 실제로 전송되는 것을 한 줄씩.
- 탭 기호: 일반 `gearshape`, 로컬 모델 `cpu`, 언어 팩 `character.bubble`, Gemini `key`, 이름 사전 `character.book.closed`, 개인정보 `hand.raised`. 데모 안내는 데모일 때만 맨 위 한 줄입니다.

### 3.6 Liquid Glass 적용 범위
| 면 | 유리 | 근거 |
|---|---|---|
| 메인 창 툴바 항목 | 시스템이 그림(NSToolbar) | 직접 그린 바탕을 모두 없애고 표준 툴바로 |
| 메인 창 시작/정지 | `.glassProminent` + 의미 색 | 주된 동작 하나만 강조 |
| 안내 줄, 최신 자막으로 | `.glassEffect` / `.glass` | 스크롤되는 자막 위에 떠 있는 요소 |
| 자막 창 전체(조작 줄 + 읽는 면) | **맑은 유리**(`Glass.clear`) 한 장 + 검정 흐림 층, 조작은 판 위에 바로 | 바탕 화면 위에 떠 있는 창. 사용자가 뒤가 보이길 원함 |
| 메뉴, 팝오버 | 시스템 | — |
| 메인 창 번역을 읽는 면 | **없음**(불투명 텍스트 바탕) | 읽기 대비 유지 |

"투명도 줄이기"(`accessibilityReduceTransparency`)이면 직접 쓴 유리 면은 불투명한 창 바탕과 얇은 테두리로(`GlassSurface`), 자막 창은 불투명한 텍스트 바탕과 시스템 글자색으로(`CaptionGlassSheet`) 바뀝니다. 시스템 툴바·메뉴는 시스템이 처리합니다.

### 3.7 색과 대비
시스템 색을 실제 모양에서 풀어 WCAG 2 상대 휘도로 계산했습니다(`NSAppearance.performAsCurrentDrawingAppearance`). 바탕은 텍스트 바탕(밝은 #FFFFFF, 어두운 #1E1E1E).

| 쌍 | 밝은 | 어두운 | 대비 높이기 (밝은 / 어두운) |
|---|---|---|---|
| 번역(라벨색) | 14.9:1 | 12.2:1 | 14.9 / 12.2 |
| 원문·말한 쪽·상태(보조 글자, 라벨색 62%) | 6.2:1 | 7.1:1 | 13.6 / 11.5 (82%) |
| 참고: 시스템 `secondaryLabelColor` 를 그대로 쓰면 | 3.9:1 | 5.9:1 | — |
| 교정 단어·교정 N건·인식 중…(시스템 링크색) | 5.3:1 | 5.9:1 | 5.3 / 5.9 |
| 참고: 시스템 강조 파랑을 글자에 쓰면 | 4.0:1 | 4.2:1 | — |
| 자막 창 시작/정지 흰 글자(강조색 / 빨강, 18% 어둡게) | 5.6 / 5.1:1 | 5.6 / 4.9:1 | — |

번역 실패 문구는 빨강(밝은 3.6:1)이지만 번역 크기(22pt 이상)라 큰 글자 기준 3:1 을 넘습니다. 언어는 색이 아니라 "영어"/"한국어" 글자와 자리로 구분합니다.
글꼴은 시스템 글꼴(영문 SF Pro, 한글 시스템 대체)이며 내려받거나 번들에 넣지 않습니다.

**자막 창 맑은 유리.** 바탕이 비치므로 가장 나쁜 경우인 **순백 바탕** 위에서 실제 화면을 찍어 픽셀로 쟀습니다(데모 배경의 흰 문서 칸을 순백으로 바꾼 임시 빌드, 저장소에는 넣지 않음. 1배율 화면). "테 없이"는 글자 대 판 바탕, "테 포함"은 글자 대 글자 바로 둘레(1–2px)의 중앙값입니다.

| 글자 (순백 바탕 위) | 기본: 흐림 층 48% (판 바탕 휘도 0.18) | 대비 높이기: 62% (휘도 0.10) |
|---|---|---|
| 번역·상태(흰색) | 테 없이 4.6:1, 테 포함 6.6:1 | 테 없이 7.2:1 |
| 원문·이전 자막(90% / 94% 흰색) | 테 없이 3.4–3.6:1, 테 포함 5.5–7.5:1 | 테 없이 5.5–6.1:1 |
| 인식 중…·교정(밝은 파랑) | 테 포함 5.6:1 | 테 없이 7.0:1 |

어두운 바탕·색 그라데이션 위에서는 판 바탕이 더 어두워 대비가 더 높습니다(데모 배경의 색 칸 휘도 0.04–0.14, 검은 칸 0.03). 흰 글자는 흐림 층 48%만으로 순백 위 4.5:1 을 넘고, 보조색 작은 글자는 테로 4.5:1 을 넘습니다. 테 없이 모든 글자가 4.5:1 이상이어야 하면 대비 높이기에서 그렇게 됩니다. 실패 문구(밝은 빨강)는 번역 크기(21pt 이상)라 큰 글자 기준이고 경고 기호가 함께 붙습니다. 유리를 뺀 흐림 층만의 계산값(순백 위 흰 글자 3.7:1, 대비 높이기 원문 5.4:1)은 `ClearGlassTests` 가 지킵니다.

### 3.8 그대로 둔 것
- 번들 식별자 `app.maru.Maru`, 모델 경로, Keychain 항목, 설정 키(`mode`, `decision`, `direction`, `localModel`, `deviceUID`, `dictionary`, `overlayScale`, `captionScale`)
- 네 독립 선택(방향, 처리 엔진, 교정, 마이크), 범위 축소 펜싱, 키 저장 방식(Return 으로 저장하지 않음)
- 모든 단축키: ⌘↩, ⌘1/2/3, ⇧⌘K, ⇧⌘⌫, ⌘+/⌘−/⌘0, ⌥⌘+/⌥⌘−, ⌘↓
- 최소 배포 대상 macOS 26.0

## 4. 레퍼런스
macOS 앱이라 Apple 자료를 기준으로 삼았고, Mobbin 화면은 정보 배치만 참고했습니다. 제3자 이미지는 저장소에 넣지 않았습니다.

| 자료 | 반영한 것 |
|---|---|
| [Apple Design Resources – macOS](https://developer.apple.com/design/resources/#macos-apps), [macOS 27 UI Kit (Figma)](https://www.figma.com/community/file/1651309434229735362/macos-27) | 조정자가 확인한 키트 미리보기 이미지: 그룹 폼 줄(이름 왼쪽, 값·팝업·스위치·ⓘ 오른쪽) → 설정과 메뉴 막대 창의 줄 모양 |
| [HIG – Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars) | 주된 동작과 자주 쓰는 컨트롤을 창 툴바에, 아이콘은 SF Symbols, 강조색은 의미가 있을 때만 |
| [HIG – Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) | 메뉴 막대 명령·키보드로 모든 기능에 닿기, 설정은 별도 창 |
| [Adopting Liquid Glass](https://developer.apple.com/documentation/TechnologyOverviews/adopting-liquid-glass) | 직접 그린 바탕 제거, 표준 컨트롤 먼저, 떠 있는 요소에만 `glassEffect`, 가까운 유리는 한 컨테이너, 투명도 줄이기 대응 |
| [Mobbin: Translate (iOS)](https://mobbin.com/screens/307c9266-a99c-4f26-9e6d-13096999092b) | 원문과 번역을 한 대화 단위로 묶음 → 자막 한 줄 = 번역 + 원문 한 덩어리. 말풍선 배치는 Mac 읽기 화면에 맞지 않아 쓰지 않음 |
| [Mobbin: Meta AI (iOS)](https://mobbin.com/screens/eb2873d4-983a-4d92-8211-af4da5625271) | 주된 번역을 더 강한 글자로, 원문을 함께 → 번역 medium·크게, 원문 regular·보조색 |
| [Mobbin: Grain (web)](https://mobbin.com/screens/d2cca56d-fc5b-4127-997f-d5cd5aabf2b3) | 녹음 상태와 정지를 위쪽 툴바에만, 기록은 제한된 읽기 폭과 여백, 말한 사람 이름은 작은 머리글 → 툴바의 시작/정지·상태, 1000pt 읽기 폭, 말한 쪽 열 |

Translate 화면과 Grain 기록 화면(같은 앱의 다른 화면)은 이 작업에서 Mobbin 검색으로 직접 확인했습니다. Meta AI 화면은 조정자가 확인한 설명을 따랐습니다.
`build-macos-apps` 의 `swiftui-patterns`·`liquid-glass` 지침(표준 구조 먼저, 의미 있는 색만, 유리 묶음, `.app` 번들로 검수)을 따랐습니다.

## 5. 실제 검증

### 5.1 빌드와 SDK
- SwiftPM(CLT)은 배포 대상 26.0 패키지를 링크할 때 실행 파일의 `LC_BUILD_VERSION` sdk 를 26.0 으로 적습니다. 그러면 macOS 27 에서도 26 SDK 호환 모양으로 그려집니다. `scripts/sdk-link-flags.sh` 가 링크 단계에 `-platform_version macos 26.0 <실제 SDK>` 를 넘기고, `package.sh` 가 결과를 확인합니다.
- `scripts/package.sh` 결과: `xcrun vtool -show-build dist/Maru.app/Contents/MacOS/Maru` → **minos 26.0, sdk 27.2**, codesign `Runtime Version=27.2.0`, 깨끗한 환경 `--self-check` 통과.

### 5.2 테스트
`scripts/test.sh` 전체 통과: MaruUITests 33, 통합 12, MaruCoreTests 55. 새로 넣은 것: ② 문구가 번호 없이 "이름: 문구" 한 문장에 그대로 들어감, 네 범위의 전송 설명이 서로 다름, 좁은 창 방향 이름 셋이 서로 다름, 시작/정지 이름이 모든 창에서 같음, 접근성·활성화 검수 인자는 `--ui-demo` 와 함께일 때만.

### 5.3 상호작용 (`scripts/ui-interact.sh`)
데모 프로세스에만 키 입력(`scripts/ui-keys.swift`, `CGEvent.postToPid`)과 접근성 동작(`scripts/ui-ax.swift`)을 보내고, 상태는 접근성 트리에서 읽었습니다.

| 입력 | 결과 (접근성 트리) |
|---|---|
| 시작 | 자동 감지 = 선택, 버튼 "통역 시작", 항상 위 자막 창 = 0 |
| ⌘3, ⌘↩ | 한국어 → 영어 = 선택, 버튼 "통역 정지", 한국어 자막만 들어와 한 차례로 묶임 ([interact-keyboard-running](ui/interact-keyboard-running.png)) |
| ⌘1, ⇧⌘K | 자동 감지 = 선택, 자막 창 열림, 항상 위 자막 창 = 1 |
| ⌘↩ | 버튼 "통역 시작" |
| "통역 옵션" 누르기 | 메뉴: 처리 엔진(✓ 로컬 (이 Mac) / Gemini Live), ✓ Gemini 교정, 마이크 ▸, 설정… ([interact-options-menu](ui/interact-options-menu.png)) |
| "네 가지 네트워크 범위 비교" | 네 범위 팝오버, 현재 범위 체크 ([interact-scope-popover](ui/interact-scope-popover.png)) |
| "사전 교정 1건, 교정 전후 보기" | 교정 전/후 팝오버 ([interact-correction-popover](ui/interact-correction-popover.png)) |

VoiceOver 가 읽는 이름은 [ax-main.txt](ui/ax-main.txt)에 있습니다: 자막 한 줄은 "영어 → 한국어, 번역, 상태, 사전 교정 N건" 한 문장, 툴바는 "통역 시작", "항상 위 자막 창"(체크 상자), "통역 옵션"(메뉴 버튼), 방향 세 단추는 전체 이름. 이 덤프로 찾은 문제(방향 그룹 이름 중복, 개인정보 문장·입력 장치·자막 창 상태의 역할 없음)는 고쳤습니다.

### 5.4 스크린샷
**이전**(`587a729`)과 **새 화면**. 새 화면은 활성 창(`--demo-activate`)으로 찍었습니다.

| 이전 | 새 화면 |
|---|---|
| ![이전 메인 창](ui/before-redesign-main-dark.png) | ![새 메인 창](ui/main-light.png) |
| ![이전 자막 창](ui/before-redesign-overlay.png) | ![새 자막 창](ui/overlay-clear-light.png) |
| ![이전 메뉴 막대 창](ui/before-redesign-menu.png) | ![새 메뉴 막대 창](ui/menu-light.png) |
| ![이전 설정](ui/before-redesign-settings.png) | ![새 설정](ui/settings-light.png) |

| 장면 | 파일 | 확인한 것 |
|---|---|---|
| 메인 980×720, 밝은 모양 | [main-light](ui/main-light.png) | 툴바 유리 항목과 강조색 시작 버튼, 말한 쪽 열, 교정 1건, 인식 중, 아래 막대 |
| 좁은 창 520×760, ② | [narrow-light-scope2](ui/narrow-light-scope2.png) | 제목 숨김, 줄인 방향 이름, 말한 쪽이 번역 위, ② 문구 줄바꿈(자르지 않음) |
| 빈 화면 520×560 | [empty-light-compact](ui/empty-light-compact.png) | 시스템 빈 화면, 최소 폭에서도 시작/정지와 세 방향 |
| 넓은 창 1320×760, ③ 통역 중 | [wide-light-running](ui/wide-light-running.png) | 읽기 열 가운데, 아래 막대가 같은 열, 빨간 "통역 정지", 입력 레벨 |
| 준비·오류 안내 | [notices-light](ui/notices-light.png) | 유리 안내 줄(빨강·주황 기호), 데모라 내려받기 꺼짐, 유리 "최신 자막으로" |
| 자막 창, 배경 위, 통역 중 (밝은 모양) | [overlay-clear-light](ui/overlay-clear-light.png) | 흰 문서·색 그라데이션·검은 배경이 판 전체로 비침, 흰 번역·90% 흰 원문과 테, 빨간 정지 알약 |
| 자막 창, 어두운 모양, 대기 | [overlay-clear-dark](ui/overlay-clear-dark.png) | 맑은 유리는 모양에 따라 바뀌지 않음, 인식 중 번역(보조색)과 밝은 파랑 "인식 중…" |
| 자막 창, 대비 높이기 | [overlay-clear-contrast](ui/overlay-clear-contrast.png) | 흐림 층 62%, 판 테두리, 바탕은 여전히 비침 |
| 자막 창, 투명도 줄이기 | [overlay-glass-reduced](ui/overlay-glass-reduced.png) | 유리 없이 불투명 텍스트 바탕 + 시스템 글자색 + 테두리 |
| 자막 창 560×230, 글자 1.5배, 통역 중 | [overlay-clear-large](ui/overlay-clear-large.png) | 긴 자막은 스크롤, 스크롤한 글자가 조작 줄 아래로 넘어가지 않음 |
| 자막 창 교정 팝오버 | [interact-overlay-correction](ui/interact-overlay-correction.png) | 교정 단어 밑줄·"교정 1건"(접근성 누르기) → 교정 전/후 팝오버 |
| 이 변경 전 자막 창 | [before-clear-overlay](ui/before-clear-overlay.png) | 유리 알약 + 불투명 읽는 면 (`5e18414`) |
| 메뉴 막대 창 밝은/어두운 | [menu-light](ui/menu-light.png), [menu-dark](ui/menu-dark.png) | 줄 모양 그룹(처리 엔진 팝업, 교정 스위치, 마이크 팝업), 한 문장, 메뉴식 동작 |
| 설정 › 일반 | [settings-light](ui/settings-light.png) | 그룹 폼, 방향 세그먼트, 처리 엔진 팝업, 교정 스위치, 범위 줄 + ⓘ |
| 상호작용 | [interact-*](ui/interact-keyboard-running.png) | 5.3 표 |

찍은 빌드: 자막 창(`overlay-clear-*`, `overlay-glass-reduced`, `interact-overlay-correction`)은 맑은 유리 커밋의 디버그 데모 빌드에서 `scripts/ui-shots.sh` 로 찍었습니다. 이때 화면은 1배율 외부 화면이라 1px = 1pt 입니다. 나머지 화면은 `scripts/ui-shots.sh`·`scripts/ui-interact.sh` 로 `8c42b97`–`dadd36b` 사이 디버그 데모 빌드에서 찍었습니다. 그 뒤 바뀐 것은 강조색 글자 → 링크색(교정 단어·인식 중… 파랑이 조금 진해짐), 한국어 조사 띄어쓰기, 접근성 이름뿐입니다. 패키지한 릴리스 바이너리(`MARU_DEMO_FROM=dist/Maru.app`)로 전체를 다시 찍다가 화면이 잠겨 멈췄습니다(5.6). 그 과정에서 찍힌 릴리스 바이너리 화면(창 6개, 잠긴 동안이라 비활성 모양)으로 메인 창·좁은 창·넓은 창의 배치가 디버그 빌드와 같은 것을 확인했습니다.

### 5.5 격리 방법
- `--ui-demo`: 합성 대본·입력·번역·Decision 만 씁니다. 설정은 메모리 전용, Keychain·마이크·모델·네트워크를 쓰지 않고 메뉴 막대 아이콘을 넣지 않습니다.
- `scripts/ui-demo.sh`: 번들 식별자 `app.maru.Maru.uidemo` 로 따로 묶어 실행합니다. `MARU_DEMO_FROM=dist/Maru.app` 이면 패키지한 릴리스 바이너리를 그대로 씁니다.
- 검수 인자(모두 `--ui-demo` 와 함께일 때만): `--demo-activate`(활성 창 모양), `--demo-backdrop`(자막 창 바로 뒤에 흰 문서·색·어두운 배경 창), `--demo-reduce-transparency` / `--demo-increase-contrast`(이 프로세스의 SwiftUI 환경에서만 투명도 줄이기 / 대비 높이기. 시스템 설정은 바꾸지 않음), `--demo-settings-tab=…`.
- 자막 창 장면은 `scripts/ui-capture.swift`(ScreenCaptureKit)로 **데모 프로세스의 창만** 실제 화면 위치 그대로 겹쳐 찍습니다. 다른 앱 창·바탕 화면·메뉴 막대는 들어가지 않습니다. 창이 나타나는 중(반투명)이거나 덜 모였으면 다시 찍습니다(실측: 장면을 이어 찍다가 반투명한 한 장이 나옴). 자막 창은 실제로도 보통 비활성 창이라 이 장면은 데모를 앞으로 가져오지 않습니다.
- 데모는 창 상태 복원을 끕니다(등록 도메인 값이라 디스크에 쓰지 않음). 강제 종료한 데모의 창 상태가 남아 메인 창이 열리지 않거나 크기가 무시되는 것을 실측했습니다.
- 사용자가 실행 중인 Maru(`app.maru.Maru`)와 그 설정은 건드리지 않았습니다.

### 5.6 다시 찍는 방법
```sh
scripts/package.sh                                        # dist/Maru.app (sdk 27.2 확인 포함)
MARU_DEMO_FROM=dist/Maru.app scripts/ui-shots.sh /tmp/maru-shots     # 장면 21개 (자막 창만: … overlay-clear-light overlay-clear-dark overlay-clear-contrast overlay-glass-reduced)
MARU_DEMO_FROM=dist/Maru.app scripts/ui-interact.sh /tmp/maru-interact  # 키보드·메뉴·팝오버·접근성 트리
```
화면이 잠기거나 잠자기에 들면 창이 그려지지 않아 캡처가 비거나 비활성 모양이 됩니다. 이 작업 중 실제로 그렇게 되어 어두운 모양 메인 창, 어두운 모양 자막 창(채운 정지 알약 이후), 설정 › 개인정보(어두운 모양), 투명도 줄이기 메인 창은 최종 스크린샷을 문서에 넣지 못했습니다(장면은 `ui-shots.sh` 에 있음).

## 6. 확인하지 못한 것
- 시스템 전체 "투명도 줄이기"·"대비 높이기"는 사용자 설정이라 켜지 않았습니다. 둘 다 데모 프로세스의 SwiftUI 환경 값으로만 확인했고(자막 창 스크린샷), 시스템이 그리는 툴바·메뉴의 대응은 확인하지 않았습니다. 메인 창의 대비 높이기는 색 계산(3.7)으로만 확인했습니다.
- 자막 창을 실제 마우스로 끌거나 가장자리로 크기를 바꾸지는 않았습니다(사용자 커서를 움직이지 않기 위해). 데모 프로세스에 보낸 합성 끌기와 접근성 크기 설정(AXSize 설정 불가)은 이 변경 전(`5e18414`)과 후 모두 똑같이 창을 움직이지 않았습니다. 창 장면 설정(`.plain`, `.floating`, `.windowResizability(.contentMinSize)`, `.windowBackgroundDragBehavior(.enabled)`, 처음 위치)은 바꾸지 않았습니다.
- 자막 창 상호작용은 접근성 동작과 메뉴 단축키로 확인했습니다: 시작/정지(누르기, ⌘↩), ⇧⌘K 닫기/열기, 글자 작게/크게 버튼, 교정 팝오버, 위로 스크롤하면 "최신 자막으로" 표시. 비활성 앱에 보낸 ⌘↓·⌥⌘± 키는 이전·새 빌드 모두 반응하지 않아(창 안 단축키는 활성 앱에서만) 접근성 누르기로 대신했습니다.
- 자막 창은 Retina(2배율) 화면에서 다시 찍지 않았습니다. 순백 바탕 측정(3.7)은 저장소에 넣지 않은 임시 배경 빌드에서 했습니다.
- VoiceOver 로 실제로 읽어 보는 것, "키보드 탐색"을 켠 Tab 이동 순서는 직접 돌려 보지 않았습니다. 접근성 이름과 역할은 접근성 트리로, 단축키는 키 입력으로 확인했습니다.
- 실제 메뉴 막대 아이콘 아래의 팝업 크롬은 찍지 않았습니다. 데모는 같은 `MenuBarView` 를 일반 창에 띄웁니다.
- 실제 Whisper·Gemini Live·마이크는 쓰지 않았습니다(요청 범위). 그 경로는 기존 통합 테스트(통과)와 README §검증 상태를 따릅니다.
- 실제 앱 경로의 `--demo-captions` 표본 표시(이전 문서의 1장)는 새 화면에서 다시 찍지 않았습니다. 같은 안내 줄 구성 요소에 "표본 자막 · 실제 인식 결과 아님"과 "표본 지우기"가 들어갑니다(동작은 `MaruUITests`).
- ⌘+ 는 영문 자판 기준 ⇧⌘= 입니다. 다른 자판 배열은 확인하지 않았습니다.
