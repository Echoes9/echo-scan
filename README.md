# ECHO 扫描

**局域网扫描仪扫描工具**：免驱连接同一局域网下的扫描仪，支持 **eSCL（AirScan）** 与 **WSD / WS-Scan** 两类协议，不依赖厂商驱动或任何第三方库。

提供 macOS 原生 Swift / AppKit 应用与 Android 原生应用（Java），仓库同时包含一个早期 Python 命令行版本（`echo_scan.py`，纯标准库，同样走 WSD）。

## 界面预览

| 主界面 | 扫描中 |
| --- | --- |
| <img src="docs/screenshots/main.png" width="420" alt="主界面：选择扫描仪、来源、纸张、色彩、质量与保存位置"> | <img src="docs/screenshots/scanning.png" width="420" alt="扫描中：显示当前取回页数"> |

| 设置与权限 | 扫描历史 |
| --- | --- |
| <img src="docs/screenshots/settings.png" width="360" alt="设置与权限：按日期或项目整理、命名模板、系统权限"> | <img src="docs/screenshots/history.png" width="520" alt="扫描历史：最近保存的扫描记录"> |

Android 版：

| 主界面 | 设置 | 扫描历史 |
| --- | --- | --- |
| <img src="docs/screenshots/android-main.png" width="240" alt="Android 主界面"> | <img src="docs/screenshots/android-settings.png" width="240" alt="Android 设置"> | <img src="docs/screenshots/android-history.png" width="240" alt="Android 扫描历史"> |

## 功能

- **自动发现**：eSCL（80 / 443 / 8080 / 8443，Bonjour `_uscan._tcp`）、WSD / WS-Scan（WS-Discovery UDP 3702 + 3911 / 8018 / 53048 / 5357），支持网段扫描与手动输入地址（IP、主机名、`host:port`、`https://…/path`）。
- **能力协商**：按设备声明的来源（平板 / 进稿器）、分辨率、色彩与传输格式自动生成扫描票据；不支持项就近回退。
- **扫描**：平板与自动进稿器（多页）、彩色 / 灰度 / 黑白、75–1200 dpi 可选；全黑页自动跳过并提示。
- **输出**：多页 PDF 合并，或 JPG / PNG；支持 180° 反向纠正。
- **保存与命名**：按日期或项目建文件夹；命名预设 + 自定义模板（`{date}` `{time}` `{project}` `{dpi}` `{color}` `{source}` `{pages}` `{page}` `{seq}`，其中 `{seq}` 为当天跨批次连续编号）。
- **扫描历史**：保留最近 30 条保存记录，可在访达中显示。
- **低内存**：逐页取回、逐页暂存，确认后一次性落盘；响应边收边写临时文件，不整包驻留内存。
- **界面**：磨砂玻璃风格（macOS 26+ 使用系统液态玻璃，旧系统回退自绘），底部状态条循环展示状态与提示。

## 系统要求

- macOS 版：macOS 13.0 及以上，Apple 芯片（arm64）或 Intel（x86_64）
- Android 版：Android 8.0（API 26）及以上，arm64 / x86_64 设备
- 与扫描仪处于同一局域网

## 下载安装

从 [Releases](../../releases) 下载对应平台的安装包：

- `ECHO-Scan-<版本>-arm64.dmg`（macOS，Apple 芯片）
- `ECHO-Scan-<版本>-x86_64.dmg`（macOS，Intel）
- `ECHO-Scan-<版本>-android.apk`（Android）

> 本地构建产物的文件名为 `ECHO扫描-<版本>-<架构>.dmg`；GitHub Releases 不接受中文附件名，上传时已改为 `ECHO-Scan-...`，应用内容完全相同。

打开 DMG，将 **ECHO扫描.app** 拖入「应用程序」文件夹即可。

Android 版直接安装 APK（需在系统设置中允许「安装未知应用」；也可通过 `adb install` 安装）。

