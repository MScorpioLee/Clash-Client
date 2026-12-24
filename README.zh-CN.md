# Clash iPhone 定制版 1.0.21（构建 7）

本分支基于 [ProjectClash/Clash-Client](https://github.com/ProjectClash/Clash-Client/commit/58383bddf4ee3ff72976a70274bb4f575afe2423)。第 7 版新增通用 Bonjour 浏览器，可在外网查看家庭网络中的服务，并按类型选择向本机 App 发布。保留 IPv6 路由切换、DNS 模式、SideStore 回环和多个 OpenVPN 家庭节点。

[使用与故障排查](custom/README.md) · [编译与重签](custom/SDK.md) · [家庭中继部署](custom/relay/README.md) · [内核补丁](custom/core.patch)

## 发现家庭 Bonjour 服务

**发现方向为家庭网络 → iPhone。** 你可以在手机上查看家庭服务，并让其他本机 App 发现它们。家里的 NAS 无法借此反向发现外网中的 iPhone。

1. 升级[家庭中继](custom/relay/README.md)并保留原有配对。打开「更多 → VPN → 家庭访问（OpenVPN）」，开启「家庭设备发现」。首次使用请先导入配对文件并保存。
2. 点「浏览 Bonjour 服务」，按地址、名称、服务类型或端口查看和搜索。中继动态读取 DNS-SD 服务，未知类型也能在列表中显示。
3. 进入「向本机 App 发布」，选择「所有兼容类型」、自选类型或仅在 Clash 中查看，返回后点「保存并应用」。默认只发布隔空播放与音频。

最多列出 256 条同一家庭私网 IPv4 /24 内的记录。45 种常用类型可尝试在本机发布，同一时间最多 48 条。实际连接、投放和设备认证还需目标 App 和家庭路由支持。详见[使用说明](custom/README.md)。

## 选择是否代理 IPv6

打开 **更多 → VPN → IPv6 代理**，选择后断开并重新连接 VPN。IPv6 和 DNS 选项保存在本机，适用于所有配置，刷新订阅后仍然保留。

| 选项 | IPv6 流量怎么走 | DNS 模式 |
| --- | --- | --- |
| 跟随配置（默认） | 由当前配置决定是否启用 IPv6 | 保留本机选择 |
| 系统直连 | 所有应用的原生 IPv6 流量绕过 Clash，IPv4 继续按原规则分流 | 临时使用 Redir-Host，切换到其他选项后恢复原选择 |
| Clash 接管 | IPv6 进入隧道，按规则选择代理或直连 | 保留本机选择 |

**使用系统直连时，网站可能看到你的真实公网 IPv6 地址。** 如果需要让 IPv6 也遵循 Clash 的分流规则，请选「Clash 接管」。启用「包括所有网络」时无法同时使用「系统直连」。

### YakPhone 注册示例

在支持公网 IPv6 的网络上，若关闭 Clash 能注册、开启后失败，可选「系统直连」，重连 VPN，再从后台划掉并重新打开 YakPhone。本次 iPhone 实测已恢复注册，无需为 SIP 域名单独添加规则。其他网络仍取决于服务器是否提供 IPv6 地址，以及客户端是否使用它。

## 其他功能入口

| 功能 | 使用方法 |
| --- | --- |
| DNS 模式 | 在「更多 → VPN → DNS 模式」选择跟随配置、Fake-IP 或 Redir-Host，重连后生效。 |
| OpenVPN 家庭访问 | 在「配置」中应用含 OpenVPN 节点的配置，到「更多 → VPN → 家庭访问（OpenVPN）」选择一个节点，开启家庭访问。填写允许的来源和所需端口，点「保存并应用」。 |
| AirPlay 设备发现 | [部署家庭中继](custom/relay/README.md)后，在家庭访问页开启「家庭设备发现」，导入配对文件并保存。只做发现时 TCP 和 UDP 端口均留空。点「刷新」后用系统 AirPlay 选择器验证。 |
| SideStore 本地回环 | 在当前配置的「VPN 与路由 → VPN 地址 → 回环地址」核对 `tun.loopback-address`，使其匹配使用回环的应用。 |

**安装或覆盖更新**请先阅读[定制版构建说明](custom/SDK.md)。仓库提供源码和构建脚本。用 SideStore 重签时选择「保留扩展（各自注册应用 ID）」，并确保描述文件具有所需权限。下方的 App Store 链接指向上游官方版。

---

<p align="center">
  <img src="https://clash.md/brand/clash-app-icon.png" width="128" height="128" alt="Clash">
</p>

# Clash Apple 客户端

[English](README.md) · 简体中文

[![官方网站](https://img.shields.io/badge/%E5%AE%98%E7%BD%91-%E8%AE%BF%E9%97%AE-2563EB)](https://clash.md/)
[![App Store 下载](https://img.shields.io/badge/App_Store-%E4%B8%8B%E8%BD%BD-black?logo=apple&logoColor=white)](https://apps.apple.com/app/id6794257189)
[![Telegram 频道](https://img.shields.io/badge/Telegram-%E9%A2%91%E9%81%93-26A5E4?logo=telegram&logoColor=white)](https://t.me/clashbyclash)
[![Telegram 交流群](https://img.shields.io/badge/Telegram-%E4%BA%A4%E6%B5%81%E7%BE%A4-26A5E4?logo=telegram&logoColor=white)](https://t.me/+t__WNRvjUbk3M2Nl)

基于 Clash 内核的原生规则代理客户端，适用于 iPhone、iPad、Mac 和 Apple TV。

安装官方应用请使用 App Store 链接。以下说明面向需要从源码构建的开发者。

> [!NOTE]
> 本仓库是 ProjectClash 维护的 Clash 原生客户端，支持 iOS、iPadOS、macOS 与 tvOS。
> 正式版仅通过 [App Store](https://apps.apple.com/app/id6794257189) 分发。

## 项目关系

- **内核**：[ProjectClash/Clash](https://github.com/ProjectClash/Clash)，基于
  [mihomo](https://github.com/MetaCubeX/mihomo) 与 [sing-tun](https://github.com/SagerNet/sing-tun)。
- **配置**：读取标准的 Clash / mihomo YAML 配置与规则集，差异见
  [兼容性说明](https://clash.md/zh/guide/compatibility)。
- **无隶属关系**：本项目与 `Dreamacro/clash`、`Fndroid/clash_for_windows_pkg` 的作者无隶属关系，
  也未获其背书。这两个仓库均已于 2023 年 11 月从 GitHub 删除。

## 关于本仓库

本仓库包含 Apple 各平台应用、扩展、共享库及构建所需资源。[Clash 内核](https://github.com/ProjectClash/Clash)和 [Adapter 组件](https://github.com/ProjectClash/Clash-Adapter)位于独立仓库，依赖源码提交固定在 [`Dependencies.lock.json`](Dependencies.lock.json) 中。

| 目录 | 内容 |
| --- | --- |
| `apple/ClashClient` | 各平台应用、扩展与 XcodeGen 工程配置 |
| `apple/ClashClientKit` | 共享配置与档案模型 |
| `apple/ClashClientUI` | 共享界面组件 |
| `apple/ClashMacClient` | macOS 组件 |
| `cli` | Mac 应用内置终端工具及编译所需的使用说明 |
| `third_party` | 仓库自带、有改动的第三方源码 |

## 版本与依赖

客户端源码目前按提交发布，尚无独立发行标签。各平台的 App Store 版本分别管理，内核的 `1.19.35` 不是客户端应用版本。复现构建时请固定 Client 提交，并保持该提交的依赖锁不变。

自行构建时，请在 Xcode 中为目标平台设置应用版本和构建号。

| 依赖 | 固定源码或工具版本 |
| --- | --- |
| [Clash 内核](https://github.com/ProjectClash/Clash) | [`95105b805`](https://github.com/ProjectClash/Clash/commit/95105b805082717d14361b788312619a35249d20)，从源码构建 |
| [Clash Adapter](https://github.com/ProjectClash/Clash-Adapter) | [`9ba5c2724`](https://github.com/ProjectClash/Clash-Adapter/commit/9ba5c2724b68c753d57496c1036f4dfb1587e482) |
| Swift Certificates | 仓库自带，基于 **1.9.0**，[有改动](third_party/swift-certificates/PATCH.md) |
| Swift Crypto / ASN.1 | **3.15.1 / 1.7.3**，固定在 XcodeGen 工程中 |
| gomobile / gobind | `github.com/sagernet/gomobile` **v0.1.13** |

内核、Adapter 和 gomobile 的固定值以 [`Dependencies.lock.json`](Dependencies.lock.json) 为准。依赖准备脚本使用锁定的公开源码，不会自动选择最新发行版。

iOS 和 macOS 工程通过共享框架封装静态 Core；工程生成时会保留所需的头文件复制步骤。客户端使用的能力以所固定的 Kernel 和 Adapter 提交为准；iOS/tvOS 的 SDK 不包含 EasyTier。

## 从源码构建

### 环境要求

- macOS、Xcode 27.0 或更新版本，以及 iOS、macOS、tvOS SDK。
- 可在命令行使用的 XcodeGen 和 Git。
- 启用自动工具链选择的 Go，或安装固定内核绑定模块所选择的 Go 1.26.12 工具链。
- Python 3 和 PyYAML。
- 部署目标为 iOS/iPadOS 15+、macOS 13+ 和 tvOS 17+，以 [`project.yml`](apple/ClashClient/project.yml) 为准。

请将完整 Xcode 设为当前开发工具目录。安装在标准路径时，可按需设置 `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`。

### 准备工程

```sh
git clone https://github.com/ProjectClash/Clash-Client.git
cd Clash-Client
python3 -m venv .build/python-env
source .build/python-env/bin/activate
python3 -m pip install PyYAML
python3 scripts/bootstrap.py
python3 scripts/configure.py
```

首次准备依赖时会获取固定提交的公开内核与 Adapter 源码，安装固定版本的 gomobile 工具，并从源码构建五切片 SDK；不会下载发行版中的预编译压缩包。此过程需要网络，可能耗时数分钟。后续只有在保存的文件清单和源码来源校验通过时才复用 SDK。配置脚本随后生成 Xcode 工程，并构建 macOS 通用终端工具，即使你接下来只打算编译 iOS 或 tvOS。修改应用标识后需重新运行配置脚本。

打开 `apple/ClashClient/ClashClient.xcodeproj`，选择相应构建方案：

| 平台 | 构建方案 |
| --- | --- |
| iPhone / iPad | `ClashiOS` |
| Apple TV | `ClashtvOS` |
| Mac | `ClashmacOS` |

各平台无签名 Release 编译命令：

```sh
xcodebuild -project apple/ClashClient/ClashClient.xcodeproj \
  -scheme ClashiOS -configuration Release \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build

xcodebuild -project apple/ClashClient/ClashClient.xcodeproj \
  -scheme ClashtvOS -configuration Release \
  -destination 'generic/platform=tvOS Simulator' CODE_SIGNING_ALLOWED=NO build

xcodebuild -project apple/ClashClient/ClashClient.xcodeproj \
  -scheme ClashmacOS -configuration Release \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

### 签名自己的构建

设置自己的 Bundle ID 前缀与 Apple Developer Team ID：

```sh
python3 scripts/configure.py --bundle-base org.yourname.clash --team YOURTEAMID
```

在 Xcode 中为应用和扩展配置签名与所需能力，包括 Network Extensions、App Groups，以及实际使用的 iCloud 能力。仓库不包含证书或描述文件。无签名构建只验证编译；真机安装需要自己的签名配置。

## 问题反馈

应用问题请提交到 [Issues](https://github.com/ProjectClash/Clash-Client/issues)，注明平台与系统版本、应用版本或源码提交、复现步骤，以及预期和实际行为。只分享复现所需的配置与日志，并移除凭据和订阅链接。

内核问题可提交到 [Clash](https://github.com/ProjectClash/Clash/issues)，数据包桥接与扩展生命周期问题请提交到 [Clash-Adapter](https://github.com/ProjectClash/Clash-Adapter/issues)。

## 许可证

[GPL-3.0](LICENSE)。第三方资源的许可证随资源保留。
