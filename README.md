<p align="center">
  <img src="macos/assets/Sun.png" width="88" alt="日曜的太阳图标">
  &nbsp;&nbsp;
  <img src="android/tunnel/res/mipmap-xxxhdpi/ic_launcher.png" width="82" alt="月涵的蓝色月牙图标">
</p>

<h1 align="center">日曜与月涵 · scrcpy Mac Bridge</h1>

<p align="center">在 Mac 上操作鸿蒙或 Android 手机。关掉投屏窗口，仍能收到手机提醒。</p>

<p align="center">
  <a href="https://github.com/meijiahao003-prog/scrcpy-mac-bridge/releases/tag/v1.10.0"><b>下载 v1.10.0 预发布版</b></a> ·
  <a href="docs/INSTALL.md">安装与配对</a> ·
  <a href="#配置要求">配置要求</a> ·
  <a href="docs/USAGE.md">使用手册</a> ·
  <a href="docs/USAGE.md#检查连接">故障排查</a> ·
  <a href="SECURITY.md">安全与隐私</a>
</p>

**日曜**常驻 Mac 菜单栏，**月涵**在手机上管理加密连接和通知。首次用 USB 绑定自己的手机，日常可在同一可信 Wi-Fi 上无线投屏。点击 Mac 上的新消息提醒，日曜会打开投屏并尝试进入对应会话。

