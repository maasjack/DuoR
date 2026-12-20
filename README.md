<div align="center">
  <img src="Apps/Shared/AppIcon.icon/Assets/Door.png" width="104" alt="半开的木门">
  <h1>DuoR</h1>
  <p><b>把 iPhone Duo 变成 Mac 的遥控桌面，或一套无线键盘和触摸板。</b></p>
  <p><a href="#快速开始">快速开始</a> · <a href="Tools/DuoRWindows/README.md">Mac 助手</a> · <a href="docs/RISK-AUDIT.md">风险审计</a> · <a href="LICENSE">GPL-3.0-or-later</a></p>
</div>

DuoR 是 [Burak Goncu 和贡献者开发的 OpenScreens](https://github.com/burakgon/OpenScreens) 的独立二次开发版本。基线为 [1.7.0 · 9b67684](https://github.com/burakgon/OpenScreens/tree/9b67684c1224b52fc2e3c49675b4a995bd1f66a7)。本仓库保留上游提交历史，由 [maasjack](https://github.com/maasjack) 维护。这里发布的是实验性源码，非上游官方发行版。

![两种操控布局示意图](docs/images/duor-layout.svg)

## 选一种使用方式

| 你看哪块屏幕 | 手机上的操作 | Mac 端要求 |
| --- | --- | --- |
| 看 Mac 显示器 | 在设备列表点键盘图标，选择 Mac。上半屏打字，下半屏移动鼠标。仅传输输入，无需开启屏幕共享。 | 运行 DuoR Windows，打开「允许仅键鼠控制」 |
| 看手机上的远程桌面 | 连接 Mac 后点笔记本图标，展开下屏。点触摸板右侧箭头放大，再点恢复键盘。 | 开启屏幕共享。基础键鼠操作无需助手 |
| 在远程桌面间切换窗口 | 在键盘上方滑动窗口栏，点标题切换同一应用的不同窗口，点四宫格查看全部。放大触摸板后仍可用。 | 运行 DuoR Windows 并配对，键鼠开关可保持关闭 |

**DuoR Windows 是 Mac 窗口助手的名称。** 当前新增的窗口栏和仅键鼠模式面向 macOS。Windows、Linux 的远程连接能力来自上游。

## 相对上游的改动

- 完全展开时可手动呼出下屏控制区，保留半折叠竖持时自动显示的行为。普通手机和平板沿用原有远程触摸板。
- 独立键鼠模式支持单指移动、轻点、双击、双指右键、双指滚动、长按拖拽和多指组合键。断线或心跳超时后，助手尝试释放按键和鼠标。
- 局域网快速登录成功后，默认将电脑加入资料库，密码写入系统钥匙串。可在登录时取消勾选。不会补录旧会话中未保存的密码。
- 折叠外屏首次连接时等待布局稳定，缺帧时尝试刷新。窗口栏使用加密连接，助手等待手机读完数据再关闭连接。
- 更换应用标识和木门图标，移除 iOS 的 iCloud 同步权限，停用指向上游的 Mac 主应用更新源。

高性能传输沿用 OpenScreens。窗口栏仍定时获取窗口和图标，延迟、画面撕裂及不同设备上的首帧表现仍需实测。以上改动没有端到端延迟改善的量化结论。

## 快速开始

在 Mac 上准备 Xcode 27.3 或兼容工具链。iOS 部署目标为 26.0，折叠姿态识别需要 iOS 27.1 及支持铰链事件的设备。推荐在可信局域网使用。

```bash
git clone https://github.com/maasjack/DuoR.git
cd DuoR
open DuoR.xcodeproj
```

1. 选择 **DuoR iOS** 方案，在 Signing & Capabilities 选择自己的团队。可将 [签名配置示例](Config/Signing.example.xcconfig) 复制为本机的 `Config/Signing.xcconfig`，设置团队和自己的唯一 Bundle ID。请勿提交个人配置。
2. 选中已启用开发者模式的 iPhone，按 ⌘R。首次构建需下载 Swift 包。
3. 需要窗口栏或仅键鼠控制时，在要控制的 Mac 上从仓库根目录执行以下命令。助手由本机编译并临时签名。

```bash
Tools/DuoRWindows/build.sh
open "$HOME/Applications/DuoR Windows.app"
```

4. 在「系统设置 → 隐私与安全性 → 辅助功能」中授权助手。复制配对码，在手机对应模式中粘贴。相同主机地址可复用钥匙串里的配对码。重新编译助手后可能需要重新授权。

**请勿将 TCP 49573 映射到公网。** 持有配对码且能连接助手的设备可以读取窗口标题并切换窗口。开启仅键鼠开关后还可控制 Mac。用完请关闭开关或退出助手。详见[安全说明](SECURITY.md)。

## 验证与反馈

```bash
swiftc -D DUOR_HELPER Packages/OpenScreensKit/Sources/OpenScreensUI/Session/WindowLink.swift Tools/DuoRWindows/Smoke.swift -o /tmp/duor-smoke
/tmp/duor-smoke
```

该测试验证本机加密连接的大消息收发。键鼠、窗口切换、折叠和网络中断测试见[验证清单](docs/RISK-AUDIT.md)。普通问题请提交 [Issue](https://github.com/maasjack/DuoR/issues)，敏感问题请[私下报告](SECURITY.md)。

## 许可与致谢

DuoR 沿用 **GNU GPL v3 或任何后续版本**。参见 [LICENSE](LICENSE)、[原作者与第三方声明](NOTICE.md) 和 [Vendor 说明](Vendor/README.md)。本分支的改动记录见 [DuoR 变更说明](DUOR-CHANGES.md)。原有 [CHANGELOG](CHANGELOG.md) 和 [架构文档](docs/ARCHITECTURE.md) 描述上游项目。上游发布脚本与商店授权安排不适用于本仓库的发布流程。
