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

# Clash Client for Apple Platforms

English · [简体中文](README.zh-CN.md)

[![Website](https://img.shields.io/badge/Website-Official-2563EB)](https://clash.md/)
[![App Store Download](https://img.shields.io/badge/App_Store-Download-black?logo=apple&logoColor=white)](https://apps.apple.com/app/id6794257189)
[![Telegram Channel](https://img.shields.io/badge/Telegram-Channel-26A5E4?logo=telegram&logoColor=white)](https://t.me/clashbyclash)
[![Telegram Group](https://img.shields.io/badge/Telegram-Group-26A5E4?logo=telegram&logoColor=white)](https://t.me/+t__WNRvjUbk3M2Nl)

A native, rule-based proxy client for iPhone, iPad, Mac and Apple TV, powered by the Clash kernel.

Use the App Store link to install the official app. The instructions below are for building from source.

> [!NOTE]
> This repository contains the native Clash client for iOS, iPadOS, macOS, and tvOS,
> maintained by ProjectClash. Official releases are distributed only through the
> [App Store](https://apps.apple.com/app/id6794257189).

## Project relationships

- **Core:** [ProjectClash/Clash](https://github.com/ProjectClash/Clash), built on
  [mihomo](https://github.com/MetaCubeX/mihomo) and [sing-tun](https://github.com/SagerNet/sing-tun).
- **Configuration:** reads standard Clash / mihomo YAML profiles and rule providers.
  See the [compatibility notes](https://clash.md/guide/compatibility) for differences.
- **Not affiliated:** this project is not affiliated with or endorsed by the authors of
  `Dreamacro/clash` or `Fndroid/clash_for_windows_pkg`. Both repositories were removed
  from GitHub in November 2023.

## About this repository

This repository contains the Apple applications, their extensions, shared libraries and resources needed to build them. The [Clash kernel](https://github.com/ProjectClash/Clash) and [Adapter components](https://github.com/ProjectClash/Clash-Adapter) are maintained in separate repositories; their source revisions are pinned in [`Dependencies.lock.json`](Dependencies.lock.json).

| Directory | Contents |
| --- | --- |
| `apple/ClashClient` | Platform applications, extensions and XcodeGen project specification |
| `apple/ClashClientKit` | Shared configuration and profile models |
| `apple/ClashClientUI` | Shared interface components |
| `apple/ClashMacClient` | macOS components |
| `cli` | Terminal helper bundled with the Mac app, including its embedded usage guide |
| `third_party` | Third-party source carried in this repository with local changes |

## Versions and dependencies

Client source is currently published by commit, without a separate release tag. App Store versions are managed separately for each platform; the kernel's `1.19.35` is not the Client app version. Pin a Client revision to reproduce a build, and keep its dependency lock unchanged.

For a source build, set the app version and build number in Xcode for the platform you are building.

| Dependency | Pinned source or tool version |
| --- | --- |
| [Clash Kernel](https://github.com/ProjectClash/Clash) | [`95105b805`](https://github.com/ProjectClash/Clash/commit/95105b805082717d14361b788312619a35249d20), built from source |
| [Clash Adapter](https://github.com/ProjectClash/Clash-Adapter) | [`9ba5c2724`](https://github.com/ProjectClash/Clash-Adapter/commit/9ba5c2724b68c753d57496c1036f4dfb1587e482) |
| Swift Certificates | Carried in this repository, based on **1.9.0** with [local changes](third_party/swift-certificates/PATCH.md) |
| Swift Crypto / ASN.1 | **3.15.1 / 1.7.3**, pinned in the XcodeGen project |
| gomobile / gobind | `github.com/sagernet/gomobile` **v0.1.13** |

[`Dependencies.lock.json`](Dependencies.lock.json) is the source of truth for the Kernel, Adapter and gomobile pins. The bootstrap uses the pinned public source; it does not select the latest release automatically.

The iOS and macOS projects wrap the static Core in a shared framework, with the required header-copy build step included in project generation. Available features depend on the pinned Kernel and Adapter revisions; the iOS/tvOS SDK does not include EasyTier.

## Build from source

### Requirements

- macOS with Xcode 27.0 or later and the iOS, macOS and tvOS SDKs.
- XcodeGen and Git available on your command path.
- Go with automatic toolchain selection enabled, or the Go 1.26.12 toolchain selected by the pinned kernel's binding module.
- Python 3 with PyYAML.
- Deployment targets: iOS/iPadOS 15+, macOS 13+ and tvOS 17+, as declared in [`project.yml`](apple/ClashClient/project.yml).

Use the full Xcode installation as your active developer directory. If needed, set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` for a standard installation.

### Prepare the project

```sh
git clone https://github.com/ProjectClash/Clash-Client.git
cd Clash-Client
python3 -m venv .build/python-env
source .build/python-env/bin/activate
python3 -m pip install PyYAML
python3 scripts/bootstrap.py
python3 scripts/configure.py
```

The first bootstrap fetches the pinned public Kernel and Adapter sources, installs the pinned gomobile tools and builds the five-slice SDK from source. It requires network access and can take several minutes; it does not download a prebuilt Release archive. Subsequent runs reuse the SDK only after its saved file inventory and source provenance pass verification. The configure step generates the Xcode project and builds the universal macOS terminal helper, including when you intend to build an iOS or tvOS scheme. Run it again after changing your bundle identifiers.

Open `apple/ClashClient/ClashClient.xcodeproj` and choose a scheme:

| Platform | Scheme |
| --- | --- |
| iPhone / iPad | `ClashiOS` |
| Apple TV | `ClashtvOS` |
| Mac | `ClashmacOS` |

Unsigned Release compilation commands:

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

### Sign your own build

Set your own bundle identifier family and Apple Developer Team ID:

```sh
python3 scripts/configure.py --bundle-base org.yourname.clash --team YOURTEAMID
```

Configure signing and capabilities for the app and its extensions in Xcode, including Network Extensions, App Groups and any iCloud capabilities you use. Certificates and provisioning profiles are not included. An unsigned build checks compilation; installing on a device requires your own signing setup.

## Feedback

Report app problems in [Issues](https://github.com/ProjectClash/Clash-Client/issues). Include the platform and OS version, app version or source revision, reproduction steps, and expected versus actual behavior. Share only the configuration and logs needed to reproduce the problem, with credentials and subscription links removed.

Kernel issues can be reported in [Clash](https://github.com/ProjectClash/Clash/issues); packet bridge and provider lifecycle issues belong in [Clash-Adapter](https://github.com/ProjectClash/Clash-Adapter/issues).

## License

[GPL-3.0](LICENSE). Third-party resource licenses remain with their resources.
