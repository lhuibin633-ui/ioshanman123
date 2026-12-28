# 轻漫（QingMan）— 原生 iOS 无广告高清韩漫阅读器 + Gemini AI 找漫助手

**轻漫（QingMan）** 是一款专为 iPhone 打造的原生 iOS 韩漫条漫阅读器（SwiftUI + UIKit + WKWebView + ImageIO + PDFKit + SQLite3，支持 **iOS 16.0+**）。与「清阅」小说阅读器采用同款夸克风「内置无广告浏览器 + 智能网页提取」架构，并新增 **Gemini AI 联网找漫** 与 **高清条漫无缝滚屏阅读器**。

---

## 核心特性

### 1. 内置 Gemini AI 联网找漫（AI 找漫 Tab）
- **官方 Gemini API + Google 实时联网搜索（Grounding）**：
  - 在右上角「配置」中填入你的 Google AI Studio API Key（通过 iOS **Keychain** 安全本地存储），即可直接调用 `gemini-2.5-flash` / `gemini-2.5-pro` 并启用 Google 实时联网搜索。
  - 自动解析 Gemini 返回的 **网页来源卡片** 与正文链接，点击任意结果即可直接跳转内置无广告浏览器打开，无缝衔接到漫画图片提取。
  - 支持填写自定义接口地址（反代地址），方便不同网络环境稳定连接。
- **手机 Gemini App / 网页版快捷联动**：
  - 支持一键「内置浏览器打开 Gemini 网页版」或「唤起手机 Gemini App」；
  - 若在手机 Gemini App 中查到网页并复制链接，切回「轻漫」时顶部自动浮现 **「检测到剪贴板漫画网址 · 点此无广告打开」**，一秒直达看漫。

### 2. 无广告浏览器与智能高清图提取（发现 Tab）
- **广告与弹窗拦截**：内置 `WKContentRuleList`（`adblock_rules.json`），拦截常见广告联盟脚本、悬浮贴片与诱导跳转第三方 App 的非 HTTP(S) 协议。
- **智能高清漫画识别（`ComicDetectorBridge.js`）**：
  - 打开漫画话数页时自动扫描页面中的 `<img>`（优先 `data-original` / `data-src` / 最高清 `srcset` 原图）、`<picture>` 与已渲染 `<canvas>`；
  - 自动过滤 Logo、头像、表情、导航栏/评论区缩略图及横向广告条；
  - 识别到高清漫画图片后，底部弹出原生胶囊 **「进入纯净高清看漫模式（已识别 N 张原图）」**，支持 **「记住本站自动进入看漫模式」**，也支持点击底栏扫描图标手动触发深度懒加载扫描。
- **JS 动态渲染回退**：后台预加载下一话或抓取目录时，先同步 `WKWebView` Cookie 走高速 `URLSession`，若页面图片由 JS 动态加载，自动回退至离屏隐藏 `WKWebView` 触发懒加载并提取完整原图列表。

### 3. 原生高清无压缩条漫阅读器
- **原画清晰度 + 防 OOM 内存保护**：基于 `ImageIO` 原图解码（自动携带原网页 `Referer` 与 `Cookie` 防盗链头），支持双指自由缩放（1x–3x）与双击局部放大。
- **三种阅读模式**：
  - **条漫无缝模式（默认）**：`0pt` 无缝竖屏拼接（按真实原图宽高比动态排版不截断、不跳屏），支持 **60/120Hz `CADisplayLink` 自动滚屏** 与触底自动无缝衔接下一话。
  - **左右翻页 / 日漫右翻模式**：单页左右滑动与点击屏幕边缘翻页。
- **纯净护眼与自定义净化**：OLED 纯黑 / 暗夜深灰 / 明亮纯白画布、深夜低亮度柔和压暗遮罩（35%–100%）、画面左右留白、分镜间距、屏幕常亮，以及 **自定义屏蔽广告图片规则（关键词 / 正则）**。
- **目录抽屉 & 批量离线高清缓存**：支持正倒序切换、搜话、以及一键批量缓存本话 / 后续 10 话 / 30 话全部高清原图至本地，地铁与飞行模式无网畅读。

### 4. 本地书架 & 本地 PDF/图包导入
- 基于原生 `SQLite3`（WAL 模式）保存书架、封面、阅读进度、置顶、书签、浏览历史与站点自动进入规则。
- 书架左上角支持直接从 iPhone「文件 / iCloud」导入本地 **PDF 或高清图片合集**。

---

## 目录结构

```text
ios-manhwa-reader-app/
├── project.yml                         # XcodeGen 工程配置（iOS 16.0+ / Swift 5.9 / SwiftSoup）
├── .github/workflows/build-ipa.yml     # macOS CI 自动测试并输出 QingMan-unsigned.ipa
├── scripts/
│   └── generate-icon.swift             # 无头生成 1024×1024 无透明通道 AppIcon.png
├── QingMan/
│   ├── Info.plist                      # 显示名「轻漫」、ATS、googleapp scheme 查询
│   ├── App/                            # 入口与三 Tab 导航（书架 / AI 找漫 / 发现）
│   ├── Models/                         # 漫画章节、页图、书架、设置与 Gemini 模型选项
│   ├── Core/
│   │   ├── AI/                         # GeminiSearchService（Google Search Grounding）
│   │   ├── Network/                    # ComicPageFetcher、HiddenComicWebFetcher、ComicImageLoader
│   │   ├── Parser/                     # ComicExtractor、ComicTocExtractor
│   │   └── Storage/                    # DatabaseManager (SQLite3)、KeychainHelper、OfflineCacheService、LocalComicImporter
│   ├── Features/
│   │   ├── Bookshelf/                  # 书架封面网格、本地导入与缓存管理
│   │   ├── AISearch/                   # Gemini AI 找漫对话、网页来源卡片、剪贴板直达与配置页
│   │   ├── Browser/                    # 无广告单手浏览器、发现首页、书签历史与看漫识别胶囊
│   │   └── Reader/                     # 条漫无缝阅读器、单页翻页、HUD、目录抽屉、设置与离线缓存
│   └── Resources/
│       ├── WebScripts/ComicDetectorBridge.js
│       ├── Rules/adblock_rules.json
│       └── Assets.xcassets/
└── QingManTests/                       # 4 组完整 XCTest 单元测试
```

---

## Windows 无 Mac 自动打包 `.ipa` 并安装到 iPhone

### 第 1 步：推送到 GitHub 自动编译
1. 在 GitHub 新建仓库（例如 `qingman-ios`）。
2. 在 Windows PowerShell 中推送代码：

```powershell
cd C:\Users\25470\Documents\deepseek-harness\default-workspace\ios-manhwa-reader-app
git init
git add .
git commit -m "feat: initial QingMan native iOS manhwa reader"
git branch -M main
git remote add origin https://github.com/<你的用户名>/qingman-ios.git
git push -u origin main
```

3. 打开仓库顶部 **Actions → Build QingMan Unsigned IPA**，等待约 4–8 分钟编译测试完成，在页面底部 **Artifacts** 下载 **`QingMan-unsigned-ipa`** 解压得到 **`QingMan-unsigned.ipa`**。

### 第 2 步：安装到 iPhone
与清阅相同，可使用 **Sideloadly**、**AltStore**、**SideStore** 或 **TrollStore（兼容系统版本）** 将 `QingMan-unsigned.ipa` 签名安装到你的 iPhone；首次侧载安装后，记得在 iPhone「设置 → 通用 → VPN 与设备管理」信任证书，并在「设置 → 隐私与安全性 → 开发者模式」开启开发者模式。
