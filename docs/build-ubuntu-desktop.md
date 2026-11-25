# Ubuntu 데스크톱 빌드 (x86_64 .deb)

| 빌드 PC | 상태 |
|---|---|
| **Ubuntu 24.04 x86_64** | 실제로 빌드함 (Docker) |

- **결과물:** `dist/rustdesk-1.5.3-x86_64-jammy-local.deb`. Ubuntu 22.04 이상 / Debian 12에서 실행됩니다(glibc 2.35).
- **방식:** GTK, X11, PulseAudio 같은 개발 패키지를 PC에 깔지 않으려고 **Docker 컨테이너(Ubuntu 22.04) 안에서** 빌드합니다. Rust, Flutter, vcpkg는 작업 폴더 `tools/`의 것을 컨테이너에 연결해서 씁니다.
- **관리자 권한:** Docker 설치에만 필요합니다.
- **근거:** 공식 CI `flutter-build.yml`의 `build-rustdesk-linux` job

---

## 1. 준비 (작업 폴더와 소스)

```bash
git clone -b build-env https://github.com/aha645/rustdesk-local.git      # 작업 폴더 (문서, env.sh, docker/)
cd rustdesk-local
git clone -b main --recurse-submodules https://github.com/aha645/rustdesk-local.git rustdesk   # 소스
mkdir -p tools dist
```
`build-env`는 문서와 스크립트, `main`은 공식 소스 + 우리 수정 커밋입니다. Private 저장소라 `gh auth login`이 먼저 필요합니다.

## 2. Docker 설치 (관리자, 한 번만)

```bash
sudo apt-get update && sudo apt-get install -y docker.io
sudo usermod -aG docker $USER        # sudo 없이 docker 사용 (다시 로그인해야 적용)
sg docker -c 'docker version'        # 다시 로그인하기 전에는 sg docker -c '명령' 으로 실행
```
| 명령 | 이유 |
|---|---|
| `docker.io` | 빌드용 개발 패키지 수십 개 대신 Docker 하나만 시스템에 설치합니다. |
| `usermod -aG docker` | docker는 root 권한이 필요한데, `docker` 그룹에 넣으면 sudo 없이 실행할 수 있습니다. |
| `sg docker -c` | 다시 로그인하기 전에도 docker 그룹 권한으로 실행할 수 있습니다. |

## 3. 도구 설치 (작업 폴더 `tools/`, 관리자 불필요)

컨테이너가 쓸 Rust/Flutter/vcpkg와, 연결 코드 생성(5장)에 쓸 도구입니다.
```bash
cd rustdesk-local/tools
export CARGO_HOME=$PWD/cargo RUSTUP_HOME=$PWD/rustup
curl -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --default-toolchain 1.75 --profile minimal -c rustfmt
for v in 3.24.5 3.22.3; do curl -fL -o f.tar.xz https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${v}-stable.tar.xz && mkdir -p flutter-$v && tar xf f.tar.xz -C flutter-$v --strip-components=1 && rm f.tar.xz; done
curl -fL -o ndk.zip https://dl.google.com/android/repository/android-ndk-r28c-linux.zip && unzip -q ndk.zip && rm ndk.zip
git clone https://github.com/microsoft/vcpkg.git && (cd vcpkg && git checkout 9e593bb18ea69cc5095e012465dcd675a822ed0d && ./bootstrap-vcpkg.sh -disableMetrics)
```
| 도구 | 이유 |
|---|---|
| Rust 1.75 | CI와 같은 버전입니다. 홈(`~/.cargo`) 대신 `tools/`에 설치합니다. |
| Flutter 3.24.5 / 3.22.3 | 앱 빌드는 3.24.5, 연결 코드 생성은 3.22.3입니다(CI와 동일). |
| Android NDK | 데스크톱 빌드에는 필요 없지만, 연결 코드 생성기(ffigen)가 쓸 **libclang**을 apt 없이 얻으려고 받습니다. |
| vcpkg | C/C++ 의존성 빌드 도구입니다(CI 커밋 고정). |

