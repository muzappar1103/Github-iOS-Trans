# GHTrans 项目计划

> 面向 GitHub iOS（`com.github.stormbreaker.prod`）的越狱翻译插件
> 版本：1.0.0 ｜ 目标系统：iOS 15.0–17.3.1（roothide / RootHide Bootstrap + ElleKit）｜ 编写日期：2026-12-06
>
> **作用域：仅注入 `com.github.stormbreaker.prod`，不是全局插件。**

---

## 1. 项目摘要

在 GitHub iOS 应用导航栏「分享」按钮右侧注入一个翻译图标：

- **单击**：当前页未翻译 → 扫描英文文本，调用 DeepSeek 批量翻译为简体中文并**就地覆盖**；当前页已翻译 → 恢复英文原文。页面级切换，不影响其他已翻译页面。
- **长按**：打开插件自有的悬浮设置面板，可配置总开关、忽略词/页面、字号与覆盖样式、DeepSeek Key/模型/地址/超时/重试、缓存等。

**语言范围：仅英译中。** 目标语言固定 `zh-Hans`，不提供其他目标语言；长文本用 NaturalLanguage 判断是否以英文为主，短标签按英文启发式处理。图标在未翻译/翻译中/已翻译/已关闭四种状态下有明确视觉与触觉反馈。

**翻译范围固定整页，不提供范围参数。** 参考 Chrome「GitHub 中文化插件」（maboloshi/github-chinese）的 DOM 遍历边界：原生视图树 + `WKWebView` DOM 全量遍历，跳过 `code/pre/script/style`、输入框、URL/域名、版本号、文件名、仓库名与用户名。扩展用词库只翻 UI；本插件用机器翻译覆盖正文，因此正文也会翻译。
- **持续生效**：翻译会话开启后，列表滚动复用、SwiftUI 重绘产生的新英文文本会命中本地缓存并即时替换，避免「英文回闪」。

交付物为可构建的 Theos **roothide** 插件工程、部署文档、验收标准与测试记录模板。插件仅在 GitHub 进程内安装钩子，其他应用完全不受影响。

---

## 2. 范围

### 2.1 范围内

| 编号 | 能力 | 说明 |
|---|---|---|
| S1 | 导航栏图标注入 | `UINavigationBar` 布局钩子 + `_UIButtonBarStackView` 尾部追加 40×40 按钮 |
| S2 | 文本采集 | `UILabel` / `NSAttributedString`，可见性、范围、忽略规则、代码/链接识别 |
| S3 | 机器翻译 | DeepSeek API，分片、并发控制、超时、重试、错误分类、部分成功 |
| S4 | 就地覆盖 | 保留 attributed string 样式；链接/行内代码以占位符保护后重建 |
| S6 | 缓存 | 内存 NSCache + 磁盘 JSON（TTL + LRU + 原子写） |
| S7 | 设置 | 悬浮面板、NSUserDefaults 持久化、Keychain 保存 API Key |
| S8 | 图标交互 | 单击翻译/恢复（中/英切换）、长按设置、四态图标、触觉与按压反馈、自动翻译新页面（可选） |
| S9 | 还原 | 一键恢复英文原文，原文快照 100% 可回溯 |

### 2.2 范围外（明确不做）

- 非 GitHub 应用、Android、GitHub Web；
- 图片文字 OCR、语音翻译、PDF；
- 账号体系、云端同步、翻译记忆共享；
- App Store 审核版本（非越狱分发）；
- 整页 Markdown 结构重排、图文混排重绘。

---

## 3. 约束与前提

