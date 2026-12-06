# 构建与静态验证记录

> 日期：2026-12-06 ｜ 项目：GHTrans 1.0.0 ｜ 目标：roothide（`com.github.stormbreaker.prod`）

本文件只记录**实际执行过**的验证与结果；未执行的真机/联网项目单独列出，避免把静态验证误当成功能验收。

---

## 1. 构建环境

| 项 | 值 |
|---|---|
| 主机 | macOS（Darwin），Xcode 27.2（Build 27B52） |
| Theos（roothide） | `/Users/muzappar/theos-roothide`，commit `958fea4`（`roothide/theos` 浅克隆） |
| Theos（对照） | `/Users/muzappar/theos`，commit `8167f59` |
| SDK | iPhoneOS 16.5（roothide Theos 的 `sdks/` 软链接到本机 SDK） |
| 签名 | `codesign -s -`（本机无 `ldid`，使用 ad-hoc 签名） |
| 压缩 | gzip（本机无 `lzma`，dpkg/Sileo 均支持 gzip deb） |

---

## 2. 构建命令

```bash
cd GHTrans
make clean THEOS=/Users/muzappar/theos-roothide

make package \
  THEOS=/Users/muzappar/theos-roothide \
  SCHEME=roothide \
  TARGET_CODESIGN=codesign TARGET_CODESIGN_FLAGS="-s -" \
  THEOS_PLATFORM_DEB_COMPRESSION_TYPE=gzip \
  FINALPACKAGE=1
```

结果：**成功**。

- 15 个 `.m` 源文件全部编译通过（arm64 与 arm64e 各一遍）。
- 链接、合并、Strip、签名、打包均通过。
- 产物：`packages/com.muzappar.ghtrans_1.0.0_iphoneos-arm64e.deb`（165 KB）。
- SHA-256：`20c57d1dba7b5275eab1e9e1f2f9964472bfacc59d6cdee987a52a462dc02278`

---

## 3. 产物检查

| 检查项 | 命令 | 结果 |
|---|---|---|
| dylib 架构 | `lipo -info .theos/_/Library/MobileSubstrate/DynamicLibraries/GHTrans.dylib` | `arm64 arm64e` fat binary |
| 最低系统 | `otool -l ... \| grep -A3 LC_BUILD_VERSION` | `minos 15.0` |
| 签名 | `codesign -dv ...` | `flags=0x2(adhoc)`，包含嵌入式 CodeDirectory |
| 包架构 | `ar -p ... control.tar.gz \| tar -xzO ./control` | `Architecture: iphoneos-arm64e` |
| 安装布局 | `ar -p ... data.tar.gz \| tar -tz` | `Library/MobileSubstrate/DynamicLibraries/GHTrans.dylib` + `GHTrans.plist`（roothide 包管理器映射到 jbroot） |
| 过滤器 | 解析 deb 内 `GHTrans.plist` | 仅 `com.github.stormbreaker.prod`，无其他 Bundle |
| 控制信息 | `control` | 版本 1.0.0；依赖 `firmware (>= 15.0), mobilesubstrate (>= 0.9.5000) | ellekit` |
| plist 语法 | `plutil -lint GHTrans.plist` | OK |

---

## 4. 静态分析

对全部 15 个 `.m` 文件运行 Clang Static Analyzer（iOS SDK，arm64，`-fobjc-arc`）：

```bash
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun clang --analyze -fobjc-arc -fblocks -isysroot "$SDK" \
  -target arm64-apple-ios15.0 -ISources Sources/GHT*.m
```

结果：**0 条诊断**（无内存泄漏、空指针解引用、未初始化使用等报告）。

此外，`make` 编译阶段在 `-Werror` 下通过，无警告阻断。

---

## 5. 真机验证（2026-12-06，iPhone 15 Pro Max / iOS 17.2 / roothide）

设备通过 USB usbmux SSH（微信资源项目通道）自动化操作，`devicectl` 截屏取证。

### 5.1 已通过

