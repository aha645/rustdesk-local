# macOS 데스크톱 빌드 (Intel x86_64 .dmg)

| 빌드 PC | 상태 |
|---|---|
| macOS x86_64 (Intel Mac) | 절차만 작성, **아직 미검증** |

- **결과물:** `dist/rustdesk-1.5.3-macos-x86_64-local.dmg`
- **관리자 권한:** 필요 없게 구성했습니다. 단, **Xcode 설치와 라이선스 동의**는 관리자(IT)가 한 번 해 줘야 합니다.
- **근거:** 공식 CI `flutter-build.yml`의 `build-for-macOS` job(x86_64)과 `build.py`의 `build_flutter_dmg`. CI가 Homebrew로 설치하는 도구는 관리자 권한 없이 쓸 수 있는 것으로 바꿨습니다.

---

## 1. 확인 (Xcode)

```bash
ls -d /Applications/Xcode.app
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -version    # "Xcode 16.x" 가 나오면 OK
ruby -v
```
- **Xcode 앱 전체**가 필요합니다. `flutter build macos`가 Xcode(`xcodebuild`)로 앱을 만들기 때문에 명령줄 도구(CLT)만으로는 안 됩니다.
- `DEVELOPER_DIR`: `sudo xcode-select -s` 없이 Xcode를 지정합니다. 빌드 스크립트가 자동으로 설정합니다.
- **`xcodebuild -version`이 라이선스 동의를 요구하면** 관리자가 `sudo xcodebuild -license accept`를 한 번 해야 합니다. 일반 사용자로는 할 수 없습니다.
- `ruby -v`: CocoaPods 설치(3장)에 시스템 Ruby를 씁니다.

## 2. 준비 (작업 폴더와 소스)

```bash
git clone -b build-env https://github.com/aha645/rustdesk-local.git      # 작업 폴더 (문서, env.sh, macos/)
cd rustdesk-local
git clone -b main --recurse-submodules https://github.com/aha645/rustdesk-local.git rustdesk   # 소스
mkdir -p tools dist
```

## 3. 도구 설치 (작업 폴더 `tools/`, 관리자 불필요)

```bash
cd rustdesk-local/tools
export CARGO_HOME=$PWD/cargo RUSTUP_HOME=$PWD/rustup
curl -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --default-toolchain 1.75 --profile minimal -c rustfmt   # ①
for v in 3.24.5 3.22.3; do curl -fL -o f.zip https://storage.googleapis.com/flutter_infra_release/releases/stable/macos/flutter_macos_${v}-stable.zip && unzip -q f.zip && mv flutter flutter-$v && rm f.zip; done   # ②
git clone https://github.com/microsoft/vcpkg.git && (cd vcpkg && git checkout 9e593bb18ea69cc5095e012465dcd675a822ed0d && ./bootstrap-vcpkg.sh -disableMetrics)   # ③
mkdir -p src && cd src && curl -fL -o n.tar.xz https://www.nasm.us/pub/nasm/releasebuilds/2.16.03/nasm-2.16.03.tar.xz && tar xf n.tar.xz && cd nasm-2.16.03 && ./configure --prefix="$(cd ../.. && pwd)/nasm" && make -j"$(getconf _NPROCESSORS_ONLN)" && make install && cd ../..   # ④
cd .. && source ./env.sh                                                                          # ⑤
cargo install cargo-expand --version 1.0.95 --locked                                              # ⑥
cargo install flutter_rust_bridge_codegen --version 1.80.1 --features uuid --locked
gem install activesupport -v '~> 6.1.0' --no-document && gem install cocoapods -v 1.11.3 --no-document && pod --version   # ⑦
```
| 번호 | 이유 |
|---|---|
| ① | Rust를 홈 대신 `tools/`에 설치합니다. 1.75는 연결 코드 생성기용입니다. 앱 빌드용 1.81은 빌드 스크립트가 자동으로 설치합니다. |
| ② | 앱 빌드는 Flutter 3.24.5, 연결 코드 생성은 3.22.3입니다(CI와 동일). Mac(Intel)용은 zip이고, 안의 `flutter/` 폴더를 버전 이름으로 바꿉니다. |
| ③ | C/C++ 의존성 빌드 도구입니다(CI 커밋 고정). Homebrew 없이 동작합니다. |
| ④ | 코덱 빌드에 필요한 어셈블러입니다. Homebrew 대신 소스를 받아 `tools/nasm`에 설치합니다. |
| ⑤ | 도구 경로 설정입니다(bash/zsh). Mac에서는 `GEM_HOME=tools/gems`도 설정해서, gem을 시스템 위치(관리자 필요) 대신 작업 폴더에 설치하게 합니다. |
| ⑥ | Dart↔Rust 연결 코드 생성기입니다(CI 버전 고정). |
| ⑦ | **CocoaPods:** `flutter/macos/Podfile`의 플러그인을 Xcode 프로젝트에 연결하는 도구입니다. macOS 기본 Ruby가 2.6이라, 그 버전에서 동작하는 `cocoapods 1.11.3`과 `activesupport 6.1`로 고정합니다(최신은 Ruby 2.7 이상 필요). Ruby가 3.x면 `gem install cocoapods --no-document`만 하면 됩니다. |