1. **越狱环境**：RootHide Bootstrap（roothide，底层 ElleKit 注入）。设备为 arm64e、iOS 17.2；以 RootHide 官方支持范围为准，并在 RootHide Manager 中仅对 GitHub 开启插件注入。
2. **作用域**：过滤器 plist 仅声明 `com.github.stormbreaker.prod`；运行时再校验 `NSBundle.mainBundle.bundleIdentifier`，不匹配则直接返回，不安装任何钩子、不创建任何窗口。
3. **应用版本**：以 2026-11 之后的 GitHub iOS 1.28x 为基线；应用升级可能改变导航栏私有视图层级，需保留降级路径。
4. **私有 API**：仅使用类名字符串匹配 `_UINavigationBarContentView` / `_UIButtonBarStackView`，不链接私有框架；类名缺失时回退到导航栏右上角约束。
5. **API**：DeepSeek 兼容 `POST /chat/completions`；默认 `https://api.deepseek.com`，默认模型 `deepseek-v4-flash`（可改为 `deepseek-chat` 等）。
6. **roothide 路径**：插件不读写越狱根目录文件，缓存与设置均使用 GitHub 应用沙盒内的 `NSCachesDirectory` / `NSUserDefaults` / Keychain，因此无需 `jbroot()` 路径转换，可直接使用 `THEOS_PACKAGE_SCHEME=roothide` 打包。
7. **隐私**：插件不采集用户数据；仅把待翻译文本发送到用户自行配置的接口；Key 存 Keychain，日志不输出 Key 与原文全文。
8. **网络**：默认仅允许 HTTPS（`localhost`/`127.0.0.1` 例外，便于本地联调）。

---

## 4. 参考实现与借鉴点

| 项目 | 借鉴内容 | 使用方式 |
|---|---|---|
| `FLEXTool/FLEX` | 运行时视图树递归遍历、窗口过滤、层级调试（截图即 FLEX） | 思路借鉴，未复制代码 |
| `roothide/theos` | roothide 方案的编译、`THEOS_PACKAGE_SCHEME=roothide` 打包、过滤器 plist | 构建基础设施 |
| `roothide/Bootstrap`、`evelyneee/ellekit` | roothide 注入与 tweak 加载机制（含 RootHide Manager 按应用启用） | 运行环境 |
| `roothide/libroothide` | `jbroot()` 等路径 API 参考；本项目不访问越狱根目录，因此无需调用 | 仅供排障 |
| `nst/iOS-Runtime-Headers` | `_UINavigationBarContentView`、`_UIButtonBarStackView` 等私有类参考 | 仅类名与层级假设 |

> 说明：未直接复用第三方翻译插件的源码。文本替换、悬浮面板、缓存与 API 客户端均为自实现，避免许可证污染和版本耦合。

---

## 5. 架构

```
┌──────────────────────────── GitHub 进程（tweak 注入） ────────────────────────────┐
│                                                                                  │
│  UINavigationBar.layoutSubviews ──► GHTBarInjector ──► 40×40 按钮（tap / long-press）
│                                            │ tap                     │ long-press
│                                            ▼                         ▼
│                                   GHTTranslator              GHTSettingsWindow
│                                    │        │                  └─ 设置表 / 编辑器
│              ┌─────────────────────┘        └──────────────┐
│              ▼                                              ▼
│        GHTScanner                                     GHTCache（内存 + 磁盘）
│        ├─ 窗口/可见性/范围过滤                          ▲
│        ├─ 英文启发式（代码/URL/版本号/等宽字体）          │
│        └─ GHTRichText（链接/行内代码占位符）              │
│              │                                           │
│              ▼                                           │
│        GHTDeepSeekClient ── HTTPS ──► api.deepseek.com ──┘
│        （分片 / 重试 / 错误映射 / 部分成功）
│              │
│              ▼
│        GHTRegistry（原文快照 / 译文应用 / 还原）
│              │
│              ▼
│        UILabel.attributedText 就地替换
│              ▲
│              │ 滚动复用 / SwiftUI 重绘
│        UILabel.setAttributedText: 钩子 ── 命中内存译文即时替换（防回闪）
│                                                                                  │
└──────────────────────────────────────────────────────────────────────────────────┘
```

### 5.1 模块职责