> 本应用使用 ad-hoc 本地签名，未经过 Apple Developer ID 公证。首次打开时请在「应用程序」中右键点击应用 → 选择「打开」；若提示「已损坏，无法打开」，请在终端执行：
>
> ```bash
> xattr -dr com.apple.quarantine "/Applications/ECHO扫描.app"
> ```
>
> macOS 15 及以上没有右键「打开」入口时，请到 **系统设置 → 隐私与安全性 → 仍要打开**。

首次使用时系统会询问「本地网络」「文稿 / 桌面 / 下载」等权限，请点击「允许」。

## 使用说明

1. 启动后自动搜索局域网扫描仪；未发现时可在设备下拉菜单中选择「手动输入地址…」，输入 IP 或 `主机:端口`。
2. 选择来源（平板 / 进稿器）、色彩、分辨率与输出格式（PDF / JPG / PNG）。
3. 点击「开始扫描」。多页任务会显示当前页数；全黑页会被自动跳过。
4. 完成后确认保存位置与文件名，点击保存。保存成功后可通过「历史记录」或「在访达中显示」查看。

输出目录、命名模板、整理方式可在右上角齿轮「设置」中调整。

## 从源码构建（macOS）

需要 Xcode 命令行工具（`swiftc`，可通过 `xcode-select --install` 安装）。

```bash
cd macos
./build.sh                    # 同时构建 arm64 与 x86_64，生成两个 DMG
ARCHS="arm64" ./build.sh      # 只构建指定架构
```

构建产物输出到仓库根目录的 `dist/`：

- `ECHO扫描-<版本>-arm64.dmg`
- `ECHO扫描-<版本>-x86_64.dmg`

版本号取自 `macos/Info.plist` 的 `CFBundleShortVersionString`，构建时会同步更新本机的 `macos/ECHO扫描.app`。

如需 Apple Developer ID 签名与公证，可设置环境变量：

```bash
SIGN_ID="Developer ID Application: 你的名字 (TEAMID)" \
NOTARY_PROFILE="你的 notarytool profile" \
./build.sh
```

## Android 版

Android 原生应用（Java + AndroidX / Material，无 Kotlin 依赖），当前版本 `v1.0.0`：

- **协议与发现**：与桌面版一致——Bonjour / NSD（`_uscan._tcp`）、WS-Discovery UDP 3702 组播、网段端口扫描兜底；找不到时可手动输入 `IP`、`主机:端口` 或 `https://…`。扫描优先走 eSCL，设备未实现 `ScanJobs` 时自动回退 WSD。
- **扫描能力**：平板 / 进稿器、A4 / A5 / B5 / Letter / Legal / 6 寸照片、彩色 / 灰度 / 黑白、75–1200 dpi、PDF / JPEG / PNG；进稿器多页逐页回传并自动 180° 纠正；全黑无效帧自动跳过并记录跳过页数。
- **保存与命名**：保存到系统「文档/ECHO扫描」（Android 10+ 通过 MediaStore 写入，无需存储权限）；支持不新建文件夹 / 按日期 / 按项目整理，10 种命名预设 + 自定义模板，占位符与桌面版一致（`{date}` `{time}` `{seq}` `{project}` `{dpi}` `{color}` `{source}` `{pages}` `{page}`），`{seq}` 为当天跨批次连续编号。
- **历史记录**：保留最近 30 条，点击即可用系统应用打开 PDF / 图片。
- **与桌面版的差异**：Android 版为独立实现与独立版本线（从 `v1.0.0` 开始）；不包含桌面版的 WSD 任务预热；保存目录固定为「文档/ECHO扫描」；高分辨率（600/1200 dpi）扫描需要较多内存，建议手机端优先使用 150–300 dpi。

构建（需要 JDK 17 与 Android SDK，安装 `platforms;android-35` 与 `build-tools;35.0.0`）：

