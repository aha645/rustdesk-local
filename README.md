# RustDesk Android 빌드 가이드 (Ubuntu / macOS x86_64, 로컬 설치)

공식 저장소 CI(`.github/workflows/flutter-build.yml`의 `build-rustdesk-android` job,
`ubuntu-24.04` 러너)와 `.github/workflows/bridge.yml`을 분석해서 로컬에서 재현한 절차입니다.

**원칙: 모든 도구는 작업 폴더 안의 `tools/`에 설치합니다.**
전역 설치(apt, `~/.cargo`, `~/.rustup`, `~/.gradle`, `~/.pub-cache` 등)를 하지 않아서 다른 프로그램에 영향을 주지 않습니다.
모든 경로와 환경변수는 `env.sh` 한 파일에 모여 있습니다.

## 폴더 구조

```
rustdesk-local/        # 작업 폴더 (build-env 브랜치를 받은 폴더, 이름은 받을 때 바꿀 수 있음)
├── README.md          # 이 문서
├── env.sh             # 빌드 환경변수 (source env.sh)
├── rustdesk/          # 소스코드 (git clone)
├── docker/            # Linux x86_64 Docker 빌드 (Dockerfile, 스크립트)
├── macos/             # macOS 데스크톱 빌드 스크립트 (6장)
├── dist/              # 최종 빌드 결과물 (apk, deb)
└── tools/             # 로컬 설치 도구
    ├── cargo/  rustup/          # Rust 1.75 (CARGO_HOME / RUSTUP_HOME)
    ├── flutter-3.24.5/          # APK 빌드용 Flutter (+패치)
    ├── flutter-3.22.3/          # 브리지 생성용 Flutter
    ├── android-sdk/             # Android SDK (platform 35/36, build-tools)
    ├── android-ndk-r28c/        # Android NDK
    ├── vcpkg/                   # C/C++ 의존성 (CI와 동일 커밋)
    ├── nasm/                    # 소스에서 빌드한 nasm 2.16.03
    ├── gradle/ pub-cache/ ...   # GRADLE_USER_HOME, PUB_CACHE 등 캐시
    └── *.log                    # 각 단계 빌드 로그
```

## CI 기준 버전

| 항목 | 버전 | 출처 |
|---|---|---|
| Rust | 1.75 | `RUST_VERSION` |
| Flutter (APK 빌드) | 3.24.5 (+ dropdown 패치) | `ANDROID_FLUTTER_VERSION` |
| Flutter (브리지 생성) | 3.22.3 | `bridge.yml` |
| flutter_rust_bridge_codegen | 1.80.1 | `bridge.yml` |
| cargo-expand | 1.0.95 | `bridge.yml` |
| Android NDK | r28c | `NDK_VERSION` |
| cargo-ndk | 3.1.2 | `CARGO_NDK_VERSION` |
| vcpkg | commit `9e593bb18ea69cc5095e012465dcd675a822ed0d` | `VCPKG_COMMIT_ID` |
| JDK | 21 (시스템에 이미 있는 것 사용, CI는 17) | AGP 8.10 / Gradle 8.11.1이 JDK 21 지원 |

빌드 흐름:

```
① vcpkg  : 네이티브 의존성(aom, libvpx, opus, libyuv, ffmpeg ...) Android용 빌드
② bridge : flutter_rust_bridge 로 Dart <-> Rust 바인딩 코드 생성
③ rust   : cargo ndk 로 librustdesk.so 빌드
④ apk    : jniLibs 에 .so 복사 → flutter build apk
```

---

## 0. 작업 폴더 받기

**"어떻게 빌드하는지"를 받는 단계입니다.** 빌드 안내서와 도구 설정 스크립트가 들어 있는 `build-env` 브랜치를 받습니다. 받은 폴더가 **작업 폴더**가 됩니다. RustDesk 소스코드는 여기에 없고, 2장에서 작업 폴더 안의 `rustdesk/`로 따로 받습니다.

| 파일 | 내용 |
|---|---|
| `README.md` | 이 안내서 |
| `env.sh` | `source ./env.sh`를 하면 Rust, Flutter, Android SDK/NDK, vcpkg 등이 작업 폴더의 `tools/`를 쓰도록 경로와 환경변수를 설정함. 시스템 전역에는 손대지 않음 |
| `docker/` | Ubuntu .deb 빌드용 Dockerfile과 스크립트(4장) |
| `macos/build-macos.sh` | macOS 데스크톱(.dmg) 빌드 스크립트(6장) |
| `.gitignore` | `tools/`, `rustdesk/`, `dist/`를 이 저장소에서 제외 |

```bash
git clone -b build-env https://github.com/aha645/rustdesk-local.git     # rustdesk-local/ 폴더가 생김
# 다른 이름으로 받으려면: git clone -b build-env https://github.com/aha645/rustdesk-local.git 원하는이름
cd rustdesk-local
```
- Private 저장소이므로 먼저 `gh auth login`으로 로그인해야 합니다.
- 작업 폴더는 원하는 곳 어디에 두어도 됩니다. `env.sh`는 자기 위치를 기준으로 경로를 정합니다.
  - `$RD_ROOT`: 작업 폴더
  - `$RD_TOOLS`: 작업 폴더의 `tools/`
- 이 문서의 명령은 **작업 폴더에서** `source ./env.sh`를 한 뒤 `$RD_ROOT` 기준으로 실행합니다.

---

## 1. 환경설정

빌드에 필요한 도구를 **작업 폴더의 `tools/`**에 설치합니다.

> CI는 apt로 clang, nasm, libclang-dev, gcc-multilib, openjdk-17 등을 설치하지만, 여기서는 **apt 없이** 진행합니다. 기존 시스템에 있는 gcc/cmake/curl/unzip/git/JDK21만 사용합니다.
> - libclang: NDK에 내장된 것 사용 (`LIBCLANG_PATH`)
> - nasm: 소스에서 `tools/nasm`에 빌드
> - JDK: 시스템 JDK 21. Gradle 8.11 / AGP 8.10이 지원합니다.
>
> 이렇게 하면 다른 프로그램이 쓰는 시스템 도구 버전에 영향을 주지 않습니다. 지울 때도 `tools/`만 지우면 됩니다.

**지원하는 빌드 PC:** Ubuntu Linux x86_64(24.04에서 검증), macOS x86_64(Intel Mac)
- Mac 쪽 절차는 Linux에서 검증한 절차를 Mac용 파일로 바꾼 것이고, **아직 실제 Mac에서 끝까지 빌드해 보지는 않았습니다.**

**Mac에서만 먼저 확인할 것 (관리자 권한 없이 진행)**
Mac 쪽도 **관리자(sudo) 없이** 설치합니다. 모든 도구는 작업 폴더의 `tools/`에 들어갑니다. 먼저 컴파일러가 있는지 확인합니다.
```bash
xcode-select -p                 # ① Xcode 또는 명령줄 도구(CLT) 위치
clang --version                 # ② C 컴파일러
ruby -v                         # ③ (6장 macOS 데스크톱 빌드 때만) CocoaPods 설치용
```
| 번호 | 이유 / 없을 때 |
|---|---|
| ① ② | vcpkg, nasm, Rust 링크에 C 컴파일러가 필요합니다. Mac에는 기본으로 없고, **Xcode 또는 CLT 설치에는 관리자 권한이 필요합니다.** 이미 설치돼 있으면 그대로 쓰고, 없으면 관리자(IT)에게 설치를 요청해야 합니다. Xcode가 `/Applications/Xcode.app`에 있는데 ①이 CLT를 가리키면 `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`로 바꿀 수 있습니다(`sudo xcode-select -s` 대신, 관리자 불필요). |
| ③ | 시스템 Ruby로 CocoaPods를 `tools/gems`에 설치합니다(6-1). |

**JDK (Mac에서 Android를 빌드할 때만)** — 설치 파일(.pkg) 대신 압축본을 `tools/jdk`에 풉니다(관리자 불필요).
```bash
cd tools
curl -fL -o jdk.tar.gz "https://api.adoptium.net/v3/binary/latest/21/ga/mac/x64/jdk/hotspot/normal/eclipse"
mkdir -p jdk && tar xf jdk.tar.gz -C jdk --strip-components=1 && rm jdk.tar.gz
cd ..
```
- Adoptium(Eclipse Temurin)의 JDK 21, macOS x64용 최신 압축본입니다.
- `env.sh`는 `tools/jdk`가 있으면 그것을 `JAVA_HOME`으로 씁니다(macOS 압축본은 `jdk/Contents/Home` 구조).
- Linux에서도 시스템 JDK가 없으면 같은 방식(`…/linux/x64/…`)으로 쓸 수 있습니다.

**공통 시작**
```bash
cd rustdesk-local        # 작업 폴더 (0장에서 받은 폴더)
case "$(uname -s)" in Darwin) OS=mac ;; *) OS=linux ;; esac   # 다운로드 파일 선택용 (linux / mac)
mkdir -p tools && cd tools   # 이후 1-1 ~ 1-6은 tools/ 안에서 실행
```
- `OS` 변수는 아래 다운로드 명령에서 Linux용 / Mac용 파일 이름을 고르는 데 씁니다. 셸을 새로 열었다면 다시 실행하세요.
- 다운로드는 `curl -fL -o`를 씁니다. Mac에는 `wget`이 기본으로 없기 때문입니다. `-f`는 실패하면(404 등) 오류로 멈추고, `-L`은 리다이렉트를 따라갑니다.

### 1-1. Rust 1.75 (로컬, 셸 rc 파일 수정 안 함)

```bash
export CARGO_HOME=$PWD/cargo RUSTUP_HOME=$PWD/rustup                    # ①
curl -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path \
    --default-toolchain 1.75 --profile minimal -c rustfmt -t aarch64-linux-android   # ②
# 다른 ABI: $CARGO_HOME/bin/rustup target add armv7-linux-androideabi x86_64-linux-android
```
| 번호 | 이유 |
|---|---|
| ① | rustup은 기본으로 `~/.cargo`, `~/.rustup`(홈 전역)에 설치합니다. 이 두 변수를 먼저 지정해서 `tools/cargo`, `tools/rustup`에 설치되게 합니다. |
| ② | Linux와 Mac 모두 같은 명령입니다(rustup이 PC 종류를 알아서 판단). `--no-modify-path`: `~/.bashrc`, `~/.zshrc`, `~/.profile`에 PATH를 추가하지 않습니다(PATH는 `env.sh`가 설정). `1.75`: CI의 `RUST_VERSION`과 같은 버전입니다(최신 Rust는 의존성과 맞지 않을 수 있음). `--profile minimal -c rustfmt`: 필요한 구성요소만 받습니다(rustfmt는 브리지 생성기가 사용). `-t aarch64-linux-android`: Android arm64용 표준 라이브러리입니다. |

### 1-2. Flutter 3.24.5 / 3.22.3

```bash
for v in 3.24.5 3.22.3; do
  if [ "$OS" = mac ]; then        # Mac(Intel): zip
    curl -fL -o flutter.zip https://storage.googleapis.com/flutter_infra_release/releases/stable/macos/flutter_macos_${v}-stable.zip
    unzip -q flutter.zip && mv flutter flutter-$v && rm flutter.zip
  else                            # Linux: tar.xz
    curl -fL -o flutter.tar.xz https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${v}-stable.tar.xz
    mkdir -p flutter-$v && tar xf flutter.tar.xz -C flutter-$v --strip-components=1 && rm flutter.tar.xz
  fi
done
```
- **두 버전이 필요한 이유:** APK 빌드는 **3.24.5**(CI의 `ANDROID_FLUTTER_VERSION`), Dart↔Rust 연결 코드 생성은 **3.22.3**(CI `bridge.yml`)을 씁니다(3-2 참고).
- `--strip-components=1` (Linux) / `mv flutter flutter-$v` (Mac): 압축 안의 최상위 폴더 이름이 `flutter/`로 같아서, 두 버전이 겹치지 않게 `flutter-<버전>/`으로 둡니다.
- Mac용은 zip, Linux용은 tar.xz로 배포되어 푸는 명령이 다릅니다. Apple Silicon용은 `flutter_macos_arm64_…`이지만, 이 문서는 Intel(x86_64) 기준입니다.
- 압축 파일은 풀고 나면 필요 없어서 지웁니다(약 700MB).

### 1-3. Android NDK r28c

```bash
if [ "$OS" = mac ]; then          # Mac: .dmg 디스크 이미지 안의 NDK 폴더를 꺼냄
  curl -fL -o ndk.dmg https://dl.google.com/android/repository/android-ndk-r28c-darwin.dmg
  hdiutil attach -nobrowse -mountpoint /tmp/ndk-r28c ndk.dmg
  cp -R /tmp/ndk-r28c/AndroidNDK*.app/Contents/NDK android-ndk-r28c
  hdiutil detach /tmp/ndk-r28c && rm ndk.dmg
else                              # Linux: zip
  curl -fL -o ndk.zip https://dl.google.com/android/repository/android-ndk-r28c-linux.zip
  unzip -q ndk.zip && rm ndk.zip
fi
ls android-ndk-r28c/toolchains/llvm/prebuilt/   # linux-x86_64 또는 darwin-x86_64 가 보이면 정상
```
- **NDK:** Rust와 C/C++ 코드를 Android용으로 컴파일하는 컴파일러, 링커, 헤더 모음입니다.
- **r28c:** CI의 `NDK_VERSION`과 같은 버전입니다. 버전이 다르면 vcpkg나 Rust 빌드에서 헤더/링크 오류가 날 수 있습니다.
- NDK에 들어 있는 clang/libclang을 bindgen과 ffigen에도 씁니다. 그래서 apt로 clang을 설치하지 않아도 됩니다.
- **Mac은 zip이 아니라 `.dmg`로 배포됩니다.** `hdiutil attach`로 이미지를 연결합니다(`-nobrowse`: Finder에 띄우지 않음). 그 안의 `AndroidNDK*.app/Contents/NDK`가 실제 NDK라서, 이것을 Linux와 같은 이름(`android-ndk-r28c`)으로 복사합니다. 그러면 `env.sh`와 나머지 명령을 그대로 쓸 수 있습니다.
- NDK 안의 도구 폴더 이름은 Linux가 `linux-x86_64`, Mac이 `darwin-x86_64`입니다. `env.sh`가 OS를 보고 `NDK_HOST_TAG`로 자동 선택합니다.

