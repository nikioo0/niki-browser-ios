# 纯净浏览器 CleanBrowser

一个极简 iOS 浏览器：无广告、无推送、不收集任何数据。SwiftUI + WKWebView。

## 功能
- 地址栏（输入网址或关键词搜索，默认 DuckDuckGo）
- 前进 / 后退 / 刷新 / 停止，左右滑手势返回
- 广告与追踪域名拦截（WKContentRuleList + 导航层拦截，可开关）
- 无痕模式（非持久化数据存储，关掉即清）
- 桌面版 / 手机版 UA 切换
- 一键清除缓存、Cookie 和网站数据
- 书签收藏（本地存储）
- target=_blank 链接当前页打开

## 限制
- iOS 所有浏览器都是 WebKit 内核，本 App 与 Safari 内核相同，区别在外壳与功能
- 装不了 Chrome 插件
- 视频后台播放受系统限制

## 编译
GitHub Actions macOS runner 自动编译未签名 IPA：
XcodeGen 生成工程 → xcodebuild（CODE_SIGNING_ALLOWED=NO）→ Payload 打包成 IPA → 发布到 Releases。

## 签名安装
1. 下载 Release 里的 CleanBrowser.ipa
2. LCsign 导入 IPA
3. Bundle ID 改成自己证书 App ID 的后段（注意：与已装工具同 Bundle ID 会覆盖对方）
4. Entitlements 留空，不要导入任何文件
5. 签名安装
