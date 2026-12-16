# scrcpy Mac Bridge

**在 Mac 上收 Android 消息，点一条提醒就打开手机。**

这是一个基于 [scrcpy](https://github.com/Genymobile/scrcpy) 的非官方 macOS 菜单栏助手。关掉投屏窗口后，消息仍可送到 Mac 通知中心。点开提醒，助手会恢复投屏，请手机打开这条通知原本指向的页面。手机锁定时，可以在手机上验证，也可以用 Mac 键盘手动输入。

[首次安装](docs/INSTALL.md) · [日常使用与故障排查](docs/USAGE.md) · [连接与隐私](SECURITY.md) · [测试记录](docs/TESTING.md)

> [!WARNING]
> **只在可信局域网使用。** 本项目的无线流量走双向证书验证的 TLS 1.3 隧道。手机上的传统 ADB 5555 同时仍在局域网监听，其他调试工具可能绕过隧道直连。离开可信网络前，在菜单栏选择「退出并关闭无线调试」。[了解这个限制](SECURITY.md#网络边界)

## 从收到消息到打开会话

| 场景 | 助手的行为 |
| --- | --- |
| 只想收消息 | 关闭投屏窗口，保留菜单栏助手。通知可显示应用名、发送人和预览，也可以隐藏预览。 |
| 想查看刚收到的消息 | 点击 Mac 提醒，打开或置前投屏，触发原应用的通知入口。具体打开聊天、消息列表还是首页由原应用决定。 |
| 手机已锁 | 点亮手机实体屏。可直接在手机验证，或确认安全连接后，在专用键盘窗口手动输入。验证完成后自动恢复投屏。 |
| 带手机外出后回来 | 同一可信网络、手机服务和调试端口均可用时会尝试重连。断线期间不补发历史消息。 |

## 开始使用

当前版本为 **1.6**。仓库提供源码和构建工具。首次需要一条 USB 数据线，用自己的 Mac 生成配对材料。完成首次绑定后，常规投屏和键盘输入支持无线使用。

- **Mac**　Apple Silicon，目标系统 macOS 13 及以上，需 Xcode 命令行工具。构建脚本锁定 scrcpy 5.1 的 Apple Silicon 归档并核对 SHA-256。
- **手机**　建议 Android 12 或更高，使用主用户。通知跳转需要 API 31 及以上。当前网络实现依赖手机的 `wlan0`、IPv4 私网和可识别的 Mac 网关。
- **实测范围**　华为 LIO-AN00，Android API 31，Apple Silicon Mac。其他机型的锁屏键盘和后台策略可能不同。

```sh
git clone https://github.com/meijiahao003-prog/scrcpy-mac-bridge.git
cd scrcpy-mac-bridge
./scripts/check.zsh
```

检查脚本只做本地类型检查、脚本检查和模拟状态测试，无需连接手机。随后按[构建、安装与 USB 绑定指南](docs/INSTALL.md)生成自己的 Mac 应用和两个 APK。

**第一次验收**　打开手机「投屏通知助手」，点「向 Mac 发送测试提醒」，在 Mac 点「跳转测试 · 示例会话」。手机打开本机示例页即表示跳转成功。测试不会向任何联系人发送消息。

## 三个组件怎样配合

```mermaid
flowchart LR
    subgraph Mac
        M["菜单栏助手"]
        S["scrcpy 与本机 ADB"]
        N["通知中心"]
        N -->|点击| M
        M --> S
        M -->|新提醒| N
    end
    subgraph Android
        T["投屏加密连接"]
        A["手机 ADB"]
        P["投屏通知助手"]
        T <-->|本机回环| A
        A <-->|加密通知与跳转请求| P
    end
    S <-->|双向 TLS 1.3| T
```

| 目录 | 内容 |
| --- | --- |
| [macos/](macos/) | Swift 菜单栏、设备绑定、加密通道、通知、解锁提示与投屏生命周期 |
| [android/notifications/](android/notifications/) | 监听新通知，签发一次性跳转标识，按原应用提供的入口打开消息。无联网权限。 |
| [android/tunnel/](android/tunnel/) | 独立前台服务，校验证书后转发到手机本机调试服务。无通知读取权限。 |
| [scripts/](scripts/) | 构建、证书准备、USB 绑定和离线检查 |
| [tests/](tests/) | 锁定状态与 USB 设备选择测试、可选的实机 TLS 检查 |

## 常见问题

**上划后 Mac 为什么看不到密码页？**　系统可禁止镜像安全窗口。助手会保留手机实体屏，专用键盘窗口只显示图标。请看着手机验证，避免盲输。程序不保存或自动回放密码。

**能否一直免输密码？**　手机系统保留验证决定权。「本次连接保持解锁」默认关闭，启用后有额外耗电和实体手机被他人直接使用的风险。

**能否直接下载通用 APK？**　各安装包包含配对公钥或证书摘要。请在自己的设备上按指南构建。不要把已绑定的成品、密钥或真实消息截图上传到公开仓库。

## 许可与致谢

本项目新增的代码和文档使用 [MIT 许可](LICENSE)。感谢 [Genymobile/scrcpy](https://github.com/Genymobile/scrcpy)。上游 scrcpy 使用 [Apache-2.0](https://github.com/Genymobile/scrcpy/blob/v5.1/LICENSE)。本仓库不包含上游二进制程序，构建过程中会保留上游许可文件。第三方工具和依赖适用各自的许可。
