# 트러블슈팅과 진단

## 빌드 중 겪은 문제 (Android, Ubuntu)

| 증상 | 원인 | 해결 |
|---|---|---|
| vcpkg `aom:x64-linux` 빌드 실패: `Could not find nasm` | 호스트용 aom/libvpx 빌드에 nasm 필요 | nasm을 `tools/nasm`에 소스 빌드 후 PATH에 추가 ([Android 빌드](build-android.md) 2장 nasm) |
| `hwcodec`/`magnum-opus`/`scrap` build script: `'bits/libc-header-start.h' file not found` | bindgen이 시스템의 불완전한 libclang과 `/usr/include`(호스트 헤더)를 사용함. CI는 gcc-multilib/libclang-dev로 우회 | `LIBCLANG_PATH`를 NDK로 지정하고 `BINDGEN_EXTRA_CLANG_ARGS_<target>`에 NDK `--sysroot` 지정 |
| 위와 같은 단계에서 `'stddef.h' file not found` | NDK libclang이 clang 내장 헤더(resource dir)를 못 찾음 | `-isystem <NDK>/lib/clang/19/include` 추가 |
| APK 빌드 중 Dart 오류 `generated_bridge.freezed.dart: Type 'Int' not found` | 브리지 생성 시 ffigen이 `stdbool.h`를 못 찾아 `typedef bool = ffi.NativeFunction...`을 잘못 생성함 | `--llvm-compiler-opts="-I<NDK clang include>"`로 브리지 재생성 ([Android 빌드](build-android.md) 5-2) |

## 한/영 입력 진단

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

## 정리 (전역 흔적)

- `~/.bashrc`, `~/.profile`: 처음에 전역 rustup이 추가한 `. "$HOME/.cargo/env"` 줄은 제거했습니다(백업 `*.bak-rustdesk`).
- `~/.cargo`, `~/.rustup`, `~/tools`: 삭제했습니다.
- `~/.android`: `flutter doctor`가 adb 서버를 띄우면서 생성했기 때문에 삭제했습니다. adb는 `ANDROID_USER_HOME`을 무시하므로 `adb install`을 쓰면 다시 생깁니다(adbkey). 피할 수 없는 부분입니다.
- Flutter/Dart의 analytics 설정 파일(`~/.config/flutter`, `~/.dart-tool`, `~/.flutter`)만 홈에 남습니다.
- Linux x86_64 빌드를 위해 `docker.io`를 apt로 설치하고 사용자를 `docker` 그룹에 추가했습니다(시스템 전역 변경). 빌드 의존성은 컨테이너 안에만 있습니다. 제거: `sudo apt purge docker.io`.
