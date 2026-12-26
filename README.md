# Muse for Legacy iOS

[English](#english) · [中文](#中文)

## English

My iPhone 8 Plus tops out at iOS 16, and the official Muse app needs a newer system. So I made this: a small full-screen wrapper around [muse.ai](https://muse.ai) that runs on iOS 15 and 16. No browser bars — it just opens Muse like a normal app.

Personal project, not affiliated with Meta. Everything Muse does on the web works here; what a web wrapper can't do is iOS push notifications and Apple Health access.

### What it does

- Full-screen `WKWebView`, persistent login, swipe-back, popup handling for OAuth sign-in
- Native launch screen following light/dark mode; the home-screen icon switches to a dark variant in dark mode
- First launch shows a "please wait" note in Chinese, English, Japanese and Korean while the page loads for the first time
- Status bar and background follow the web app's theme
- Camera/microphone permissions passed through for voice input and photo uploads
- Non-http links open in the right app

### Getting the IPA

Pushes build an unsigned IPA with GitHub Actions and attach it to a release. Download `Muse-unsigned.ipa` from the [releases page](https://github.com/RimeMcfly/Muse-iOS-Legacy/releases), sign it with your own certificate (ESign, Feather, Sideloadly…), and install. Bundle ID is `com.custom.musewrapper` — change it in `project.yml` if your signing setup needs another one.

Want your own icon? Run the workflow manually and pass an image URL as `icon_url`.

### Building it yourself

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
python3 scripts/make_icon.py   # fetches the official icon, generates Assets.xcassets
xcodegen generate
open MuseWrapper.xcodeproj
```

The icon isn't in the repo: `scripts/make_icon.py` downloads the official Muse artwork from the App Store at build time and renders the light icon, dark icon and launch images from it, with a drawn fallback if the download fails.

### Layout

```
Sources/MuseApp.swift        # the whole app, one file
project.yml                  # XcodeGen project definition
scripts/make_icon.py         # build-time icon generation
.github/workflows/build.yml  # CI: builds and releases the unsigned IPA
```

### License

MIT. Muse and its icon belong to Meta; unofficial client for personal use on old devices.

---

## 中文

我的 iPhone 8 Plus 最高只能升到 iOS 16，官方 Muse 装不上。所以我做了这个：把 [muse.ai](https://muse.ai) 全屏套壳成 App，iOS 15、16 都能跑。没有浏览器上下那两条，打开就是 Muse，跟正常软件一样。

个人小项目，和 Meta 没关系。网页版能做的这里都能做；套壳做不到的是 iOS 后台推送和 Apple 健康数据。

### 功能

- 全屏 `WKWebView`，登录态持久保存，侧滑返回，OAuth 登录弹窗带手动关闭按钮
- 原生启动画面跟随深浅色，深色模式下桌面图标自动换深色版
- 第一次启动加载久，会显示中、英、日、韩四语“首次加载请稍等”
- 状态栏和背景色跟随网页主题
- 相机、麦克风权限透传，语音输入和拍照上传都能用
- 非 http 链接跳到对应 App 打开

### 怎么装

推送后 GitHub Actions 会编译无签名 IPA 并发到 Release。到 [Releases](https://github.com/RimeMcfly/Muse-iOS-Legacy/releases) 下载 `Muse-unsigned.ipa`，用自己的证书签名（ESign、全能签、Feather、Sideloadly 都行）后安装。Bundle ID 是 `com.custom.musewrapper`，需要的话在 `project.yml` 里改。

想用自己的头像当图标：手动触发 workflow，把图片直链填进 `icon_url`。

### 自己编译

需要 Xcode 和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)：

```sh
python3 scripts/make_icon.py   # 抓官方图标，生成 Assets.xcassets
xcodegen generate
open MuseWrapper.xcodeproj
```

图标不放在仓库里：`scripts/make_icon.py` 构建时从 App Store 下载官方图标，生成浅色、深色图标和启动页图片，下载失败有自绘图标兜底。

### 目录

```
Sources/MuseApp.swift        # 整个 App 就一个文件
project.yml                  # XcodeGen 工程定义
scripts/make_icon.py         # 构建时生成图标
.github/workflows/build.yml  # CI：编译并发布无签名 IPA
```

### 许可

MIT。Muse 及其图标归 Meta 所有；给旧设备个人使用的非官方客户端。
