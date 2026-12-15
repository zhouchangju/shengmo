# 声墨发布检查

当前交付方式是源码和本机构建的测试包。应用使用 ad hoc 签名。维护者可以验证包内文件与构建结果一致，但这份签名不能证明发行者身份。正式面向普通用户分发前，需要单独完成 [Developer ID 签名和 Apple 公证](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。

## 确认发布范围

1. 用 `git status --short --branch` 确认分支和改动。核对 `git log -1` 与要发布的提交。打包脚本会使用当前工作区中的源码。
2. 检查 [Info.plist](../Packaging/Info.plist) 的版本和构建号。当前测试版用 `0.3.0`、构建号 `7` 和文件名后缀 `-beta.2`。下一轮预览或正式版要同步调整 [打包脚本](../scripts/package-release.sh) 的后缀、README 和 [CHANGELOG](../CHANGELOG.md)。
3. 核对新代码、测试数据和演示素材的来源、授权与隐私。检查将公开的提交和标签中的作者邮箱及历史文件，不能只检查最新工作区。参见 [第三方说明](../THIRD_PARTY_NOTICES.md)。
4. 仅选择要发布的分支和经检查的版本标签。不要镜像推送本地仓库。工具维护的私有引用、本机缓存和旧版产物不属于公开发布范围。

## 在 Mac 上构建

从仓库根目录执行以下命令。无需安装输入源、配置 API Key 或开通云服务。

```bash
swift test --jobs 3
bash Tests/Release/check-paths.sh
./scripts/package-release.sh
```

[GitHub Actions](../.github/workflows/ci.yml) 在 macOS 上执行相同的测试和打包检查。工作流不上传产物，不创建发布，不需要云服务凭据。

脚本使用独立的 SwiftPM 构建目录，从应用包读取版本和架构。每次只装入新生成的 `Shengmo.app`、`LICENSE` 与 `THIRD_PARTY_NOTICES.md`。它检查本机路径、解压内容和签名，最后生成 SHA-256 校验文件。检查失败时不要复用以前生成的同名文件。

## 复核候选包

以下示例用于 Apple Silicon。Intel 的文件名架构部分是 `x86_64`。只校验自己构建或来源可信的应用，不要执行未知包的自检程序。

```bash
name=Shengmo-0.3.0-beta.2-arm64.zip
(cd dist/release && shasum -a 256 -c "$name.sha256")
out="$(mktemp -d)"
ditto -x -k "dist/release/$name" "$out"
./scripts/check-release.sh "$out"
codesign --verify --strict --verbose=2 "$out/Shengmo.app"
./scripts/doctor.sh --offline "$out/Shengmo.app"
```

校验和用于发现文件变化。路径检查会扫描二进制和文本中的常见用户目录、当前工程路径及指定的额外路径。它不会判断是否包含所有类型的密钥或私人信息。对照[手动验收表](../CONTRIBUTING.md#按改动范围补测)记录实际验证过的设备、输入法和宿主。

## 导出源码

使用已核对的提交导出跟踪文件，避免把本机的 `.git`、`.build`、旧版 ZIP 和个人验收记录一起压缩。

```bash
mkdir -p dist/release
git archive --format=zip --prefix=Shengmo-0.3.0-beta.2/ \
  --output=dist/release/Shengmo-0.3.0-beta.2-source.zip HEAD
(cd dist/release && shasum -a 256 Shengmo-0.3.0-beta.2-source.zip > Shengmo-0.3.0-beta.2-source.zip.sha256)
```

公开源码前，从导出的压缩包复跑构建。只挑选本次核验的文件，不要上传整个 `dist/`。发布说明要标明测试版、适用架构、签名状态、已知限制和隐私变化。
