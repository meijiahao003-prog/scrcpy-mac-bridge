# 安装日曜，配对月涵

[返回首页](../README.md) · [下载 v1.10.0 预发布版](https://github.com/meijiahao003-prog/scrcpy-mac-bridge/releases/tag/v1.10.0) · [日常操作](USAGE.md) · [安全说明](../SECURITY.md) · [从源码构建](#从源码构建)

普通用户只需下载 Mac 安装包。日曜会通过 USB 安装两个手机组件，把这台 Mac 与这部手机绑定。首次设置时请留意手机上的授权弹窗，完成无线连接后再拔线。已有旧版的用户先看[更新与换机](#更新与换机)。

## 先确认设备适用

- **Mac** 需要 Apple Silicon 芯片并运行 macOS 13 或更高版本。Intel Mac 不适用。
- **鸿蒙** 主要面向 HarmonyOS 4.2.0 系列。需要能在主用户下直接安装两个 APK、允许 USB 调试，并提供 ADB 和相应的兼容接口。没有原生 HAP 版本。仅支持鸿蒙原生应用的 HarmonyOS NEXT 环境，以及依赖第三方容器运行 APK 的环境，不在本次支持范围内。可参考[华为的安装包说明](https://consumer.huawei.com/cn/support/content/zh-cn01089223/)和[外部来源设置说明](https://consumer.huawei.com/cn/support/content/zh-cn16002242/)。
- **Android** 建议使用 Android 12 或以上。月涵最低要求 API 29，月涵通知最低要求 API 28，整套安装最低为 Android 10（API 29）。
- **两类手机** 均要求使用主用户和一条支持数据传输的 USB 线。点击通知跳转需要 API 31 或以上，外接键盘依赖 UHID，后台通知还受厂商省电策略影响。鸿蒙系统版本号不能直接换算成 API 级别。若系统或管理策略禁止安装、调试或授权，相应功能无法使用，请勿绕过系统防护。

v1.10.0 的安装和配对流程尚未完成真机端到端验收。详细的[检查清单](TESTING.md#安装与功能验收)可以帮助你区分安装、连接、通知和输入问题。

## 下载与校验

从 [GitHub Releases](https://github.com/meijiahao003-prog/scrcpy-mac-bridge/releases/tag/v1.10.0) 的 **Assets** 选择文件。页面自动生成的 Source code 文件供开发者使用。

| 文件 | 用途 |
| --- | --- |
| [Riyao-1.10.0-arm64.dmg](https://github.com/meijiahao003-prog/scrcpy-mac-bridge/releases/download/v1.10.0/Riyao-1.10.0-arm64.dmg) | 常规安装选这个。内含日曜和以下两个 APK。 |
| [SHA256SUMS.txt](https://github.com/meijiahao003-prog/scrcpy-mac-bridge/releases/download/v1.10.0/SHA256SUMS.txt) | 核对安装包的 SHA-256 摘要。 |
| [Yuehan-1.10.0.apk](https://github.com/meijiahao003-prog/scrcpy-mac-bridge/releases/download/v1.10.0/Yuehan-1.10.0.apk) | 可选下载，手机的月涵主程序。 |
| [Yuehan-Notifications-1.10.0.apk](https://github.com/meijiahao003-prog/scrcpy-mac-bridge/releases/download/v1.10.0/Yuehan-Notifications-1.10.0.apk) | 可选下载，独立的月涵通知组件。 |

在 Mac「终端」中运行以下命令。假设文件保存在「下载」目录，核对输出是否与发布页校验清单中同名文件的 64 位摘要完全一致。

```zsh
cd "$HOME/Downloads"
shasum -a 256 Riyao-1.10.0-arm64.dmg
```

若三个安装包和校验清单均已下载到同一目录，可一次检查所有文件。

```zsh
cd "$HOME/Downloads"
shasum -a 256 -c SHA256SUMS.txt
```

摘要不匹配请停止安装。摘要可检测文件差异，同一来源的校验清单无法独立证明发布者身份。即使手动安装两个 APK，也要使用同一版本的日曜通过 USB 完成配对。

## 安装与首次配对

### 1. 打开日曜

双击 DMG，将「日曜」拖到「应用程序」，再从「应用程序」打开。完成首次配对并选择「继续连接」后，日曜会在菜单栏显示手机图标。

本版使用临时签名，没有 Developer ID 签名，未经 Apple 公证。若 macOS 提示无法验证开发者，请先核对下载来源和摘要，了解风险后自行决定是否按 [Apple 的说明](https://support.apple.com/zh-cn/102445)在「系统设置 → 隐私与安全」里仅为日曜选择「仍要打开」。若提示文件已损坏或含有恶意软件，请停止安装。不要关闭系统安全检查。

首次启动日曜时，点「下载并校验」获取官方 scrcpy 5.1 工具，或点「选择本地压缩包…」导入已有的 [scrcpy-macos-aarch64-v5.1.tar.gz](https://github.com/Genymobile/scrcpy/releases/download/v5.1/scrcpy-macos-aarch64-v5.1.tar.gz)。本地导入请选择完整压缩包，无需自行解压。日曜会核对固定的 SHA-256 后再准备工具。若下载失败，请从[上游发布页](https://github.com/Genymobile/scrcpy/releases/tag/v5.1)重新取得同版 Apple Silicon 归档。日常使用无需重复下载完好的缓存。

### 2. 用 USB 安装并配对

1. 让两端加入同一可信局域网，确保手机使用 Wi-Fi，Mac 能识别该网络的网关。不要在公共或访客网络上配对。首次绑定前请关闭其他无线调试会话。
2. 在手机主用户下打开开发者选项中的「USB 调试」。只用数据线连接要配对的这一台手机并保持解锁。日曜建立调试连接时，按手机上的系统提示核实并允许这台 Mac。[USB 调试说明](https://developer.android.com/tools/adb#Enabling)
3. 在日曜点「安装并配对」，留意手机上的安装提示。日曜会通过 USB 安装或同签更新月涵和月涵通知，核对安装包内容，并在两端建立绑定。手机端只显示一个月涵图标。保留两个组件，是否授予通知使用权可自行决定。
4. 等日曜显示「已核对手机和 Mac」。保持 USB 连接，转到手机。若提示签名、设备或证书不匹配，先停止并核查[版本与原配对](#更新与换机)。

每位用户的密钥在自己的设备上生成。安装包没有预设的手机、网关或配对私钥。配对会涉及系统调试权限，只应授权你本人控制的 Mac。

### 3. 选择连接方式

打开手机桌面的「月涵」，允许它显示运行通知，点「启动加密连接」。回到 Mac 点「继续连接」，在系统询问时允许日曜访问本地网络。

> [!WARNING]
> 若选择无线投屏，日曜和月涵之间使用 TLS 1.3 双向验证，手机传统 ADB 5555 端口也会对局域网独立开放，其他调试工具可能通过明文连接。只在自己管理的可信私网开启。关闭投屏窗口或停止月涵不会关闭此端口。[网络边界](../SECURITY.md#网络边界)

- **无线投屏** 在「手机的调试端口已关闭」提示中选择「开启并重试」。确认菜单显示「加密 Wi-Fi · TLS 1.3 · 双向验证」后再拔线。若显示「USB 直连」，请先检查网络、月涵运行状态和日曜的本地网络权限。
- **保留有线** 若不接受端口开放，在此提示中选「只用 USB」并保持数据线连接。已打开过无线调试的用户应先通过「退出日曜并关闭无线调试」确认切回 USB。

手机已锁时，请在手机上完成本人验证。日曜不保存或代填手机密码。若需用 Mac 键盘手动输入，先阅读[专用验证窗口说明](USAGE.md#在-mac-输入手机密码)。

### 4. 按需授权通知

只需要投屏时可以跳过这一步。如要隐藏消息内容，请先在日曜菜单中取消「显示发送人和消息预览」。手机主页的「连接状态通知设置」控制月涵自己的运行通知，读取其他应用的通知需要单独授权。

1. 进入「月涵 → 功能管理 → 通知同步 → 打开通知使用权设置」。授权「月涵通知」后返回，查看「已允许读取通知」。此权限可能接触消息预览、联系人和验证码。
2. 在 Mac 确认日曜的「同步手机通知」已勾选，前往「系统设置 → 通知 → 日曜」允许提醒。默认显示发送人和消息预览。
3. 查看日曜的「手机通知 · 同步中」。在月涵的「通知同步」页面点「向 Mac 发送测试提醒」。它只在本机测试，不会给联系人发消息。

收到「跳转测试 · 示例会话」时点开，确认手机进入示例页。仅收到「手机测试」说明转发通道可用，尚未验证会话跳转。日曜菜单的「测试 Mac 提醒」仅检查 Mac 提醒和开窗。更多情况见[通知排查](USAGE.md#提醒没有出现或没跳到聊天)。

## 更新与换机

| 情况 | 如何处理 |
| --- | --- |
| 同一对设备升级公开版 | 先退出旧日曜，备份后换成同一发布渠道的新版。接好原手机，关闭「本次连接保持解锁」和投屏窗口，等日曜回到后台后点「通过 USB 更新月涵… → 更新并核对」。同签名升级可保留应用数据。完成后在月涵重新启动加密连接，再做一次通知测试。 |
| 旧的自签名版本或自行编译版 | 手机组件沿用原包名，签名不同无法覆盖。旧版绑定不会自动迁移。若想维持原配对，请继续使用原版本和密钥。不要为了安装公开版而卸载旧组件或清空其数据。 |
| 换手机、换 Mac、重装或密钥丢失 | 绑定与原设备及密钥相关，不能直接复制安装包迁移。出现不一致时停止使用，先核对设备、签名和原有备份。本版不自动覆盖不同的绑定，也不支持同时配对多台手机。 |
| 仅重启手机或临时离开 Wi-Fi | 通常无需重新配对。回到原网络后打开月涵并启动服务。若调试端口已关闭，请接回 USB，从日曜按提示恢复。 |

公开版将本机材料保存在 `~/Library/Application Support/local.scrcpy.mirror.wifi.public/`。请妥善保护并备份，不要把这个目录传给其他人。离开可信网络前，用日曜的「退出日曜并关闭无线调试」确认切回 USB。日常操作见[使用手册](USAGE.md)。

## 从源码构建

以下步骤只供开发者使用。构建通用包无需连接手机或预先下载 scrcpy。准备一台 Apple Silicon Mac 和 Xcode 命令行工具，运行 `xcrun swiftc --version` 检查。若缺少工具，可用 `xcode-select --install` 安装。

在同一个 zsh 窗口按顺序执行。已检出相应版本的开发者可从仓库根目录直接运行 `./scripts/check.zsh`。任一步失败请先停止排查。

```zsh
git clone --branch v1.10.0 https://github.com/meijiahao003-prog/scrcpy-mac-bridge.git
cd scrcpy-mac-bridge
./scripts/check.zsh
```

使用 [TOOLCHAIN.txt](../TOOLCHAIN.txt) 中固定的 Temurin JDK 17、Android SDK Platform 35 和 Build Tools 35.0.0。在仓库外建立临时构建目录，下载并验证这三个归档。

```zsh
out="$(mktemp -d)"
sdk="$out/sdk"
mkdir -p "$sdk/java" "$sdk/platforms" "$sdk/tools"
curl -fL --proto '=https' --proto-redir '=https' "$(sed -n '1p' TOOLCHAIN.txt)" -o "$sdk/jdk.tgz"
curl -fL --proto '=https' --proto-redir '=https' "$(sed -n '2p' TOOLCHAIN.txt)" -o "$sdk/platform.zip"
curl -fL --proto '=https' --proto-redir '=https' "$(sed -n '3p' TOOLCHAIN.txt)" -o "$sdk/build-tools.zip"
sed -n '5,7p' TOOLCHAIN.txt | (cd "$sdk" && shasum -a 256 -c -)
```

三个文件均显示 `OK` 后再解压。输出目录 `$out/release` 应为新路径。

```zsh
tar -xzf "$sdk/jdk.tgz" --strip-components 1 -C "$sdk/java"
unzip -q "$sdk/platform.zip" -d "$sdk/platforms"
unzip -q "$sdk/build-tools.zip" -d "$sdk/tools"
./scripts/release.zsh "$sdk" "$out/release"
(cd "$out/release" && shasum -a 256 -c SHA256SUMS.txt)
```

构建脚本使用独立的 APK 发行签名，保存在 `~/Library/Application Support/local.scrcpy.mirror.release-signing/`。请安全备份，后续升级要沿用相同签名。签名密钥与设备配对密钥用途不同。自己构建的 APK 通常与公开发布的 APK 签名不同，不能交替覆盖升级。发布前请完成[源码及成品检查](TESTING.md#发布前检查)。
