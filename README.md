# Wine_Azur

Apple Silicon Mac 上运行《蓝色星原：旅谣》Windows 版的独立 Wine 兼容环境。

## 0.2.1-preview

从 [Releases](https://github.com/xichangyue/Wine_Azur/releases) 下载
`Wine_Azur-Installer-0.2.1-preview.zip`，解压后打开“蓝色星原 Mac 安装器.app”。
需要 Apple Silicon、macOS 26 或更新版本及 Rosetta 2。安装器为 ad-hoc 签名，未经过
Apple 公证。

新安装时可将 EXE 路径留空，安装器会直接通过游戏官网接口获取并下载当前
Windows 启动器；也可选择已下载的官方 EXE。发布包不附带游戏、官方启动器、账号、
Wine 前缀或个人缓存。完成后从“蓝色星原”入口打开
官方启动器，在默认的 `C:\AzurPromilia\Game` 下载并启动游戏。

本版包括：

- 沿用 0.2.0-preview 已发布的 Wine、DXMT 和图形配置，不包含后续实验候选。
- 更新旧环境时补建 Wine `Z:` 映射，并将官方启动器的游戏下载位置固定到
  `C:\AzurPromilia\Game\AzurPromilia_Game`。
- 启动失败时显示实际退出码，避免把普通错误误报为已有游戏或启动器进程。
- 从《蓝色星原：旅谣》官网接口直接获取 Windows 启动器，并校验下载来源与文件。
- 启动前校验 Electron ICU 与必要资源；旧环境中的启动器不完整时，更新器会从官网重新下载并修复。
- Wine 11.16 的 ACE 服务、Qt 弹窗层级、正常退出、SDK 浏览器退出和 wineserver fd 修正。
- DXMT PR #251 的 coherent-event 版本，启用
  `d3d11.coherentEventCompletion = True`，保留 Unity 多线程渲染。
- 游戏内更新后的原生重启桥，不依赖 Python。
- 从大世界返回登录命中已确认 Flow 空引用时的正常窗口恢复，保留官方启动器。
- 安装、更新、事务回滚、外置 APFS/HFS+、桌面入口和脱敏诊断包。

## 与 Wine_Endfield 共存

Wine_Azur 使用独立的安装标记、应用 ID、运行锁、Wine 前缀、DXMT 缓存、日志、应用入口
和清理规则。安装器只识别 `.azur-promilia-installer-v1`，不会扫描、升级或删除
Wine_Endfield 的目录。运行检查也只匹配蓝色星原的路径与进程，因此两个游戏可以分别安装。

运行配置中的少量 `ENDFIELD_*` 名称是继承运行库内部已有的兼容开关，只会传给当前
蓝色星原子进程，不指向终末地目录，也不形成共享状态。

## 更新

以后打开新安装器并选择原安装目录即可。已有完整官方启动器时 EXE 可以留空；若检测到 ICU 或必要资源缺失，则会自动获取官方 EXE 进行修复。安装器先在事务
目录中准备并校验新运行库和 Wine 环境，成功后才切换；保留 `Game/`、`Launcher/`、
账号环境、设置和缓存，随后删除本安装器创建的旧运行库副本。

完整操作见 [安装器说明](installer/README.zh-CN.md)，版本改动见
[更新说明](installer/RELEASE_NOTES.md)，第三方来源与许可见 [THIRD_PARTY.md](THIRD_PARTY.md)。

本项目不是游戏官方产品。Wine 方式会经过游戏反作弊环境，使用者需自行评估账号风险。
独立安装器代码使用 MIT 许可；Wine 派生代码与第三方组件保留各自许可。
