<p align="center">
  <img src="macos/assets/Sun.png" width="88" alt="日曜的太阳图标">
  &nbsp;&nbsp;
  <img src="android/tunnel/res/mipmap-xxxhdpi/ic_launcher.png" width="82" alt="月涵的蓝色月牙图标">
</p>

<h1 align="center">日曜与月涵 · scrcpy Mac Bridge</h1>

<p align="center">在 Mac 上操作 Android 手机。关掉投屏窗口，仍能收到手机提醒。</p>

<p align="center">
  <a href="docs/INSTALL.md">安装与配对</a> ·
  <a href="#配置要求">配置要求</a> ·
  <a href="docs/USAGE.md">使用手册</a> ·
  <a href="docs/USAGE.md#检查连接">故障排查</a> ·
  <a href="SECURITY.md">安全与隐私</a>
</p>

**日曜**常驻 Mac 菜单栏，**月涵**在 Android 手机上提供连接和通知管理入口。首次用 USB 绑定自己的设备，日常在同一可信 Wi-Fi 下即可无线投屏。收到手机消息时，点击 Mac 提醒即可打开投屏，尝试进入对应会话。

项目基于 [scrcpy 5.1](https://github.com/Genymobile/scrcpy/releases/tag/v5.1)。公开版提供源码和构建脚本，每位使用者在自己的 Mac 上生成签名和配对材料。系统锁定时由本人验证，公开版不保存或代填手机密码。

## 功能一览

| 功能 | 怎么用 |
| --- | --- |
| 加密无线投屏 | 用 Mac 的鼠标点击、拖动和滚动，键盘直接输入。日曜和月涵通过双向证书验证的 TLS 1.3 隧道通信。也可选择 USB 连接。 |
| [中文输入](docs/USAGE.md#用-mac-键盘打字) | Mac 切到 ABC，手机切到中文拼音。在 Mac 敲拼音，在投屏窗口选词。可切换外接键盘、文字优先或原版兼容模式。 |
| [八档画质](docs/USAGE.md#调节画质) | 按手机原屏尺寸优先投屏。目标视频码率可选 100、80、60、40、32、20、16 或 8 Mbps。 |
| [后台通知与会话跳转](docs/USAGE.md#提醒没有出现或没跳到聊天) | 关窗后继续收新消息，可隐藏发送人和正文。点击提醒会调用原应用提供的入口，可能打开会话、列表或首页。 |
| [断线重连](docs/USAGE.md#自动重连与恢复提醒) | 回到原网络后自动重试并提示恢复。主动关闭的窗口保持关闭，投屏中意外断线则尝试恢复画面。离线消息不会补发。 |

> [!WARNING]
> 仅在自己管理的可信局域网使用。手机的传统 ADB 5555 端口仍独立监听，其他工具可能通过明文直连。离开前，在日曜菜单选择「退出日曜并关闭无线调试」，确认手机已切回 USB。[网络边界](SECURITY.md#网络边界)

## 配置要求

| 项目 | 要求 |
| --- | --- |
| Mac | Apple Silicon，macOS 13 或以上，安装 Xcode 命令行工具。 |
| 手机 | 推荐 Android 12 或以上，使用主用户。通知跳转需要 API 31 或以上，外接键盘依赖手机支持 UHID。 |
| 首次连接 | 一条支持数据传输的 USB 线，手机开启 USB 调试，并在手机端核实授权。 |
| 无线网络 | 同一可信 IPv4 私网。手机 Wi-Fi 接口使用 `wlan0`，Mac 可识别网关，两端可相互访问。 |
| 构建工具 | scrcpy 5.1、JDK 17、Android SDK 35 和 Build Tools 35。安装指南含下载命令与校验步骤。 |

### 两端分别安装什么

| 组件 | 版本 | 入口与权限 |
| --- | --- | --- |
| 日曜 · macOS | 1.9.4 | 菜单栏的手机图标。允许访问本地网络，接收提醒时还需允许通知。 |
| 月涵 · Android | 1.9.1 | 手机桌面的蓝色月牙。管理加密连接并显示运行通知。 |
| 月涵通知 · Android | 1.9.1 | 从「月涵 → 功能管理 → 通知同步」进入。单独授予通知使用权，无联网权限。 |

手机端安装两个 APK，桌面只有一个「月涵」。两个组件分别管理网络连接和通知访问，系统应用列表会分别显示。请保留两者。

## 首次运行

在 Mac 终端运行离线检查。此步无需手机，完成后还需编译安装和绑定设备。

```sh
git clone https://github.com/meijiahao003-prog/scrcpy-mac-bridge.git
cd scrcpy-mac-bridge
./scripts/check.zsh
```

1. [准备工具并核对设备](docs/INSTALL.md#1-准备构建环境)。下载并验证依赖，在可信网络用 USB 连接手机。
2. [编译安装](docs/INSTALL.md#3-编译并安装)。安装日曜和两个手机组件。已有配对的用户请先看[更新与换机](docs/INSTALL.md#更新与换机)。
3. [绑定并授权](docs/INSTALL.md#4-绑定证书并授权)。在月涵点「启动加密连接」，通过 USB 核对证书，按需授权通知访问。
4. [检查无线连接](docs/INSTALL.md#5-用本机示例验收)。拔线后在日曜菜单核对「加密 Wi-Fi · TLS 1.3 · 双向验证」，从月涵发送本机测试提醒。

## 日常使用速查

| 想做什么 | 操作 |
| --- | --- |
| 打开投屏 | 点击 Mac 菜单栏的手机图标，选「打开投屏窗口」。手机已锁时先[本人验证](docs/USAGE.md#在-mac-输入手机密码)。 |
| 调整画质或键盘 | 在「投屏画质」或「投屏键盘」选档。首次默认 16 Mbps 和外接键盘，改动会记住，重开投屏窗口后生效。 |
| 查看原始大小或全屏 | 在投屏窗口按左侧 Command + G 查看原始大小，左侧 Command + F 切换全屏。 |
| 只收消息 | 关闭投屏窗口，保留日曜运行，检查「同步手机通知」是否勾选。取消「显示发送人和消息预览」可隐藏正文。 |
| 找不到手机 | 确认月涵服务正在运行，打开「连接诊断」查看原因或立即重试。[逐项排查](docs/USAGE.md#检查连接) |

更多操作见[完整使用手册](docs/USAGE.md)。连接、通知和键盘的验收步骤见[验证方法](docs/TESTING.md)。

## 源码与许可

[Mac 菜单栏助手](macos/) · [手机连接服务](android/tunnel/) · [通知组件](android/notifications/) · [构建与配对脚本](scripts/) · [测试](tests/)

公开贡献前请运行[发布检查](docs/TESTING.md#发布前检查)，不要提交已绑定的应用、密钥、设备标识或通知内容。

这是非官方项目。新增代码和文档使用 [MIT 许可](LICENSE)。上游 [Genymobile/scrcpy](https://github.com/Genymobile/scrcpy) 使用 [Apache-2.0](https://github.com/Genymobile/scrcpy/blob/v5.1/LICENSE)。仓库不包含上游程序，构建时保留上游许可文件。第三方工具和依赖适用各自的许可。
