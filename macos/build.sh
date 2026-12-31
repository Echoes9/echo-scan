#!/bin/zsh
# 构建 ECHO扫描.app 并打包成可分发安装的 DMG（需要 Xcode 命令行工具中的 swiftc）
#
# 默认分别为 Apple 芯片（arm64）和 Intel（x86_64）各打一个安装包：
#   dist/ECHO扫描-<版本>-arm64.dmg
#   dist/ECHO扫描-<版本>-x86_64.dmg
# 可通过环境变量限制只打某个架构，例如：ARCHS="arm64" ./build.sh
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="ECHO扫描"
DIST_DIR="$(pwd)/../dist"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
SIGN_ID="${SIGN_ID:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
ENTITLEMENTS="$(pwd)/echo.entitlements"
ARCHS_LIST=(${=ARCHS:-arm64 x86_64})
HOST_ARCH="$(uname -m)"
if [[ "$HOST_ARCH" != "arm64" && "$HOST_ARCH" != "x86_64" ]]; then
    HOST_ARCH="arm64"
fi

# ---- 正式签名 / 公证（可选，需 Apple Developer Program 会员）----
# 用法：
#   SIGN_ID="Developer ID Application: 你的名字 (TEAMID)" \
#   NOTARY_PROFILE="echo-notary" ./build.sh
# 只设 SIGN_ID 不设 NOTARY_PROFILE：用 Developer ID 签名但不提交公证；
# 两个都不设：沿用 ad-hoc 本地签名 + 安装说明里的手动放行步骤。

rm -rf build
mkdir -p build "$DIST_DIR"

echo "[1/5] 生成应用图标…"
if swiftc -O icon.swift -o build/makeicon 2>/dev/null && build/makeicon build/AppIcon.png 2>/dev/null; then
    ICONSET=build/AppIcon.iconset
    mkdir -p "$ICONSET"
    # 优先用 Pillow 把图标量化为 256 色索引 PNG（渐变观感基本不变，icns 从约 900KB 降到约 150KB）；
    # 没有 Pillow 的机器退回 sips 直接缩放，仅体积大一些，不影响构建。
    if python3 - <<'PY' >/dev/null 2>&1
from PIL import Image
src = Image.open('build/AppIcon.png').convert('RGBA')
sizes = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
for size, scale in sizes:
    px = size * scale
    im = src.resize((px, px), Image.LANCZOS)
    q = im.quantize(colors=256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.FLOYDSTEINBERG)
    suffix = '@2x' if scale == 2 else ''
    q.save('build/AppIcon.iconset/icon_%dx%d%s.png' % (size, size, suffix), optimize=True, compress_level=9)
PY
    then
        echo "    图标已量化压缩"
    else
        for size in 16 32 128 256 512; do
            sips -z $size $size build/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
            double=$((size * 2))
            sips -z $double $double build/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
        done
    fi
    iconutil -c icns "$ICONSET" -o build/AppIcon.icns
    echo "    AppIcon.icns：$(du -h build/AppIcon.icns | cut -f1)"
else
    echo "    （图标生成失败，跳过）"
fi
ICON="$PWD/build/AppIcon.icns"

