# 静听 ASMR（iOS）

原生 SwiftUI ASMR 播放器，音源为 B站。iOS 17+，Swift 5.9+，Bundle ID `com.linwf2004.asmrplayer`（可在 `project.yml` 里改），显示名「静听 ASMR」。

## 功能

- 首页分类预设：助眠、耳语、雨声白噪音、敲击、口腔音、角色扮演、采耳、按摩、翻书、心跳，以及英文分类，点选即搜
- 搜索 B站视频（按播放量排序），列表分页加载更多，下拉刷新
- 纯音频播放：取 DASH 音频流（最高约 320kbps m4a），不加载视频画面，省流量
- 后台播放 + 锁屏 Now Playing + 远程控制（播放/暂停/上下首/拖动进度）
- 播放队列（当前列表即队列，自动下一首）、单曲循环/列表循环/不循环、随机播放
- 多P选集，播完一P自动进下一P
- 倍速 0.5x–2x
- 定时关闭 15/30/45/60/90 分钟，最后 30 秒音量淡出
- 收藏与播放历史（本地 JSON 持久化）
- 音质偏好：最高音质 / 省流（选低码率音频流）
- 迷你播放器条 + 全屏播放页，深色助眠风中文界面

## 构建

工程用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 生成，不提交 `.xcodeproj`。

### 云构建（推荐）

推到 GitHub 后：仓库 → **Actions** → **Build iOS IPA** → **Run workflow**。`macos-14` runner 会装 XcodeGen、生成工程、`xcodebuild` 编译（`CODE_SIGNING_ALLOWED=NO`），把 `.app` 打包成未签名 IPA 并上传为 artifact `AsmrPlayer-unsigned-ipa`。push 到 `main` 也会自动构建。

### 本地构建（有 Mac 时）

```bash
brew install xcodegen
xcodegen generate
open AsmrPlayer.xcodeproj
```

## 签名安装

产物是**未签名 IPA**，需要用自己的证书签名后安装，例如：

- **Gnoix**：导入 IPA 后用其签名/安装流程
- **爱思助手**：连接 iPhone 后安装 IPA（按其签名方式）
- **Sideloadly / AltStore**：用 Apple ID 签名安装（免费账号 7 天过期，需续签）

## B站接口说明

- 搜索与取流走 B站 Web 接口的 WBI 签名（`x/web-interface/nav` 取 key、固定置换表生成 mixin key、参数排序后 MD5 得 `w_rid`），分P走 `x/player/pagelist`，播放走 `x/player/wbi/playurl` 的 DASH 音频流，播放请求带 Referer/UA。
- 这是**非官方接口**，B站改版、风控或要求登录时可能失效；届时需要更新 `Services/BilibiliService.swift`。
- 音频流地址有有效期（通常数小时），播放失败时重新点一次即可刷新；主地址失败会自动尝试 backupUrl。
- 仅供个人学习自用，请尊重 UP主版权，不要分发抓取的音频。

## 已知限制

- 无登录：搜不到需要登录/会员/地区限制的内容，部分视频可能取不到流。
- 无下载/离线缓存：每次播放都在线取流。
- 无评论、弹幕、UP主主页；收藏/历史只存本机，不同步。
- App 图标为占位（空图标集），需要时往 `AsmrPlayer/Resources/Assets.xcassets/AppIcon.appiconset` 放 PNG 并在 `Contents.json` 里填 `filename`。
- ATS 未做任何例外放行：B站接口、图片、音频均为 HTTPS。

## 目录结构

```
project.yml                  XcodeGen 工程定义
.github/workflows/           云构建未签名 IPA
AsmrPlayer/
  App/                       入口
  Models/                    Track / BiliPage / 枚举
  Services/BilibiliService   WBI 签名、搜索、分P、取流
  Player/AudioPlayerManager  后台/锁屏/队列/定时关闭
  Store/LibraryStore         收藏/历史/音质偏好持久化
  Views/                     首页/搜索/播放/收藏历史/设置
  Resources/                 Assets.xcassets
  Info.plist                 后台音频模式等
```
