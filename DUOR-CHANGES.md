# DuoR 分支变更

2026-12-19 至 2026-12-20，maasjack 对 OpenScreens 1.7.0（9b67684）进行修改，按 GPL-3.0-or-later 发布。

- Apple 应用、工程、界面和图标改为 DuoR。调整签名、iCloud 权限、Mac 更新检查与构建路径。
- OpenScreensCore 和 OpenScreensUI 增加直屏控制区、键盘翻转、窗口切换、局域网登录记忆与独立键鼠界面。
- 新增 Tools/DuoRWindows 和共享 WindowLink 协议。窗口与键鼠服务使用配对密钥，键鼠控制另有授权开关。
- 修改 Vendor/rootshell-vnc/Sources/rootshellVNC/API/VNCSession.swift，增加 refreshInitialPicture() 供折叠外屏缺帧恢复。保留该组件的原许可证。
- 添加姿态测试、传输测试和风险说明。继承的 CI 依赖专用 Xcode 运行环境，改为手动触发。

详细变更以本仓库自基线以来的 Git 历史为准。