```bash
cd .. && source ./env.sh                      # 작업 폴더에서
cargo install cargo-expand --version 1.0.95 --locked
cargo install flutter_rust_bridge_codegen --version 1.80.1 --features uuid --locked
(cd $FLUTTER_ROOT && git apply $RD_ROOT/rustdesk/.github/patches/flutter_3.24.4_dropdown_menu_enableFilter.diff)
```
- `cargo-expand`, `flutter_rust_bridge_codegen`: 연결 코드 생성기입니다. CI와 같은 버전으로 고정합니다.
- 드롭다운 패치: CI가 Flutter 3.24에 적용하는 패치입니다. 한 번만 적용합니다.

## 4. 연결 코드 생성 (소스를 받은 뒤 한 번)

[Android 빌드](build-android.md)의 **5-2**와 같은 명령입니다(NDK libclang 사용). 그 전에 `cd rustdesk-local && source ./env.sh && cd rustdesk`를 합니다. 생성 파일은 Android, 데스크톱 모두 같아서 한 번만 하면 됩니다.

## 5. 빌드 (Docker)

```bash
cd rustdesk-local
sg docker -c ./docker/run-linux-build.sh 2>&1 | tee tools/docker-linux-build.log
```
처음에는 vcpkg와 Rust를 모두 빌드해서 오래 걸립니다. Rust만 실제로 9분 정도 걸렸습니다. 다음부터는 캐시를 씁니다.

`docker/run-linux-build.sh`(호스트에서 실행):
| 동작 | 이유 |
|---|---|
| `docker build -t rustdesk-linux-build:jammy` | `docker/Dockerfile.linux`로 이미지를 만듭니다. Ubuntu 22.04 + CI와 같은 개발 패키지이고, vcpkg opus와 섞이지 않게 시스템 `libopus-dev`는 제거합니다. |
| `--user $(id -u):$(id -g)` | 결과 파일이 root 소유로 생기지 않게 합니다. |
| 작업 폴더를 **같은 경로**로 마운트 | `env.sh`와 캐시가 절대 경로를 쓰기 때문입니다. |
| `tools/target-linux-jammy`, `tools/vcpkg-installed-jammy`를 겹쳐 마운트 | 호스트(24.04)에서 만든 Android용 결과물과 섞이면 glibc 버전이 안 맞아 실패합니다. 그래서 컨테이너 전용 폴더를 씁니다. |

`docker/build-linux.sh`(컨테이너 안에서 실행):
| 단계 | 이유 |
|---|---|
| `tools/nasm` 제외, `LIBCLANG_PATH` 해제 | 호스트용 nasm은 컨테이너에서 안 돌 수 있고, NDK libclang은 Android용입니다. 컨테이너의 시스템 것을 씁니다. |
| `vcpkg install --triplet x64-linux` | 데스크톱용 C/C++ 의존성입니다. |
| `Cargo.toml`을 `cdylib`만으로 바꾼 뒤 `cargo build --lib --features hwcodec,flutter,unix-file-copy-paste --release`, 끝나면 원복 | CI와 같습니다. Linux 앱은 공유 라이브러리만 씁니다. 빌드용 임시 변경이라 되돌립니다. |
| `python3 build.py --flutter --skip-cargo` | `flutter build linux` 후 .deb를 만듭니다. |

## 6. 설치

```bash
sudo dpkg -i dist/rustdesk-1.5.3-x86_64-jammy-local.deb   # 기존 버전 위에 덮어씀 (의존성 오류 시: sudo apt -f install)
systemctl status rustdesk                                  # active (running) 확인
rustdesk --build-date                                      # 빌드 날짜 (Docker 빌드는 UTC 기준)
```
- 설치 중 나오는 `rm: cannot remove '/etc/systemd/system/rustdesk.service'`, `Failed to stop rustdesk.service`는 지울 것과 멈출 것이 없었다는 뜻이라 무해합니다.
- **서비스가 시작했다가 바로 멈추면:** 설정에 "서비스 중지"(`stop-service = 'Y'`)가 저장된 상태입니다. RustDesk 화면에서 "서비스 시작"을 누르거나 아래처럼 지웁니다.
  ```bash
  sed -i "/^stop-service = 'Y'/d" ~/.config/rustdesk/RustDesk2.toml
  sudo sed -i "/^stop-service = 'Y'/d" /root/.config/rustdesk/RustDesk2.toml
  sudo systemctl enable --now rustdesk
  ```
- 설정 → 네트워크에서 **ID 서버, 릴레이 서버, Key**를 입력합니다(기존 설정은 유지됨).
