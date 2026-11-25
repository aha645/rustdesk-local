# RustDesk Windows build environment (project-local).
# 사용법 (PowerShell, 작업 폴더에서):  . .\windows\env.ps1      ← 앞의 ". " 이 있어야 현재 창에 설정이 남음
# 모든 도구를 작업 폴더의 tools\ 에서 쓰도록 환경변수를 설정한다. 시스템 설정은 바꾸지 않는다.

$env:RD_ROOT  = (Resolve-Path "$PSScriptRoot\..").Path
$env:RD_TOOLS = "$env:RD_ROOT\tools"

$env:CARGO_HOME   = "$env:RD_TOOLS\cargo"
$env:RUSTUP_HOME  = "$env:RD_TOOLS\rustup"
$env:VCPKG_ROOT   = "$env:RD_TOOLS\vcpkg"
$env:VCPKG_DOWNLOADS            = "$env:RD_TOOLS\vcpkg-downloads"
$env:VCPKG_DEFAULT_BINARY_CACHE = "$env:RD_TOOLS\vcpkg-bincache"
$env:VCPKG_DEFAULT_HOST_TRIPLET = "x64-windows-static"
$env:PUB_CACHE    = "$env:RD_TOOLS\pub-cache"
$env:FLUTTER_ROOT = "$env:RD_TOOLS\flutter-3.24.5"
New-Item -ItemType Directory -Force -Path $env:VCPKG_DOWNLOADS, $env:VCPKG_DEFAULT_BINARY_CACHE | Out-Null

# bindgen 이 쓸 libclang: tools\llvm (압축 해제본) → 기본 설치 위치 순서로 찾는다
if (-not $env:LIBCLANG_PATH) {
    foreach ($p in @("$env:RD_TOOLS\llvm\bin", "C:\Program Files\LLVM\bin")) {
        if (Test-Path "$p\libclang.dll") { $env:LIBCLANG_PATH = $p; break }
    }
}

# tools\bin: build.py 가 부르는 python3 대체 실행 파일 등 (build-windows.ps1 이 만듦)
$env:Path = "$env:RD_TOOLS\bin;$env:CARGO_HOME\bin;$env:FLUTTER_ROOT\bin;$env:Path"

Write-Host "RD_ROOT=$env:RD_ROOT"
Write-Host "LIBCLANG_PATH=$env:LIBCLANG_PATH"