| 模块 | 职责 |
|---|---|
| `GHTRuntime` | 安装 Objective-C 方法钩子、全局「正在应用译文」重入标志、生命周期通知 |
| `GHTConfig` | 设置模型、默认值、持久化、忽略规则匹配、颜色解析 |
| `GHTKeychain` | API Key 的 Keychain 读写 |
| `GHTLanguage` | 英文可译判定、CJK 检测、等宽字体识别、SHA-256、缓存键、忽略词占位符保护/还原 |
| `GHTRichText` | 将 attributed string 中的链接、附件、行内代码替换为 `⟦L0⟧` 占位符，并在译文返回后重建 |
| `GHTCache` | 两级缓存、TTL、LRU、原子落盘、命中统计 |
| `GHTDeepSeekClient` | 请求构造、分片、重试退避、JSON 解析、错误映射、mock 模式 |
| `GHTScanner` | 视图树遍历、范围过滤、文本节点构建、页面签名 |
| `GHTTranslator` | 编排：扫描 → 缓存命中 → 批量翻译 → 应用 → 会话内增量翻译 → 还原 |
| `GHTRegistry` | 弱引用登记 UILabel 与原文快照，支持还原 |
| `GHTBarInjector` | 导航栏按钮注入、单击翻译/恢复切换、长按设置、四态外观、触觉与按压反馈 |
| `GHTHUD` | 进度与结果提示（不拦截触摸） |
| `GHTSettingsWindow` / `GHTSettingsViewController` | 独立 UIWindow 悬浮设置面板与编辑页 |
| `GHTTextListEditor` | 忽略词/页面多行编辑 |

### 5.2 一次翻译的数据流

1. 用户单击图标 → `toggleCurrentPageTranslation`：当前页已翻译则 `restoreCurrentPage`，否则 `translateCurrentPage`。
2. 校验开关、API Key、忽略页面；扫描当前窗口，得到 `GHTTextItem` 列表（含原文快照、API 文本、富文本计划）。
3. 逐项查内存/磁盘缓存：命中立即应用；未命中进入待翻译队列（按 API 文本去重）。
4. `GHTDeepSeekClient` 按 20 条 / 2600 字符分片，串行请求；每片返回后写缓存并应用。
5. `GHTRegistry` 记录原文；就地覆盖时保留字体/颜色/段落样式，译文按 `fontScale` 缩放。
6. 会话保持 `active`；后续 `UILabel` 赋值命中内存译文时直接替换，未命中则 450ms 防抖后增量翻译。
7. 设置中关闭开关或点「恢复英文原文」→ 按快照还原，清理覆盖层。

---

## 6. 关键设计决策