echo "[2/5] 分架构编译（macOS 13.0+，-Osize + strip）…"
BUILT_ARCHS=()
for arch in $ARCHS_LIST; do
    out="build/${APP_NAME}-${arch}"
    if swiftc -Osize -swift-version 5 -target "${arch}-apple-macos13.0" \
        -framework AppKit Sources/*.swift -o "$out" 2>"build/${arch}.log"; then
        # 去掉本地符号表（签名之前执行），可执行文件约缩小 30%–40%
        strip -x "$out" 2>/dev/null || true
        BUILT_ARCHS+=("$arch")
        echo "    ${arch}：$(du -h "$out" | cut -f1)"
    else
        if [[ "$arch" == "$HOST_ARCH" ]]; then
            echo "    错误：本机架构 ${arch} 编译失败"
            tail -30 "build/${arch}.log"
            exit 1
        fi
        echo "    （${arch} 编译失败，跳过该架构；详情见 build/${arch}.log）"
    fi
done
if (( ${#BUILT_ARCHS[@]} == 0 )); then
    echo "错误：没有任何架构编译成功"
    exit 1
fi

echo "[3/5] 组装并签名 .app（每个架构一个独立包）…"
for arch in $BUILT_ARCHS; do
    APP="build/app-${arch}/${APP_NAME}.app"
    rm -rf "build/app-${arch}"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
    cp "build/${APP_NAME}-${arch}" "$APP/Contents/MacOS/${APP_NAME}"
    cp Info.plist "$APP/Contents/Info.plist"
    if [[ -f "$ICON" ]]; then
        cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
    fi
    printf 'APPL????' > "$APP/Contents/PkgInfo"

    if [[ -n "$SIGN_ID" ]]; then
        # 公证要求：Developer ID Application 证书 + Hardened Runtime + 安全时间戳
        codesign --force --timestamp --options runtime \
            --entitlements "$ENTITLEMENTS" --identifier local.echo.scan \
            --sign "$SIGN_ID" "$APP"
        codesign --verify --deep --strict --verbose=2 "$APP"
        if [[ -n "$NOTARY_PROFILE" ]]; then
            echo "    提交 ${arch} App 公证（Apple 服务器校验，通常 1–5 分钟）…"
            rm -f "build/notarize-${arch}.zip"
            ditto -c -k --keepParent "$APP" "build/notarize-${arch}.zip"
            xcrun notarytool submit "build/notarize-${arch}.zip" --keychain-profile "$NOTARY_PROFILE" --wait
            xcrun stapler staple "$APP"
            spctl -a -vvv -t exec "$APP"
        fi
    else
        codesign --force --sign - "$APP" >/dev/null 2>&1 || true
    fi
    echo "    ${arch} 应用包已就绪"
done

echo "[4/5] 生成各架构 DMG 安装包…"
for arch in $BUILT_ARCHS; do
    APP="build/app-${arch}/${APP_NAME}.app"
    DMG="$DIST_DIR/${APP_NAME}-${VERSION}-${arch}.dmg"
    STAGE="build/dmg-${arch}"
    rm -rf "$STAGE"
    mkdir -p "$STAGE"
    cp -R "$APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"

    if [[ "$arch" == "arm64" ]]; then
        ARCH_NOTE="Apple 芯片（arm64）"
    else
        ARCH_NOTE="Intel（x86_64）"
    fi
    if [[ -n "$SIGN_ID" && -n "$NOTARY_PROFILE" ]]; then
        cat > "$STAGE/安装说明.txt" <<NOTE
ECHO 扫描 ${VERSION} · ${ARCH_NOTE} 版

1. 把「${APP_NAME}.app」拖到右侧的 Applications（应用程序）文件夹。
2. 双击即可打开（本版本已完成 Apple 开发者签名与公证，无需手动放行）。
3. 首次使用时如系统询问“本地网络”“文稿”等权限，请点击“允许”。
   也可以在应用内右上角齿轮 →“设置与权限”中查看并跳转系统设置。
4. 需要与扫描仪处于同一局域网。

NOTE
    else
        cat > "$STAGE/安装说明.txt" <<NOTE
ECHO 扫描 ${VERSION} · ${ARCH_NOTE} 版

1. 把「${APP_NAME}.app」拖到右侧的 Applications（应用程序）文件夹。
2. 首次打开：在“应用程序”里右键点击 ECHO扫描 → 选择“打开” → 在弹窗中再点“打开”。
   （本应用未做苹果开发者公证，直接双击会被系统拦截；右键“打开”一次后即可正常双击启动。）
   若系统提示“已损坏，无法打开”，请在终端执行：
   xattr -dr com.apple.quarantine "/Applications/${APP_NAME}.app"
   （macOS 15 及以上已移除右键“打开”的入口：到 系统设置 → 隐私与安全性 → 仍要打开。）
3. 首次使用时如系统询问“本地网络”“文稿”等权限，请点击“允许”。
   也可以在应用内右上角齿轮 →“设置与权限”中查看并跳转系统设置。
4. 需要与扫描仪处于同一局域网。

NOTE
    fi

    rm -f "$DMG"
    # macOS 26+ 优先用新版 diskutil（UDZO 压缩更充分）；旧系统退回 hdiutil
    if ! diskutil image create from --format UDZO --volumeName "$APP_NAME" "$STAGE" "$DMG" >/dev/null 2>&1 || [[ ! -f "$DMG" ]]; then
        rm -f "$DMG"
        hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
    fi
    if [[ -n "$SIGN_ID" && -n "$NOTARY_PROFILE" ]]; then
        echo "    签名并公证 ${arch} DMG…"
        codesign --force --timestamp --sign "$SIGN_ID" "$DMG"
        xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG"
        spctl -a -vvv -t open --context context:primary-signature "$DMG"
    fi
    echo "    ${arch}：$DMG（$(du -h "$DMG" | cut -f1)）"
done

echo "[5/5] 更新本机应用并清理旧安装包…"
HOST_APP="build/app-${HOST_ARCH}/${APP_NAME}.app"
if [[ -d "$HOST_APP" ]]; then
    rm -rf "$APP_NAME.app"
    ditto "$HOST_APP" "$APP_NAME.app"
fi
# 只保留本次生成的安装包（按版本 + 架构），旧版本 / 旧架构 DMG 删除
for f in "$DIST_DIR"/${APP_NAME}-*.dmg; do
    [[ -e "$f" ]] || continue
    keep=0
    for arch in $BUILT_ARCHS; do
        if [[ "$(basename "$f")" == "${APP_NAME}-${VERSION}-${arch}.dmg" ]]; then
            keep=1
        fi
    done
    if (( keep == 0 )); then
        rm -f "$f"
    fi
done

if [[ -d "$HOST_APP" ]]; then
    echo "完成：$(pwd)/${APP_NAME}.app（${HOST_ARCH} 本机架构）"
fi
for arch in $BUILT_ARCHS; do
    echo "安装包：$DIST_DIR/${APP_NAME}-${VERSION}-${arch}.dmg"
done
