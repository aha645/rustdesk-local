# Android 빌드 (arm64 APK)

| 빌드 PC | 상태 |
|---|---|
| **Ubuntu 24.04 x86_64** | 실제로 빌드하고 Galaxy S24에서 테스트함 |
| macOS x86_64 (Intel) | 절차만 작성, 아직 미검증 |

- **결과물:** `dist/rustdesk-1.5.3-android-arm64-local.apk`
- **관리자 권한:** 필요 없음. 모든 도구는 작업 폴더의 `tools/`에 설치합니다.
- **근거:** 공식 CI `.github/workflows/flutter-build.yml`의 `build-rustdesk-android` job과 `bridge.yml`을 로컬에서 재현했습니다.

앱 구조와 빌드 순서는 다음과 같습니다.
- **Rust 라이브러리(`librustdesk.so`):** 원격 접속, 화면/입력 전송 같은 실제 기능
- **Flutter(Dart) 화면:** UI
- **빌드 순서:** C/C++ 의존성(vcpkg) → Dart↔Rust 연결 코드 → Rust 라이브러리 → APK

---

## 1. 준비 (작업 폴더와 소스)

```bash
git clone -b build-env https://github.com/aha645/rustdesk-local.git      # 작업 폴더 rustdesk-local/ (문서, env.sh)
cd rustdesk-local
git clone -b main --recurse-submodules https://github.com/aha645/rustdesk-local.git rustdesk   # 소스
mkdir -p tools dist
```
- **`build-env` 브랜치:** 이 문서와 `env.sh`(빌드 환경변수)가 들어 있습니다. 받은 폴더가 **작업 폴더**입니다.
- **`main` 브랜치:** 공식 RustDesk 소스 + 우리 수정 커밋 1개입니다. `--recurse-submodules`를 빼면 `libs/hbb_common`이 비어서 빌드가 실패합니다.
- Private 저장소라 먼저 `gh auth login`으로 로그인해야 합니다.

---

## 2. 도구 설치 — Ubuntu PC

`tools/` 안에서 실행합니다.
```bash
cd rustdesk-local/tools
```

| 단계 | 명령 | 이유 |
|---|---|---|
| Rust 1.75 | `export CARGO_HOME=$PWD/cargo RUSTUP_HOME=$PWD/rustup`<br>`curl -sSf https://sh.rustup.rs \| sh -s -- -y --no-modify-path --default-toolchain 1.75 --profile minimal -c rustfmt -t aarch64-linux-android` | 홈(`~/.cargo`) 대신 `tools/`에 설치합니다. 1.75는 CI와 같은 버전입니다. `--no-modify-path`는 `~/.bashrc`를 고치지 않습니다. `-t aarch64-linux-android`는 Android arm64용 표준 라이브러리입니다. |
| Flutter 3.24.5 / 3.22.3 | `for v in 3.24.5 3.22.3; do curl -fL -o f.tar.xz https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${v}-stable.tar.xz && mkdir -p flutter-$v && tar xf f.tar.xz -C flutter-$v --strip-components=1 && rm f.tar.xz; done` | APK 빌드는 3.24.5, 연결 코드 생성은 3.22.3입니다(CI와 동일). 두 버전이 겹치지 않게 `flutter-<버전>/`에 풉니다. |
| Android NDK r28c | `curl -fL -o ndk.zip https://dl.google.com/android/repository/android-ndk-r28c-linux.zip && unzip -q ndk.zip && rm ndk.zip` | Rust와 C/C++를 Android용으로 컴파일하는 도구입니다. 버전은 CI와 같습니다. 들어 있는 libclang도 씁니다(apt 불필요). |
| Android SDK 도구 | `curl -fL -o t.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip && mkdir -p android-sdk/cmdline-tools && unzip -q t.zip -d android-sdk/cmdline-tools && mv android-sdk/cmdline-tools/cmdline-tools android-sdk/cmdline-tools/latest && rm t.zip` | `sdkmanager`는 `cmdline-tools/latest/` 아래에 있어야 SDK 위치를 인식해서 폴더 이름을 바꿉니다. |
| vcpkg | `git clone https://github.com/microsoft/vcpkg.git && (cd vcpkg && git checkout 9e593bb18ea69cc5095e012465dcd675a822ed0d && ./bootstrap-vcpkg.sh -disableMetrics)` | 코덱 같은 C/C++ 라이브러리 빌드 도구입니다. CI와 같은 커밋으로 고정해 버전을 맞춥니다. |
| nasm | `mkdir -p src && cd src && curl -fL -o n.tar.xz https://www.nasm.us/pub/nasm/releasebuilds/2.16.03/nasm-2.16.03.tar.xz && tar xf n.tar.xz && cd nasm-2.16.03 && ./configure --prefix="$(cd ../.. && pwd)/nasm" && make -j"$(getconf _NPROCESSORS_ONLN)" && make install && cd ../..` | vcpkg가 PC용 aom/libvpx를 빌드할 때 필요한 어셈블러입니다. apt 대신 `tools/nasm`에 설치합니다. |