| # | 决策 | 备选 | 选择与理由 | 代价 |
|---|---|---|---|---|
| D1 | 图标注入点 | 修改 `navigationItem` / 遍历 `_UIButtonBarStackView` | 选后者：SwiftUI `.toolbar` 生成的 bar button 不一定经过公开 setter；直接操作栈视图在截图对应版本更可靠，且能精确置于分享按钮右侧 | 依赖私有类名，需类名缺失回退 |
| D2 | 覆盖方式 | 弹窗译文 / 就地替换 / 浮层 | 默认就地替换：布局、滚动、点击最稳定，符合「直接覆盖原英文」；另提供浮层与双语模式 | 中文长度变化可能改变行高，需字号约束 |
| D3 | 文本源 | 仅 `UILabel` / 加入 `UITextView` / OCR | v1 以 `UILabel` + attributed 为主；GitHub Release 页正文、标题、按钮均由 UILabel 承载（FLEX 截图可证） | SwiftUI 纯 Text 若底层非 UILabel 会漏译，需后续扩展 |
| D4 | 链接与代码 | 跳过 / 直接替换 / 占位符保护 | 占位符保护：`⟦L0⟧` 保留链接、附件、等宽代码片段，译文返回后重建，避免链接错位与代码被译 | 模型不遵守占位符时该条放弃翻译（保留英文），不产生错误内容 |
| D5 | 缓存键 | 原文 / 原文+模型+忽略词 | 后者：模型或忽略词变化会导致不同结果，避免脏命中 | 键更长，需哈希 |
| D6 | 请求策略 | 并发 / 串行 | 串行分片：DeepSeek 限流下更稳，进度可控，失败影响面小 | 大页面耗时略高，由缓存摊薄 |
| D7 | Key 存储 | NSUserDefaults / Keychain | Keychain（AfterFirstUnlock）；不写日志、不写 plist | 重装/换机需重新填写 |
| D8 | 设置承载 | App 内 push / 独立 UIWindow | 独立 UIWindow（Alert+5）：不受 GitHub 自身 modal 栈影响，任意页面可呼出，符合「悬浮设置页」 | 需自行处理键盘与旋转 |
| D9 | 钩子实现 | Logos/Substrate / 纯 runtime swizzle | 纯 runtime：`method_setImplementation` + 保存原 IMP，不依赖 libsubstrate 符号，roothide 下更易构建与审计 | 需手动管理重入与递归 |
| D10 | 打包方案 | rootless / roothide | roothide：插件不访问越狱根目录，使用应用沙盒路径；`THEOS_PACKAGE_SCHEME=roothide` 即可，无需 `jbroot()` | 需 roothide 版 Theos |
| D11 | 单击语义 | 只翻译 / 翻译+恢复 | 页面级切换：未翻译 → 翻译；已翻译 → 仅恢复当前页，其他页保持中文；按页面签名记录状态，避免导航后误恢复 | 需为每个文本记录 pageSignature |
| D12 | 语言范围 | 多目标语言 / 仅英译中 | 仅英译中，目标固定 `zh-Hans`；长文本用 NaturalLanguage 判断英文为主，短标签走英文启发式 | 非英文拉丁文本可能漏译 |
| D13 | 翻译范围 | 可见/整页/导航栏可调 / 固定整页 | 固定整页：原生视图树 + WKWebView DOM；参考 github-chinese 的遍历边界，跳过代码/输入/URL/仓库名/用户名；不暴露范围参数 | 全页扫描略慢，已由缓存与可见性启发式控制 |

---

## 7. 里程碑

| 阶段 | 内容 | 交付物 | 预估 |
|---|---|---|---|
| M0 环境与骨架 | roothide Theos 工程、过滤器 plist、注入验证、导航栏按钮占位 | 可安装的空壳 tweak | 0.5 人日 |
| M1 文本管线 | 扫描、启发式、富文本占位符、缓存、API 客户端、就地替换与还原 | 可翻译 Release 页 | 1.5 人日 |
| M2 交互与设置 | 图标单击/长按、悬浮面板、字段/滑块/开关、Keychain、忽略词/页面编辑 | 设置闭环 | 1.5 人日 |
| M3 稳健性 | 分片重试、错误分类、滚动防回闪、链接保护、性能与内存 | 可验收构建 | 1.0 人日 |
| M4 验收与文档 | 真机用例、性能采样、兼容性记录、README/验收报告 | 1.0.0 交付包 | 0.5 人日 |

合计约 **5 人日**（单人）；不含越狱环境准备与 GitHub 账号数据准备。

---

## 8. 风险登记册

