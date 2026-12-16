# 首次构建、安装与配对

准备一台 Apple Silicon Mac、自己的 Android 手机和一条 USB 数据线。首次绑定需要插线，完成后可以通过同一可信 Wi-Fi 使用。已经配对的用户请直接看[更新与换机](#更新与换机)。

> **网络边界**　助手使用双方证书验证的 TLS 1.3 通道。手机同时会在局域网开放传统 ADB 5555，其他调试工具仍可能通过明文连接。只在可信私网启用。离开前，在 Mac 菜单栏选择「退出日曜并关闭无线调试」，确认已切回 USB。只关闭投屏窗口或手机加密服务会保留 5555。

## 1. 准备构建环境

- Mac 目标版本为 macOS 13 及以上。先运行 `xcrun swiftc --version`，如果缺少编译器，请运行 `xcode-select --install` 并等待安装完成。
- 建议使用 Android 12（API 31）或以上系统的主用户。月涵最低要求 API 29，月涵通知最低要求 API 28，通知跳转需要 API 31 及以上。不同厂商对外接键盘、调试和后台活动的限制可能不同。
- 以下命令从仓库根目录开始，在同一个 zsh 窗口按顺序执行。遇到错误先停下。临时目录用于避免同步盘附加的文件属性干扰签名。若解压时丢失脚本执行权限，可执行 `chmod +x scripts/*.zsh`。

下载 [scrcpy v5.1 官方 Apple Silicon 归档](https://github.com/Genymobile/scrcpy/releases/tag/v5.1)，核对 SHA-256 后再使用包内的 ADB。

```zsh
out="$(mktemp -d)"
archive="$out/scrcpy-macos-aarch64-v5.1.tar.gz"
curl -fL --proto '=https' --proto-redir '=https' \
  'https://github.com/Genymobile/scrcpy/releases/download/v5.1/scrcpy-macos-aarch64-v5.1.tar.gz' \
  -o "$archive"
expected=7b7a3323ab4936bcfee60b4312c58406a8367339f528f5d3a0b871798a8eaa26
printf '%s  %s\n' "$expected" "$archive" | shasum -a 256 -c -
```

从 [TOOLCHAIN.txt](../TOOLCHAIN.txt) 前三行下载固定版本的 Temurin JDK 17、Android SDK Platform 35、Build Tools 35.0.0。脚本会在本机编译 Java 并生成 APK，无需安装 Android Studio。

```zsh
sdk="$out/sdk"
mkdir -p "$sdk/java" "$sdk/platforms" "$sdk/tools" "$out/upstream"
curl -fL --proto '=https' --proto-redir '=https' "$(sed -n '1p' TOOLCHAIN.txt)" -o "$sdk/jdk.tgz"
curl -fL --proto '=https' --proto-redir '=https' "$(sed -n '2p' TOOLCHAIN.txt)" -o "$sdk/platform.zip"
curl -fL --proto '=https' --proto-redir '=https' "$(sed -n '3p' TOOLCHAIN.txt)" -o "$sdk/build-tools.zip"
sed -n '5,7p' TOOLCHAIN.txt | (cd "$sdk" && shasum -a 256 -c -)
```

确认以上四个文件均显示 `OK` 再解压。如果下载失败，请对照清单核实文件名及来源，保留摘要检查。

```zsh
tar -xzf "$archive" --strip-components 1 -C "$out/upstream"
tar -xzf "$sdk/jdk.tgz" --strip-components 1 -C "$sdk/java"
unzip -q "$sdk/platform.zip" -d "$sdk/platforms"
unzip -q "$sdk/build-tools.zip" -d "$sdk/tools"
adb="$out/upstream/adb"
"$adb" version
"$sdk/java/Contents/Home/bin/java" -version
ls "$sdk/platforms/android-35/android.jar" "$sdk/tools/android-15/aapt2"
```

## 2. 识别手机与可信网络

两端连接同一可信局域网。仅用 USB 连接目标手机，在手机开发者选项开启 USB 调试，解锁后核实并允许这台 Mac。此时不用开启无线调试。

```zsh
"$adb" -d get-state
serial="$("$adb" -d get-serialno)"
phone_ip="$("$adb" -d shell ip -o -4 addr show wlan0 | awk '{split($4,a,"/"); print a[1]; exit}')"
iface="$(/sbin/route -n get "$phone_ip" | awk '/interface:/{print $2; exit}')"
gateway="$(/usr/sbin/ipconfig getoption "$iface" router)"
router_mac="$(/usr/sbin/arp -n "$gateway" | awk '$3=="at" {print $4; exit}')"
```

`get-state` 应返回 `device`。下面的检查需显示「设备与网关已核对」。否则先检查 USB 授权、手机的 `wlan0` 地址及 Mac 到手机的路由。网关尚无 ARP 记录时，在 Mac 上正常访问一次可信网络，再重跑本节。不要把序列号、网关地址或终端截图贴到公开问题里。

```zsh
[[ -n "$serial" && "$serial" == "$("$adb" -d shell getprop ro.serialno)" \
   && -n "$phone_ip" && "$iface" == en* && -n "$gateway" \
   && "$router_mac" =~ '^([[:xdigit:]]{1,2}:){5}[[:xdigit:]]{1,2}$' ]] \
  && echo '设备与网关已核对'
```

## 3. 编译并安装

Mac 构建脚本会把手机序列号与网关硬件地址的摘要写入应用。月涵通知编入这台 Mac 的通知配对公钥，月涵编入 TLS 客户端证书摘要。不要在仓库内生成或存放这些构建产物。构建时请使用日常运行应用的 macOS 账户。

```zsh
./scripts/build.zsh "$archive" "$serial" "$router_mac" "$out/mac"
./scripts/build-phone.zsh "$sdk" "$out/notifications"
./scripts/build-secure.zsh "$sdk" "$out/tunnel"

app="$HOME/Applications/日曜.app"
mkdir -p "$HOME/Applications"
[[ ! -e "$app" ]] && ditto "$out/mac/日曜.app" "$app"
codesign --verify --strict --deep "$app"
```

若目标位置已有同名程序，上述命令会保留它，请先按下文更新流程处理。保持 USB 连接，逐一安装月涵通知和月涵，每条命令都应返回 `Success`。

```zsh
"$adb" -s "$serial" install --no-incremental --user 0 "$out/notifications/helper.apk"
"$adb" -s "$serial" install --no-incremental --user 0 "$out/tunnel/secure.apk"
```

## 4. 绑定证书并授权

1. 手机桌面只显示蓝色月牙「月涵」。打开月涵，允许它显示运行通知，点「启动加密连接」。出现「等待配对的 Mac」后保留 USB 连接。
2. 在 Mac 执行绑定。脚本检查 USB 设备身份、手机上实际安装的 APK 摘要和手机证书指纹。看到「手机证书已绑定」再继续。已有指纹不一致时脚本会停止。

   ```zsh
   ./scripts/enroll-usb.zsh "$app" "$out/tunnel/secure.apk"
   ```

3. 要在 Mac 收消息，点「月涵 → 功能管理 → 通知同步 → 打开通知使用权设置」，在系统列表中授权「月涵通知」。此权限允许读取其他应用的通知内容。返回确认「已允许读取通知」。月涵主页的「连接状态通知设置」只管常驻通知。
4. 执行 `open "$app"`。在 Mac 允许本地网络访问。接收手机消息或连接恢复提醒都需要 macOS 通知许可，可在「系统设置 → 通知 → 日曜」中开启。若出现「手机的调试端口已关闭」，确认仍在可信网络后选择「开启并重试」。如不接受端口暴露，请选择「只用 USB」。
5. 看到 Mac 菜单栏手机图标下的「加密 Wi-Fi · TLS 1.3 · 双向验证」后拔线。启用通知时还应看到「手机通知 · 同步中」。若显示「USB 直连」，请检查两个设备的网络、手机加密服务和 Mac 本地网络权限后重试。

## 5. 用本机示例验收

打开「月涵 → 功能管理 → 通知同步」，点「向 Mac 发送测试提醒」。该测试不向联系人发消息。

- 收到「跳转测试 · 示例会话」时，点击提醒，检查手机是否打开示例页。
- 若系统不允许「月涵通知」自身发送系统通知，程序会尝试直接发一条「手机测试」到日曜。这只验证转发通道，不能验证第三方应用的通知跳转。
- 日曜菜单中的「测试 Mac 提醒」只验证本机通知显示与投屏打开。

若手机已锁，请先在手机完成系统验证。使用 Mac 键盘时，先确认手机显示系统密码页且 Mac 已标注加密无线连接，再手动输入。不要在黑屏时盲输，也不要粘贴密码。

### 测试关窗后恢复连接（可选）

1. 确认 Mac 菜单栏已勾选「自动重连」和「连接恢复时提醒」。这两项默认开启。首次连接成功不会发恢复提醒。
2. 关闭投屏窗口，保留助手运行。在手机上短暂断开 Wi-Fi，等「连接诊断」显示故障后，手动连回同一可信网络。测试期间不要连接其他网络。
3. 查看加密连接与通知同步状态是否恢复，确认投屏窗口仍关闭。恢复提醒在 60 秒内去重。再从手机发送一条新的测试提醒，验证关窗后仍能收到。若未恢复，可在「连接诊断」查看提示并手动重试，详见[自动重连与恢复提醒](USAGE.md#自动重连与恢复提醒)。

## 更新与换机

- **更新同一对设备**　用同一账户及原密钥重新构建。退出旧版并备份 Mac 应用，再放入新版。若从 1.7 升级，请退出「scrcpy 无线投屏」，以后从「日曜」启动。更新 APK 时在上述两条 `install` 命令中加入 `-r`，保留相同签名与应用数据。不要卸载手机组件。更新月涵后，请重新打开它并点「启动加密连接」。运行绑定脚本核对原指纹，再做示例测试。
- **换手机、换 Mac 或重装月涵**　设备密钥可能变化。旧绑定不匹配时停止使用，核查新设备并重新通过 USB 建立信任。重新构建时使用新设备和网络参数。请勿直接删除信任记录来消除报错。
- **保管本机材料**　`~/Library/Application Support/local.scrcpy.mirror.wifi/` 含 TLS 私钥、通知密钥、Android 签名库与签名密码。请做受保护的个人备份。不要把该目录、生成的 APK、已绑定的 Mac 程序或构建目录提交到 Git。
