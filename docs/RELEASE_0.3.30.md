# Ni 输入法 0.3.30（b81）

[稳定版下载与用户说明](https://github.com/xiaomaolu/ni-input-method-releases/releases/tag/v0.3.30) · [公开校验和](https://github.com/xiaomaolu/ni-input-method-releases/releases/download/v0.3.30/SHA256SUMS.txt)

本版包含本地拼音纠错、混拼索引、候选排序、紧凑候选栏及「快捷设置…」。已知在一台 Mac 上，覆盖升级后已打开的 Codex 窗口显示 Ni 被选中，却无法上屏中文。此次源码归档保留发布时的行为。新装与跨应用验收未全部通过，发布负责人已接受风险。

## 核对已发布版本

| 项目 | 发布值 |
| --- | --- |
| CFBundleShortVersionString / CFBundleVersion | 0.3.30 / 81 |
| AIIMEBuildIdentifier | `0.3.30-b81-quick-submenus` |
| NiInputMethod-0.3.30.pkg SHA-256 | `166a6553c2eb459d71554635f8ad5ad5d3276997da98f3af6a71d164d2d3612c` |
| NiInputMethod-0.3.30.dmg SHA-256 | `24d7df4a80a1d1d7ce9dd1d2bf0da8796ff90706ea32e11bfcd6489f49fd1748` |
| appcast.xml SHA-256 | `736734ee48535e1cb2b6bd2b8ef924aaa162df50edbb6be1185a18dce3869b14` |

发布包先于本次源码合并生成，没有嵌入该合并提交的 Git SHA。核对使用线上 PKG、独立检出的源码、Xcode 27.2（27B52）和 Swift 6.4.2。AIIME、NiMenuBar 与 NiLocalModelHost 的 arm64 / x86_64 机器指令段均与包内程序逐字节一致；仅随 arm64 分发的 NiOpusRuntime 也一致。签名、公证票据、调试路径和链接 UUID 不在指令段比较范围内，重新签名不会复现原 PKG 的整个文件摘要。

可以用以下命令复核主程序。先将发布页的 PKG 放在当前目录，按上表验证 SHA-256，再展开到临时目录。命令不会安装输入法。

```sh
shasum -a 256 NiInputMethod-0.3.30.pkg
tmp=$(mktemp -d)
pkgutil --expand-full NiInputMethod-0.3.30.pkg "$tmp/package"
app="$tmp/package/AIIME-component.pkg/Payload/Library/Input Methods/AIIME.app"
diff -qr resources/rime "$app/Contents/Resources/RimeData"
for arch in arm64 x86_64; do
  triple="$arch-apple-macosx14.0"
  swift build --build-system native -c release --triple "$triple" --product AIIME || exit 1
  bin=$(swift build --build-system native -c release --triple "$triple" --show-bin-path)
  otool -arch "$arch" -X -s __TEXT __text "$app/Contents/MacOS/AIIME" > "$tmp/shipped"
  otool -arch "$arch" -X -s __TEXT __text "$bin/AIIME" > "$tmp/rebuilt"
  cmp "$tmp/shipped" "$tmp/rebuilt" || exit 1
done
```

发布时以 `AIIME_BUILD_IDENTIFIER=0.3.30-b81-quick-submenus` 覆盖源码 plist 的 `source` 占位值。词库、混拼索引、语法模型及其声明文件共 36 个，已核对文件名和内容。发布用的公证票据及签名安装包保存在下载仓库，学习记录、测试账户数据和签名密钥未纳入源码。