### 1-4. Android SDK

```bash
curl -fL -o cmdline-tools.zip https://dl.google.com/android/repository/commandlinetools-${OS}-11076708_latest.zip   # OS = linux / mac
mkdir -p android-sdk/cmdline-tools
unzip -q cmdline-tools.zip -d android-sdk/cmdline-tools
mv android-sdk/cmdline-tools/cmdline-tools android-sdk/cmdline-tools/latest
rm cmdline-tools.zip
```
- **SDK:** Gradle이 APK를 만들 때 쓰는 Android 플랫폼(`android.jar`)과 build-tools(aapt2, d8, apksigner)입니다. Android Studio 없이 명령줄 도구(`sdkmanager`)만 받습니다.
- `mv … latest`: `sdkmanager`는 자기가 `cmdline-tools/latest/` 아래에 있어야 SDK 위치를 제대로 인식합니다. 압축을 풀면 `cmdline-tools/cmdline-tools/`가 되므로 이름을 바꿉니다.
- 실제 플랫폼과 build-tools는 1-8에서 `sdkmanager`로 받습니다.
- 파일 이름만 OS별로 다릅니다(`commandlinetools-linux-…` / `commandlinetools-mac-…`). 그래서 `${OS}`로 고릅니다.

### 1-5. vcpkg (CI와 동일 커밋)

```bash
git clone https://github.com/microsoft/vcpkg.git
(cd vcpkg && git checkout 9e593bb18ea69cc5095e012465dcd675a822ed0d && ./bootstrap-vcpkg.sh -disableMetrics)
```
- **vcpkg:** C/C++ 라이브러리(libvpx, opus, aom, ffmpeg 등)를 받아서 빌드해 주는 패키지 관리자입니다(3-1에서 사용).
- **특정 커밋으로 checkout:** CI의 `VCPKG_COMMIT_ID`와 같습니다. 라이브러리 버전이 고정되어 CI와 같은 결과가 나옵니다.
- `bootstrap-vcpkg.sh`: `vcpkg` 실행 파일을 받습니다. `-disableMetrics`: 사용 통계를 Microsoft로 보내지 않습니다.
- Linux와 Mac 모두 같은 명령입니다. Mac에서 vcpkg가 어떤 도구가 없다고 하면 오류 메시지를 알려 주세요. Homebrew는 관리자 권한이 필요해서 쓰지 않습니다.

### 1-6. nasm (vcpkg 호스트용 aom/libvpx 빌드에 필요)

```bash
mkdir -p src && cd src
curl -fL -o nasm-2.16.03.tar.xz https://www.nasm.us/pub/nasm/releasebuilds/2.16.03/nasm-2.16.03.tar.xz
tar xf nasm-2.16.03.tar.xz && cd nasm-2.16.03
./configure --prefix="$(cd ../.. && pwd)/nasm" && make -j"$(getconf _NPROCESSORS_ONLN)" && make install   # tools/nasm 에 설치
cd ../..                 # tools/ 로 돌아감
```
- **왜 필요:** 3-1에서 vcpkg가 빌드 PC용(x64-linux) aom/libvpx도 함께 빌드합니다. 이때 x86 어셈블러인 nasm이 없으면 실패합니다(`Could not find nasm`).
- **왜 소스 빌드:** apt로 설치하면 시스템 전역에 들어갑니다. 그래서 소스를 받아 `--prefix`로 `tools/nasm`에만 설치합니다. PATH는 `env.sh`가 추가합니다.
- `make -j"$(getconf _NPROCESSORS_ONLN)"`: CPU 코어 수만큼 병렬로 빌드합니다. `nproc`은 Mac에 없어서 양쪽에 있는 `getconf`를 씁니다.

### 1-7. 환경변수 파일 `env.sh`

`env.sh`는 0장에서 받은 파일에 들어 있습니다. 이후 모든 단계는 **새 셸에서 작업 폴더로 이동해 `source ./env.sh`를 한 뒤** 실행합니다.
- **왜 `source`:** `./env.sh`처럼 실행하면 별도 셸에서 설정했다가 바로 사라집니다. `source`로 해야 지금 셸에 변수가 남습니다.
- **bash와 zsh 모두 지원합니다.** 자기 위치는 bash에서는 `BASH_SOURCE`, zsh에서는 `%x`로 얻습니다. NDK 헤더 폴더는 와일드카드 대신 `find`로 찾습니다. zsh는 와일드카드에 맞는 파일이 없으면(도구 설치 전) `no matches found` 오류를 내기 때문입니다.
- 셸을 새로 열 때마다 다시 해야 합니다. `~/.bashrc`에 넣지 않은 것은 다른 프로그램에 영향을 주지 않기 위해서입니다.

| 설정 | 이유 |
|---|---|
| `RD_ROOT` | `env.sh` 파일이 있는 폴더 = 작업 폴더. 어디에 받아도 경로가 맞음 |
| `RD_HOST_OS`, `NDK_HOST_TAG` | `uname -s`로 OS를 감지합니다. NDK 도구 폴더 이름이 Linux는 `linux-x86_64`, Mac은 `darwin-x86_64`라서 아래 경로들을 자동으로 바꿉니다. |
| `CARGO_HOME`, `RUSTUP_HOME` | Rust와 cargo 도구를 `tools/`에서 사용 |
| `JAVA_HOME` | Gradle이 쓸 JDK. 미리 지정했으면 그대로 씁니다. 아니면 ① `tools/jdk`(관리자 없이 푼 JDK) ② Linux `/usr/lib/jvm/java-21(또는 17)-openjdk-amd64` / Mac `/usr/libexec/java_home -v 21(또는 17)` 순서로 찾습니다. |
| `GEM_HOME` (Mac만) | CocoaPods 같은 Ruby gem을 시스템 위치(관리자 필요) 대신 `tools/gems`에 설치하고, `tools/gems/bin`을 PATH에 넣습니다. |
| `ANDROID_HOME`/`ANDROID_SDK_ROOT`, `ANDROID_NDK_HOME`/`ANDROID_NDK_ROOT` | Gradle, Flutter, cargo-ndk가 SDK/NDK를 찾는 변수(도구마다 보는 이름이 달라 둘 다 지정) |
| `VCPKG_ROOT`, `VCPKG_DOWNLOADS`, `VCPKG_DEFAULT_BINARY_CACHE` | vcpkg 위치와 다운로드/빌드 캐시를 `tools/`에 둠(기본은 `~/.cache`) |
| `PUB_CACHE`, `GRADLE_USER_HOME`, `ANDROID_USER_HOME` | Dart 패키지, Gradle, Android 설정 캐시를 홈(`~/.pub-cache`, `~/.gradle`, `~/.android`) 대신 `tools/`에 둠 |
| `FLUTTER_ROOT`, `PATH` | 기본 Flutter는 3.24.5. nasm, JDK, cargo, flutter, sdkmanager, adb를 PATH에 추가 |
| `LIBCLANG_PATH` | Rust bindgen이 쓸 libclang = NDK 내장(시스템 libclang이 없거나 불완전해도 되도록) |
| `BINDGEN_EXTRA_CLANG_ARGS_<target>` | bindgen이 PC 헤더(`/usr/include`) 대신 **NDK의 Android 헤더**를 쓰게 함(`--sysroot`). clang 기본 헤더(`stddef.h`) 경로도 지정(`-isystem`). 없으면 `bits/libc-header-start.h` / `stddef.h` 를 찾지 못해 실패합니다(트러블슈팅 참고). |
| `_NDK_CLANG_INC` | NDK clang 기본 헤더 경로. 3-2의 `--llvm-compiler-opts`에서도 사용 |

(전체 내용은 작업 폴더의 `env.sh` 파일을 보세요.)

### 1-8. SDK 패키지, cargo 도구, Flutter 패치

```bash
source ./env.sh          # 작업 폴더에서 실행

# Android SDK (compileSdk 36)
yes | sdkmanager --licenses                                                          # ①
sdkmanager "platform-tools" "platforms;android-36" "build-tools;36.0.0" "platforms;android-35" "build-tools;35.0.0"   # ②

# cargo 도구 (CARGO_HOME=tools/cargo 에 설치됨)
cargo install cargo-ndk --version 3.1.2 --locked                                     # ③
cargo install cargo-expand --version 1.0.95 --locked                                 # ④
cargo install flutter_rust_bridge_codegen --version 1.80.1 --features uuid --locked  # ⑤

# Flutter 초기화 + CI의 "Patch flutter" 단계 (2장에서 소스를 받은 뒤 실행)
flutter --disable-analytics                                                          # ⑥
flutter precache --android                                                           # ⑦
(cd $FLUTTER_ROOT && git apply $RD_ROOT/rustdesk/.github/patches/flutter_3.24.4_dropdown_menu_enableFilter.diff)   # ⑧
```
| 번호 | 이유 |
|---|---|
| ① | SDK 패키지를 받으려면 라이선스 동의가 필요합니다. `yes |`로 모든 질문에 자동으로 동의합니다. |
| ② | `platform-tools`: adb(휴대폰 설치/로그). `platforms;android-36` + `build-tools;36.0.0`: 앱의 `compileSdkVersion 36`(`build.gradle`). 35는 이 PC에서 처음 빌드할 때 함께 받은 것으로, 필수는 아닐 수 있습니다. |
| ③ | `cargo-ndk`: NDK 컴파일러/링커를 자동 연결해 Rust를 Android용으로 빌드합니다(3-3). 버전은 CI의 `CARGO_NDK_VERSION`. |
| ④ | `cargo-expand`: 브리지 생성기가 Rust 매크로를 펼쳐서 함수 목록을 읽을 때 씁니다(CI `bridge.yml`과 같은 버전). |
| ⑤ | `flutter_rust_bridge_codegen 1.80.1`: Dart↔Rust 연결 코드 생성기(3-2). 생성 코드 형식이 버전마다 달라서 CI와 같은 버전으로 고정합니다. `--features uuid`: RustDesk가 세션 ID에 UUID 타입을 쓰기 때문입니다. |
| ⑥ | Flutter 사용 통계를 Google로 보내지 않습니다. |
| ⑦ | Android 빌드에 필요한 Flutter 엔진 파일을 미리 받습니다. 첫 빌드 때 받다가 실패하는 것을 막습니다. |
| ⑧ | CI가 Flutter 3.24.x에 적용하는 패치입니다(드롭다운 메뉴 필터 관련). 공식 빌드와 같은 UI 동작을 얻기 위해 똑같이 적용합니다. 패치 파일이 소스(`rustdesk/.github/patches/`)에 있으므로 **2장 다음에** 실행합니다. 한 번만 적용합니다(두 번 하면 `git apply` 오류). |

---

## 2. 소스 다운로드

**"무엇을 빌드하는지"를 받는 단계입니다.** 실제로 빌드할 RustDesk 소스코드를 작업 폴더 안의 `rustdesk/`로 받습니다.
- `main` 브랜치: 공식 RustDesk 소스(전체 이력) + 우리 수정 커밋 1개(한/영 입력, 외부 전송 차단/릴레이 전용)
- 서브모듈 `libs/hbb_common`: 같은 저장소의 `hbb_common-local` 브랜치(공식 서버, STUN, nip.io, 업데이트 URL 제거)
- `--recurse-submodules`를 빼면 `libs/hbb_common`이 비어서 빌드가 실패합니다.
- 1장(도구 설치)과 순서를 바꿔도 됩니다.

**내 GitHub 저장소에서 받기 (수정본, 권장)**
```bash
source ./env.sh          # 작업 폴더에서 실행
cd $RD_ROOT
# 소스: main = 업스트림 + 수정 커밋 1개. 서브모듈은 같은 저장소의 hbb_common-local 브랜치
git clone -b main --recurse-submodules https://github.com/aha645/rustdesk-local.git rustdesk
git -C rustdesk submodule status     # 45ae7e6 (hbb_common-local) 이면 정상
```
- Private 저장소이므로 `gh auth login`으로 먼저 로그인해야 합니다.

**원본(업스트림)만 받기**
```bash
cd $RD_ROOT
git clone --recurse-submodules https://github.com/rustdesk/rustdesk.git
```

---

## 3. Android 빌드 (arm64-v8a)

Android 앱은 두 부분으로 되어 있습니다.
- **Rust 라이브러리(`librustdesk.so`):** 원격 접속, 화면 전송, 키 입력 전송 같은 실제 기능
- **Flutter(Dart) 화면:** 위 기능을 쓰는 UI

빌드 순서는 **C/C++ 의존성(3-1) → Dart↔Rust 연결 코드(3-2) → Rust 라이브러리(3-3) → APK 패키징(3-4)**입니다.

