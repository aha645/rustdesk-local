# RustDesk Android build environment (project-local). Usage: source ./env.sh   (bash / zsh)
# 지원 호스트: Ubuntu Linux x86_64, macOS x86_64
# 이 파일의 위치 = 작업 폴더. bash 는 BASH_SOURCE, zsh 는 %x 로 자기 경로를 얻는다.
if [ -n "${BASH_SOURCE[0]:-}" ]; then
  _rd_src="${BASH_SOURCE[0]}"
elif [ -n "${ZSH_VERSION:-}" ]; then
  eval '_rd_src="${(%):-%x}"'
else
  _rd_src="$0"
fi
export RD_ROOT="$(cd "$(dirname "$_rd_src")" && pwd)"
unset _rd_src
export RD_TOOLS="$RD_ROOT/tools"

# 호스트 OS: NDK 의 미리 빌드된 도구 폴더 이름이 다르다 (macOS 는 CPU 와 관계없이 darwin-x86_64)
case "$(uname -s)" in
  Darwin) export RD_HOST_OS=macos; export NDK_HOST_TAG=darwin-x86_64 ;;
  *)      export RD_HOST_OS=linux; export NDK_HOST_TAG=linux-x86_64 ;;
esac

# JDK: 이미 JAVA_HOME 을 지정했으면 그대로 사용. 아니면 tools/jdk(관리자 권한 없이 푼 JDK) → OS 기본 위치 순서
# (Gradle 8.11 / AGP 8.10: JDK 17~21)
if [ -z "${JAVA_HOME:-}" ]; then
  if [ -d "$RD_TOOLS/jdk/Contents/Home" ]; then      # macOS tar.gz 구조
    JAVA_HOME="$RD_TOOLS/jdk/Contents/Home"
  elif [ -x "$RD_TOOLS/jdk/bin/java" ]; then          # Linux tar.gz 구조
    JAVA_HOME="$RD_TOOLS/jdk"
  elif [ "$RD_HOST_OS" = macos ]; then
    JAVA_HOME="$(/usr/libexec/java_home -v 21 2>/dev/null || /usr/libexec/java_home -v 17 2>/dev/null)"
  else
    for _j in /usr/lib/jvm/java-21-openjdk-amd64 /usr/lib/jvm/java-17-openjdk-amd64; do
      [ -d "$_j" ] && { JAVA_HOME="$_j"; break; }
    done
    unset _j
  fi
  export JAVA_HOME
fi

export CARGO_HOME="$RD_TOOLS/cargo"
export RUSTUP_HOME="$RD_TOOLS/rustup"
export ANDROID_HOME="$RD_TOOLS/android-sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export ANDROID_NDK_HOME="$RD_TOOLS/android-ndk-r28c"
export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"
export VCPKG_ROOT="$RD_TOOLS/vcpkg"
export PUB_CACHE="$RD_TOOLS/pub-cache"
export GRADLE_USER_HOME="$RD_TOOLS/gradle"
export ANDROID_USER_HOME="$RD_TOOLS/android-user"
export FLUTTER_ROOT="$RD_TOOLS/flutter-3.24.5"
export PATH="$RD_TOOLS/nasm/bin:${JAVA_HOME:+$JAVA_HOME/bin:}$CARGO_HOME/bin:$FLUTTER_ROOT/bin:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"
# macOS: CocoaPods 등 Ruby gem 을 관리자 권한 없이 tools/gems 에 설치/사용
if [ "$RD_HOST_OS" = macos ]; then
  export GEM_HOME="$RD_TOOLS/gems"
  export PATH="$GEM_HOME/bin:$PATH"
fi
export VCPKG_DOWNLOADS="$RD_TOOLS/vcpkg-downloads"
export VCPKG_DEFAULT_BINARY_CACHE="$RD_TOOLS/vcpkg-bincache"
mkdir -p "$VCPKG_DOWNLOADS" "$VCPKG_DEFAULT_BINARY_CACHE"

_NDK_PREBUILT="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$NDK_HOST_TAG"
export LIBCLANG_PATH="$_NDK_PREBUILT/lib"  # bindgen용 libclang (NDK 내장)
# bindgen 이 호스트(/usr/include) 대신 NDK sysroot 헤더를 사용하도록 지정
_NDK_SYSROOT="$_NDK_PREBUILT/sysroot"
# 와일드카드 대신 find 사용: zsh 는 일치하는 파일이 없으면(NDK 설치 전) 오류를 내기 때문
_NDK_CLANG_INC="$(find "$_NDK_PREBUILT/lib/clang" -mindepth 2 -maxdepth 2 -type d -name include 2>/dev/null | head -1)"
export BINDGEN_EXTRA_CLANG_ARGS_aarch64_linux_android="--sysroot=$_NDK_SYSROOT -isystem $_NDK_CLANG_INC -I$_NDK_SYSROOT/usr/include/aarch64-linux-android"
export BINDGEN_EXTRA_CLANG_ARGS_armv7_linux_androideabi="--sysroot=$_NDK_SYSROOT -isystem $_NDK_CLANG_INC -I$_NDK_SYSROOT/usr/include/arm-linux-androideabi"
export BINDGEN_EXTRA_CLANG_ARGS_x86_64_linux_android="--sysroot=$_NDK_SYSROOT -isystem $_NDK_CLANG_INC -I$_NDK_SYSROOT/usr/include/x86_64-linux-android"
