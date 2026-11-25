#!/usr/bin/env bash
# macOS(Intel x86_64) 데스크톱 앱 빌드: vcpkg(x64-osx) -> Rust(1.81) -> Flutter macOS -> .dmg
# 공식 CI(.github/workflows/flutter-build.yml 의 build-for-macOS, x86_64) 절차를 로컬에서 재현.
# 사전 준비는 README 6-1 참고 (Xcode, CocoaPods). 관리자 권한 없이 동작하도록 Homebrew 를 쓰지 않는다.
# 실행: 작업 폴더에서  ./macos/build-macos.sh
set -euo pipefail

source "$(dirname "$0")/../env.sh"
if [ "$RD_HOST_OS" != macos ]; then
    echo "macOS 에서만 실행합니다." >&2
    exit 1
fi

# macOS 빌드는 Rust 1.81 (cidre 의존성). Android 용 기본 1.75 와 따로 둔다.
export RUSTUP_TOOLCHAIN=1.81
rustup toolchain install 1.81 --profile minimal -c rustfmt >/dev/null
# Xcode: sudo xcode-select -s 대신 DEVELOPER_DIR 로 지정 (관리자 권한 불필요)
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
if ! xcodebuild -version >/dev/null 2>&1; then
    echo "xcodebuild 실행 불가: Xcode 설치와 라이선스 동의가 필요합니다 (README 6-1)." >&2
    xcodebuild -version || true
    exit 1
fi
# bindgen 은 NDK(Android) 대신 Xcode 에 들어 있는 libclang 을 쓴다 (Homebrew llvm 불필요)
export LIBCLANG_PATH="$(cd "$(dirname "$(xcrun --find clang)")/../lib" && pwd)"
command -v pod >/dev/null || { echo "CocoaPods(pod) 없음: README 6-1 의 gem 설치를 먼저 하세요." >&2; exit 1; }

cd "$RD_ROOT/rustdesk"
git submodule update

echo "=== [1/4] vcpkg x64-osx ==="
"$VCPKG_ROOT/vcpkg" install --triplet x64-osx --x-install-root="$VCPKG_ROOT/installed"

echo "=== [2/4] Flutter 패치 확인 ==="
B="$FLUTTER_ROOT/packages/flutter/lib/src/scheduler/binding.dart"
if grep -q '^[[:space:]]*_setFramesEnabledState(false);' "$B"; then
    # https://github.com/flutter/flutter/issues/133533 (CI 의 "Workaround for flutter issue")
    perl -pi -e 's/_setFramesEnabledState\(false\);/\/\/_setFramesEnabledState(false);/g' "$B"
fi
if ! git -C "$FLUTTER_ROOT" diff --quiet -- packages/flutter/lib/src/material/dropdown_menu.dart; then
    echo "드롭다운 패치 적용됨"
else
    git -C "$FLUTTER_ROOT" apply "$RD_ROOT/rustdesk/.github/patches/flutter_3.24.4_dropdown_menu_enableFilter.diff"
fi

echo "=== [3/4] Rust + Flutter macOS (build.py) ==="
test -f flutter/lib/generated_bridge.dart || { echo "브리지 파일 없음: README 3-2 를 먼저 실행" >&2; exit 1; }
./build.py --flutter --hwcodec --unix-file-copy-paste

echo "=== [4/4] dmg ==="
APP=flutter/build/macos/Build/Products/Release/RustDesk.app
VER=$(grep -m1 '^version' Cargo.toml | cut -d'"' -f2)
mkdir -p "$RD_ROOT/dist"
OUT="$RD_ROOT/dist/rustdesk-$VER-macos-x86_64-local.dmg"
rm -f "$OUT"
# create-dmg(Homebrew) 대신 macOS 기본 hdiutil 사용: 앱 + Applications 바로가기를 담은 압축 dmg
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "RustDesk Installer" -srcfolder "$STAGE" -ov -format UDZO "$OUT"
rm -rf "$STAGE"
ls -la "$OUT"