> **파일 수정에 `sed -i` 대신 `perl -pi -e`를 씁니다.** Mac의 `sed -i`는 문법이 달라서(`sed -i ''` 필요) 같은 명령이 실패합니다. `perl`은 Linux와 Mac에 기본으로 있고 동작이 같습니다. NDK 경로의 `$NDK_HOST_TAG`는 `env.sh`가 OS에 맞게 정합니다.
대상 ABI `arm64-v8a`는 최근 대부분의 64비트 Android 휴대폰입니다. 다른 ABI는 맨 아래 표를 참고하세요.

```bash
source ./env.sh          # 작업 폴더에서 실행 — 도구 경로(tools/)와 빌드용 환경변수 설정
cd $RD_ROOT/rustdesk
git branch --show-current      # 빌드 기준: main(서버에서 받은 경우) 또는 local/privacy-relay-only(작업 PC)
git submodule update           # 서브모듈(libs/hbb_common)을 이 브랜치가 가리키는 커밋으로 맞춤
```
- **브랜치 확인:** `local/ime-toggle`이나 `master`에서 빌드하면 보안 수정이 빠집니다.
- **`git submodule update`:** 브랜치를 바꾼 뒤 이것을 안 하면, 서브모듈이 다른 커밋에 머물러 보안 수정이 빠진 채로 빌드될 수 있습니다.
- 앱의 "빌드 날짜"는 **Rust 라이브러리**(3-3)를 빌드한 시각입니다. Dart만 고치고 3-4만 다시 하면 날짜는 바뀌지 않습니다.

### 3-1. C/C++ 네이티브 의존성 (vcpkg, 처음 약 5분)

```bash
./flutter/build_android_deps.sh arm64-v8a
```
- **무엇을:** 영상/음성 코덱 같은 C/C++ 라이브러리(libvpx, aom, opus, libyuv, ffmpeg 등)를 vcpkg로 Android(arm64)용으로 빌드합니다.
  - 결과는 `$VCPKG_ROOT/installed/arm64-android/`에 들어갑니다.
  - 일부는 빌드 PC용(`x64-linux`)으로도 빌드됩니다. `vcpkg.json`에 host 의존성으로 지정돼 있기 때문입니다.
- **왜:** 3-3에서 Rust 코드가 이 라이브러리들을 링크합니다. 없으면 Rust 빌드가 링크 단계에서 실패합니다.
- 한 번 빌드하면 캐시가 남아서, 다음부터는 거의 바로 끝납니다.

### 3-2. Dart↔Rust 연결 코드 생성 (flutter_rust_bridge, Flutter 3.22.3)

Dart 화면이 Rust 함수를 부르려면 양쪽을 잇는 코드가 필요합니다. 이 코드는 저장소에 포함되지 않아서(`.gitignore`) 직접 생성해야 합니다.
- 입력: `src/flutter_ffi.rs`
- 생성되는 파일: `flutter/lib/generated_bridge*.dart`, `src/bridge_generated*.rs`, `bridge_generated.h`

```bash
export PATH=$RD_TOOLS/flutter-3.22.3/bin:$PATH                              # ①
perl -pi -e 's/extended_text: 14.0.0/extended_text: 13.0.0/g' flutter/pubspec.yaml   # ②
(cd flutter && flutter pub get)                                              # ③
flutter_rust_bridge_codegen --rust-input ./src/flutter_ffi.rs \
    --dart-output ./flutter/lib/generated_bridge.dart \
    --c-output ./flutter/macos/Runner/bridge_generated.h \
    --llvm-path $ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$NDK_HOST_TAG \
    --llvm-compiler-opts="-I$_NDK_CLANG_INC"                                 # ④
cp ./flutter/macos/Runner/bridge_generated.h ./flutter/ios/Runner/bridge_generated.h   # ⑤
git checkout flutter/pubspec.yaml flutter/pubspec.lock                       # ⑥
export PATH=${PATH#$RD_TOOLS/flutter-3.22.3/bin:}                            # ⑦
```
| 번호 | 하는 일 | 이유 |
|---|---|---|
| ① | 이 단계에서만 Flutter **3.22.3** 사용 | 공식 CI(`bridge.yml`)가 연결 코드를 3.22.3으로 생성합니다. 같은 버전을 써야 생성 결과가 APK 빌드(3.24.5)와 맞습니다. |
| ② | `extended_text`를 14 → 13으로 **임시로** 낮춤 | `extended_text 14`는 3.22.3에 들어 있는 Dart보다 새 버전을 요구해서 ③이 실패합니다. CI도 이 단계에서만 같은 `sed`를 씁니다. |
| ③ | Dart 패키지 받기 | 코드 생성기가 Dart 쪽 코드 생성(freezed, build_runner)에 이 패키지들을 씁니다. |
| ④ | 연결 코드 생성 | `--llvm-path`: C 헤더를 읽는 ffigen이 libclang이 필요합니다. apt로 설치하지 않고 NDK에 들어 있는 것을 씁니다. `--llvm-compiler-opts`: NDK libclang은 기본 헤더(`stdbool.h`)를 스스로 못 찾습니다. 그러면 `bool`이 잘못된 타입으로 생성되어 3-4에서 Dart 컴파일이 실패합니다. 그래서 헤더 경로를 직접 지정합니다. |
| ⑤ | 생성된 C 헤더를 iOS 쪽에도 복사 | CI와 동일합니다. Android 빌드에는 쓰이지 않습니다. |
| ⑥ | `pubspec.yaml`/`pubspec.lock` **원복** | ②는 생성용 임시 변경입니다. 원복하지 않으면 3-4의 APK가 원래와 다른 패키지 버전(13)으로 빌드됩니다. 또 git에 수정 파일로 남아 커밋과 rebase를 방해합니다. |
| ⑦ | PATH에서 3.22.3 제거 → 3.24.5로 복귀 | 3-4는 3.24.5로 빌드해야 합니다. `source ./env.sh`를 다시 해도 됩니다. |

확인: `grep "typedef bool" flutter/lib/generated_bridge.dart` 결과가 **없어야** 정상입니다. 결과가 나오면 ④의 `--llvm-compiler-opts`가 빠진 것입니다.

### 3-3. Rust 라이브러리 빌드 (librustdesk.so)

```bash
./flutter/ndk_arm64.sh                                              # ①
# = cargo ndk --platform 21 --target aarch64-linux-android build --locked --release --features flutter,hwcodec

J=flutter/android/app/src/main/jniLibs/arm64-v8a
mkdir -p $J
cp target/aarch64-linux-android/release/liblibrustdesk.so $J/librustdesk.so      # ②
cp $ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$NDK_HOST_TAG/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so $J/   # ③
```
| 번호 | 하는 일 | 이유 |
|---|---|---|
| ① | Rust를 Android arm64용으로 빌드 | `cargo ndk`가 NDK의 컴파일러와 링커, sysroot를 자동으로 연결합니다. `--platform 21`은 최소 Android API 21입니다. `--locked`는 `Cargo.lock` 버전 그대로 빌드합니다(재현성). `--features flutter,hwcodec`는 Flutter UI 연동과 하드웨어 코덱입니다. bindgen이 NDK 헤더를 쓰도록 하는 설정은 `env.sh`의 `LIBCLANG_PATH`, `BINDGEN_EXTRA_CLANG_ARGS_*`에 들어 있습니다. |
| ② | `liblibrustdesk.so` → `jniLibs/arm64-v8a/librustdesk.so`로 복사 | Rust 라이브러리 이름이 `librustdesk`라서 결과 파일이 `liblibrustdesk.so`가 됩니다. 앱은 `System.loadLibrary("rustdesk")`(`ffi.kt`)로 **`librustdesk.so`**를 찾으므로 이름을 바꿉니다. `jniLibs/<ABI>/`에 있는 `.so`는 Gradle이 APK에 자동으로 넣습니다. |
| ③ | NDK의 `libc++_shared.so`도 함께 넣음 | C++로 된 의존성이 NDK의 공유 C++ 런타임을 씁니다. APK에 이 파일이 없으면 앱 실행 시 라이브러리 로드에 실패합니다(`dlopen failed: library "libc++_shared.so" not found`). |

### 3-4. APK 빌드 (Flutter 3.24.5)

```bash
perl -pi -e 's/org.gradle.jvmargs=-Xmx1024M/org.gradle.jvmargs=-Xmx2g/g' flutter/android/gradle.properties   # ①
perl -pi -e 's/signingConfigs.release/signingConfigs.debug/g' flutter/android/app/build.gradle               # ②
cd flutter
flutter build apk --release --target-platform android-arm64 --split-per-abi                             # ③
```
| 번호 | 하는 일 | 이유 |
|---|---|---|
| ① | Gradle 메모리를 1GB → 2GB로 늘림 | 기본값 1GB로는 이 앱의 release 빌드(R8 축소, dex 변환) 중 메모리가 부족해 실패할 수 있습니다. CI도 같은 `sed`를 씁니다. |
| ② | release 빌드를 **디버그 키로 서명**하게 바꿈 | `build.gradle`의 release 서명은 `key.properties`(RustDesk 공식 서명 키)를 읽습니다. 그 키가 없으면 서명할 수 없어 설치 가능한 APK가 나오지 않습니다. CI도 공식 키로 따로 서명하기 전에는 이렇게 디버그 키를 씁니다. 그래서 공식 앱과 서명이 달라, 공식 앱이 깔려 있으면 먼저 지워야 설치됩니다(5-1). |
| ③ | APK 빌드 | `--release`: 최적화 빌드. `--target-platform android-arm64`: arm64용 Dart 코드만 컴파일합니다. `--split-per-abi`: ABI별로 APK를 나눠서 arm64용 APK만 만듭니다(크기 절약). 3-3에서 넣은 `jniLibs`가 포함됩니다. |

**결과물:** `rustdesk/flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`

빌드가 끝나면 **①②에서 `sed`로 바꾼 두 파일을 반드시 원복합니다.**
```bash
cd $RD_ROOT/rustdesk
git restore flutter/android/app/build.gradle flutter/android/gradle.properties     # 빌드용 임시 변경 원복
git status --short                                                                 # 아무것도 안 나오면 정상
cp flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk $RD_ROOT/dist/rustdesk-1.5.3-android-arm64-local.apk
```
- **왜 원복하나:** ①②는 "이 PC에서 빌드하기 위한 설정"이지 소스 수정이 아닙니다.
  - 그대로 두면 git에 수정된 파일로 남습니다. 그러면 `git switch`, `git rebase`가 "커밋하지 않은 변경이 있다"며 거부되거나, 실수로 커밋에 섞여 들어갑니다.
  - 특히 ②가 커밋되면 이후 누가 빌드해도 공식 서명 설정이 사라집니다.
  - 그래서 빌드할 때마다 `sed`로 적용하고, 끝나면 `git restore`로 되돌립니다. CI도 빌드할 때만 같은 `sed`를 적용합니다.
- 설치와 테스트는 5장을 참고하세요.

### 다른 ABI

| ABI | vcpkg 인자 | NDK 스크립트 | Rust target | flutter `--target-platform` | libc++ 경로 |
|---|---|---|---|---|---|
| arm64-v8a | `arm64-v8a` | `ndk_arm64.sh` | `aarch64-linux-android` | `android-arm64` | `aarch64-linux-android` |
| armeabi-v7a | `armeabi-v7a` | `ndk_arm.sh` | `armv7-linux-androideabi` | `android-arm` | `arm-linux-androideabi` |
| x86_64 | `x86_64` | `ndk_x64.sh` | `x86_64-linux-android` | `android-x64` | `x86_64-linux-android` |

---

## 4. Ubuntu x86_64 빌드 (Docker)

Linux 데스크톱 빌드에는 GTK, X11, PulseAudio 같은 개발 헤더가 필요합니다.
이것들을 호스트에 설치하지 않으려고 **Docker 컨테이너 안에서** 빌드했습니다.

- Rust, Flutter, vcpkg는 이미지에 넣지 않고, 호스트의 `tools/`를 마운트해서 그대로 씁니다.
- 컨테이너에는 apt 개발 패키지만 들어갑니다.

### 4-1. Docker 설치 (호스트, 한 번만)

```bash
sudo apt-get update && sudo apt-get install -y docker.io      # ①
sudo usermod -aG docker $USER                                  # ②
sg docker -c 'docker version'                                  # ③
```
| 번호 | 이유 |
|---|---|
| ① | Ubuntu 기본 저장소의 Docker 엔진입니다. 빌드에 필요한 개발 패키지 수십 개 대신 Docker 하나만 시스템에 설치합니다. |
| ② | docker 명령은 원래 root 권한이 필요합니다. `docker` 그룹에 넣으면 sudo 없이 실행할 수 있습니다. 그룹 변경은 **다시 로그인해야** 적용됩니다. |
| ③ | 다시 로그인하기 전에도 `sg docker -c '명령'`으로 docker 그룹 권한을 얻어 실행할 수 있습니다. 서버 버전이 나오면 정상입니다. |

### 4-2. 구성 요약

