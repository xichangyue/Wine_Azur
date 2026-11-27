# 第三方组件与许可

本项目不分发游戏、官方启动器、账号或用户数据。Release 的 Recovery 运行包内保留第三方
许可证；同一 Release 提供对应源码附件。

- **Wine 11.16 与本项目修改**：LGPL-2.1-or-later。附件
  `Wine-11.16-Azur-0.1.0-private-source.tar.xz` 包含本版累计源码、补丁、构建信息与来源说明。
- **Gcenx macOS Wine builds 11.16**：未修改模块和依赖来自
  [Gcenx/macOS_Wine_builds](https://github.com/Gcenx/macOS_Wine_builds/releases/tag/11.16)。
- **DXMT PR #251**：MIT。二进制来自上游工作流 42577539660，head
  `8c928226eb7e369db5a590112c45106a395ef1a4`，coherent-event 修改为
  `cedbd056d2866b6d46f8938ad935f03eed6c1e60`。源码附件为
  `dxmt-pr251-8c928226-source.tar.gz`；LLVM、DXVK、MinGW 与其他移植代码保留原许可。
- **MoltenVK 1.4.2 / SPIRV-Cross**：运行库继承的组件保留 Apache-2.0 与相关依赖许可。
  对应源码附件复用
  `MoltenVK-1.4.2-Endfield-v0.4.2-private.1-source.tar.xz`，其字节与来源不因项目名改变。
- **7-Zip 26.03**：未修改的 macOS 通用二进制，仅用于读取用户自己的官方 EXE。
  保留 LGPL、BSD 与 unRAR 条款；源码附件为 `7z2603-src.tar.xz`。

安装器内的许可证位于 `Recovery/licenses/`。附件校验值见 Release 的
`SHA256SUMS.txt`。