**首次安装只需下载 [日曜 DMG](https://github.com/meijiahao003-prog/scrcpy-mac-bridge/releases/download/v1.10.0/Riyao-1.10.0-arm64.dmg)**。日曜内含两个手机 APK，能通过 USB 帮你安装。每对设备在本地生成配对密钥，无需编译或注册账号。首次打开需下载或导入 [scrcpy 5.1 官方归档](https://github.com/Genymobile/scrcpy/releases/tag/v5.1)。

## 配置要求

| 设备 | 适用范围 |
| --- | --- |
| Mac | Apple Silicon，macOS 13 或更高版本。安装预发布版无需 Xcode、JDK 或 Android SDK。 |
| 鸿蒙手机 | 面向 **HarmonyOS 4.2.0 系列**中能直接安装 APK、支持 ADB 调试及所需兼容接口的机型。月涵以 APK 分发，未提供原生 HAP。仅能运行原生应用的 HarmonyOS NEXT 环境不适用。 |
| Android 手机 | 两个组件一起使用最低要求 Android 10（API 29），推荐 Android 12 或以上。 |
| 功能差异 | 两类手机都请使用主用户。通知跳转需要 API 31 或以上。外接键盘依赖 UHID 支持。安装、调试和后台权限受机型与系统策略限制。 |
| 配对和网络 | 首次需 USB 数据线、本人确认的 USB 调试授权和同一可信 IPv4 私网。手机 Wi-Fi 接口应为 `wlan0`，Mac 能识别网关，两端可相互访问。 |

v1.10.0 引入通用安装包和首次配对流程。这套流程尚未完成真机端到端验收。以上是目标环境，具体兼容性请按[验证方法](docs/TESTING.md)在自己的设备上确认。

## 首次运行

1. **安装日曜**。从 [Releases](https://github.com/meijiahao003-prog/scrcpy-mac-bridge/releases/tag/v1.10.0) 下载 DMG，[核对 SHA-256](docs/INSTALL.md#下载与校验) 后把「日曜」拖到「应用程序」。本版使用临时签名，未经 Apple 公证。首次打开时下载或选择官方 scrcpy 归档。
2. **用 USB 配对**。解锁手机，开启 USB 调试，只连接这一台手机并在手机上授权自己的 Mac。在日曜点「安装并配对」。如果已有自签版，请先看[更新与换机](docs/INSTALL.md#更新与换机)。
3. **开始投屏**。打开手机桌面的「月涵」，允许显示运行通知，点「启动加密连接」。回到日曜点「继续连接」。确认网络可信后再决定是否开启无线调试。看到「加密 Wi-Fi · TLS 1.3 · 双向验证」后再拔线。
4. **按需同步消息**。在「月涵 → 功能管理 → 通知同步」里给「月涵通知」授予通知使用权，在 Mac 允许日曜发通知。只需投屏可以跳过这一步。

手机端有两个组件，桌面只显示一个「月涵」。月涵负责网络连接，月涵通知单独管理通知访问且无联网权限。系统应用列表会分别显示，请保留两者。[完整安装指南](docs/INSTALL.md)

> [!WARNING]
> 开启无线调试后，手机传统 ADB 5555 端口也会在局域网独立监听。日曜使用双向验证的 TLS 1.3 通道，其他工具仍可能明文直连。仅在自己管理的可信网络使用。离开前选「退出日曜并关闭无线调试」，确认切回 USB。[网络边界](SECURITY.md#网络边界)

## 功能一览

| 功能 | 怎么用 |
| --- | --- |
| 加密无线投屏 | 用 Mac 鼠标点击、拖动和滚动，键盘直接输入。也可选择 USB 连接。系统锁定时由本人验证，日曜不保存或代填手机密码。 |
| [中文输入](docs/USAGE.md#用-mac-键盘打字) | Mac 切到 ABC，手机切到中文拼音。在 Mac 敲拼音，在投屏窗口选词。可切换外接键盘、文字优先或原版兼容模式。 |
| [八档画质](docs/USAGE.md#调节画质) | 优先按手机原屏尺寸投屏。目标视频码率可选 100、80、60、40、32、20、16 或 8 Mbps。 |
| [后台通知与会话跳转](docs/USAGE.md#提醒没有出现或没跳到聊天) | 关窗后继续收新消息，可隐藏发送人和正文。点击提醒会调用原应用提供的入口，可能打开会话、列表或首页。 |
| [断线重连](docs/USAGE.md#自动重连与恢复提醒) | 回到原网络后自动重试并提示恢复。主动关闭的窗口保持关闭，投屏中意外断线则尝试恢复画面。离线消息不会补发。 |

## 日常使用速查

| 想做什么 | 操作 |
| --- | --- |
| 打开投屏 | 点击 Mac 菜单栏的手机图标，选「打开投屏窗口」。手机已锁时先[本人验证](docs/USAGE.md#在-mac-输入手机密码)。 |
| 调整画质或键盘 | 在「投屏画质」或「投屏键盘」选档。首次默认 16 Mbps 和外接键盘，改动会记住，重开投屏窗口后生效。 |
| 查看原始大小或全屏 | 在投屏窗口按左侧 Command + G 查看原始大小，左侧 Command + F 切换全屏。 |
| 只收消息 | 关闭投屏窗口，保留日曜运行，检查「同步手机通知」是否勾选。取消「显示发送人和消息预览」可隐藏正文。 |
| 找不到手机 | 确认月涵服务正在运行，打开「连接诊断」查看原因或立即重试。[逐项排查](docs/USAGE.md#检查连接) |

更多操作见[完整使用手册](docs/USAGE.md)。

## 源码与许可

[自行构建](docs/INSTALL.md#从源码构建) · [Mac 菜单栏助手](macos/) · [手机连接服务](android/tunnel/) · [通知组件](android/notifications/) · [构建脚本](scripts/) · [测试](tests/)

公开贡献前请运行[发布检查](docs/TESTING.md#发布前检查)，不要提交已绑定的应用、密钥、设备标识或通知内容。

这是非官方项目。新增代码和文档使用 [MIT 许可](LICENSE)。上游 [Genymobile/scrcpy](https://github.com/Genymobile/scrcpy) 使用 [Apache-2.0](https://github.com/Genymobile/scrcpy/blob/v5.1/LICENSE)。日曜首次运行时单独获取上游工具。第三方工具和依赖适用各自的许可。