| 항목 | 선택 | 이유 |
|---|---|---|
| 베이스 이미지 | `ubuntu:22.04` | 결과물이 glibc 2.35 이상(Ubuntu 22.04/24.04, Debian 12)에서 실행됩니다. CI는 18.04 컨테이너를 쓰지만, 컴파일러(gcc 7)가 오래돼서 vcpkg 최신 포트를 빌드하다 깨질 위험이 큽니다. |
| 실행 사용자 | `--user $(id -u):$(id -g)` | 결과 파일이 root 소유로 생기지 않게 합니다. |
| 프로젝트 폴더 | 호스트와 **같은 경로**로 마운트 | `env.sh`의 절대 경로를 그대로 쓰기 위해서입니다. |
| `rustdesk/target` | `tools/target-linux-jammy`를 겹쳐 마운트 | 호스트(24.04, glibc 2.39)에서 만든 build-script 바이너리를 컨테이너(glibc 2.35)가 재사용하면 실행에 실패합니다. |
| `tools/vcpkg/installed` | `tools/vcpkg-installed-jammy`를 겹쳐 마운트 | 호스트에서 빌드한 x64-linux 라이브러리(glibc 2.39 심볼)와 섞이지 않게 합니다. |
| `HOME` | `tools/docker-home` | Flutter/Dart 설정 파일을 프로젝트 안에 둡니다. |
| nasm, libclang | 컨테이너의 apt 버전 사용 | `tools/nasm`은 24.04에서 빌드한 것이고, `LIBCLANG_PATH`(NDK)는 Android용입니다. |
| vcpkg 바이너리 캐시 | `tools/vcpkg-bincache-jammy` | 호스트 캐시와 분리합니다. |

### 4-3. Dockerfile (`docker/Dockerfile.linux`)

패키지 목록은 CI(`flutter-build.yml`의 `build-rustdesk-linux` job)에서 가져왔습니다.

```dockerfile
# RustDesk Linux x86_64 빌드 이미지 (Ubuntu 22.04, glibc 2.35)
# 패키지 목록은 .github/workflows/flutter-build.yml 의 build-rustdesk-linux job 기준.
# Rust / Flutter / vcpkg 는 이미지에 넣지 않고 호스트의 tools/ 를 마운트해서 사용한다.
FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential clang cmake curl git ca-certificates \
        libayatana-appindicator3-dev libasound2-dev libclang-dev \
        libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev \
        libgtk-3-dev libpulse-dev libva-dev \
        libxcb-randr0-dev libxcb-shape0-dev libxcb-xfixes0-dev \
        libxdo-dev libxfixes-dev libssl-dev \
        llvm-dev nasm yasm ninja-build pkg-config python3 \
        rpm unzip zip wget xz-utils file \
        autoconf automake libtool \
    # vcpkg 로 빌드한 opus 를 쓰므로 시스템 libopus-dev 는 제거 (CI 와 동일)
    && (apt-get remove -y libopus-dev || true) \
    && rm -rf /var/lib/apt/lists/*
```

**Dockerfile 주요 내용의 이유**
- `FROM ubuntu:22.04`: 결과 .deb가 Ubuntu 22.04 이상에서 실행되도록 glibc 2.35 기준으로 빌드합니다(4-2).
- `apt-get install …`: CI의 Linux 빌드 job과 같은 개발 패키지입니다. GTK(화면), X11/xcb(캡처/입력), ALSA/PulseAudio(소리), VA-API/GStreamer(코덱), clang/libclang(bindgen), nasm/yasm(코덱 어셈블리), rpm/dpkg(패키징) 용도입니다.
- `--no-install-recommends`, `rm -rf /var/lib/apt/lists/*`: 필요 없는 추천 패키지와 apt 캐시를 빼서 이미지를 작게 유지합니다.
- `apt-get remove libopus-dev`: vcpkg로 빌드한 opus를 링크해야 합니다. 시스템 opus 헤더가 있으면 잘못 섞일 수 있어 CI처럼 제거합니다.
- Rust/Flutter/vcpkg를 이미지에 넣지 않는 이유: 호스트 `tools/`에 이미 받아 둔 것을 마운트해서 재사용하면 이미지가 작고 받는 시간이 줄어듭니다.

### 4-4. 호스트에서 실행하는 스크립트 (`docker/run-linux-build.sh`)

이미지를 빌드한 뒤, 마운트를 구성해서 컨테이너 안의 `build-linux.sh`를 실행합니다.

```bash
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
```

**스크립트 주요 내용의 이유**
- `docker build -t rustdesk-linux-build:jammy …`: Dockerfile로 이미지를 만듭니다. 이미 만들었으면 캐시를 써서 바로 끝납니다.
- `mkdir -p tools/vcpkg-installed-jammy tools/target-linux-jammy tools/docker-home`: 컨테이너 전용 결과 폴더입니다. 호스트(24.04) 빌드 결과와 섞이지 않게 따로 둡니다(4-2).
- `--rm`: 빌드가 끝나면 컨테이너를 지웁니다. 결과는 마운트한 폴더에 남습니다.
- `--user $(id -u):$(id -g)`: 컨테이너 안에서도 내 사용자로 실행합니다. root 소유 파일이 생겨 나중에 지울 수 없게 되는 것을 막습니다.
- `-e HOME=…/tools/docker-home`: Flutter/Dart가 홈에 쓰는 설정을 프로젝트 안에 둡니다. 컨테이너에는 내 홈 폴더가 없기 때문이기도 합니다.
- `-v "$ROOT:$ROOT"`: 작업 폴더를 **같은 경로**로 마운트합니다. `env.sh`와 각종 캐시가 절대 경로를 기록해 두기 때문입니다.
- 겹쳐 마운트 두 개(`…/vcpkg/installed`, `…/rustdesk/target`): 같은 경로에 컨테이너 전용 폴더를 덮어써서, 호스트용 결과물을 컨테이너가 쓰지 않게 합니다.

### 4-5. 컨테이너 안에서 실행되는 빌드 스크립트 (`docker/build-linux.sh`)

CI의 Linux 빌드 단계를 그대로 따릅니다.

| 단계 | 명령 | 이유 |
|---|---|---|
| 준비 | `source env.sh` 후 `PATH`에서 `tools/nasm` 제거, `unset LIBCLANG_PATH` | `tools/nasm`은 24.04(glibc 2.39)에서 빌드해 컨테이너(22.04)에서 안 돌 수 있습니다. `LIBCLANG_PATH`는 Android(NDK)용 설정이라, 데스크톱 빌드는 컨테이너의 시스템 libclang을 씁니다. |
| 준비 | `git config --global --add safe.directory '*'` | 컨테이너 안에서는 폴더 소유자가 다르게 보여 git이 "안전하지 않은 저장소"로 거부합니다. 그 검사를 끕니다(컨테이너 안에서만 적용). |
| 1. vcpkg | `vcpkg install --triplet x64-linux` | 데스크톱(Linux x86_64)용 C/C++ 의존성을 빌드합니다. |
| 2. Rust | `Cargo.toml`을 `cdylib`만 빌드하도록 `sed` → `cargo build --lib --features hwcodec,flutter,unix-file-copy-paste --release` → `git checkout Cargo.toml` | CI와 같습니다. Linux 앱은 공유 라이브러리(`cdylib`)만 쓰므로 staticlib/rlib 빌드 시간을 줄입니다. `unix-file-copy-paste`는 Linux 파일 복사·붙여넣기 기능입니다. `sed`는 빌드용 임시 변경이라 끝나면(실패해도 `trap`으로) 원복합니다. |
| 3·4. Flutter + 패키징 | `flutter precache --linux` → `python3 build.py --flutter --skip-cargo` | `build.py`가 `flutter build linux`를 하고 .deb를 만듭니다. Rust는 2단계에서 이미 빌드해서 `--skip-cargo`로 다시 빌드하지 않습니다. |
| 마무리 | `.deb`를 `dist/…-x86_64-jammy-local.deb`로 이동 | 기준 OS(jammy = 22.04)와 로컬 빌드임을 파일 이름에 표시합니다. |

```bash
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
```

### 4-6. 실행

Mac에서는 Docker Desktop을 설치한 뒤 `./docker/run-linux-build.sh`를 바로 실행합니다. `sg`는 Linux 전용이고, Docker Desktop은 docker 그룹이 필요 없습니다. Intel Mac에서는 컨테이너가 x86_64라서 같은 .deb가 나옵니다(Mac에서는 아직 시험 안 함).
```bash
cd $RD_ROOT
sg docker -c ./docker/run-linux-build.sh 2>&1 | tee tools/docker-linux-build.log
# (docker 그룹에 다시 로그인한 뒤라면) ./docker/run-linux-build.sh
```

- Flutter-Rust 브리지 코드는 3-2에서 생성한 파일을 그대로 씁니다. `flutter_ffi.rs`를 바꿨다면 3-2를 먼저 다시 실행하세요.
- 브랜치는 호스트에서 체크아웃된 것(`local/privacy-relay-only`)으로 빌드됩니다.
- **결과물:** `dist/rustdesk-<버전>-x86_64-jammy-local.deb`
- 실제 빌드 기록 (2026-11-21): Rust 빌드에 9분 10초가 걸렸습니다. 결과는 `rustdesk-1.5.3-x86_64-jammy-local.deb` (27.5MB, amd64)이고, `librustdesk.so`가 요구하는 glibc는 최대 2.35입니다. 공식 서버 주소 문자열은 0건입니다.
- 설치: `sudo apt install ./dist/rustdesk-*-x86_64-jammy-local.deb`

### 4-7. 정리 (Docker 사용 후)

Docker 빌드를 더 쓰지 않을 때만 정리합니다. 남겨 두면 다음 빌드가 캐시 덕분에 빨라집니다.
```bash
sg docker -c 'docker image rm rustdesk-linux-build:jammy ubuntu:22.04'    # 이미지 삭제
rm -rf tools/target-linux-jammy tools/vcpkg-installed-jammy tools/vcpkg-bincache-jammy tools/docker-home
# Docker 자체 제거: sudo apt purge docker.io && sudo rm -rf /var/lib/docker
```

---

## 5. Android 설치와 테스트

### 5-1. 설치
**방법 A: PC에서 adb로 설치**
1. 휴대폰에서 **설정 → 휴대전화 정보 → 소프트웨어 정보 → 빌드번호 7번 터치**로 개발자 옵션을 켭니다.
2. **설정 → 개발자 옵션 → USB 디버깅**을 켭니다.
3. USB로 PC에 연결하고, 휴대폰에 뜨는 "USB 디버깅 허용"을 승인합니다.
```bash
source ./env.sh          # 작업 폴더에서 실행                                    ①
adb devices -l                                                                  # ②
adb install -r $RD_ROOT/dist/rustdesk-1.5.3-android-arm64-local.apk             # ③
adb shell dumpsys package com.carriez.flutter_hbb | grep lastUpdateTime         # ④
```
| 번호 | 이유 |
|---|---|
| ① | `adb`는 `tools/android-sdk/platform-tools/`에 있습니다. `env.sh`가 PATH에 넣어 줍니다. |
| ② | PC가 휴대폰을 인식했는지 확인합니다. `device`면 정상이고, `unauthorized`면 휴대폰에서 "USB 디버깅 허용"을 아직 안 누른 것입니다. 아무것도 안 나오면 케이블/USB 모드를 확인하세요. |
| ③ | APK 설치. `-r`은 이미 설치돼 있으면 **설정을 유지한 채 교체**합니다(같은 서명일 때). |
| ④ | `com.carriez.flutter_hbb`는 RustDesk 앱의 패키지 이름입니다. 마지막 업데이트 시각이 방금 시각이면 새 APK로 바뀐 것입니다. |

**방법 B: 파일로 설치**
- GitHub Releases에서 받은 APK를 휴대폰으로 옮겨 실행합니다.
- 실행하려면 "출처를 알 수 없는 앱 설치"를 허용해야 합니다.

**주의**
- 디버그 키로 서명되어 있습니다. Play 스토어나 공식 RustDesk가 깔려 있으면 서명이 달라서 설치가 실패합니다(`INSTALL_FAILED_UPDATE_INCOMPATIBLE`). 먼저 삭제하세요.
  ```bash
  adb uninstall com.carriez.flutter_hbb
  ```
  삭제하면 앱 설정이 지워집니다.
- adb를 실행하면 홈 디렉터리에 `~/.android`(adbkey)가 생깁니다.

### 5-2. 첫 설정 (휴대폰과 제어받는 PC 모두)
- **설정 → 네트워크 → ID/릴레이 서버**에서 다음 세 값을 입력합니다.
  - **ID 서버:** 자체 hbbs 주소
  - **릴레이 서버:** 자체 hbbr 주소
  - **Key:** 서버의 `id_ed25519.pub` 내용
- 이 빌드는 ID 서버가 없으면 접속을 거부합니다. Key가 없으면 암호화되지 않은 연결이 됩니다.
- 제어받는 PC에도 같은 서버와 Key를 설정합니다. Ubuntu는 4장의 .deb 수정본 설치를 권장합니다.

### 5-3. 테스트 순서 (한/영 입력)
1. 원격지에 접속합니다. 원격지에서 터미널 같은 입력창을 클릭합니다.
2. 키보드 아이콘으로 가상키보드를 엽니다. 보조키 바(Ctrl / Alt / Shift / Win / **한/영**)가 보입니다.
3. **`한/영` 버튼을 길게 누르기** → 한/영 키를 고릅니다(예: Ubuntu에서 오른쪽 Alt를 한/영으로 쓰면 "오른쪽 Alt (Alt_R)") → **테스트 전송**을 누르고 원격지가 전환되는지 확인 → OK
4. **영문 테스트:** 삼성 키보드 영문 자판 → `ls -al` → 엔터
5. **한글 테스트:**
   - `한/영` 버튼으로 원격지를 한글 모드로 바꿉니다.
   - 삼성 키보드를 한글 자판으로 바꿉니다. 삼성 키보드의 한/영 키는 원격지로 가지 않습니다.
   - `안녕하세요`를 입력합니다.
6. **지우기 테스트:** 영문 → `@` → 영문 → 지우기 여러 번(길게 누르기 포함) → 다시 입력합니다. 쓰레기 글자가 붙지 않아야 합니다.
7. 원격지 결과가 이상하면 진단 APK로 로그를 받습니다(아래 "진단 로그로 테스트하는 방법").

