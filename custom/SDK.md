# 构建自定义 iOS 真机 SDK

在本分支的干净工作副本根目录运行。需要 macOS、完整 Xcode 27 或更新版本（含 iPhoneOS SDK）、Git、Python 3，以及独立安装的 Go 1.26.12。请让 `go` 指向该版本。Go 模块缓存中自动下载的工具链无法应用 iOS 构建所需的覆盖文件。

```sh
bash custom/build-sdk.sh
```

脚本会联网获取 [锁定的内核、Adapter 和构建工具](../Dependencies.lock.json)，在临时目录应用 [内核补丁](core.patch)，运行家庭访问、设备发现和 DNS 测试，再检查真机切片、Swift 接口、链接符号和构建信息。补丁会使构建信息中的 `sourceDirty` 为 `true`。输出在根目录的 `Clash.xcframework` 和 `Vendor/ClashAdapter`。已有 SDK 或不一致的 Adapter 会让脚本停止，请换用干净工作副本。此流程替代上游的 `scripts/bootstrap.py`。

生成客户端工程还需要 XcodeGen 和 PyYAML。安装好 XcodeGen 后执行以下命令。

```sh
python3 -m venv .build/python-env
source .build/python-env/bin/activate
python3 -m pip install PyYAML
python3 scripts/configure.py
open apple/ClashClient/ClashClient.xcodeproj
```

选择 `ClashiOS` 和 iOS 真机目标。SDK 仅含 iOS arm64 真机切片，不能用于模拟器、macOS 或 tvOS。脚本不签名、不安装应用。真机安装前请按[客户端说明](../README.zh-CN.md)设置自己的应用标识、团队及扩展权限。构建检查不包含远程投屏实测。

## 导出自行重签的 IPA

使用自己的 Bundle ID 时，把配置步骤换成 `python3 scripts/configure.py --bundle-base org.example.myclient`，并将示例改为你自己的唯一标识。需要开发签名时，另外设置团队。生成工程后可在同一个 Python 环境运行以下命令。

```sh
xcodebuild -project apple/ClashClient/ClashClient.xcodeproj \
  -scheme ClashiOS -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$PWD/.build/ios" -sdk iphoneos \
  COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO build
python3 custom/package.py
```

文件位于 `.build/export/`。导出的包用临时签名保留重签所需的权限，无法直接安装。主应用和 Packet Tunnel 扩展需要支持网络扩展的描述文件，主应用及保留的扩展应使用同一 App Group。不要移除 VPN 扩展。若已有安装，更新时保持原团队、各应用标识及共享组一致。设备配对文件单独传输。
