# 安装器测试

`integration.py` 检查 Shell 语法、原生 Swift 程序的编译、官网下载响应解析与地址
限制、启动器 ICU/资源完整性、CEF 诊断采集、产品标识隔离、固定 DXMT 配置、更新重启与
返回登录恢复，以及清理脚本不会触碰其他 Wine 项目。

```bash
python3 installer/tests/integration.py
```

最终发布前还需对构建出的安装器执行官网完整下载、真实新装、同目录更新、只读安装检查、
签名和压缩包校验。