| 점검 | 기대 결과 |
|---|---|
| 앱 설정 화면의 빌드 날짜 | 마지막으로 Rust를 빌드한 시각 |
| 설정창 "테스트 전송" | 원격지 한/영 전환 |
| 휴대폰 한글 자판으로 `한` 입력 | 원격지로 `g k s`가 전송되어 `한`으로 조합 |
| 지우기 | 휴대폰 입력과 원격지가 한 글자씩 같이 지워짐 |

---

## 6. macOS 데스크톱 빌드 (Intel x86_64, .dmg)

Mac(Intel)에서 **macOS용 RustDesk 앱(.dmg)**을 만듭니다. 공식 CI의 `build-for-macOS` job(x86_64, `macos-26-intel` 러너)과 `build.py`의 `build_flutter_dmg`를 따랐습니다.

> **아직 실제 Mac에서 끝까지 빌드해 보지 않은 절차입니다.** 막히는 곳이 있으면 오류 메시지를 알려 주세요.

### 6-1. 사전 준비 (한 번만, 관리자 권한 없이)
**① Xcode 확인 (관리자 권한이 필요한 유일한 부분)**
```bash
ls -d /Applications/Xcode.app && export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -version              # "Xcode 16.x / Build version …" 이 나오면 사용 가능
```
- `flutter build macos`는 Xcode(`xcodebuild`)로 앱을 만듭니다. 명령줄 도구(CLT)만으로는 안 되고 **Xcode 앱 전체**가 필요합니다.
- `DEVELOPER_DIR`: `sudo xcode-select -s` 없이 이 셸에서만 Xcode를 쓰게 합니다. 스크립트(6-3)가 자동으로 지정합니다.
- **`xcodebuild -version`이 라이선스 동의를 요구하면** 관리자 권한이 있어야 합니다(`sudo xcodebuild -license accept`). 일반 사용자 계정으로는 할 수 없어서 관리자(IT)에게 한 번 요청해야 합니다. Xcode 설치 자체(App Store)는 정책에 따라 일반 사용자도 가능합니다.

**② CocoaPods (Flutter macOS 플러그인 설치 도구) → `tools/gems`에 설치**
```bash
source ./env.sh                  # Mac 에서는 GEM_HOME=tools/gems, PATH 에 tools/gems/bin 추가
ruby -v
# 시스템 Ruby 가 2.6 이면 (macOS 기본) 호환 버전으로 고정해서 설치
gem install activesupport -v '~> 6.1.0' --no-document
gem install cocoapods -v 1.11.3 --no-document
pod --version
```
- `flutter/macos/Podfile`에 적힌 Flutter 플러그인을 CocoaPods가 내려받아 Xcode 프로젝트에 연결합니다. 없으면 `flutter build macos`가 실패합니다.
- `GEM_HOME=tools/gems`(`env.sh`): gem을 시스템 위치(관리자 필요) 대신 작업 폴더에 설치합니다.
- **버전 고정 이유:** macOS 기본 Ruby는 2.6입니다. 최신 CocoaPods와 그 의존성(`activesupport 7.x`)은 Ruby 2.7 이상을 요구해서 설치가 실패합니다. 그래서 Ruby 2.6에서 동작하는 `cocoapods 1.11.3` + `activesupport 6.1`로 고정합니다(Flutter 3.24가 요구하는 최소 버전 이상). Ruby가 3.x면 `gem install cocoapods --no-document`만 하면 됩니다.
- 이 버전 조합은 실제 Mac에서 아직 시험하지 않았습니다. 설치 오류가 나면 메시지를 알려 주세요.

이 밖에 **1장(Rust, Flutter, vcpkg, nasm, env.sh)**과 **2장(소스 받기)**을 먼저 합니다.
- Mac 데스크톱만 빌드할 때는 1-3(NDK)과 1-4(Android SDK)를 건너뛰어도 됩니다.
- 1-8에서는 cargo 도구 3개와 Flutter 초기화만 하면 됩니다(`sdkmanager`는 생략).

### 6-2. Dart↔Rust 연결 코드 생성
3-2와 같습니다. NDK가 없으면 libclang 경로만 Xcode 것으로 바꿉니다.
```bash
source ./env.sh && cd $RD_ROOT/rustdesk
export PATH=$RD_TOOLS/flutter-3.22.3/bin:$PATH
perl -pi -e 's/extended_text: 14.0.0/extended_text: 13.0.0/g' flutter/pubspec.yaml
(cd flutter && flutter pub get)
flutter_rust_bridge_codegen --rust-input ./src/flutter_ffi.rs \
    --dart-output ./flutter/lib/generated_bridge.dart \
    --c-output ./flutter/macos/Runner/bridge_generated.h \
    --llvm-path "$(cd "$(dirname "$(xcrun --find clang)")/.." && pwd)"
cp ./flutter/macos/Runner/bridge_generated.h ./flutter/ios/Runner/bridge_generated.h
git checkout flutter/pubspec.yaml flutter/pubspec.lock
```
- `--llvm-path …`: Xcode에 들어 있는 clang 도구 폴더(`…/XcodeDefault.xctoolchain/usr`)를 지정합니다. 그 안의 `lib/libclang.dylib`를 씁니다. Homebrew llvm은 관리자 권한이 필요해서 쓰지 않습니다. Xcode의 clang은 자기 기본 헤더를 스스로 찾으므로 `--llvm-compiler-opts`는 필요 없습니다.
- **macOS 빌드에는 `bridge_generated.h`가 꼭 필요합니다.** Xcode 프로젝트(`flutter/macos/Runner`)가 이 헤더로 Rust 함수를 불러옵니다. Android 빌드에서는 쓰이지 않았습니다.
- 나머지 명령의 이유는 3-2 표와 같습니다.

### 6-3. 빌드 (스크립트)
```bash
cd rustdesk-local          # 작업 폴더
./macos/build-macos.sh
```
**결과물:** `dist/rustdesk-1.5.3-macos-x86_64-local.dmg`

