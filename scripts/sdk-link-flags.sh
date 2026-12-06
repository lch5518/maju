#!/usr/bin/env bash
# SwiftPM(Command Line Tools)은 배포 대상 26.0 패키지를 링크할 때 LC_BUILD_VERSION 의 sdk 를 26.0 으로 적습니다.
# 그러면 macOS 27 에서도 앱이 26 SDK 호환 모양으로 그려집니다. 실제로 쓴 SDK 버전을 링크 단계에서 적어
# 최소 실행 버전(minos 26.0)은 그대로 두고 sdk 만 실제 값(예: 27.2)으로 맞춥니다.
# 사용: swift build $(scripts/sdk-link-flags.sh) …   확인: xcrun vtool -show-build <실행 파일>
set -euo pipefail
MIN_MACOS=26.0   # Package.swift 의 platforms: [.macOS(.v26)] 와 같아야 합니다.
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
printf '%s\n' -Xlinker -platform_version -Xlinker macos -Xlinker "$MIN_MACOS" -Xlinker "$SDK_VERSION"