JDK는 시스템 JDK 21(또는 17)을 씁니다(`/usr/lib/jvm/java-21-openjdk-amd64`). 없으면 3장의 Mac 방식처럼 압축본을 `tools/jdk`에 풀면 됩니다(`…/linux/x64/…` 주소).

이어서 **4. 공통 설정**으로 갑니다.

---

## 3. 도구 설치 — Mac (Intel)

**먼저 확인:** C 컴파일러가 필요합니다. Xcode나 명령줄 도구(CLT)를 설치하려면 관리자 권한이 필요하므로, 없으면 IT에 요청하세요.
```bash
xcode-select -p && clang --version
```

`tools/` 안에서 실행합니다.
```bash
cd rustdesk-local/tools
```

| 단계 | 명령 | 이유 |
|---|---|---|
| Rust 1.75 | Ubuntu와 같은 명령 | rustup이 Mac을 알아서 판단합니다. |
| Flutter 3.24.5 / 3.22.3 | `for v in 3.24.5 3.22.3; do curl -fL -o f.zip https://storage.googleapis.com/flutter_infra_release/releases/stable/macos/flutter_macos_${v}-stable.zip && unzip -q f.zip && mv flutter flutter-$v && rm f.zip; done` | Mac(Intel)용은 zip입니다. 안의 최상위 폴더(`flutter/`)를 버전 이름으로 바꿉니다. |
| Android NDK r28c | `curl -fL -o ndk.dmg https://dl.google.com/android/repository/android-ndk-r28c-darwin.dmg && hdiutil attach -nobrowse -mountpoint /tmp/ndk-r28c ndk.dmg && cp -R /tmp/ndk-r28c/AndroidNDK*.app/Contents/NDK android-ndk-r28c && hdiutil detach /tmp/ndk-r28c && rm ndk.dmg` | Mac용 NDK는 `.dmg`로 배포됩니다. 안의 `…app/Contents/NDK`를 Linux와 같은 이름으로 복사해서 나머지 명령을 그대로 씁니다. |
| Android SDK 도구 | Ubuntu 명령에서 `commandlinetools-linux-` → **`commandlinetools-mac-`** | 파일 이름만 다릅니다. |
| JDK 21 | `curl -fL -o jdk.tar.gz "https://api.adoptium.net/v3/binary/latest/21/ga/mac/x64/jdk/hotspot/normal/eclipse" && mkdir -p jdk && tar xf jdk.tar.gz -C jdk --strip-components=1 && rm jdk.tar.gz` | Gradle(APK 빌드)이 JDK를 씁니다. 설치 파일(.pkg, 관리자 필요) 대신 압축본을 `tools/jdk`에 풉니다. `env.sh`가 자동으로 찾습니다. |
| vcpkg, nasm | Ubuntu와 같은 명령 | |

---

## 4. 공통 설정 (Ubuntu, Mac 동일)

