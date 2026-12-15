# Sparkle 应用自动更新

最后核对：2026-12-15。

## 已接入的行为

首次安装含 Sparkle 的 FlowCloud 后，菜单栏可「检查更新…」或开关「自动更新」。默认每小时检查 GitHub 最新 Release，后台下载经过 Ed25519 校验的应用包，在正常退出时安装。用户选择保存在 Sparkle 的设置中，不会每次启动重新开启。长时间不退出时 Sparkle 可能提示安装；手动检查也可安装并重启。

更新只替换应用包，用户数据保持原位置。没有新版本、断网、签名失败或安装条件不满足时不会强行替换应用。应用需位于可写的固定目录，建议 `~/Applications/FlowCloud.app`。此前不含 Sparkle 的旧版仍需手动升级一次。

LibreOffice、系统权限以及已手动加载到用户数据目录的浏览器扩展不属于应用包自动更新范围。更新前应完成转换、计时等任务，录屏退出仍由已有录屏逻辑处理。

## 发布链路

`main` 的应用源码、更新发布脚本或工作流发生变动时，`.github/workflows/release-app.yml` 先构建并验证更新、通知、任务、录屏及文档。在正式配置启用后，继续签名、公证、生成更新包并发布 GitHub Release。纯文档同步不会反复发布应用。

- 固定使用官方 Sparkle 2.11.0，下载的 SHA256 为 `34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e`。
- `FlowCloud/version.env` 维护显示版本；CI 使用工作流运行序号加 1 作为递增 `CFBundleVersion`，并创建 `v<版本>-build.<构建号>` 标签。保持同一工作流的运行序号连续，不删除已发布标签或重置版本历史。
- 正式发布当前使用 `macos-26` Apple Silicon runner，提供 arm64 安装包。Intel 用户可以源码构建；自动更新需要未来兼容架构的安装包。
- Sparkle 辅助程序、框架、Python 二进制模块、浏览器本机程序和主应用按由内到外的顺序签名；保留 Sparkle 辅助程序的原有权限声明。
- Apple 公证成功、票据装订和 Gatekeeper 验证通过后，再生成最终 ZIP。`generate_appcast` 生成更新订阅，校验脚本用应用内公钥验证准确的最终包体、版本、大小及最低系统。
- 先上传为草稿，所有资源完成后才发布并设为最新 Release，避免客户端读取到未上传完整的更新。

固定订阅地址：

```text
https://github.com/zhechuan358-hash/jsidsianfsaifjsa-jfaos-/releases/latest/download/appcast.xml
```

Release 提供应用更新 ZIP、首次安装用的 `install.zip`、`appcast.xml` 和 `SHA256SUMS`。首次安装 ZIP 包含应用、原有安装脚本和浏览器扩展；已安装的客户端只下载应用更新 ZIP。

## 一次性配置

当前已接入源码和 CI。**正式发布还需要以下配置；在配置完成前，发布任务跳过，构建与测试仍执行。**

到仓库 **Settings → Secrets and variables → Actions** 添加以下 Repository secrets：

| Secret | 内容 |
| --- | --- |
| `MACOS_CERTIFICATE_P12_BASE64` | 有效的 Developer ID Application 证书及私钥导出的 `.p12` 文件的 Base64 |
| `MACOS_CERTIFICATE_PASSWORD` | `.p12` 的导出密码 |
| `APPLE_API_KEY_P8` | App Store Connect 团队 API 公证密钥 `.p8` 的完整文本 |
| `APPLE_API_KEY_ID` | 该公证密钥的 Key ID |
| `APPLE_API_ISSUER_ID` | 该公证密钥的 Issuer ID |
| `SPARKLE_PRIVATE_KEY` | 对应应用内公钥的 Sparkle Ed25519 私钥文本 |

本次更新公钥是 `Ly+TQLq5KDiISxAPY+s06RX6cWAxngyhsxRVt9Kjvmo=`。对应私钥保存在配置这次接入的 Mac 登录钥匙串，账户为 `local.flowcloud.updates`。私钥不进入源码、安装包或日志。只在配置 Repository secret 时通过官方工具导出到安全临时目录，并在完成后移除临时文件：

```bash
cd FlowCloud
sparkle=$(bash Sparkle/prepare.command)
umask 077
private_dir=$(mktemp -d)
"$sparkle/bin/generate_keys" --account local.flowcloud.updates -x "$private_dir/sparkle.key"
# 将该文件内容保存为仓库 SPARKLE_PRIVATE_KEY secret；完成后删除该临时文件和目录。
```

密钥需安全备份。更换 Mac 时不能直接重新生成另一套密钥，否则已安装客户端无法验证更新。证书、公证和更新密钥就绪后，添加 Repository variable **`FLOWCLOUD_RELEASE_ENABLED=true`**，在 Actions 里运行「FlowCloud 自动更新发布」的 **Run workflow**，选择 `main`。成功发布首个 Release 后，后续相关代码推送会自动发布。

首次正式发布前需用旧版/新版的签名应用在实际 Mac 上验证一次安装和重启。通过编译、隔离菜单测试和签名测试不等于生产环境的首次安装已经通过。

## 本地验证与失败处理

```bash
cd FlowCloud
bash OfficeConversion/prepare.command
BUILD_ONLY=1 bash build.command
bash Tests/check-updates.command
```

本地构建使用临时签名；更新测试运行独立应用和临时密钥，验证菜单、默认检查/下载策略、跨进程开关保存、实际读取本机订阅并发现新版、订阅生成、版本/大小/系统及签名校验，并确认篡改包被拒绝。测试不启动真实 FlowCloud，不修改用户数据或系统授权。正式签名应用的完整安装/重启仍需在首次发布时实测。

| 情况 | 处理 |
| --- | --- |
| 首次 Release 尚未发布，手动检查失败 | 完成发布配置后发布首个 Release |
| GitHub Actions 的发布任务跳过 | 核对 `FLOWCLOUD_RELEASE_ENABLED` 是否为 `true` |
| 签名或公证失败 | 查看失败步骤，核对证书有效性、公证 API 权限和密钥；失败时不会发布正式更新 |
| 更新包签名与应用内公钥不一致 | 使用原钥匙串密钥配置 Secret，不修改公钥来绕过已有客户端验证 |
| 找不到新版 | 核对自动更新开关、网络、Release 是否为最新，以及构建号、系统和架构是否兼容 |
| 已下载但尚未安装 | 完成当前工作并正常退出，或通过手动检查选择安装；不要强制杀进程 |
| 需要回退 | 关闭自动更新后按安装指南保留数据并完整替换应用，避免立即再次升级 |

官方参考：[基本接入](https://sparkle-project.org/documentation/)、[程序化初始化](https://sparkle-project.org/documentation/programmatic-setup/)、[更新配置](https://sparkle-project.org/documentation/customization/)。