```bash
cd android
./gradlew assembleRelease      # 产物：app/build/outputs/apk/release/app-release.apk
```

发布版默认使用项目配置的签名密钥（`android/keystore.properties`，不提交到仓库）；未配置时回退为 debug 签名，便于本地调试。

## 命令行版本（Python 3，纯标准库）

`echo_scan.py` 是早期的命令行实现，通过 WSD Scan 协议提交任务并取回图像，再用系统自带的 `sips` 转换格式。

```bash
python3 echo_scan.py                               # 平板，A4，300dpi 灰度，输出 PDF
python3 echo_scan.py --source adf                  # 进稿器，多页合成一个 PDF
python3 echo_scan.py --dpi 600 --color color       # 600dpi 彩色
python3 echo_scan.py --format jpg --output ~/Desktop/scan.jpg
python3 echo_scan.py --host 192.168.1.31           # 指定设备地址
python3 echo_scan.py --help                        # 查看全部参数（纸张尺寸、扫描区域等）
```

也可以直接双击 `扫描.command`。

## 项目结构

```
echo-scan/
├── macos/
│   ├── Sources/            # Swift 源码
│   │   ├── main.swift          # 应用入口、主窗口与扫描流程控制
│   │   ├── Discovery.swift     # eSCL / WSD 设备发现与网段扫描
│   │   ├── Scanners.swift      # eSCL 与 WSD 协议客户端、图像提取与暂存
│   │   ├── OutputSettings.swift# 保存整理与命名模板
│   │   ├── History.swift       # 扫描历史
│   │   ├── StatusTicker.swift  # 底部状态玻璃条
│   │   ├── Glass.swift / FrostedAccent.swift / GlassTextButton.swift / ScanProgress.swift
│   │   └── ...
│   ├── Info.plist
│   ├── build.sh            # 构建与打包 DMG
│   ├── icon.swift          # 图标生成
│   └── echo.entitlements
├── android/
│   ├── app/src/main/java/com/echoes9/echoscan/
│   │   ├── MainActivity.java       # 主界面与扫描流程
│   │   ├── SettingsActivity.java   # 保存与命名设置
│   │   ├── HistoryActivity.java    # 扫描历史
│   │   ├── Discovery.java          # NSD / WS-Discovery / 网段扫描
│   │   ├── ESCLScanner.java        # eSCL 客户端
│   │   ├── WSDScanner.java         # WSD 客户端（SOAP / MTOM / DIB）
│   │   ├── ImagePipeline.java      # 图像提取解码、黑页检测、暂存与 MediaStore 保存
│   │   ├── PdfWriter.java          # 多页 PDF 合并（DCTDecode 直接嵌入）
│   │   ├── OutputSettings.java     # 命名模板与连续编号
│   │   └── Ui.java                 # 磨砂玻璃风格 UI 构件
│   ├── build.gradle / settings.gradle / gradlew
│   └── app/build.gradle
├── echo_scan.py            # Python 命令行版本
└── 扫描.command             # 双击运行命令行版本
```

## 兼容性说明

- 已在 **HP LaserJet Pro MFP M128fn** 上完成完整实测（该机型的 eSCL 仅提供能力查询，实际扫描走 WSD 3911 `/scanner`）。
- 协议实现按通用规范编写：eSCL 按 Platen / Adf 解析能力，WSD 通过 `GetScannerElements` 协商票据，不绑定特定品牌或型号。不同厂商固件行为可能存在差异，如遇问题欢迎提交 Issue。

## 隐私

应用仅在局域网内与扫描仪直接通信，无云端服务、无遥测、不收集任何数据。macOS 版设置与历史记录保存在本机 `UserDefaults`（bundle id：`local.echo.scan`）；Android 版保存在应用私有 `SharedPreferences`（包名：`com.echoes9.echoscan`），扫描件写入系统「文档/ECHO扫描」。

## 许可证

[MIT](LICENSE)
