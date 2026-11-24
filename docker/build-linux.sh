#!/usr/bin/env bash
# 컨테이너 안에서 실행: vcpkg(x64-linux) -> Rust lib -> Flutter Linux -> .deb
# 호스트에서는 docker/run-linux-build.sh 를 실행한다.
set -euo pipefail

source "$(dirname "$(readlink -f "$0")")/../env.sh"

# 호스트(Ubuntu 24.04)에서 빌드한 로컬 도구는 glibc 가 맞지 않을 수 있으므로 컨테이너의 것을 사용
export PATH="${PATH//$RD_TOOLS\/nasm\/bin:/}"
unset LIBCLANG_PATH            # Android 용 NDK libclang 대신 시스템 libclang 사용
export VCPKG_DEFAULT_BINARY_CACHE="$RD_TOOLS/vcpkg-bincache-jammy"
mkdir -p "$VCPKG_DEFAULT_BINARY_CACHE"
export CARGO_INCREMENTAL=0

cd "$RD_ROOT/rustdesk"
git config --global --add safe.directory '*'

echo "=== [1/4] vcpkg x64-linux ==="
"$VCPKG_ROOT/vcpkg" install --triplet x64-linux --x-install-root="$VCPKG_ROOT/installed"

echo "=== [2/4] Rust library ==="
# CI 와 동일: Linux 에서는 cdylib 만 빌드
sed -i 's/\["cdylib", "staticlib", "rlib"\]/["cdylib"]/g' Cargo.toml
trap 'git checkout -- Cargo.toml' EXIT
cargo build --locked --lib --features hwcodec,flutter,unix-file-copy-paste --release
git checkout -- Cargo.toml
trap - EXIT

echo "=== [3/4] Flutter Linux + [4/4] deb ==="
flutter --disable-analytics >/dev/null 2>&1 || true
flutter precache --linux
python3 ./build.py --flutter --skip-cargo

mkdir -p "$RD_ROOT/dist"
for f in rustdesk-*.deb; do
    mv "$f" "$RD_ROOT/dist/${f%.deb}-x86_64-jammy-local.deb"
done
ls -la "$RD_ROOT/dist"