```bash
cd rustdesk-local
source ./env.sh                                                                  # ①
yes | sdkmanager --licenses                                                      # ②
sdkmanager "platform-tools" "platforms;android-36" "build-tools;36.0.0"         # ③
cargo install cargo-ndk --version 3.1.2 --locked                                 # ④
cargo install cargo-expand --version 1.0.95 --locked                             # ⑤
cargo install flutter_rust_bridge_codegen --version 1.80.1 --features uuid --locked   # ⑥
flutter --disable-analytics && flutter precache --android                        # ⑦
(cd $FLUTTER_ROOT && git apply $RD_ROOT/rustdesk/.github/patches/flutter_3.24.4_dropdown_menu_enableFilter.diff)   # ⑧
```
| 번호 | 이유 |
|---|---|
| ① | 도구 경로를 `tools/`로 잡는 환경변수 설정입니다(bash/zsh). 셸을 새로 열 때마다 해야 합니다. OS(Linux/Mac)를 감지해서 NDK 경로(`linux-x86_64`/`darwin-x86_64`)와 JDK를 자동으로 정합니다. |
| ② | SDK 패키지를 받으려면 라이선스 동의가 필요합니다. |
| ③ | adb(휴대폰 설치), 앱의 `compileSdkVersion 36`에 맞는 플랫폼과 빌드 도구입니다. |
| ④ | NDK 컴파일러를 연결해 Rust를 Android용으로 빌드하는 도구입니다(CI 버전). |
| ⑤⑥ | Dart↔Rust 연결 코드 생성기입니다. 생성 코드 형식이 버전마다 달라서 CI와 같은 버전으로 고정합니다. |
| ⑦ | Flutter 사용 통계를 끄고, Android 빌드용 엔진 파일을 미리 받습니다. |
| ⑧ | CI가 Flutter 3.24에 적용하는 패치입니다. 한 번만 적용합니다(두 번 하면 오류). |

---

## 5. 빌드

```bash
cd rustdesk-local && source ./env.sh && cd rustdesk
git submodule update                     # 서브모듈을 현재 브랜치(main)가 가리키는 보안 수정 커밋으로 맞춤
```

### 5-1. C/C++ 의존성 (처음 약 5분, 이후 캐시)
```bash
./flutter/build_android_deps.sh arm64-v8a
```
코덱 등 C/C++ 라이브러리(libvpx, aom, opus, libyuv, ffmpeg)를 vcpkg로 Android arm64용으로 빌드합니다. 5-3에서 Rust가 이것을 링크합니다.

### 5-2. Dart↔Rust 연결 코드 생성 (소스를 받은 뒤 한 번, `src/flutter_ffi.rs`가 바뀌면 다시)
```bash
export PATH=$RD_TOOLS/flutter-3.22.3/bin:$PATH                                       # ①
perl -pi -e 's/extended_text: 14.0.0/extended_text: 13.0.0/g' flutter/pubspec.yaml   # ②
(cd flutter && flutter pub get)
flutter_rust_bridge_codegen --rust-input ./src/flutter_ffi.rs \
    --dart-output ./flutter/lib/generated_bridge.dart \
    --c-output ./flutter/macos/Runner/bridge_generated.h \
    --llvm-path $ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$NDK_HOST_TAG \
    --llvm-compiler-opts="-I$_NDK_CLANG_INC"                                          # ③
cp ./flutter/macos/Runner/bridge_generated.h ./flutter/ios/Runner/bridge_generated.h
git checkout flutter/pubspec.yaml flutter/pubspec.lock                               # ④
source $RD_ROOT/env.sh                                                               # ⑤
grep -c "typedef bool" flutter/lib/generated_bridge.dart                             # 0 이면 정상
```
| 번호 | 이유 |
|---|---|
| ① | 연결 코드는 CI와 같이 Flutter 3.22.3으로 생성합니다. |
| ② | `extended_text 14`는 3.22.3의 Dart보다 새 버전을 요구해서 **생성할 때만** 13으로 낮춥니다(CI와 동일). 파일 수정에 `sed -i` 대신 `perl -pi -e`를 쓰는 것은 Mac에서도 같은 명령이 되게 하려는 것입니다. |
| ③ | ffigen이 C 헤더를 읽을 때 쓸 libclang으로 NDK 것을 씁니다. NDK libclang은 기본 헤더(`stdbool.h`)를 못 찾아서 `-I`로 지정합니다. 빠지면 `bool`이 잘못 생성되어 5-4에서 Dart 컴파일이 실패합니다. |
| ④ | ②의 임시 변경을 되돌립니다. 안 되돌리면 APK가 다른 패키지 버전으로 빌드되고, git에 수정 파일로 남습니다. |
| ⑤ | PATH를 원래대로(Flutter 3.24.5) 되돌립니다. |