스크립트(`macos/build-macos.sh`)가 하는 일과 이유:
| 단계 | 명령 | 이유 |
|---|---|---|
| 준비 | `source env.sh`, macOS가 아니면 중단 | 작업 폴더 경로와 도구 위치를 설정합니다. Linux에서 잘못 실행하는 것을 막습니다. |
| 준비 | `RUSTUP_TOOLCHAIN=1.81`, `rustup toolchain install 1.81` | macOS 의존성 `cidre`가 Rust 1.81 이상을 요구합니다(CI의 `MAC_RUST_VERSION`). 환경변수로 이 빌드에만 적용하므로, Android 빌드는 계속 1.75를 씁니다. |
| 준비 | `DEVELOPER_DIR=/Applications/Xcode.app/…`, `xcodebuild -version` 확인 | `sudo xcode-select -s` 없이 Xcode를 지정합니다. 라이선스 미동의 등으로 실행할 수 없으면 원인을 보여 주고 멈춥니다. |
| 준비 | `LIBCLANG_PATH=<Xcode 도구 폴더>/lib` | `env.sh`의 `LIBCLANG_PATH`는 Android용(NDK)입니다. macOS 대상 bindgen은 Xcode에 들어 있는 libclang을 씁니다. CI는 Homebrew llvm을 쓰지만, 관리자 권한 없이 하기 위해 바꿨습니다. |
| 준비 | `pod` 확인 | CocoaPods가 없으면 빌드 중간에 실패하므로 먼저 확인합니다(6-1 ②). |
| 준비 | `git submodule update` | 서브모듈이 현재 브랜치의 보안 수정 커밋을 가리키게 합니다. |
| 1 | `vcpkg install --triplet x64-osx` | 코덱 등 C/C++ 의존성을 macOS(Intel)용으로 빌드합니다. |
| 2 | `binding.dart`의 `_setFramesEnabledState(false);` 주석 처리 | CI의 "Workaround for flutter issue"와 같은 수정입니다(Flutter 이슈 #133533 우회, 공식 macOS 빌드에만 적용됨). 이미 적용돼 있으면 건너뜁니다. Flutter SDK 파일을 고치므로 같은 Mac의 다른 Flutter 빌드에도 영향이 있습니다. |
| 2 | 드롭다운 패치(`git apply`) | 1-8 ⑧과 같은 CI 패치입니다. 이미 적용돼 있으면 건너뜁니다. |
| 3 | 브리지 파일 존재 확인 | 6-2를 빠뜨리면 빌드 중간에 알기 어려운 오류가 나서, 먼저 확인하고 멈춥니다. |
| 3 | `./build.py --flutter --hwcodec --unix-file-copy-paste` | CI와 같은 옵션입니다. `build.py`가 이렇게 처리합니다. ① `MACOSX_DEPLOYMENT_TARGET=10.14 cargo build --release`(macOS 10.14 이상에서 실행되게) ② `liblibrustdesk.dylib` → `librustdesk.dylib`로 복사 ③ `flutter build macos --release`(Intel만 빌드: `FLUTTER_XCODE_ARCHS=x86_64`) ④ `service` 실행 파일을 `RustDesk.app` 안에 복사 |
| 4 | 임시 폴더에 `RustDesk.app` + `Applications` 바로가기 → `hdiutil create -format UDZO` | 앱을 "Applications로 끌어다 놓기" 형태의 압축 .dmg로 묶습니다. CI는 Homebrew의 `create-dmg`를 쓰지만, macOS 기본 도구인 `hdiutil`로 관리자 권한 없이 만듭니다(아이콘 배치 같은 꾸밈만 없음). |

### 6-4. 설치와 주의사항
- **설치 위치:** `/Applications`에 복사하려면 관리자 권한이 필요할 수 있습니다. 일반 사용자는 **`~/Applications`**(홈 폴더의 응용 프로그램, 없으면 만들기)에 끌어다 놓으면 됩니다.
- **서명되지 않은 앱입니다.** Apple 개발자 인증서로 서명/공증하지 않아서, 처음 실행하면 Gatekeeper가 막습니다.
  - Finder에서 `RustDesk.app`을 **우클릭 → 열기**로 한 번 승인합니다.
  - 또는 `xattr -dr com.apple.quarantine ~/Applications/RustDesk.app`을 실행합니다. 인터넷에서 받은 파일 표시를 지우는 명령입니다(본인 파일이라 관리자 불필요).
- 이 Mac에서 **다른 PC를 제어하는 용도**라면 위까지만 하면 됩니다.
- 이 Mac이 **원격 제어를 받으려면** 시스템 설정 → 개인정보 보호 및 보안에서 **화면 기록**과 **손쉬운 사용** 권한을 줘야 합니다. 이 변경과 RustDesk의 백그라운드 서비스 설치는 macOS에서 관리자 인증을 요구할 수 있습니다.
- 5-2처럼 **ID 서버, 릴레이 서버, Key**를 설정합니다. 이 빌드도 외부 전송 차단과 릴레이 전용이 적용됩니다.
- `dist/`의 .dmg는 GitHub Releases에 올리면 됩니다("빌드 결과물" 참고).

---

## 로컬 수정: 한/영 전환 (`[LOCAL] ime-toggle`)

### 배경
- **데스크톱 클라이언트**는 한/영이 함께 인쇄된 물리 키보드를 씁니다.
  - 클라이언트 PC는 영문 상태 그대로 두고 **영문 키(`g k s`)**를 보냅니다.
  - 원격지 IME가 한글 모드면 원격지에서 `한`으로 조합됩니다.
- **Android 클라이언트**는 가상키보드를 씁니다.
  - 한글을 치려면 휴대폰 자판을 한글로 바꿔야 하고, 그러면 휴대폰이 조합한 **한글 글자**가 입력창에 들어옵니다.
  - 그 한글 글자를 원격지로 그대로 보내면, 원격지 IME 기준의 키 입력이 아니어서 제대로 입력되지 않습니다.
- 그래서 휴대폰에서 입력된 한글을 **데스크톱 키보드에서 눌렀을 영문 키(두벌식)로 바꿔서** 보냅니다.

### 동작
| 항목 | 동작 |
|---|---|
| 원격지 한/영 전환 | 하단 보조키 바의 **`한/영` 버튼으로만** 합니다. 설정한 키를 원격지로 보냅니다. |
| 가상키보드의 한/영 키 | 휴대폰 자판만 바뀌고, **원격지로는 보내지 않습니다.** 키 이벤트가 오면 버립니다. |
| 한글 입력 | 두벌식 키로 변환해서 보냅니다(`한` → `g k s`, `안녕하세요` → `dkssudgktpdy`). 조합 중에는 바뀐 자모 키만 보냅니다(`한`→`하나`이면 `k`). |
| 지우기 | 휴대폰 입력창이 실제로 지운 만큼 백스페이스를 보냅니다. 원격지에서 조합 중인 글자는 자모 단위로 지웁니다. |
| 영문, 숫자, 기호 | 해당 키를 그대로 보냅니다(Space, Enter 포함). |
| 전송 순서 | 앞 키가 처리된 뒤 다음 키를 보냅니다. FFI 호출이 스레드 풀에서 실행되어 순서가 바뀔 수 있기 때문입니다. |
| modifier 한/영 키 | 오른쪽 Alt처럼 modifier를 한/영 키로 쓰면 누름/뗌을 따로 보냅니다. Linux 피제어측은 modifier의 press를 "뗌"으로만 처리합니다(`src/server/connection.rs` `is_press`). |

**설정** (보조키 바 `한/영` 버튼을 길게 누름): 아래 둘 중 하나를 골라 적용합니다.
- **목록:** 한/영(Hangul), 오른쪽 Alt(Alt_R), 오른쪽 Ctrl(Control_R), 오른쪽 Win(Super_R), Shift+Space, Ctrl+Space, Win+Space, Caps Lock
- **직접 입력:** X keysym 이름. 조합은 `+`로 연결합니다(예: `Alt_R`, `Super_R`, `ctrl+space`). 레거시 키 프로토콜로 보낼 수 있는 키만 받습니다.
- 테스트 전송으로 바로 확인할 수 있습니다.

**사용 순서**
1. `한/영` 버튼 → 원격지 IME를 한글 모드로 맞춥니다.
2. 휴대폰 자판을 한글로 바꿉니다.
3. 입력합니다.
4. 영문으로 돌아갈 때는 두 쪽을 모두 영문으로 바꿉니다.

원격지 상태는 앱이 알 수 없으므로 사용자가 맞춥니다. 원격지 IME는 두벌식이어야 합니다.

> Ubuntu GNOME에서는 Super_R을 누르면 개요(Activities) 화면이 열립니다. 이런 경우 오른쪽 Alt 등을 쓰세요.

### 변경 파일 (Rust는 변경 없음 → 수정 후 3-4 APK 빌드만 다시 하면 됨)
| 파일 | 내용 |
|---|---|
| `flutter/lib/common/ime_toggle.dart` (신규) | `ImeToggle`: 키 설정과 전송, 순차 큐, 언어 전환 키 버리기, 설정창, 진단 로그. `HangulKeyInput`: 두벌식 변환 |
| `flutter/lib/models/input_model.dart` | `handleKeyEvent` 앞부분에 연결 코드 3줄(진단 로그 / 언어 전환 키 버림 / 가상키보드 Backspace를 입력창에 넘김) |
| `flutter/lib/mobile/pages/remote_page.dart` | 보조키 바 `한/영` 버튼, 입력창 변경 시 `HangulKeyInput.handle` 호출, 설정창이 열려 있으면 숨은 입력창이 포커스를 가져가지 않게 함 |

### 진단 로그로 테스트하는 방법
`IME_DEBUG` 빌드에서만 입력창 변화, 받은 키 이벤트, 원격지로 보낸 키를 logcat에 `[ime-dbg]`로 남깁니다. 일반 빌드에는 들어가지 않습니다. **입력한 글자가 로그에 남으니 비밀번호는 입력하지 마세요.**

```bash
source ./env.sh          # 작업 폴더에서 실행
cd $RD_ROOT/rustdesk && git submodule update        # 브랜치: main(서버에서 받은 경우) 또는 local/privacy-relay-only

# 1) 진단용 APK 빌드 (일반 빌드와 같고 --dart-define=IME_DEBUG=true 만 추가)
perl -pi -e 's/org.gradle.jvmargs=-Xmx1024M/org.gradle.jvmargs=-Xmx2g/g' flutter/android/gradle.properties
perl -pi -e 's/signingConfigs.release/signingConfigs.debug/g' flutter/android/app/build.gradle
(cd flutter && flutter build apk --release --target-platform android-arm64 --split-per-abi --dart-define=IME_DEBUG=true)
git restore flutter/android/app/build.gradle flutter/android/gradle.properties
cp flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk $RD_ROOT/dist/rustdesk-1.5.3-android-arm64-local-imedebug.apk

# 2) 휴대폰: 개발자 옵션 > USB 디버깅 켜고 PC 연결, "USB 디버깅 허용" 승인
adb devices -l                       # device 로 보여야 함 (unauthorized 면 휴대폰에서 허용)
adb shell settings get secure default_input_method   # 사용 중인 키보드 확인 (삼성: honeyboard)
adb install -r $RD_ROOT/dist/rustdesk-1.5.3-android-arm64-local-imedebug.apk

# 3) 로그 기록 시작 → 휴대폰에서 재현 → Ctrl+C
adb logcat -c
adb logcat -v time -s flutter:V | grep --line-buffered "ime-dbg" | tee $RD_ROOT/tools/ime-debug.log
```
| 명령 | 이유 |
|---|---|
| `--dart-define=IME_DEBUG=true` | 진단 로그는 `bool.fromEnvironment('IME_DEBUG')` 상수로 켜집니다. 일반 빌드에서는 `false`라 로그 코드가 컴파일 단계에서 아예 빠집니다(입력 내용이 남지 않게). |
| 진단 APK를 따로 `…-imedebug.apk`로 저장 | 일반 APK와 섞이지 않게 합니다. 진단 APK는 배포(릴리스)하지 않습니다. |
| `adb shell settings get secure default_input_method` | 휴대폰이 쓰는 키보드 앱을 확인합니다. 키보드마다 지우기/조합 동작이 달라서 문제를 볼 때 필요합니다. |
| `adb logcat -c` | 휴대폰에 쌓여 있던 예전 로그를 지워서, 이번 테스트 로그만 남깁니다. |
| `adb logcat -v time -s flutter:V` | 시각을 붙여서(`-v time`) Flutter 앱 로그(`flutter` 태그)만 봅니다. Dart의 `debugPrint`는 이 태그로 나옵니다. |
| `grep --line-buffered "ime-dbg"` | 진단 로그만 고릅니다. `--line-buffered`가 없으면 출력이 버퍼에 쌓여 파일에 늦게 기록됩니다. |
| `tee …/ime-debug.log` | 화면에 보이면서 동시에 파일로 저장합니다(나중에 분석용). |

**로그 형식** (`ime_toggle.dart`의 `ImeToggle.log` / `logKeyEvent`, `HangulKeyInput.handle`, `enqueueKey`)

| 로그 | 뜻 |
|---|---|
| `TEXT -"지운 글자" +"추가된 글자" composing=… tail="입력창 끝 8글자"` | 휴대폰 숨은 입력창의 변화. `HangulKeyInput.handle`에서 기록 |
| `KEYEVENT KeyDownEvent logical="Backspace" physical=0x1100000043` | 앱이 받은 키 이벤트. `physical`이 `0x11…`이면 가상키보드에서 온 것(물리 키보드는 `0x0007…`) |
| `SEND key=VK_BACK` / `SEND key=g` | 이 기능이 원격지로 보낸 키(순차 큐). 기존 경로(`legacyKeyboardMode`)로 나간 키는 여기 찍히지 않음 |

판단 방법:
- `TEXT`의 추가/삭제와 `SEND`가 1:1로 맞으면 정상입니다.
- `KEYEVENT`만 있고 `TEXT`가 없으면 입력창은 그대로인데 원격지로만 키가 간 것입니다. 이러면 어긋남이 생깁니다.

### 실제로 찾은 문제: 쓰레기 글자가 붙고 지워지지 않음 (2026-11-25, Galaxy S24 + 삼성 키보드)
`tools/ime-debug.log`에서 확인한 순서입니다.
```
07:20:08 TEXT -"" +"@"                       SEND @            ← 정상
07:20:11 KEYEVENT Backspace (0x1100000043)                     ← 지우기가 "키 이벤트"로 옴, TEXT 없음
07:20:15 TEXT -"s -@" +"ls-a@"   SEND BS×4, l s - a @           ← 휴대폰 커서가 '@' 앞으로 밀려 있음
07:20:30~32 KEYEVENT Backspace ×12                             ← 길게 누름: 키 이벤트만, 입력창은 그대로
07:20:37 TEXT -"111lspwspwdll@" +"l111lspwspwdll@"  SEND BS×14 + 15글자  ← 이전 내용 통째로 재전송
```
- **원인**
  - 삼성 키보드는 기호/영문 입력 뒤 지우기를 **키 이벤트**로 보냅니다(`remote_page.dart:757` 주석에도 "ko/zh/ja input method: the button will trigger onKeyEvent"라고 되어 있음).
  - 기존 코드(`input_model.dart:970` `legacyKeyboardMode(e)` → `return KeyEventResult.handled`)는 이 이벤트를 **원격지로만 보내고 휴대폰 입력창은 지우지 않습니다.**
  - 그래서 키보드가 아는 커서 위치와 실제 입력창이 어긋납니다. 이후 입력이 엉뚱한 위치에 들어가고, 앱은 바뀐 부분을 맞추려고 이전 내용을 통째로 다시 보냅니다. 지우기를 눌러도 다음 입력 때 내용이 되살아납니다.
- **수정** (`ime_toggle.dart` `ImeToggle.passToTextField`, `input_model.dart:852`)
  - 가상키보드(`physical` `0x11…`)의 Backspace 키 이벤트는 `KeyEventResult.ignored`로 돌려서 **휴대폰 입력창이 지우게** 합니다.
  - 그 변화는 `HangulKeyInput.handle`이 백스페이스로 보냅니다. 물리 키보드의 Backspace는 이전과 같습니다.
- **확인:** 진단 APK로 같은 동작을 했을 때 `KEYEVENT Backspace` 다음에 바로 `TEXT -"x"` / `SEND key=VK_BACK`이 따라오면 정상입니다.

### 그 밖에 확인해서 고친 것
| 증상 | 원인 | 수정 |
|---|---|---|
| Super_R / 오른쪽 Alt를 보내도 전환 안 됨 | Linux 피제어측이 modifier의 press를 뗌으로만 처리 | modifier는 누름/뗌을 따로 전송 |
| 키가 섞여서 도착 | `sessionInputKey`가 `FfiCallMode::Normal`(스레드 풀)이라 순서 보장이 안 됨 | 순차 큐 |
| 한글/영문이 반대로 나옴 | (예전 버전) 원격지 상태를 접속마다 "영문"으로 가정해서 자동 전환 | 자동 전환/상태 추적 제거, 버튼으로만 전환 |
| 설정창 콤보박스가 뒤에 가려짐, 입력란에 입력 안 됨 | 원격 화면 대화상자는 오버레이 층에 그려짐 / 키보드가 올라오면 원격 화면이 숨은 입력창으로 포커스를 가져감 | 라디오 목록으로 변경 / 설정창이 열려 있는 동안 포커스를 가져가지 않음 |
| 이전 내용이 붙어서 입력 | (중간 버전) 단어가 확정될 때 입력창을 비운 직후 키보드가 보낸 처리가 다시 적용됨 | 입력창 비우기 되돌림 |

## 로컬 수정: 외부 전송 차단 + 릴레이 전용 (`[LOCAL] privacy / relay-only`)

브랜치 `local/privacy-relay-only`(서브모듈 `libs/hbb_common`도 같은 이름의 브랜치)에 들어 있습니다.
목적은 세 가지입니다.

1. 앱이 rustdesk.com이나 제3자 서비스로 어떤 정보도 보내지 않게 한다.
2. 업데이트 확인을 하지 않는다.
3. 직접 지정한 ID/릴레이 서버를 거치는 **릴레이 연결로만** 동작하게 한다.

### 외부 전송 차단

| 항목 | 원래 동작 | 수정 | 파일 |
|---|---|---|---|
| 업데이트 확인 | 앱 시작 시 `api.rustdesk.com/version/latest`로 OS, OS 버전, 아키텍처, **device_id**(CPU·메모리·RustDesk ID·MAC으로 만든 SHA-512 지문) 전송. 사용자 서버를 지정해도 전송됨 | Dart `checkUpdate()`, `check_software_update()`, `do_check_software_update()`(데스크톱 자동 업데이트 포함) 비활성화, URL 제거 | `flutter/lib/common.dart`, `src/common.rs`, `hbb_common/src/lib.rs` |
| 공식 ID 서버 | ID 서버를 비워 두면 `rs-ny.rustdesk.com` 사용. 예전에 저장된 서버나 서버가 내려준 목록으로도 fallback | 공식 서버 목록을 비우고, **지정한 서버만** 사용 (없으면 빈 값) | `hbb_common/src/config.rs` |
| 공식 API 서버 | ID 서버를 비워 두면 `admin.rustdesk.com` | 기본값 제거, `*.rustdesk.com` API는 무조건 차단 | `src/common.rs` |
| `ID@public` 접속 | 공식 서버로 접속 | 차단 (`*.rustdesk.com` 서버 지정도 차단) | `src/client.rs` |
| 제3자 STUN IPv6 조회 | 앱 시작 시 Cloudflare/Google/antisip/nextcloud STUN에 조회 (설정과 무관) | `test_ipv6()` 비활성화, WebRTC 기본 STUN 목록 제거 | `src/common.rs`, `hbb_common/src/webrtc.rs` |
| nip.io DNS | 릴레이가 IPv4 주소이고 ID 서버와 IPv6로 연결되면 `<IP>.nip.io` 조회 후 그 응답을 신뢰 | 제거 | `hbb_common/src/socket_client.rs` |
| LAN 검색 | 같은 LAN의 누구에게나 ID, 호스트명, 사용자명, MAC 응답 | 응답과 브로드캐스트 모두 비활성화 | `src/lan.rs` |

> 앱 안의 rustdesk.com 문서/개인정보 링크는 사용자가 직접 눌렀을 때 브라우저로 여는 것이라 그대로 두었습니다.

### 릴레이 전용

| 항목 | 수정 | 파일 |
|---|---|---|
| ID 서버 미설정 | 접속 거부: "ID/Relay server is not configured" | `src/client.rs` |
| 제어하는 쪽 | 항상 force relay (`peer_relay = true`) | `src/client.rs` |
| IP / `도메인:포트` 직접 접속 | 차단 | `src/client.rs` |
| TCP/UDP/IPv6 홀펀칭, WebRTC | 모두 비활성화 (`get_*_punch_enabled`, `get_webrtc_enabled` → false) | `src/common.rs` |
| 제어받는 쪽(피제어측) | 펀치 요청에 항상 릴레이로 응답, WebRTC 응답 안 함 | `src/rendezvous_mediator.rs` |
| IP 직접 접속 서버(21118) | 항상 꺼짐 | `src/rendezvous_mediator.rs` |

### 확인 결과
Android 빌드의 `librustdesk.so`에서 문자열을 검색한 결과입니다.

| 주소 | 개수 |
|---|---|
| `rs-ny.rustdesk.com` | 0 |
| `api.rustdesk.com/version` | 0 |
| `admin.rustdesk.com` | 0 |
| `stun.l.google.com`, `stun.cloudflare.com` | 0 |
| `nip.io` | 오류 메시지 문자열만 남음 |

### 사용할 때 주의할 점
- 휴대폰과 PC **양쪽 모두** 설정 → 네트워크에서 ID 서버, 릴레이 서버, **Key**를 입력해야 합니다.
- Key는 서버의 `id_ed25519.pub` 내용입니다. 비워 두면 암호화되지 않은 연결이 됩니다(아래 보안 조사 참고).
- 서버(hbbs)는 `-r <릴레이주소>:21117`로 실행합니다. 포트 21115–21117/TCP와 21116/UDP를 엽니다.
- IPv6 전용 네트워크에서는 릴레이를 IP가 아니라 **도메인**으로 지정해야 합니다(nip.io를 제거했기 때문).

---

## 보안 조사 결과 (업스트림 `e0f1154f7` 기준, 2026-11-21)

질문: "ID/릴레이 서버를 자체 도커 서버로 지정하면, 원래 기본 서버로 사용자 정보가 전송되지 않는가?"
코드 경로를 읽고 판단한 결과입니다. 패킷 캡처나 공격 재현은 하지 않았습니다.

### 1. 지정한 서버로만 가는 것 (업스트림 그대로도 안전)
- **ID 서버:** 사용자 서버를 지정하면 그것만 씁니다(`config.rs:get_rendezvous_server`).
- **릴레이:** 내 설정 → ID 서버가 알려준 릴레이 → ID 서버 포트+1 순서로 고릅니다. **릴레이 접속에 실패하면 오류로 끝나고, 공식 서버로 넘어가는 코드는 없습니다**(`client.rs:request_relay`, `create_relay`).
- **시스템 정보 하트비트:** 호스트명, 사용자명 등을 보내지만 `*.rustdesk.com`으로는 보내지 않도록 막혀 있습니다(`hbbs_http/sync.rs:heartbeat_url`).
- **WebRTC, UDP/IPv6 펀칭:** 사용자 서버를 쓰면 기본으로 꺼집니다(`common.rs:get_local_option`).

### 2. 서버 설정과 무관하게 외부로 나가는 것 (업스트림) → 이 브랜치에서 모두 제거
1. 업데이트 확인 → `api.rustdesk.com`. OS 정보와 기기 고유 지문(`device_id`)을 보냅니다. 업데이트 판단에 쓰이는 것은 응답의 URL뿐이라 `device_id`는 필요 없습니다.
2. 제3자 STUN 서버 4곳에 IPv6 조회. 앱 시작 시 실행되며, 사용자 서버 기본 설정에서는 결과를 쓰지도 않습니다.
3. `nip.io` DNS 조회. 릴레이 IP가 제3자에게 알려지고, 그 응답을 그대로 믿고 접속합니다.

### 3. 보안상 약한 부분 (업스트림)

| 심각도 | 내용 | 이 브랜치 | 대응 |
|---|---|---|---|
| **높음** | **Key를 비워 두면 종단 간 암호화 없이 평문으로 연결됩니다.** 화면, 키 입력, 클립보드가 릴레이에 노출됩니다(`client.rs:secure_connection`의 non-secure 경로). | 그대로 | **Key를 꼭 입력하세요** |
| 중간 | **평문 강제 전환 여지.** 피제어측은 상대가 키를 안 보내도 평문으로 진행합니다(`server.rs:identity_handshake`). 클라이언트도 서명된 키가 없거나 검증에 실패하면 평문으로 진행합니다. 기본 연결 경로에서는 ID 서버와 주고받는 메시지가 암호화되지 않아서, 중간에서 조작할 수 있는 공격자라면 평문 연결을 유도할 수 있어 보입니다(재현 안 함). | 그대로 | 접속 화면의 보안(자물쇠) 표시가 secure인지 확인 |
| 낮음 | API 서버 주소가 자동으로 `http://서버:21114`(평문)가 됩니다. 오픈소스 hbbs는 이 포트를 쓰지 않습니다. | 그대로 | API를 쓴다면 `https://`로 지정 |
| 낮음 | WebSocket 옵션을 켜면 `ws://`(평문)로 연결하면서 키 교환도 건너뜁니다. 기본은 꺼짐입니다. | 그대로 | 켜지 않기 |
| 정보 | LAN 검색이 ID, 호스트명, 사용자명, MAC을 LAN에 노출합니다. | **비활성화** | - |

### 4. "서버를 껐는데도 접속됐다" 현상
- 코드상으로는 ID 서버가 꺼져 있으면 새 연결이 실패해야 합니다(`client.rs:_start_inner`, `socket?`).
- 그런데도 접속된다면 다음 중 하나일 가능성이 큽니다.
  - 기존 P2P 연결이 살아 있었음
  - IP로 직접 접속함
  - **양쪽 기기가 사실은 공식 서버를 쓰고 있었음**(서버 설정이 저장·반영되지 않음)
- 확인 방법:
  - 서버를 끈 상태에서 메인 화면의 연결 상태가 "준비됨"이면 그 기기는 다른 서버에 붙어 있는 것입니다.
  - `adb logcat | grep -i "rendezvous server:"`를 실행하면 실제로 붙은 서버 주소가 찍힙니다.
- 이 브랜치에서는 공식 서버 fallback, IP 직접 접속, P2P가 모두 제거되어 이런 경로가 없습니다.

### 남은 과제 (선택)
- Key가 설정돼 있으면 평문 연결을 거부하도록 수정 (평문 강제 전환 차단)
- 설정 화면에서 의미가 없어진 항목 숨기기 (업데이트 확인, WebRTC, LAN 검색 등)

---

## git 관리

### 브랜치 구조
```
rustdesk (메인 저장소)
  master                           업스트림
   └─ local/ime-toggle             97d0f2222 … cb6a3fe68  한/영 기능 (커밋 여러 개, git log 참고)
       └─ local/privacy-relay-only dd62f9860  외부 전송 차단 + 릴레이 전용   ← 빌드 기준

libs/hbb_common (서브모듈)
  local/privacy-relay-only         45ae7e6    공식 ID 서버·STUN·nip.io·업데이트 URL 제거
```
- `local/privacy-relay-only`에는 **한/영 기능이 포함**되어 있습니다. **빌드는 항상 이 브랜치에서** 합니다. `local/ime-toggle`만 빌드하면 보안 적용이 빠집니다.
- 한/영 기능을 고칠 때는 `local/ime-toggle`에 커밋한 뒤 `git switch local/privacy-relay-only && git rebase local/ime-toggle && git submodule update`를 실행합니다.
- 메인 저장소 커밋이 서브모듈 커밋(`45ae7e6`)을 가리킵니다. 브랜치를 바꾼 뒤에는 `git submodule update`를 실행하세요.
- 서브모듈의 로컬 커밋은 원격(rustdesk/hbb_common)에 없습니다. 새로 clone한 소스에는 아래 패치로 적용해야 합니다.

### 실제로 사용한 git 명령 (작업 기록)

**1) 처음 브랜치 만들기 (2026-11-21)**
```bash
cd rustdesk
# 빌드 때 sed 로 바꾼 파일은 커밋하지 않으므로 먼저 원복
git restore flutter/android/app/build.gradle flutter/android/gradle.properties

# 한/영 기능 브랜치: master 에서 분기 후 커밋
git switch -c local/ime-toggle
git add flutter/lib/common/ime_toggle.dart flutter/lib/models/input_model.dart \
        flutter/lib/mobile/pages/remote_page.dart \
        flutter/android/app/src/main/kotlin/com/carriez/flutter_hbb/MainActivity.kt
git commit -m "[LOCAL] ime-toggle: ..."

# 보안 브랜치: 한/영 브랜치 위에서 분기 (그래서 한/영 기능을 포함)
git switch -c local/privacy-relay-only

# 서브모듈(hbb_common)에도 같은 이름의 브랜치를 만들고 먼저 커밋
git -C libs/hbb_common switch -c local/privacy-relay-only
git -C libs/hbb_common add -A
git -C libs/hbb_common commit -m "[LOCAL] privacy: ..."

# 메인 저장소 커밋: 서브모듈이 가리키는 커밋(포인터)도 함께 커밋
git add libs/hbb_common src/client.rs src/common.rs src/lan.rs src/rendezvous_mediator.rs flutter/lib/common.dart
git commit -m "[LOCAL] privacy + relay-only: ..."
```

