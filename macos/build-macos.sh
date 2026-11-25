#!/usr/bin/env bash
# macOS(Intel x86_64) 데스크톱 앱 빌드: vcpkg(x64-osx) -> Rust(1.81) -> Flutter macOS -> .dmg
# 공식 CI(.github/workflows/flutter-build.yml 의 build-for-macOS, x86_64) 절차를 로컬에서 재현.
# 사전 준비는 README 6-1 참고 (Xcode, CocoaPods, Homebrew: llvm create-dmg pkg-config).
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
# bindgen 은 NDK(Android) 가 아니라 Homebrew llvm 의 libclang 을 쓴다 (CI 와 동일).
export LIBCLANG_PATH="$(brew --prefix llvm)/lib"
# vcpkg/cargo 가 찾을 pkg-config (Homebrew)
export PATH="$(brew --prefix)/bin:$PATH"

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
create-dmg --volname "RustDesk Installer" --icon "RustDesk.app" 200 190 --hide-extension "RustDesk.app" \
    --window-size 800 400 --app-drop-link 600 185 "$OUT" "$APP"
ls -la "$OUT"