### 5-3. Rust 라이브러리
```bash
./flutter/ndk_arm64.sh
J=flutter/android/app/src/main/jniLibs/arm64-v8a && mkdir -p $J
cp target/aarch64-linux-android/release/liblibrustdesk.so $J/librustdesk.so
cp $ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$NDK_HOST_TAG/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so $J/
```
- `ndk_arm64.sh` = `cargo ndk --platform 21 --target aarch64-linux-android build --locked --release --features flutter,hwcodec`. 최소 Android API 21, `Cargo.lock` 버전 고정, Flutter 연동과 하드웨어 코덱 기능을 켭니다. bindgen이 NDK 헤더를 쓰게 하는 설정은 `env.sh`에 있습니다.
- 결과 이름이 `liblibrustdesk.so`(라이브러리 이름이 `librustdesk`)인데, 앱은 `System.loadLibrary("rustdesk")`로 **`librustdesk.so`**를 찾아서 이름을 바꿉니다. `jniLibs/<ABI>/`에 둔 파일은 APK에 자동으로 들어갑니다.
- `libc++_shared.so`: C++ 의존성이 쓰는 NDK C++ 런타임입니다. 없으면 앱 실행 시 라이브러리 로드에 실패합니다.
- 앱 설정 화면의 "빌드 날짜"는 이 단계를 한 시각입니다.

### 5-4. APK
```bash
perl -pi -e 's/org.gradle.jvmargs=-Xmx1024M/org.gradle.jvmargs=-Xmx2g/g' flutter/android/gradle.properties   # ①
perl -pi -e 's/signingConfigs.release/signingConfigs.debug/g' flutter/android/app/build.gradle               # ②
(cd flutter && flutter build apk --release --target-platform android-arm64 --split-per-abi)                  # ③
git restore flutter/android/app/build.gradle flutter/android/gradle.properties                               # ④
cp flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk $RD_ROOT/dist/rustdesk-1.5.3-android-arm64-local.apk
```
| 번호 | 이유 |
|---|---|
| ① | Gradle 기본 메모리 1GB로는 release 빌드 중 부족할 수 있어 2GB로 올립니다(CI와 동일). |
| ② | release 서명은 공식 서명 키(`key.properties`)가 있어야 해서, 디버그 키로 서명하게 바꿉니다(CI와 동일). 그래서 공식 앱과 서명이 다릅니다. |
| ③ | arm64용 APK만 만듭니다(`--split-per-abi`). 5-3의 `jniLibs`가 포함됩니다. |
| ④ | ①②는 빌드용 임시 변경이라 **반드시 되돌립니다.** 남겨 두면 `git switch`/`rebase`가 거부되거나 커밋에 섞이고, 특히 ②가 커밋되면 공식 서명 설정이 사라집니다. |

---

## 6. 설치와 테스트

```bash
source ./env.sh
adb devices -l                     # "device" 면 연결됨 ("unauthorized" 면 휴대폰에서 USB 디버깅 허용)
adb install -r dist/rustdesk-1.5.3-android-arm64-local.apk
```
- **휴대폰 준비:** 설정 → 휴대전화 정보 → 소프트웨어 정보 → 빌드번호 7번 터치 → 개발자 옵션 → USB 디버깅을 켭니다.
- **공식 RustDesk가 깔려 있으면** 서명이 달라서 설치가 실패합니다. 먼저 `adb uninstall com.carriez.flutter_hbb`로 지웁니다(앱 설정도 지워짐).
- **첫 설정:** 앱의 설정 → 네트워크 → ID/릴레이 서버에서 **ID 서버, 릴레이 서버, Key**(서버의 `id_ed25519.pub`)를 입력합니다. 이 빌드는 ID 서버가 없으면 접속을 거부합니다.
- **한/영 입력 사용법**은 [features.md](features.md), **입력 문제 진단(로그)**은 [troubleshooting.md](troubleshooting.md)를 보세요.