**2) 한/영 기능을 고칠 때마다 반복한 순서** (2026-11-21 ~ 11-25, 여러 번)
```bash
cd rustdesk
git status --short                          # 작업 트리가 깨끗한지 확인 (sed 변경은 이미 원복된 상태여야 함)
git switch local/ime-toggle                 # 한/영 브랜치로 이동
git submodule update                        # 서브모듈을 이 브랜치가 가리키는 커밋(원본)으로 맞춤
#   ... flutter/lib/common/ime_toggle.dart 등 수정 ...
git add flutter/lib/common/ime_toggle.dart flutter/lib/mobile/pages/remote_page.dart
git commit -m "[LOCAL] ime-toggle: <수정 내용>"

git switch local/privacy-relay-only         # 보안 브랜치로 이동 (이 시점엔 아직 방금 커밋이 없음)
git rebase local/ime-toggle                 # ★ 보안 커밋을 최신 한/영 브랜치 위로 옮김
git submodule update                        # 서브모듈을 보안 커밋(45ae7e6)으로 다시 맞춤
git merge-base --is-ancestor local/ime-toggle local/privacy-relay-only && echo "rebase OK"   # 포함 여부 확인
git log --oneline -3                        # 맨 위: privacy, 그 아래: 방금 한/영 커밋
```
- `rebase`를 빼먹고 보안 브랜치에서 빌드하면, **방금 고친 한/영 내용이 빠진 APK**가 나옵니다.
- 보안 커밋이 만지는 파일(`src/*.rs`, `flutter/lib/common.dart`)과 한/영 커밋이 만지는 파일이 겹치지 않아서, rebase 충돌은 없었습니다.

**3) 빌드할 때 (항상 `local/privacy-relay-only`에서)**
```bash
git branch --show-current                   # local/privacy-relay-only 인지 확인
perl -pi -e 's/org.gradle.jvmargs=-Xmx1024M/org.gradle.jvmargs=-Xmx2g/g' flutter/android/gradle.properties
perl -pi -e 's/signingConfigs.release/signingConfigs.debug/g' flutter/android/app/build.gradle
(cd flutter && flutter build apk --release --target-platform android-arm64 --split-per-abi)
git restore flutter/android/app/build.gradle flutter/android/gradle.properties   # 빌드용 변경 원복
git status --short                          # 아무것도 안 나와야 정상
```

**4) 확인용 명령**
```bash
git log --oneline --graph -8 local/privacy-relay-only      # 커밋 쌓인 모양
git diff --stat local/ime-toggle local/privacy-relay-only  # 두 브랜치 차이 = 보안 커밋 파일만 나와야 함
git -C libs/hbb_common log --oneline -1                    # 서브모듈 = [LOCAL] privacy 커밋
git log -1 --format=%B                                     # 커밋 메시지 확인
```

### GitHub 업로드 (저장소 1개: `aha645/rustdesk-local`, Private)
업스트림 이력은 남기고, 내 변경은 커밋 1개로 합쳐서 올립니다. 로컬의 작업 브랜치와 상세 이력은 서버에 올리지 않습니다.

| 서버 브랜치 | 내용 | 로컬 원본 |
|---|---|---|
| `main` | 업스트림 master + **커밋 1개**(한/영 + 보안). 빌드 기준 | `rustdesk/`의 `publish` |
| `hbb_common-local` | 서브모듈 수정본 (업스트림 hbb_common + 커밋 1개) | `rustdesk/libs/hbb_common`의 `local/privacy-relay-only` |
| `build-env` | 이 README, env.sh, docker 스크립트, .gitignore | 작업 폴더의 `master` |

`main`의 `.gitmodules`는 서브모듈 주소를 **같은 저장소**(`https://github.com/aha645/rustdesk-local.git`, 브랜치 `hbb_common-local`)로 가리킵니다. 그래서 저장소 하나로 받아서 빌드할 수 있습니다.

```bash
# 합친 브랜치 만들기 (로컬)
cd rustdesk
git switch -c publish master
git merge --squash local/privacy-relay-only
git config -f .gitmodules submodule.libs/hbb_common.url https://github.com/aha645/rustdesk-local.git
git config -f .gitmodules submodule.libs/hbb_common.branch hbb_common-local
git add .gitmodules && git commit -m "[LOCAL] Android 한/영 입력 + 외부 전송 차단/릴레이 전용"
git diff --stat local/privacy-relay-only publish     # .gitmodules 만 나오면 정상

# 원격 설정: 공식 저장소는 upstream (push 금지), 내 저장소는 origin
git remote rename origin upstream && git remote set-url --push upstream DISABLED
git remote add origin https://github.com/aha645/rustdesk-local.git
git -C libs/hbb_common remote rename origin upstream && git -C libs/hbb_common remote set-url --push upstream DISABLED
git -C libs/hbb_common remote add origin https://github.com/aha645/rustdesk-local.git

# 저장소 만들기와 push
gh repo create aha645/rustdesk-local --private
git push origin publish:main
git -C libs/hbb_common push origin local/privacy-relay-only:hbb_common-local
cd .. && git remote add origin https://github.com/aha645/rustdesk-local.git && git push origin master:build-env
gh repo edit aha645/rustdesk-local --default-branch main
```

