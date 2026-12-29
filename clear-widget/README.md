# 透明小组件 ClearWidget

中文 iOS 桌面小组件，未签名 IPA，自己签名安装。

## 功能
- 四种样式（长按小组件 → 编辑小组件切换）：日期倒计时（2026-12-31 丰顺温泉跨年）、照片、App 快捷方式、透明时钟
- 透明背景：真透明透出壁纸（ClearHack.m 私有接口，来自 lokilily/ios-clear-widget，MIT），不用截图；可关透明换渐变底
- 照片：主 App 里选图片做小组件背景
- 快捷方式：点图标跳抖音 / 微信 / 网易云 / Muse / QQ / 哔哩哔哩 / 支付宝 / 淘宝，三组组合可换

## 签名注意
- Bundle ID 占位 com.xiaoyu.clearwidget，扩展 com.xiaoyu.clearwidget.widget，签名时扩展 ID 必须是主 App ID 后加 .widget
- 照片不靠 App Group：主 App 把选图存入系统相册「透明小组件」相簿，小组件扩展用 PhotoKit 读最新一张，LCsign 剥 App Group 不受影响；第一次选图需允许「所有照片」权限（App Group 仅作兜底）
- 私有接口上架会被拒，只自签自用；系统更新后透明失效会退回白底，不崩

## 编译
GitHub Actions / Codemagic：XcodeGen 生成工程 → xcodebuild 未签名 → Payload 打包 IPA。
