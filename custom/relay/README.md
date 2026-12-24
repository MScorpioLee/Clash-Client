# Clash 家庭设备发现中继

此服务通过飞牛现有的 Avahi 守护进程列举家庭网络的 Bonjour 服务类型并解析实例。它只响应手机发来的已配对查询，不修改 Avahi、路由表、家庭 VPN 或防火墙。无需启用 Avahi 反射器，不向公网转发 18784，也不接收或转发音视频。

## 配置

适用于本机 Python 3.11、OpenSSL、libavahi-client.so.3、libavahi-common.so.3 和运行中的 avahi-daemon。脚本仅支持 /24 的家庭 IPv4 子网。示例中 NAS 地址为 `192.168.43.9`，局域网接口为 `eth0`，VPN 来源网段为 `10.88.5.0/24`，请替换成实际值。使用普通用户，从专用、非共享目录运行。目录中放置 relay.py，不要把 state 放到网站、Git 或可下载的共享目录。

```sh
cd /opt/clash-discovery
python3 -I relay.py check --address 192.168.43.9 --interface eth0
python3 -I relay.py init --address 192.168.43.9 --interface eth0 --allow 10.88.5.0/24
python3 -I relay.py serve
```

- `check` 只回显按类型统计的数量和截断状态。如果均为零，请先确认设备已启用局域网发现，且 NAS 与设备间能传递本地 mDNS。
- `init` 只运行一次，存在 state 时拒绝覆盖。必须指定 `--allow`，可重复使用。若手机的 VPN 地址固定，建议只指定该地址的 /32。脚本自动允许 NAS 自检地址，并在 NAS 指定的地址监听，端口默认 18784，可用 `--port` 修改。若路由器做了源地址转换，需要按 NAS 实际看到的来源设置，不要扩大到所有地址。
- `serve` 以普通用户身份启动。另开终端，在相同工作目录运行 `python3 -I relay.py probe`，只回显查询结果数量。该命令验证本机 TLS、证书指纹、凭据、Avahi 和 HTTP，可用来排查问题。它无法替代外网手机测试。
- 仅将 `state/pairing.json` 安全传给自己的手机导入。它含访问令牌和证书指纹，不要将内容发到聊天、公开链接或日志。手机导入后删除临时传输副本，服务器保留原文件。不要传输 server.key。
- 如需开机运行，可使用示例 clash-discovery.service，默认使用普通用户 clash-discovery，确认运行账号、工作目录与脚本路径均正确。服务本身无需管理员权限，系统服务的安装和启停由管理员完成。停止该服务即可禁用中继。调整来源时只改 state/server.json 中的 allow 列表并重启，保持目录权限 0700、文件权限 0600。
- 证书有效期 730 天。更换证书、令牌泄漏或设备丢失时先停止服务，将原 state 目录移到受保护位置后重新初始化并重新配对。原手机不能继续使用旧凭据。

## 约束与验证

只对固定的 `GET /v1/services` 返回服务清单。仅接受已授权私网来源和匹配的 Bearer 令牌。手机应在发送令牌前验证自签名叶证书的 DER SHA-256 指纹、IP SAN、有效期和服务器用途。每次最长等待 4 秒，成功结果缓存 4 秒，查询失败不会重复提供旧结果。单次响应限 96 KiB、256 条记录。设备名称、TXT 和地址不写入服务器日志。

### 从仅支持 AirPlay 的版本升级

保留原服务账号、工作目录、`state/` 和访问控制列表。备份原程序后替换 `relay.py`，重启发现中继，再执行 `probe`。无需重新初始化或重新配对。

- 使用 Avahi 对指定接口进行类型枚举、浏览和解析，保留能解析到同一私有 IPv4 /24 的服务。不会主动访问发现的设备端口。
- 旧版 `services` 数组仍只含最多 32 项 AirPlay 和 RAOP 服务。第 7 版会合并新增的 `catalog` 数组。未知类型、端口为 0 或省略元数据的记录仅供浏览。
- 对已声明的可发布类型保留原始二进制 TXT，每条最多 2048 字节。响应空间不足时优先保留地址信息，`txtOmitted` 表示没有完整发布信息，`truncated` 提示结果受限。

运行 `python3 -B -m unittest -v test_relay.py` 可在本机执行隔离的测试，测试使用临时凭据和本机回环，不接触 NAS。协议背景参考 [Apple 隔空播放部署指南](https://support.apple.com/zh-cn/guide/deployment/dep9151c4ace/web) 和 [Avahi 客户端 API 示例](https://github.com/avahi/avahi/blob/master/examples/client-browse-services.c)。
