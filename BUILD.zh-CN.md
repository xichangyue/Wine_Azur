# 构建说明

需要 Apple Silicon Mac、macOS 26 SDK、Swift 编译器、Python 3、xz，以及已经固定并生成
`runtime-manifest.json` 的 Wine 运行库目录。

```bash
tools/package-recovery.sh /path/to/frozen /path/to/payload v0.1.0-private
tools/build-installer.sh /path/to/payload /path/to/output v0.1.0-private
tools/package-wine-source.sh /path/to/inherited-wine-source.tar.xz /path/to/output 0.1.0-private
```

第一步逐项校验固定运行库后生成 `Wine_Azur-Recovery-v0.1.0-private.tar.xz`；第二步编译
原生安装器与更新重启组件，嵌入 Recovery，签名并生成
`Wine_Azur-Installer-0.1.0-private.zip`。

第三步校验固定的继承 Wine 源码附件、应用本项目累计补丁，并生成包含完整源码树、历史
变体、构建记录和逐文件校验的 `Wine-11.16-Azur-0.1.0-private-source.tar.xz`。

游戏、官方启动器、prefix、账号与个人缓存不属于构建输入。

Wine 的发布源码附件以已发布的完整继承源码树为基础，应用
`patches/wine-11.16-azur-runtime.patch`。发布二进制会移除调试符号中的本机编译路径，
再重新签名并生成新的运行库清单；这一步不改变可执行代码。
