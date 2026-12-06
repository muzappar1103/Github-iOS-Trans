# GHTrans — iOS GitHub APP 汉化插件

> 在 GitHub 官方 iOS App 内一键英译中的越狱插件：悬浮液态球交互、整页就地覆盖、保持原布局与交互。基于 DeepSeek API，仅注入 `com.github.stormbreaker.prod`，不影响其他应用。

[![iOS](https://img.shields.io/badge/iOS-15.0--17.3.1-blue)](https://www.apple.com/ios/)
[![Jailbreak](https://img.shields.io/badge/jailbreak-RootHide-orange)](https://github.com/roothide)
[![GitHub App](https://img.shields.io/badge/GitHub%20App-1.287.0-green)](https://apps.apple.com/app/github/id1477376905)
[![License](https://img.shields.io/badge/license-MIT-lightgrey)](LICENSE)

---

## 测试环境

| 项 | 值 |
|---|---|
| 设备 | iPhone 15 Pro Max（iPhone16,2，arm64e） |
| iOS 版本 | **17.2 (21C62)** |
| 越狱方案 | **RootHide Bootstrap**（roothide，ElleKit 注入） |
| GitHub App 版本 | **1.287.0**（build 211687920） |
| 构建工具链 | roothide 版 Theos + iPhoneOS 16.5 SDK + ldid |
| 网络 | 可访问 DeepSeek API（默认 `https://api.deepseek.com`） |

> 其他 iOS 版本 / GitHub App 版本未实测，理论兼容 iOS 15.0–17.3.1 与 GitHub App 1.28x 系列，欢迎反馈。

---

## 功能

### 悬浮液态球

- **菠萝品牌图标**：48pt 圆形，白边 + 阴影，右缘默认位置
- **全屏拖动**：跟手拖动，松手自动吸附到最近一侧边缘
- **水滴液态形变**：拖动时沿运动方向拉伸（面积守恒），距边 < 84pt 预压，撞边瞬间压缩 + 弹簧回弹
- **自动折叠**：3 秒无操作缩到 30pt + 半透明，触摸时展开
- **位置记忆**：`NSUserDefaults` 持久化 x/y，重启 App 还原

### 翻译交互

- **单击球**：当前页未翻译 → 英译中并就地覆盖；已翻译 → 恢复英文原文（页面级切换）
- **长按球**：球以 morph 动画（变形 + 移位 + 变色）展开为底部 Sheet 设置面板
- **翻译中**：球周围 2 圈橙色波纹交错扩散
- **状态色**：未翻译白边 / 翻译中橙边 / 已翻译蓝边 / 已关闭灰边半透明

### 翻译能力

- **就地覆盖**：保留原字体、颜色、段落样式、行数、换行模式、`adjustsFontSizeToFitWidth`
- **富文本保护**：链接、附件、行内等宽代码用 `⟦L0⟧` 占位符送翻译，返回后重建 attributed string，保持链接可点击、代码不被翻译
- **忽略词保护**：用户配置的忽略词用 `⟦G0⟧` 占位符替换，返回后校验并还原；占位符缺失/重复时放弃该条，保留英文
- **英文启发式过滤**：URL、命令、路径、版本号、commit hash、`@handle`、等宽字体代码块自动跳过
- **增量翻译**：钩住 `UILabel/UITextView setText:`，滚动复用 / SwiftUI 重绘时命中内存译文即时替换，减少英文回闪
- **网页正文**：通过 `GHTWebTranslator` 处理 Release/README 的 WKWebView 内容

### 设置面板（底部 Sheet）

- **通用**：总开关、实时翻译开关
- **DeepSeek API**：Key（Keychain 存储）、接口地址、模型（v4-flash / chat 等）、超时、最大重试、测试连接
- **缓存**：开关、有效期（天）、条目数、清除
- **忽略规则**：忽略词（每行一条）、忽略页面（子串 / `*` glob / `/正则/`）
- **维护**：恢复英文原文、版本、上次错误

### 实时翻译

开启后：
- 无需先点翻译按钮，`active` 自动置 YES
- 任何页面（除 suppressed）出现英文**立刻翻**，延迟约 200ms
- 滚动加载新内容即时翻
- 你在某页主动恢复英文后，该页不再自动翻

---

## 工作原理

### 注入与过滤

- `GHTrans.plist` 仅声明 `com.github.stormbreaker.prod` 过滤器
- 运行时二次校验 `NSBundle.mainBundle.bundleIdentifier`，不匹配直接返回，不安装钩子、不创建窗口

### 钩子策略

使用 `method_setImplementation` 直接替换 IMP，**不依赖 libsubstrate 符号**：

```
UILabel.setText:              → 翻译内存命中即时替换 + 观察新文本
UILabel.setAttributedText:    → 同上
UITextView.setText:           → 同上
UITextView.setAttributedText: → 同上
```

所有翻译应用都在主线程；网络在 URLSession 回调线程，完成后切主线程。重入保护用 `_Thread_local` 深度计数（`GHTBeginApply` / `GHTEndApply`），避免钩子把中文再次送去翻译。

### 悬浮球窗层

独立 `UIWindow`（`UIWindowLevelNormal + 1`），rootViewController 空视图只装悬浮球。**关键**：重写 `hitTest:withEvent:`，命中透明背景时返回 `nil` 让事件穿透到下层 GitHub window；只有命中球（及其子视图）才接收事件。折叠态热区 ±12pt。

### 设置面板窗层

独立 `UIWindow`（`UIWindowLevelAlert + 5`），rootViewController 为设置 VC。底部 Sheet 布局（全宽贴底、82% 屏高、顶部圆角 24、grabber、下拉关闭手势）。

长按 morph 进入动画：
1. 长按时记录球在 window 坐标系的未形变 frame
2. 创建独立 morph view（纯色），从球 frame 开始
3. 0.5s spring 动画：morph view 变形/移位/变色到 sheet 最终 frame
4. 0.25s 起 sheet 内容并行淡入（不等 morph 结束）
5. morph 完成后移除 morph view，真实 sheet 接管

### 缓存与隐私

- **内存**：`NSCache` + 磁盘 JSON（应用沙盒 `Library/Caches/GHTrans/translations.json`，明文，仅含译文与时间戳）
- **策略**：默认上限 6000 条、TTL 30 天、LRU 淘汰；清除缓存立即生效
- **API Key**：Keychain（`kSecAttrAccessibleAfterFirstUnlock`），不写 NSUserDefaults、不写日志
- **网络**：ephemeral URLSession，不保存 Cookie、不使用 URL 缓存；接口默认强制 HTTPS（localhost / 127.0.0.1 例外）

---

## 安装

### 1. 编译

```bash
# 安装 roothide 版 Theos（已装可跳过）
git clone https://github.com/roothide/theos.git ~/theos-roothide
cd ~/theos-roothide && git submodule update --init --recursive

# 准备 SDK：把 iPhoneOS 16.5.sdk 放到 ~/theos-roothide/sdks/
# （可以从 Xcode 复制，或软链已有 theos 的 sdks）

export THEOS=~/theos-roothide
export PATH=$THEOS/bin:$PATH
cd GHTrans
make clean && make package FINALPACKAGE=1
```

产物：`packages/com.muzappar.ghtrans_1.1.0_iphoneos-arm64e.deb`（fat binary：arm64 + arm64e）

### 2. 安装到手机

用 Sileo / Zebra 安装 deb，或 SSH 后：

```bash
sudo dpkg -i com.muzappar.ghtrans_1.1.0_iphoneos-arm64e.deb
killall -9 GitHub
```

### 3. 启用注入

打开 **RootHide Manager**，在应用列表中找到 GitHub，启用其插件注入。完全退出 GitHub 后重新打开。

### 4. 配置 DeepSeek

1. 长按悬浮球 → 设置面板从球 morph 展开
2. 填入 DeepSeek API Key（在 <https://platform.deepseek.com> 申请）
3. 模型默认 `deepseek-v4-flash`，可改为 `deepseek-chat`
4. 返回页面，单击球翻译；再次单击恢复英文

---

## 目录结构

```
GHTrans/
├── Makefile                       # roothide / rootless 构建
├── control                        # 包信息（iphoneos-arm64，依赖 ellekit）
├── GHTrans.plist                  # 过滤器：仅 com.github.stormbreaker.prod
├── entitlements.plist             # 签名权限
├── Resources/
│   └── icon.png                   # 菠萝品牌图（256×256）
├── Sources/
│   ├── GHTRuntime.*               # runtime 钩子、Bundle 校验、重入保护
│   ├── GHTFloatBall.*             # 悬浮液态球（窗层、拖动、形变、波纹）
│   ├── GHTConfig.*                # 设置、默认值、持久化、忽略规则
│   ├── GHTKeychain.*              # Keychain
│   ├── GHTLanguage.*              # 英文启发式、哈希、占位符
│   ├── GHTRichText.*              # 链接/代码占位符保护与重建
│   ├── GHTCache.*                 # 内存 + 磁盘缓存
│   ├── GHTDeepSeekClient.*        # DeepSeek API 客户端
│   ├── GHTScanner.*               # 视图树扫描、页面签名
│   ├── GHTRegistry.*              # 原文快照与还原
│   ├── GHTTranslator.*            # 编排、增量翻译、实时翻译
│   ├── GHTHUD.*                   # 进度/提示
│   ├── GHTSettingsWindow.*        # 设置窗口管理 + morph 入口
│   ├── GHTSettingsViewController.*# 底部 Sheet 设置面板
│   ├── GHTTextListEditorViewController.*  # 忽略词/页面编辑器
│   ├── GHTDiagnostics.*           # Darwin notification 诊断通道
│   └── GHTWebTranslator.*         # WKWebView 网页正文翻译
└── docs/
    ├── PLAN.md                    # 项目计划
    ├── ACCEPTANCE.md              # 验收标准
    └── VERIFICATION.md            # 构建与静态验证记录
```

---

## 已知限制

- 仅处理 `UILabel` / `UITextView` 承载的文本。GitHub 少量纯 SwiftUI `Text` 若底层不是 UILabel，可能漏译；图片内文字、CATextLayer 不处理。
- 就地覆盖后中文长度变化可能改变多行行高；单行 label 保持 frame。
- 翻译质量依赖所选 DeepSeek 模型；UI 短文本建议 `deepseek-v4-flash`。
- 仅英译中，目标语言固定为简体中文。

---

## 致谢

- [roothide/theos](https://github.com/roothide/theos) — RootHide 构建工具链
- [RootHide Bootstrap](https://github.com/roothide) — 越狱方案
- [DeepSeek](https://platform.deepseek.com) — 翻译 API
- 悬浮液态交互灵感来自作者自己的 XHSPhotoSave 项目（小红书原图保存插件）

---

## License

MIT
