# Wharmony

Wharmony 是一个面向 HarmonyOS 的非官方 WhatsApp 伴随设备客户端。界面使用 ArkUI，Rust 引擎通过 Node-API 接入应用并管理协议连接和本地存储。Wharmony 与 WhatsApp 或 Meta 无关联。

## 当前状态

- 源码版本为 0.3.0，目标为 HarmonyOS 7（API 26），最低兼容版本为 HarmonyOS 6.1.1（API 24）。
- 已接入二维码或手机号配对码、已有会话连接恢复、本机账号切换、聊天和媒体接口。账号关联、真实消息互通和通话仍处于研发验证阶段。应用进程被终止后，实时消息和来电没有保证。
- 协议状态和聊天记录目前保存在应用沙箱内的未加密 SQLite 数据库中，请使用测试账号。
- 聊天背景可选用原创图案、预设渐变、纯色或相册图片。

## 构建

使用 Windows、DevEco Studio 和 HarmonyOS Native SDK 26.0.0.105，并将 `devecocli`、Node.js、Rustup 和 `ohrs` 1.4.2 加入 PATH。Rust 1.97.0 和 OHOS 目标由 `engine/rust-toolchain.toml` 固定。

在仓库根目录运行以下命令。

```powershell
.\scripts\build.ps1 -BuildMode release -NativeSdk '<DevEco 安装目录>\sdk\default\openharmony\native'
```

脚本先构建 ARM64 Rust 库并生成类型声明，再通过 DevEco CLI 编译应用。首次运行会从 `build-profile.template.json5` 生成本地无签名配置。安装到设备前，请在 DevEco Studio 中配置自己的应用签名。

构建 x86_64 模拟器所需的原生库时，可在 ARM64 构建之后执行以下命令。

```powershell
rustup target add x86_64-unknown-linux-ohos --toolchain 1.97.0
.\scripts\build-native.ps1 -Architecture x64 -BuildMode release -NativeSdk '<DevEco 安装目录>\sdk\default\openharmony\native'
.\scripts\build.ps1 -SkipNative -BuildMode release -NativeSdk '<DevEco 安装目录>\sdk\default\openharmony\native'
```

## 验证

```powershell
node --test tests/*.test.mjs
python scripts/verify-ui-resources.py
Set-Location engine
cargo test --locked -p wa-engine
```

应用界面和平台服务位于 `entry/`，协议与持久化位于 `engine/wa-engine/`，原生桥和 HAR 模块位于 `engine/wa-native/`。应用与 Rust 的数据边界见 [本地引擎桥接契约](docs/bridge-contract.md)。

## 许可证

Wharmony 项目代码采用 [GNU General Public License 第 3 版](LICENSE)（`GPL-3.0-only`）。允许使用、修改、商业使用与再分发。分发修改版时须按 GPL v3 提供对应源码，并保留许可证和适用的版权声明。分发二进制版本时须按许可证第 6 节提供对应源码。

第三方代码及依赖的署名和许可证见 [NOTICE](NOTICE)。WhatsApp 和 Meta 的名称用于说明兼容性，其商标归各自的权利人所有。
