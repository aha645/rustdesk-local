# Windows 데스크톱 빌드 (x64 설치 exe)

| 빌드 PC | 상태 |
|---|---|
| Windows 10/11 x64 | 절차만 작성, **아직 미검증** |

- **결과물:**
  - `dist\rustdesk-1.5.3-windows-x86_64-local.exe` (설치/휴대용 겸용 단일 실행 파일)
  - `dist\rustdesk-1.5.3-windows-x86_64-local-folder.zip` (실행 폴더 압축본)
- **셸:** 모든 명령은 **PowerShell**에서 실행합니다.
- **관리자 권한:** Visual Studio Build Tools와 LLVM 설치에 필요할 수 있습니다(3장). 나머지는 작업 폴더 `tools\`에 설치합니다.
- **근거:** 공식 CI `flutter-build.yml`의 `build-for-windows-flutter` job(x86_64, `windows-2022` 러너)과 `build.py`의 `build_flutter_windows`

---

## 1. 미리 필요한 프로그램

| 프로그램 | 이유 | 관리자 |
|---|---|---|
| **Visual Studio 2022 Build Tools** — "C++를 사용한 데스크톱 개발" 워크로드(MSVC, Windows SDK 포함) | Rust(msvc), Flutter Windows 앱, vcpkg가 모두 MSVC 컴파일러와 Windows SDK로 빌드합니다. | 보통 필요 |
| **Git for Windows** | 소스 받기, vcpkg, Flutter가 git을 씁니다. 관리자 없이 쓰려면 "Portable" 버전을 받아 PATH에 추가합니다. | 휴대용은 불필요 |
| **Python 3** (python.org, "Install for me only") | `build.py` 실행, 설치 exe 생성(`libs/portable`)에 씁니다. | 불필요 |

## 2. 준비 (작업 폴더와 소스)

```powershell
git clone -b build-env https://github.com/aha645/rustdesk-local.git      # 작업 폴더 (문서, windows\ 스크립트)
cd rustdesk-local
git clone -b main --recurse-submodules https://github.com/aha645/rustdesk-local.git rustdesk   # 소스
mkdir tools, dist
```
- PowerShell 스크립트 실행이 막혀 있으면 `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`를 한 번 실행합니다. 현재 사용자에게만 적용되어 관리자 권한이 필요 없습니다.
- Windows는 경로 길이 제한(260자) 때문에 빌드가 실패할 수 있습니다. 작업 폴더를 `C:\rd`처럼 짧은 경로에 두는 것을 권합니다.

## 3. 도구 설치 (작업 폴더 `tools\`)

```powershell
cd tools
# ① Rust 1.75 (msvc)
$env:CARGO_HOME="$PWD\cargo"; $env:RUSTUP_HOME="$PWD\rustup"
Invoke-WebRequest https://win.rustup.rs/x86_64 -OutFile rustup-init.exe
.\rustup-init.exe -y --no-modify-path --default-toolchain 1.75 --profile minimal -c rustfmt
# ② Flutter 3.24.5 / 3.22.3
foreach ($v in "3.24.5","3.22.3") {
  Invoke-WebRequest "https://storage.googleapis.com/flutter_infra_release/releases/stable/windows/flutter_windows_$v-stable.zip" -OutFile f.zip
  tar -xf f.zip; Rename-Item flutter "flutter-$v"; Remove-Item f.zip
}
# ③ vcpkg (CI 와 같은 커밋)
git clone https://github.com/microsoft/vcpkg.git
cd vcpkg; git checkout 9e593bb18ea69cc5095e012465dcd675a822ed0d; .\bootstrap-vcpkg.bat -disableMetrics; cd ..
# ④ LLVM 15.0.6 (libclang) — 아래 중 하나
#   (a) 설치 파일(관리자): https://github.com/llvm/llvm-project/releases/download/llvmorg-15.0.6/LLVM-15.0.6-win64.exe → 기본 경로 C:\Program Files\LLVM
#   (b) 관리자 없이: 위 exe 를 7-Zip 으로 tools\llvm 에 압축 해제 (7z x LLVM-15.0.6-win64.exe -ollvm)
cd ..
```
| 번호 | 이유 |
|---|---|
| ① | Rust를 홈 대신 `tools\`에 설치합니다. 1.75는 CI와 같은 버전입니다(Windows 빌드에 쓰는 `SCITER_RUST_VERSION`). `--no-modify-path`로 시스템 PATH를 바꾸지 않습니다. |
| ② | 앱 빌드는 3.24.5, 연결 코드 생성은 3.22.3입니다(CI와 동일). `tar -xf`는 Windows 10 이상에 기본으로 있고, `Expand-Archive`보다 훨씬 빠릅니다. |
| ③ | C/C++ 의존성 빌드 도구입니다. Windows에서는 nasm 같은 도구를 vcpkg가 직접 내려받아서 따로 설치하지 않아도 됩니다. |
| ④ | Rust bindgen과 연결 코드 생성기가 쓰는 libclang입니다. CI와 같은 15.0.6입니다. `env.ps1`이 `tools\llvm\bin` → `C:\Program Files\LLVM\bin` 순서로 찾습니다. |

```powershell
. .\windows\env.ps1                                                              # ⑤
cargo install cargo-expand --version 1.0.95 --locked                             # ⑥
cargo install flutter_rust_bridge_codegen --version 1.80.1 --features uuid --locked
flutter --disable-analytics
```
| 번호 | 이유 |
|---|---|
| ⑤ | 도구 경로를 `tools\`로 잡는 환경변수 설정입니다(`CARGO_HOME`, `VCPKG_ROOT`, `FLUTTER_ROOT`, `LIBCLANG_PATH` 등). 앞의 `. `(점과 공백)이 있어야 지금 창에 설정이 남습니다. PowerShell 창을 새로 열 때마다 해야 합니다. |
| ⑥ | Dart↔Rust 연결 코드 생성기입니다(CI 버전 고정). |

## 4. 연결 코드 생성 (소스를 받은 뒤 한 번)

```powershell
. .\windows\env.ps1; cd rustdesk
$env:Path = "$env:RD_TOOLS\flutter-3.22.3\bin;$env:Path"
(Get-Content flutter\pubspec.yaml) -replace 'extended_text: 14.0.0','extended_text: 13.0.0' | Set-Content flutter\pubspec.yaml
cd flutter; flutter pub get; cd ..
flutter_rust_bridge_codegen --rust-input .\src\flutter_ffi.rs --dart-output .\flutter\lib\generated_bridge.dart --c-output .\flutter\macos\Runner\bridge_generated.h --llvm-path (Split-Path $env:LIBCLANG_PATH)
Copy-Item .\flutter\macos\Runner\bridge_generated.h .\flutter\ios\Runner\bridge_generated.h
git checkout flutter/pubspec.yaml flutter/pubspec.lock
cd ..; . .\windows\env.ps1
```
- Flutter 3.22.3과 `extended_text` 임시 변경, 원복의 이유는 [Android 빌드 5-2](build-android.md)와 같습니다.
- `--llvm-path`: LLVM 설치 폴더(`…\LLVM`)를 지정합니다. 그 아래 `bin\libclang.dll`을 씁니다.
- 마지막 `. .\windows\env.ps1`로 PATH를 원래대로(Flutter 3.24.5) 되돌립니다.

## 5. 빌드

```powershell
.\windows\build-windows.ps1
```
`windows\build-windows.ps1`가 하는 일:
| 단계 | 이유 |
|---|---|
| `env.ps1`, `LIBCLANG_PATH` 확인 | LLVM이 없으면 bindgen이 중간에 실패하므로 먼저 확인하고 멈춥니다. |
| `python3` 확인(없으면 `tools\bin\python3.cmd` 생성) | `build.py`가 내부에서 `python3`, `pip3`를 부르는데, python.org 설치본에는 `python3.exe`가 없습니다(Microsoft Store 바로가기가 대신 잡힘). 그래서 `python`으로 넘겨주는 작은 실행 파일을 만듭니다. |
| `git submodule update` | 서브모듈이 현재 브랜치의 보안 수정 커밋을 가리키게 합니다. |
| `vcpkg install --triplet x64-windows-static` | C/C++ 의존성을 **정적 라이브러리**로 빌드합니다(CI와 동일). 결과 exe에 DLL이 따로 필요 없게 하려는 것입니다. |
| `flutter precache --windows` → **RustDesk 전용 엔진으로 교체** | CI와 같습니다. 공식 Flutter 3.24 Windows 엔진의 문제(Flutter 이슈 #155685) 때문에 RustDesk가 수정한 엔진(`rustdesk/engine` 릴리스)을 씁니다. 한 번 교체하면 표시 파일을 남겨서 다시 하지 않습니다. |
| 드롭다운 패치(미적용 시) | CI가 Flutter 3.24에 적용하는 패치입니다. |
| 브리지 파일 확인 | 4장을 빠뜨리면 알기 어려운 오류가 나서 먼저 확인합니다. |
| `python build.py --portable --flutter --hwcodec --vram` | CI와 같은 옵션입니다(`--vram`은 x64 전용 GPU 인코딩). `cargo build --lib`로 `librustdesk.dll` → `flutter build windows` → 가상 디스플레이 DLL 복사 → `libs/portable`의 패커로 **단일 설치 exe**(`rustdesk-1.5.3-install.exe`) 생성. CI는 서명 때문에 패킹을 따로 하지만(`--skip-portable-pack`), 로컬에서는 한 번에 만듭니다. |
| `dist\`로 복사 | 설치 exe와 실행 폴더 압축본을 만듭니다. |

CI가 추가로 넣는 **가상 디스플레이 드라이버(usbmmidd)**와 **프린터 드라이버**는 넣지 않았습니다. 원격 접속에는 필요 없고, "가상 디스플레이", "원격 인쇄" 기능만 빠집니다.

## 6. 설치

- `dist\rustdesk-1.5.3-windows-x86_64-local.exe`를 실행합니다. 설치 없이 바로 쓸 수도 있고, 앱 안에서 "설치"를 누를 수도 있습니다. 서비스로 설치하려면 관리자 권한이 필요합니다.
- **서명되지 않은 exe라** Windows SmartScreen이 경고합니다. "추가 정보" → "실행"을 누르세요.
- 설정 → 네트워크에서 **ID 서버, 릴레이 서버, Key**를 입력합니다.
