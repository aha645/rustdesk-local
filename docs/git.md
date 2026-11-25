# git 관리

## 브랜치 구조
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

## 실제로 사용한 git 명령 (작업 기록)

**1) 처음 브랜치 만들기 (2026-11-21)**
```bash
cd rustdesk
 빌드 때 sed 로 바꾼 파일은 커밋하지 않으므로 먼저 원복
git restore flutter/android/app/build.gradle flutter/android/gradle.properties

 한/영 기능 브랜치: master 에서 분기 후 커밋
git switch -c local/ime-toggle
git add flutter/lib/common/ime_toggle.dart flutter/lib/models/input_model.dart \
        flutter/lib/mobile/pages/remote_page.dart \
        flutter/android/app/src/main/kotlin/com/carriez/flutter_hbb/MainActivity.kt
git commit -m "[LOCAL] ime-toggle: ..."

 보안 브랜치: 한/영 브랜치 위에서 분기 (그래서 한/영 기능을 포함)
git switch -c local/privacy-relay-only

 서브모듈(hbb_common)에도 같은 이름의 브랜치를 만들고 먼저 커밋
git -C libs/hbb_common switch -c local/privacy-relay-only
git -C libs/hbb_common add -A
git -C libs/hbb_common commit -m "[LOCAL] privacy: ..."

 메인 저장소 커밋: 서브모듈이 가리키는 커밋(포인터)도 함께 커밋
git add libs/hbb_common src/client.rs src/common.rs src/lan.rs src/rendezvous_mediator.rs flutter/lib/common.dart
git commit -m "[LOCAL] privacy + relay-only: ..."
```

**2) 한/영 기능을 고칠 때마다 반복한 순서** (2026-11-21 ~ 11-25, 여러 번)
```bash
cd rustdesk
git status --short                          # 작업 트리가 깨끗한지 확인 (sed 변경은 이미 원복된 상태여야 함)
git switch local/ime-toggle                 # 한/영 브랜치로 이동
git submodule update                        # 서브모듈을 이 브랜치가 가리키는 커밋(원본)으로 맞춤
   ... flutter/lib/common/ime_toggle.dart 등 수정 ...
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

## GitHub 업로드 (저장소 1개: `aha645/rustdesk-local`, Private)
업스트림 이력은 남기고, 내 변경은 커밋 1개로 합쳐서 올립니다. 로컬의 작업 브랜치와 상세 이력은 서버에 올리지 않습니다.

| 서버 브랜치 | 내용 | 로컬 원본 |
|---|---|---|
| `main` | 업스트림 master + **커밋 1개**(한/영 + 보안). 빌드 기준 | `rustdesk/`의 `publish` |
| `hbb_common-local` | 서브모듈 수정본 (업스트림 hbb_common + 커밋 1개) | `rustdesk/libs/hbb_common`의 `local/privacy-relay-only` |
| `build-env` | 이 README, env.sh, docker 스크립트, .gitignore | 작업 폴더의 `master` |

`main`의 `.gitmodules`는 서브모듈 주소를 **같은 저장소**(`https://github.com/aha645/rustdesk-local.git`, 브랜치 `hbb_common-local`)로 가리킵니다. 그래서 저장소 하나로 받아서 빌드할 수 있습니다.

```bash
 합친 브랜치 만들기 (로컬)
cd rustdesk
git switch -c publish master
git merge --squash local/privacy-relay-only
git config -f .gitmodules submodule.libs/hbb_common.url https://github.com/aha645/rustdesk-local.git
git config -f .gitmodules submodule.libs/hbb_common.branch hbb_common-local
git add .gitmodules && git commit -m "[LOCAL] Android 한/영 입력 + 외부 전송 차단/릴레이 전용"
git diff --stat local/privacy-relay-only publish     # .gitmodules 만 나오면 정상

 원격 설정: 공식 저장소는 upstream (push 금지), 내 저장소는 origin
git remote rename origin upstream && git remote set-url --push upstream DISABLED
git remote add origin https://github.com/aha645/rustdesk-local.git
git -C libs/hbb_common remote rename origin upstream && git -C libs/hbb_common remote set-url --push upstream DISABLED
git -C libs/hbb_common remote add origin https://github.com/aha645/rustdesk-local.git

 저장소 만들기와 push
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
 이후 README의 표에서 고른 빌드 문서 순서대로 진행합니다. 서브모듈은 같은 저장소를 한 번 더 받습니다(약 100MB).
```