| 风险 | 概率 | 影响 | 缓解措施 |
|---|---|---|---|
| 越狱环境差异（RootHide 版本 / 未启用 GitHub） | 中 | 高 | 文档明确需在 RootHide Manager 中启用 GitHub；启动日志记录 bundle 与注入状态；不支持时给出提示 |
| GitHub 升级导致导航栏层级变化 | 高 | 中 | 类名模糊匹配 + 内容视图/导航栏两级回退；启动日志记录实际层级；验收含升级冒烟 |
| SwiftUI 文本底层非 UILabel | 中 | 高 | 覆盖率按 UILabel 统计并在文档声明；后续版本可扩展 `_UITextLayoutView` / accessibility 层 |
| 中文变长破坏布局 | 中 | 中 | 保留 `numberOfLines`、`lineBreakMode`、`adjustsFontSizeToFitWidth`；字号缩放上限 1.4；默认 1.0 |
| API 限流 / 超时 / 余额不足 | 中 | 中 | 分片串行、指数退避、缓存、部分成功提示、明确错误文案 |
| 链接/代码被误译 | 中 | 高 | 占位符保护 + 返回校验；校验失败保留英文 |
| Key 泄漏 | 低 | 高 | Keychain、HTTPS 强制、日志脱敏、不落盘明文 |
| 越狱环境差异（rootful/rootless/roothide） | 中 | 中 | 默认 roothide；Makefile 提供 `SCHEME=rootless` 兼容构建；不使用 `jbroot()` 路径，天然适配 roothide |
| 翻译触发频率过高导致卡顿 | 低 | 中 | 扫描仅在主线程做轻量遍历；请求异步；应用译文时关闭隐式动画 |

---

## 9. 测试策略

| 层级 | 内容 | 工具 |
|---|---|---|
| 单元 | 英文启发式、占位符保护/还原、缓存键、JSON 解析、错误映射 | XCTest / 独立命令行（可选） |
| 真机 | Release 页、仓库首页、Issue、PR、代码页、设置面板；另验证非 GitHub 应用无任何变化 | iPhone + RootHide |
| 性能 | 翻译 50 条文本时主线程帧耗时、内存增量、滚动帧率 | Instruments（Time Profiler / Allocations / Core Animation） |
| 回归 | GitHub 升级后图标存在、翻译可用、设置可开 | 冒烟清单（见验收文档） |

---

## 10. 构建与安装（摘要）

### 10.1 roothide（目标方案）

```bash
# 1) 安装 roothide 版 Theos（已安装可跳过）
bash -c "$(curl -fsSL https://raw.githubusercontent.com/roothide/theos/master/bin/install-theos)"

export THEOS=~/theos
cd GHTrans
make clean && make package FINALPACKAGE=1
# 产物：packages/com.muzappar.ghtrans_1.0.0_iphoneos-arm64.deb
```

- Makefile 默认 `THEOS_PACKAGE_SCHEME=roothide`，使用 roothide 版 Theos 构建。
- 安装：Sileo/Zebra 安装 deb；随后在 **RootHide Manager** 中仅对 GitHub 启用注入。
- 生效：完全退出并重新打开 GitHub（或 `killall -9 GitHub`）。

### 10.2 本机语法/链接验证（无 roothide Theos 时）

```bash
make clean && make SCHEME=rootless \
  TARGET_CODESIGN=codesign TARGET_CODESIGN_FLAGS="-s -" \
  THEOS_PLATFORM_DEB_COMPRESSION_TYPE=gzip
```

该产物仅用于验证代码可编译、可链接、布局正确，**不可**直接用于 roothide 设备分发。

依赖：Theos（roothide 版）、iPhoneOS SDK（≥15.0）、`ldid`（roothide Theos 通常自带；缺失时可用 `codesign` 完成本机验证）。

---

## 11. 版本与维护

- 版本号遵循 SemVer；`control` 中 `Version` 与设置页展示一致。
- 兼容矩阵记录：GitHub 版本 / iOS 版本 / 越狱工具 / 结果。
- 诊断开关：设置页展示「上次错误」，日志仅在 DEBUG 构建输出，且对文本做截断与哈希。

---

## 12. 交付物清单

1. `GHTrans/` 完整源码（Theos roothide）。
2. `docs/PLAN.md`（本文件）。
3. `docs/ACCEPTANCE.md`（验收标准与用例）。
4. `README.md`（构建、安装、使用、排障）。
5. `docs/VERIFICATION.md`（构建与静态验证记录）。
6. `packages/*.deb`（构建产物；roothide 包需用 roothide 版 Theos 生成）。
