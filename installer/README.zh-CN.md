# 蓝色星原 Mac 安装器 0.2.1-preview

需要 Apple Silicon、macOS 26 或更新版本及 Rosetta 2。使用者无需安装编译器或 Python。

## 新安装

1. 打开“蓝色星原 Mac 安装器.app”，选择空安装目录。
2. EXE 路径留空即可从官网自动下载当前 Windows 启动器；也可选择本地官方 EXE。
3. 安装完成后打开“蓝色星原”，自行确认官方协议。
4. 保持官方默认游戏下载位置 `C:\AzurPromilia\Game`，下载后点击“开始游戏”。

安装器会创建独立的 Recovery、State、Launcher、Game、Apps、Helpers 和 logs。固定使用
Direct3D 11 / DXMT / Metal，并启用 coherent-event 完成顺序修正。
若游戏从大世界返回登录时命中已确认的 Flow 空引用并停止推进，运行组件会正常关闭游戏窗口，
保留官方启动器供重新开始；不会关闭多线程渲染或强制结束整个 Wine 环境。

## 更新与修复

打开新安装器并选择原安装目录。已有完整启动器时会直接保留，EXE 可留空。如果 `launcher.exe`、
`icudtl.dat` 或关键资源缺失、截断或不可读，安装器会将该环境视为需要修复，从官网获取当前 Windows 启动器并重新提取。
安装器在临时事务目录中准备
运行库并复制现有 State，校验成功后才切换；Game、Launcher、登录环境、设置与缓存保留。
切换失败会恢复原环境，成功后删除本安装器创建的旧运行库事务副本。
更新过程会恢复 Wine `Z:` 映射，并写入官方启动器的游戏下载目录记录；旧环境无需重新下载游戏。

## 外置磁盘与移动目录

支持可写 APFS 或 Mac OS 扩展（HFS+）磁盘。移动时先退出蓝色星原，再移动整个安装目录，
从新位置的 `Apps/蓝色星原.app` 打开。exFAT、FAT、NTFS 和网络卷不作为 Wine 前缀位置。

## 诊断

退出游戏后打开“蓝色星原兼容诊断”。生成的 ZIP 包含系统摘要、固定组件、启动器 ICU/资源和 ACE 文件哈希、
会话退出码、服务关键字段及最近会话中的 CEF/ICU 与 ACE 相关错误行；不会打包账号文件、完整 prefix 或游戏资源。

## 与终末地隔离

本安装器只识别 `.azur-promilia-installer-v1`，使用
`io.wineazur.*` 应用 ID 和独立锁、前缀、缓存、日志。清理脚本只删除带蓝色星原备份标记
的事务副本，不扫描 Wine_Endfield。