**다음에 변경을 올릴 때:** 로컬 브랜치에서 작업한 뒤 `publish`를 다시 만들어 강제 push 합니다(서버 이력은 계속 업스트림 + 1개).
```bash
cd rustdesk
git branch -D publish && git switch -c publish master
git merge --squash local/privacy-relay-only
 (.gitmodules 주소 변경 2줄 반복) → commit
git push --force-with-lease origin publish:main
git -C libs/hbb_common push --force-with-lease origin local/privacy-relay-only:hbb_common-local
```

## 원격 저장소 설정 (현재 상태)
```bash
cd rustdesk
git remote -v
 origin    https://github.com/aha645/rustdesk-local.git   (fetch/push)  ← 내 저장소
 upstream  https://github.com/rustdesk/rustdesk.git        (fetch)       ← 공식 저장소
 upstream  DISABLED                                        (push)        ← push 금지
git -C libs/hbb_common remote -v       # 서브모듈도 같은 구성 (upstream = rustdesk/hbb_common)
```
- **왜 `upstream` push를 `DISABLED`로:** 실수로 `git push upstream …`을 해도 주소가 없어서 실패합니다. 공식 저장소로 코드가 나갈 일이 없습니다. fetch(최신 받기)는 그대로 됩니다.
- **왜 원격을 둘로:** 공식 최신 코드는 `upstream`에서 받고, 내 결과물은 `origin`(Private)에 올리려고 나눴습니다.

## 업스트림 최신 반영 (공식 RustDesk 업데이트 받기)
> 아직 실제로 해 본 절차는 아닙니다. 충돌이 나면 멈추고 하나씩 해결합니다.
```bash
cd rustdesk
git status --short                                                 # ① 깨끗해야 함
git fetch upstream                                                 # ②
git switch master && git merge --ff-only upstream/master           # ③
git switch local/ime-toggle && git rebase master                   # ④
git switch local/privacy-relay-only && git rebase local/ime-toggle # ⑤

 서브모듈: 새 업스트림이 가리키는 hbb_common 위로 보안 커밋 옮기기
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
| ⑨ | 메인 저장소의 보안 커밋이 새 서브모듈 커밋을 가리키도록 고칩니다. 그다음 빌드 문서대로 다시 빌드하고, "GitHub 업로드"의 "다음에 변경을 올릴 때" 순서로 올립니다. |

## 패치로 백업 / 새 소스에 적용 (GitHub 외 백업이 필요할 때)
```bash
cd rustdesk
mkdir -p ../patches/rustdesk ../patches/hbb_common
git format-patch master..local/privacy-relay-only -o ../patches/rustdesk            # ①
git -C libs/hbb_common format-patch -1 local/privacy-relay-only -o ../../../patches/hbb_common   # ②
 새로 받은 공식 소스에 적용:
   git -C libs/hbb_common am ../../../patches/hbb_common/*.patch                  # ③
   git am ../patches/rustdesk/*.patch                                             # ④
```
| 번호 | 이유 |
|---|---|
| ① | 업스트림에 없는 내 커밋들을 커밋마다 `.patch` 파일로 만듭니다(메시지와 작성자 포함). 작업 폴더 저장소에 넣어 두면 소스 저장소 없이도 복원할 수 있습니다. |
| ② | 서브모듈의 내 커밋 1개(`-1`)를 패치로 만듭니다. `-o` 경로는 `-C`로 들어간 `libs/hbb_common` 기준이라 `../../../`입니다. |
| ③ | 서브모듈을 먼저 적용합니다. 메인 저장소의 보안 커밋이 이 서브모듈 커밋을 가리키기 때문입니다. |
| ④ | 메인 저장소 패치를 순서대로 적용합니다. 서브모듈 포인터 충돌이 나면 `git add libs/hbb_common && git am --continue`로 진행합니다. |

- 빌드할 때 `sed`로 바꾸는 `build.gradle`/`gradle.properties`는 커밋하지 않습니다. 빌드가 끝나면 `git restore`로 원복합니다([Android 빌드](build-android.md) 5-4 참고).
