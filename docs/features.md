# 로컬 수정 기능

이 저장소의 `main` 브랜치에 들어 있는 수정 2가지입니다. 빌드 방법은 [README](../README.md)의 빌드 문서를 보세요.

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

### 변경 파일 (Rust는 변경 없음 → 수정 후 [Android 빌드](build-android.md) 5-4(APK)만 다시 하면 됨)
| 파일 | 내용 |
|---|---|
| `flutter/lib/common/ime_toggle.dart` (신규) | `ImeToggle`: 키 설정과 전송, 순차 큐, 언어 전환 키 버리기, 설정창, 진단 로그. `HangulKeyInput`: 두벌식 변환 |
| `flutter/lib/models/input_model.dart` | `handleKeyEvent` 앞부분에 연결 코드 3줄(진단 로그 / 언어 전환 키 버림 / 가상키보드 Backspace를 입력창에 넘김) |
| `flutter/lib/mobile/pages/remote_page.dart` | 보조키 바 `한/영` 버튼, 입력창 변경 시 `HangulKeyInput.handle` 호출, 설정창이 열려 있으면 숨은 입력창이 포커스를 가져가지 않게 함 |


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