| 项目 | 结果 |
|---|---|
| 安装 | 设备侧 `ldid -S entitlements` 签名 + `dpkg -i`，dylib/plist 落位 `/usr/lib/TweakInject/`，`lsof` 确认注入 GitHub 进程 |
| 启动稳定性 | 多轮冷启/杀进程，`/var/mobile/Library/Logs/DiagnosticReports/` 无 GitHub 崩溃报告 |
| 图标 | 分享按钮右侧出现翻译图标，四态（默认/橙色翻译中/蓝色已翻译/灰色关闭）正常 |
| 单击翻译（真实 DeepSeek API，mock 关闭） | Release 正文 DOM 级翻译成功：标题「改进/文档/安装」、段落、表格中文覆盖；代码块、URL、下载文件名、仓库/用户名保持原样；布局完好 |
| README 页翻译 | codex-pacer 仓库 README 整页翻译成功 |
| 单击恢复 | 恢复英文、布局还原 |
| 长按设置 | 悬浮设置面板正常，设置项完整 |
| 用户确认 | 「就地翻译功能没问题了」 |

### 5.2 真机验证中发现并修复的缺陷

1. **HUD 约束崩溃**：进度 HUD 在 `addSubview` 前激活相对宿主约束，触发 `NSGenericException`（无公共祖先）。修复：先添加视图再激活约束。
2. **Release 正文漏译**：正文由 `GitHubMarkdown.MarkdownWebView`（WKWebView，`github.localhost`）承载，原生 `UILabel/UITextView` 扫描不可见。新增 `GHTWebTranslator`：DOM TreeWalker 采集文本节点 → DeepSeek 批量翻译 → 文本节点回填；跳过 `CODE/PRE/KBD`、URL、版本号、文件名、域名样文本与仓库/用户名。
3. **点击时机**：正文 WebView 异步加载，点击瞬间采集为空。修复：采集为空时延迟 1.2s 重试（最多 2 次）。
4. **恢复残留**：采集 JS 每轮重置 `__ghtNodes/__ghtOriginal`，早期译文节点丢失还原注册，恢复后部分内容残留中文。修复：注册表改为累积（`__ghtSeq` 递增），恢复覆盖全部历史节点。
5. **失败态锁死**：API 失败时页面已标记"已翻译"，下次点击变成无效恢复。修复：正文翻译失败（0 段）时移除标记，下次点击重试。
6. **缓存污染**：缓存键未含 mock 标志，演示模式产生的 `【译】`条目污染真实翻译。修复：缓存键加入 mockMode；并清除了设备上的污染缓存。

### 5.3 诊断方法（仅测试构建）

测试构建（`-DGHT_DIAGNOSTICS=1`）注册 Darwin 通知：`toggle/settings/dismiss/dump/webcheck`，输出状态日志与视图树 dump 到应用沙盒 `tmp/ghtrans-diag.log`、`ghtrans-dump.txt`。正式构建（`-DGHT_DIAGNOSTICS` 未定义）经 `strings` 检查确认**零诊断残留**。

---

## 6. 未执行的验证（不冒充通过）

1. 长 PID 稳定性（>1 天常驻）与内存增量、Instruments 采样。
2. 401/402/429/超时等错误码的完整矩阵（仅验证了成功路径与失败重试标记）。
3. 非 GitHub 应用的作用域隔离实测。
4. 应用升级后的导航栏层级兼容性。
5. 非英文长文本的语言识别效果。

对应验收项见 `docs/ACCEPTANCE.md`；上述项目通过前，不应判定 1.0.0 完全验收。

---

## 7. 最终产物

- `packages/com.muzappar.ghtrans_1.0.0_iphoneos-arm64e.deb`（179 KB）
- SHA-256：`77eee9f0207b9a2bac5d2c5cd1eaf8133a5389cc25257418136edc4519357a7a`
- 设备侧签名：`ldid -S entitlements.plist`（含 Keychain/网络 entitlements），已在真机验证注入生效。

## 7.1 与标准 roothide 构建的差异

| 项 | 标准 | 本机 |
|---|---|---|
| 签名 | roothide Theos 通常使用 `ldid -S` | 本机构建不签名，上传后由设备 `/usr/bin/ldid` 签名（与 roothide 环境完全一致） |
| 压缩 | Theos 默认 lzma | gzip；dpkg/Sileo 兼容，包体略大 |