## 4. 연결 코드 생성 (소스를 받은 뒤 한 번)

```bash
cd rustdesk-local && source ./env.sh && cd rustdesk
export PATH=$RD_TOOLS/flutter-3.22.3/bin:$PATH
perl -pi -e 's/extended_text: 14.0.0/extended_text: 13.0.0/g' flutter/pubspec.yaml
(cd flutter && flutter pub get)
flutter_rust_bridge_codegen --rust-input ./src/flutter_ffi.rs \
    --dart-output ./flutter/lib/generated_bridge.dart \
    --c-output ./flutter/macos/Runner/bridge_generated.h \
    --llvm-path "$(cd "$(dirname "$(xcrun --find clang)")/.." && pwd)"
cp ./flutter/macos/Runner/bridge_generated.h ./flutter/ios/Runner/bridge_generated.h
git checkout flutter/pubspec.yaml flutter/pubspec.lock
source $RD_ROOT/env.sh
```
- Flutter 3.22.3과 `extended_text` 임시 변경, `git checkout` 원복의 이유는 [Android 빌드 5-2](build-android.md)와 같습니다.
- `--llvm-path`: libclang으로 **Xcode에 들어 있는 것**을 씁니다(`…/XcodeDefault.xctoolchain/usr/lib/libclang.dylib`). CI는 Homebrew llvm을 쓰지만 관리자 권한이 필요해서 바꿨습니다.
- **`bridge_generated.h`는 macOS 앱에 꼭 필요합니다.** Xcode 프로젝트가 이 헤더로 Rust 함수를 부릅니다.

## 5. 빌드

```bash
cd rustdesk-local
./macos/build-macos.sh
```
`macos/build-macos.sh`가 하는 일:
| 단계 | 이유 |
|---|---|
| `DEVELOPER_DIR` 지정, `xcodebuild -version` 확인 | `sudo xcode-select` 없이 Xcode를 씁니다. 실행할 수 없으면(라이선스 등) 원인을 보여 주고 멈춥니다. |
| `RUSTUP_TOOLCHAIN=1.81` (없으면 설치) | macOS 의존성 `cidre`가 Rust 1.81 이상을 요구합니다(CI의 `MAC_RUST_VERSION`). 이 빌드에만 적용됩니다. |
| `LIBCLANG_PATH` = Xcode의 libclang | `env.sh`의 값은 Android(NDK)용입니다. macOS 대상 bindgen은 Xcode 것을 씁니다. |
| `pod` 확인 | CocoaPods가 없으면 빌드 중간에 실패하므로 먼저 확인합니다. |
| `vcpkg install --triplet x64-osx` | 코덱 등 C/C++ 의존성을 macOS(Intel)용으로 빌드합니다. |
| Flutter 패치 2개(이미 적용돼 있으면 건너뜀) | CI와 같은 드롭다운 패치와 macOS용 `binding.dart` 수정(Flutter 이슈 #133533 우회)입니다. |
| `./build.py --flutter --hwcodec --unix-file-copy-paste` | CI와 같은 옵션입니다. `MACOSX_DEPLOYMENT_TARGET=10.14 cargo build`(macOS 10.14 이상 지원) → `librustdesk.dylib` 복사 → `flutter build macos`(Intel만) → `service` 실행 파일을 앱 안에 복사합니다. |
| `hdiutil create` | 앱과 "Applications" 바로가기를 담은 압축 .dmg를 만듭니다. CI의 `create-dmg`(Homebrew) 대신 macOS 기본 도구를 씁니다. |

## 6. 설치

- .dmg를 열고 `RustDesk.app`을 **`~/Applications`**(홈 폴더)에 끌어다 놓습니다. `/Applications`는 관리자 권한이 필요할 수 있습니다.
- **서명되지 않은 앱이라** 처음에는 Gatekeeper가 막습니다. Finder에서 우클릭 → 열기를 하거나, `xattr -dr com.apple.quarantine ~/Applications/RustDesk.app`을 실행합니다.
- 설정 → 네트워크에서 **ID 서버, 릴레이 서버, Key**를 입력합니다.
- 다른 PC를 **제어하는 용도**는 위까지만 하면 됩니다. 이 Mac이 **원격 제어를 받으려면** 화면 기록과 손쉬운 사용 권한, 백그라운드 서비스가 필요하고, 이것은 macOS에서 관리자 인증을 요구할 수 있습니다.
