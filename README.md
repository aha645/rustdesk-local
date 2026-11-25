# RustDesk 로컬 빌드 (rustdesk-local)

공식 RustDesk에 아래 두 가지를 더한 버전을 직접 빌드하기 위한 저장소입니다.
- **Android 한/영 입력:** 휴대폰 한글 자판 입력을 원격지 IME로 전달합니다. 한/영 전환은 버튼으로만 합니다.
- **외부 전송 차단 + 릴레이 전용:** rustdesk.com 등으로 정보를 보내지 않고, 내 서버(ID/릴레이)로만 연결합니다.

자세한 내용은 [docs/features.md](docs/features.md)를 보세요.

---

## 어떤 문서를 보면 되나

**빌드하는 PC**와 **만들 결과물**에 맞는 문서 하나만 처음부터 끝까지 따라 하면 됩니다.

| 빌드하는 PC | 만들 결과물 | 문서 | 상태 |
|---|---|---|---|
| Ubuntu (x86_64) | **Ubuntu 데스크톱** `.deb` | [docs/build-ubuntu-desktop.md](docs/build-ubuntu-desktop.md) | 빌드 검증됨 |
| Mac (Intel x86_64) | **macOS 데스크톱** `.dmg` | [docs/build-macos-desktop.md](docs/build-macos-desktop.md) | 미검증 |
| Windows (x64) | **Windows 데스크톱** `.exe` | [docs/build-windows-desktop.md](docs/build-windows-desktop.md) | 미검증 |
| Ubuntu (x86_64) 또는 Mac (Intel) | **Android** `.apk` (arm64) | [docs/build-android.md](docs/build-android.md) | Ubuntu에서 빌드·테스트 검증됨, Mac은 미검증 |

모든 빌드 문서는 같은 순서로 되어 있습니다: **① 준비물 확인 → ② 작업 폴더와 소스 받기 → ③ 도구 설치 → ④ 연결 코드 생성 → ⑤ 빌드 → ⑥ 설치.**

빌드하지 않고 바로 쓰려면 아래 "다운로드"에서 받으면 됩니다.

---

## 공통 개념

### 작업 폴더와 소스
이 GitHub 저장소(`aha645/rustdesk-local`, Private) 하나에 브랜치 세 개가 있습니다.

| 브랜치 | 내용 | 받는 위치 |
|---|---|---|
| `build-env` | **이 문서들과 빌드 스크립트** (`env.sh`, `docker/`, `macos/`, `windows/`) | 작업 폴더 `rustdesk-local/` |
| `main` | **RustDesk 소스** = 공식 소스(업스트림 이력 포함) + 우리 수정 커밋 1개 | 작업 폴더 안의 `rustdesk/` |
| `hbb_common-local` | 서브모듈 `libs/hbb_common`의 수정본. `main`이 자동으로 가져옴 | (자동) |

```bash
git clone -b build-env https://github.com/aha645/rustdesk-local.git        # 작업 폴더
cd rustdesk-local
git clone -b main --recurse-submodules https://github.com/aha645/rustdesk-local.git rustdesk   # 소스
```
- Private 저장소라 먼저 `gh auth login`(GitHub CLI)으로 로그인해야 합니다.
- `--recurse-submodules`를 빼면 서브모듈이 비어서 빌드가 실패합니다.

### 폴더 구조
```
rustdesk-local/             작업 폴더 (build-env 브랜치)
├── README.md               이 문서 (목차)
├── docs/                   빌드 문서, 기능/보안/git/문제해결 문서
├── env.sh                  Ubuntu/Mac 빌드 환경변수 (source ./env.sh, bash/zsh)
├── windows/                Windows 빌드: env.ps1(환경변수), build-windows.ps1
├── macos/                  macOS 데스크톱 빌드: build-macos.sh
├── docker/                 Ubuntu 데스크톱 빌드: Dockerfile, 스크립트
├── rustdesk/               소스 (main 브랜치, 직접 clone)
├── tools/                  빌드 도구 (Rust, Flutter, vcpkg, SDK/NDK …) — 직접 설치
└── dist/                   빌드 결과물 (apk, deb, dmg, exe)
```
- 빌드 도구는 모두 **`tools/` 안에** 설치합니다. 시스템이나 홈 폴더(`~/.cargo` 등)를 건드리지 않아서 다른 프로그램에 영향이 없고, `tools/`만 지우면 정리됩니다.
- `tools/`, `rustdesk/`, `dist/`는 이 저장소에 올라가지 않습니다(`.gitignore`).

### 사용 버전 (공식 CI와 동일)
| 도구 | 버전 | 쓰는 곳 |
|---|---|---|
| Rust | 1.75 (macOS 데스크톱은 1.81) | 전체 |
| Flutter | 3.24.5 (앱 빌드), 3.22.3 (연결 코드 생성) | 전체 |
| flutter_rust_bridge_codegen / cargo-expand | 1.80.1 / 1.0.95 | 연결 코드 생성 |
| vcpkg | 커밋 `9e593bb18ea69cc5095e012465dcd675a822ed0d` | 전체 |
| Android NDK / cargo-ndk | r28c / 3.1.2 | Android |
| LLVM | 15.0.6 | Windows |

### 공통 주의사항
- 이 빌드는 **ID 서버, 릴레이 서버, Key**를 설정하지 않으면 접속을 거부합니다. 앱의 설정 → 네트워크에서 입력하세요. Key가 없으면 암호화되지 않은 연결이 됩니다([docs/security.md](docs/security.md)).
- 원격 접속을 주고받는 **양쪽 모두** 같은 서버와 Key를 설정해야 합니다.
- 설치 파일은 공식 서명이 없습니다(Android는 디버그 키, Mac/Windows는 미서명). 그래서 공식 앱이 깔려 있으면 지우고 설치하거나, OS 경고에서 실행을 허용해야 합니다.

---

## 다운로드 (GitHub Releases, Private)

**https://github.com/aha645/rustdesk-local/releases**

| 릴리스 | 파일 | 대상 |
|---|---|---|
| `local-20261125` (`main` `cae4ba1f8`) | `rustdesk-1.5.3-android-arm64-local.apk` | Android arm64 |
| | `rustdesk-1.5.3-x86_64-jammy-local.deb` | Ubuntu 22.04+ / Debian 12 x86_64 |

```bash
gh release download local-20261125 --repo aha645/rustdesk-local --dir dist
sha256sum dist/*          # Mac: shasum -a 256 dist/*  — 릴리스 설명의 SHA-256 과 비교
```
새 릴리스를 올리는 방법은 [docs/git.md](docs/git.md)의 "GitHub 업로드"를 보세요.

---

## 그 밖의 문서

| 문서 | 내용 |
|---|---|
| [docs/features.md](docs/features.md) | 한/영 입력 기능(동작, 사용법, 변경 파일), 외부 전송 차단과 릴레이 전용 |
| [docs/security.md](docs/security.md) | 보안 조사 결과: 공식 서버로 가는 통신, 약한 부분, 대응 |
| [docs/git.md](docs/git.md) | 브랜치 구조, GitHub 업로드, 업스트림(공식) 업데이트 반영, 백업 |
| [docs/troubleshooting.md](docs/troubleshooting.md) | 빌드 중 겪은 문제와 해결, 한/영 입력 진단 로그 받는 법 |