| 명령 | 이유 |
|---|---|
| `git switch -c publish master` | 서버용 브랜치를 **공식 `master`에서** 새로 시작합니다. 업스트림 이력은 그대로 이어집니다. |
| `git merge --squash local/privacy-relay-only` | 작업 브랜치의 변경 **내용만** 가져오고 커밋 이력은 가져오지 않습니다. 그래서 시행착오 커밋 17개가 서버에 올라가지 않고, 다음 커밋 1개로 합쳐집니다. |
| `git config -f .gitmodules …url / …branch` | 서브모듈 주소를 공식 `rustdesk/hbb_common`이 아니라 **내 저장소의 `hbb_common-local` 브랜치**로 바꿉니다. 내 서브모듈 커밋은 공식 저장소에 없어서, 바꾸지 않으면 새로 받을 때 서브모듈을 가져오지 못합니다. |
| `git diff --stat local/privacy-relay-only publish` | 합친 결과가 작업 브랜치와 같은 코드인지 확인합니다. `.gitmodules`만 다르면 정상입니다. |
| `git remote rename … / set-url --push upstream DISABLED` | 공식 저장소는 받기 전용으로 바꾸고, 내 저장소를 `origin`으로 둡니다(위 "원격 저장소 설정"). |
| `gh repo create … --private` | 보안 수정이 들어 있어서 Private으로 만듭니다. Fork로 만들면 공개 저장소가 되고 비공개로 바꿀 수 없습니다. |
| `git push origin publish:main` | 로컬 `publish`를 서버 `main`이라는 이름으로 올립니다. push한 브랜치에 필요한 커밋만 전송되고, 로컬 작업 브랜치는 올라가지 않습니다. |
| `git -C libs/hbb_common push … :hbb_common-local` | 서브모듈 커밋을 같은 저장소의 별도 브랜치로 올립니다. `main`의 서브모듈이 이것을 가리킵니다. |
| `git push origin master:build-env` (작업 폴더) | 문서와 스크립트를 같은 저장소의 `build-env` 브랜치로 올립니다. 소스와 이력이 전혀 다른 브랜치입니다. |
| `gh repo edit --default-branch main` | 저장소 첫 화면과 기본 clone 브랜치를 `main`으로 합니다. |
| `--force-with-lease` (다음에 올릴 때) | `publish`를 다시 만들면 이력이 바뀌어 일반 push가 거부됩니다. 강제로 덮어쓰되, 서버가 내가 마지막으로 본 상태와 다르면(다른 곳에서 push됨) 멈춰서 남의 변경을 지우지 않게 합니다. |

**새로 받아서 빌드할 때**
```bash
git clone -b build-env https://github.com/aha645/rustdesk-local.git     # 작업 폴더 rustdesk-local/
cd rustdesk-local
git clone -b main --recurse-submodules https://github.com/aha645/rustdesk-local.git rustdesk
# 이후 1장(환경설정) → 3장(빌드). 서브모듈은 같은 저장소를 한 번 더 받습니다(약 100MB).
```

**다음에 변경을 올릴 때:** 로컬 브랜치에서 작업한 뒤 `publish`를 다시 만들어 강제 push 합니다(서버 이력은 계속 업스트림 + 1개).
```bash
cd rustdesk
git branch -D publish && git switch -c publish master
git merge --squash local/privacy-relay-only
# (.gitmodules 주소 변경 2줄 반복) → commit
git push --force-with-lease origin publish:main
git -C libs/hbb_common push --force-with-lease origin local/privacy-relay-only:hbb_common-local
```

### 원격 저장소 설정 (현재 상태)
```bash
cd rustdesk
git remote -v
# origin    https://github.com/aha645/rustdesk-local.git   (fetch/push)  ← 내 저장소
# upstream  https://github.com/rustdesk/rustdesk.git        (fetch)       ← 공식 저장소
# upstream  DISABLED                                        (push)        ← push 금지
git -C libs/hbb_common remote -v       # 서브모듈도 같은 구성 (upstream = rustdesk/hbb_common)
```
- **왜 `upstream` push를 `DISABLED`로:** 실수로 `git push upstream …`을 해도 주소가 없어서 실패합니다. 공식 저장소로 코드가 나갈 일이 없습니다. fetch(최신 받기)는 그대로 됩니다.
- **왜 원격을 둘로:** 공식 최신 코드는 `upstream`에서 받고, 내 결과물은 `origin`(Private)에 올리려고 나눴습니다.

### 업스트림 최신 반영 (공식 RustDesk 업데이트 받기)
> 아직 실제로 해 본 절차는 아닙니다. 충돌이 나면 멈추고 하나씩 해결합니다.
```bash
cd rustdesk
git status --short                                                 # ① 깨끗해야 함
git fetch upstream                                                 # ②
git switch master && git merge --ff-only upstream/master           # ③
git switch local/ime-toggle && git rebase master                   # ④
git switch local/privacy-relay-only && git rebase local/ime-toggle # ⑤

# 서브모듈: 새 업스트림이 가리키는 hbb_common 위로 보안 커밋 옮기기
NEW=$(git ls-tree master libs/hbb_common | awk '{print $3}')       # ⑥
git -C libs/hbb_common fetch upstream                              # ⑦
git -C libs/hbb_common rebase --onto $NEW local/privacy-relay-only~1 local/privacy-relay-only   # ⑧
git add libs/hbb_common && git commit --amend --no-edit            # ⑨
```
| 번호 | 이유 |
|---|---|
| ① | 수정 중인 파일(예: 빌드용 `sed` 변경)이 있으면 `switch`/`rebase`가 거부됩니다. 먼저 `git restore`로 정리합니다. |
| ② | 공식 저장소의 새 커밋을 받아 옵니다. 내 브랜치는 아직 바뀌지 않습니다. |
| ③ | 로컬 `master`를 공식 최신으로 맞춥니다. `--ff-only`는 앞으로만 이동하고, `master`에 다른 커밋이 섞여 있으면 멈춰서 실수를 막습니다. |
| ④ | 한/영 커밋들을 최신 `master` 위로 옮깁니다. 충돌이 나면 해당 파일을 고친 뒤 `git add` → `git rebase --continue`를 합니다. |
| ⑤ | 보안 커밋을 새 한/영 브랜치 위로 옮깁니다. `libs/hbb_common` 포인터 충돌이 나면 일단 `git add libs/hbb_common` → `git rebase --continue`로 넘어가고, ⑥~⑨에서 바로잡습니다. |
| ⑥ | 새 업스트림 `master`가 쓰는 hbb_common 커밋을 확인합니다. 내 서브모듈 커밋을 그 위에 다시 얹어야 합니다. |
| ⑦ | 서브모듈의 공식 최신 이력을 받습니다. |
| ⑧ | 서브모듈의 내 커밋 1개(`local/privacy-relay-only`의 맨 위)를 `$NEW` 위로 옮깁니다. `~1`은 "내 커밋의 바로 앞 = 예전 기준점"입니다. |
| ⑨ | 메인 저장소의 보안 커밋이 새 서브모듈 커밋을 가리키도록 고칩니다. 그다음 3장대로 다시 빌드하고, "GitHub 업로드"의 "다음에 변경을 올릴 때" 순서로 올립니다. |

### 패치로 백업 / 새 소스에 적용 (GitHub 외 백업이 필요할 때)
```bash
cd rustdesk
mkdir -p ../patches/rustdesk ../patches/hbb_common
git format-patch master..local/privacy-relay-only -o ../patches/rustdesk            # ①
git -C libs/hbb_common format-patch -1 local/privacy-relay-only -o ../../../patches/hbb_common   # ②
# 새로 받은 공식 소스에 적용:
#   git -C libs/hbb_common am ../../../patches/hbb_common/*.patch                  # ③
#   git am ../patches/rustdesk/*.patch                                             # ④
```
| 번호 | 이유 |
|---|---|
| ① | 업스트림에 없는 내 커밋들을 커밋마다 `.patch` 파일로 만듭니다(메시지와 작성자 포함). 작업 폴더 저장소에 넣어 두면 소스 저장소 없이도 복원할 수 있습니다. |
| ② | 서브모듈의 내 커밋 1개(`-1`)를 패치로 만듭니다. `-o` 경로는 `-C`로 들어간 `libs/hbb_common` 기준이라 `../../../`입니다. |
| ③ | 서브모듈을 먼저 적용합니다. 메인 저장소의 보안 커밋이 이 서브모듈 커밋을 가리키기 때문입니다. |
| ④ | 메인 저장소 패치를 순서대로 적용합니다. 서브모듈 포인터 충돌이 나면 `git add libs/hbb_common && git am --continue`로 진행합니다. |

- 빌드할 때 `sed`로 바꾸는 `build.gradle`/`gradle.properties`는 커밋하지 않습니다. 빌드가 끝나면 `git restore`로 원복합니다(3-4 참고).

## 트러블슈팅 (실제로 겪은 문제)

| 증상 | 원인 | 해결 |
|---|---|---|
| vcpkg `aom:x64-linux` 빌드 실패: `Could not find nasm` | 호스트용 aom/libvpx 빌드에 nasm 필요 | nasm을 `tools/nasm`에 소스 빌드 후 PATH에 추가 (1-6) |
| `hwcodec`/`magnum-opus`/`scrap` build script: `'bits/libc-header-start.h' file not found` | bindgen이 시스템의 불완전한 libclang과 `/usr/include`(호스트 헤더)를 사용함. CI는 gcc-multilib/libclang-dev로 우회 | `LIBCLANG_PATH`를 NDK로 지정하고 `BINDGEN_EXTRA_CLANG_ARGS_<target>`에 NDK `--sysroot` 지정 |
| 위와 같은 단계에서 `'stddef.h' file not found` | NDK libclang이 clang 내장 헤더(resource dir)를 못 찾음 | `-isystem <NDK>/lib/clang/19/include` 추가 |
| APK 빌드 중 Dart 오류 `generated_bridge.freezed.dart: Type 'Int' not found` | 브리지 생성 시 ffigen이 `stdbool.h`를 못 찾아 `typedef bool = ffi.NativeFunction...`을 잘못 생성함 | `--llvm-compiler-opts="-I<NDK clang include>"`로 브리지 재생성 (3-2) |

## 정리 (전역 흔적)

- `~/.bashrc`, `~/.profile`: 처음에 전역 rustup이 추가한 `. "$HOME/.cargo/env"` 줄은 제거했습니다(백업 `*.bak-rustdesk`).
- `~/.cargo`, `~/.rustup`, `~/tools`: 삭제했습니다.
- `~/.android`: `flutter doctor`가 adb 서버를 띄우면서 생성했기 때문에 삭제했습니다. adb는 `ANDROID_USER_HOME`을 무시하므로 `adb install`을 쓰면 다시 생깁니다(adbkey). 피할 수 없는 부분입니다.
- Flutter/Dart의 analytics 설정 파일(`~/.config/flutter`, `~/.dart-tool`, `~/.flutter`)만 홈에 남습니다.
- Linux x86_64 빌드를 위해 `docker.io`를 apt로 설치하고 사용자를 `docker` 그룹에 추가했습니다(시스템 전역 변경). 빌드 의존성은 컨테이너 안에만 있습니다. 제거 방법은 4-7 참고.

## 빌드 결과물

### 다운로드 (GitHub Releases, Private)
**https://github.com/aha645/rustdesk-local/releases**

| 릴리스 | 파일 | 대상 | SHA-256 |
|---|---|---|---|
| `local-20261125` (`main` `cae4ba1f8`) | `rustdesk-1.5.3-android-arm64-local.apk` (31.0MB) | Android arm64, 디버그 키 서명 | `aa531b53…41fde56` |
| | `rustdesk-1.5.3-x86_64-jammy-local.deb` (27.5MB) | Ubuntu 22.04+/Debian 12, x86_64, glibc 2.35 | `31be7c9b…416d2bc` |

```bash
# 명령으로 받기 (gh 로그인 필요)
gh release download local-20261125 --repo aha645/rustdesk-local --dir dist
sha256sum dist/*        # 위 표와 비교 (Mac: shasum -a 256 dist/*)
```

**새 릴리스 올리기** (빌드 후)
```bash
gh release create local-$(date +%Y%m%d) --repo aha645/rustdesk-local --target main \
  --title "local-$(date +%Y%m%d)" --notes "설명" \
  dist/rustdesk-1.5.3-android-arm64-local.apk dist/rustdesk-1.5.3-x86_64-jammy-local.deb
```
- 진단용 APK(`…-imedebug.apk`)는 입력한 글자가 로그에 남으므로 릴리스에 올리지 않습니다.
- 설치 파일은 git 이력에 넣지 않습니다(`.gitignore`의 `/dist/`).

### 로컬 `dist/`
| 파일 | 내용 |
|---|---|
| `rustdesk-1.5.3-android-arm64-local.apk` | 일반 APK (릴리스와 동일) |
| `rustdesk-1.5.3-android-arm64-local-imedebug.apk` | 진단 로그 포함 APK (로컬 전용) |
| `rustdesk-1.5.3-x86_64-jammy-local.deb` | Ubuntu .deb (릴리스와 동일) |
