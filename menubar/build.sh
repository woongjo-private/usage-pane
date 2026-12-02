#!/bin/bash
# UsageBar.app 을 build/ 에 만든다. Xcode Command Line Tools 의 swiftc 만 쓴다.
set -euo pipefail
cd "$(dirname "$0")"

APP=build/UsageBar.app
# 새 앱을 옆에 다 만든 뒤 바꿔 넣는다. 컴파일이 실패해도 지금 앱은 그대로 남는다(메뉴의 업데이트도 이 스크립트로 빌드한다).
NEXT=build/UsageBar.next.app
rm -rf "$NEXT"
mkdir -p "$NEXT/Contents/MacOS"
cp Info.plist "$NEXT/Contents/Info.plist"
# 메뉴가 main 의 새 커밋을 판단할 수 있게 빌드한 커밋을 남긴다.
COMMIT=$(git rev-parse HEAD 2>/dev/null || true)
if [ -n "$COMMIT" ]; then
  /usr/libexec/PlistBuddy -c "Add :UsageBarCommit string $COMMIT" "$NEXT/Contents/Info.plist"
fi
# 대상을 안 주면 swiftc 가 SDK 기준 버전(28.0)으로 묶어 그보다 낮은 macOS(27.2)에서 open 이 -10825 로 거부된다.
# Info.plist 의 LSMinimumSystemVersion 과 같은 값으로 맞춘다.
MIN_OS=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" Info.plist)
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos$MIN_OS" -module-cache-path build/ModuleCache -parse-as-library -o "$NEXT/Contents/MacOS/UsageBar" UsageBar.swift CodexUsage.swift Updater.swift Plans.swift
# 서명이 없으면 실행할 때마다 Gatekeeper 가 막아 ad-hoc 서명을 붙인다.
codesign --force --sign - "$NEXT"
rm -rf "$APP"
mv "$NEXT" "$APP"
echo "$PWD/$APP"
