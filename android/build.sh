#!/bin/zsh
# 构建 Android 发布版 APK，并复制到仓库根目录 dist/
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(pwd)"
REPO="$(cd .. && pwd)"

# 优先使用仓库本地 .toolchain（开发机自检用），否则使用系统环境 / Gradle Wrapper
if [[ -z "${JAVA_HOME:-}" && -x "$REPO/.toolchain/jdk/Contents/Home/bin/java" ]]; then
    export JAVA_HOME="$REPO/.toolchain/jdk/Contents/Home"
fi
if [[ -z "${ANDROID_HOME:-}" && -d "$REPO/.toolchain/sdk" ]]; then
    export ANDROID_HOME="$REPO/.toolchain/sdk"
    printf 'sdk.dir=%s\n' "$ANDROID_HOME" > local.properties
fi
if [[ -x "$REPO/.toolchain/gradle/bin/gradle" ]]; then
    GRADLE="$REPO/.toolchain/gradle/bin/gradle"
else
    GRADLE="./gradlew"
fi

VERSION=$(sed -n "s/.*versionName '\([^']*\)'.*/\1/p" app/build.gradle | head -1)
"$GRADLE" --no-daemon assembleRelease
mkdir -p "$REPO/dist"
OUT="$REPO/dist/ECHO扫描-${VERSION}-android.apk"
cp "app/build/outputs/apk/release/app-release.apk" "$OUT"
echo "已生成：$OUT（$(du -h "$OUT" | cut -f1)）"
