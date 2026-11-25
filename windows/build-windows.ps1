# Windows(x64) 데스크톱 앱 빌드: vcpkg(x64-windows-static) -> Rust -> Flutter Windows -> 설치 exe
# 공식 CI(.github/workflows/flutter-build.yml 의 build-for-windows-flutter, x86_64) 절차를 로컬에서 재현.
# 실행 (PowerShell, 작업 폴더에서):  .\windows\build-windows.ps1
$ErrorActionPreference = "Stop"
. "$PSScriptRoot\env.ps1"

if (-not $env:LIBCLANG_PATH) { throw "LLVM(libclang.dll)을 찾지 못했습니다. docs\build-windows-desktop.md 3장을 보세요." }

# build.py 는 내부에서 python3 / pip3 를 부른다. python.org 설치본에는 python3.exe 가 없어서
# (Microsoft Store 바로가기가 대신 잡힘) python 으로 넘겨주는 python3.cmd 를 tools\bin 에 만든다.
$py3 = Get-Command python3 -ErrorAction SilentlyContinue
if (-not $py3 -or $py3.Source -like "*WindowsApps*") {
    New-Item -ItemType Directory -Force -Path "$env:RD_TOOLS\bin" | Out-Null
    Set-Content -Encoding ASCII -Path "$env:RD_TOOLS\bin\python3.cmd" -Value "@python %*"
    Set-Content -Encoding ASCII -Path "$env:RD_TOOLS\bin\pip3.cmd" -Value "@python -m pip %*"
}
python3 --version
if ($LASTEXITCODE -ne 0) { throw "python 을 찾지 못했습니다 (python.org 설치, PATH 추가 확인)." }

Set-Location "$env:RD_ROOT\rustdesk"
git submodule update
if ($LASTEXITCODE -ne 0) { throw "git submodule update 실패" }

Write-Host "=== [1/4] vcpkg x64-windows-static ==="
& "$env:VCPKG_ROOT\vcpkg.exe" install --triplet x64-windows-static --x-install-root="$env:VCPKG_ROOT\installed"
if ($LASTEXITCODE -ne 0) { throw "vcpkg 실패" }

Write-Host "=== [2/4] Flutter 준비 (엔진 교체, 패치) ==="
flutter precache --windows
$engine = "$env:FLUTTER_ROOT\bin\cache\artifacts\engine\windows-x64-release"
$marker = "$engine\.rustdesk-engine"
if (-not (Test-Path $marker)) {
    # https://github.com/flutter/flutter/issues/155685 : CI 와 같이 RustDesk 전용 엔진으로 교체
    Invoke-WebRequest -Uri https://github.com/rustdesk/engine/releases/download/main/windows-x64-release.zip -OutFile "$env:RD_TOOLS\windows-x64-release.zip"
    Expand-Archive -Force -Path "$env:RD_TOOLS\windows-x64-release.zip" -DestinationPath "$env:RD_TOOLS\windows-x64-release"
    Copy-Item -Force -Recurse "$env:RD_TOOLS\windows-x64-release\*" $engine
    New-Item -ItemType File -Force -Path $marker | Out-Null
}
git -C $env:FLUTTER_ROOT diff --quiet -- packages/flutter/lib/src/material/dropdown_menu.dart
if ($LASTEXITCODE -eq 0) {
    git -C $env:FLUTTER_ROOT apply "$env:RD_ROOT\rustdesk\.github\patches\flutter_3.24.4_dropdown_menu_enableFilter.diff"
}

Write-Host "=== [3/4] Rust + Flutter Windows + 설치 exe (build.py) ==="
if (-not (Test-Path flutter\lib\generated_bridge.dart)) { throw "브리지 파일 없음: 문서 4장(연결 코드 생성)을 먼저 하세요." }
python build.py --portable --flutter --hwcodec --vram
if ($LASTEXITCODE -ne 0) { throw "build.py 실패" }

Write-Host "=== [4/4] 결과물 복사 ==="
$ver = (Select-String -Path Cargo.toml -Pattern '^version = "(.+)"' | Select-Object -First 1).Matches.Groups[1].Value
New-Item -ItemType Directory -Force -Path "$env:RD_ROOT\dist" | Out-Null
Copy-Item -Force "rustdesk-$ver-install.exe" "$env:RD_ROOT\dist\rustdesk-$ver-windows-x86_64-local.exe"
Compress-Archive -Force -Path "flutter\build\windows\x64\runner\Release\*" -DestinationPath "$env:RD_ROOT\dist\rustdesk-$ver-windows-x86_64-local-folder.zip"
Get-ChildItem "$env:RD_ROOT\dist" | Where-Object Name -like "*windows*"
