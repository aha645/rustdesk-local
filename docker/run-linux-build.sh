#!/usr/bin/env bash
# 호스트에서 실행: Docker 이미지 빌드 후 컨테이너에서 Linux x86_64 .deb 를 빌드한다.
#   docker 그룹 재로그인 전이라면:  sg docker -c ./docker/run-linux-build.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
IMAGE=rustdesk-linux-build:jammy

docker build -t "$IMAGE" -f "$ROOT/docker/Dockerfile.linux" "$ROOT/docker"

# 호스트(24.04) 빌드 산출물과 섞이지 않도록 컨테이너 전용 디렉터리를 겹쳐 마운트
mkdir -p "$ROOT/tools/vcpkg-installed-jammy" "$ROOT/tools/target-linux-jammy" "$ROOT/tools/docker-home"

docker run --rm \
    --user "$(id -u):$(id -g)" \
    -e HOME="$ROOT/tools/docker-home" \
    -v "$ROOT:$ROOT" \
    -v "$ROOT/tools/vcpkg-installed-jammy:$ROOT/tools/vcpkg/installed" \
    -v "$ROOT/tools/target-linux-jammy:$ROOT/rustdesk/target" \
    -w "$ROOT/rustdesk" \
    "$IMAGE" \
    bash "$ROOT/docker/build-linux.sh"
