# 安装器测试

`integration.py` 检查 Shell 语法、两个原生 Swift 程序的编译、产品标识隔离、固定 DXMT
配置、更新重启握手，以及清理脚本不会触碰其他 Wine 项目。

```bash
python3 installer/tests/integration.py
```

最终发布前还需对构建出的安装器执行真实新装、同目录更新、只读安装检查、签名和压缩包校验。
