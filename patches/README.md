# Wine 修改

`wine-11.16-azur-runtime.patch` 是 `0.1.0-private` 实际运行库相对于
`Wine-11.16-Endfield-v0.4.2-private.3-source` 已发布源码的累计差异，包含：

- wineserver socket 替换文件描述符后的异步队列重绑定；
- macOS 分层 Qt 弹窗的父窗口与正常退出处理；
- 严格限定到蓝色星原 SDK 浏览器退出阶段的断点与 purecall 收尾处理。
- 严格限定到 `AzurPromilia.exe` 的异步 D3D11 着色器启动参数。
- 按 Windows 规则生成 AppContainer SID，避免游戏内 Chromium 子进程因 `userenv.dll` 缺少接口而启动 Wine Debugger。

Release 中的 `Wine-11.16-Azur-0.1.0-private-source.tar.xz` 已包含应用这些差异后的
完整 Wine 源码树，同时保留继承运行库的补丁、构建记录和来源说明。单独保留累计补丁，
便于审阅本项目新增内容。

`wine-11.16-azur-socket-fd-rebind.patch` 是 socket 修正的开发阶段独立补丁；
`wine-11.16-azur-unity-gfx-mode.patch` 是图形问题定位用的实验补丁，不属于发布运行库。
