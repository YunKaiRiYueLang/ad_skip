# 广告跳过（Flutter + Android 无障碍服务）

一个可运行的示例项目：用 Flutter 写界面，用 Android 原生 `AccessibilityService` 监听窗口内容，
自动点击开屏广告里的“跳过”按钮。思路类似“李跳跳 / GKD”。

## 测试设备

- **测试机**：小米 14（型号 23127PN0CC / 代号 houji），HyperOS 3.0（OS3.0.306.0.WNCCNXM），Android 16（API 36），arm64-v8a
- **构建环境**：Flutter 3.47.7 · Dart 3.13.5 · AGP 9.1.0 · Gradle 9.3.1 · Kotlin 2.4.0 · JDK 21 ·
  compileSdk/targetSdk 36 · minSdk 24 · NDK 28.2.13676358
- **小米 / 红米（HyperOS / MIUI）使用要点**：
  - 应用信息 → 省电策略选“无限制”、开启“自启动”，最近任务里长按本应用加锁
  - **覆盖安装后**系统往往只是把无障碍开关留在列表里，服务并没有真正绑定：需要到 辅助功能 → 广告跳过服务
    把开关关掉再打开一次（App 状态卡片会区分“运行中”和“已开启，未连接”）

## 已测试应用

测试方式：用 `adb shell am force-stop <包名>` 强制停止后 `monkey` 冷启动，读取 `dumpsys activity` 的顶部 Activity 与
`adb logcat -s AdSkip` 日志，确认开屏广告出现后被自动点击跳过并进入主界面。测试机为上面的小米 14（HyperOS 3.0 / Android 16）。

| 应用 | 包名 | 版本 | 结果 | 测试记录 |
|---|---|---|---|---|
| 微博 | `com.sina.weibo` | 16.11.1 | ✅ 通过 | 2026-12-24 冷启动 5/5 轮跳过成功（覆盖右上角、右下角两种“跳过”按钮位置）；2026-12-28 修复后回归 2/2 轮通过 |
| 知乎 | `com.zhihu.android` | 11.15.0 | ✅ 通过 | 2026-12-28 修复后冷启动 3/3 轮跳过成功（知乎 LauncherActivity 的穿山甲开屏广告，跳过按钮 `com.zhihu.android:id/btn_skip`，文案“跳过5”） |

说明：

- 仅列出在测试机上实测通过的 App；其它带开屏广告的 App 大多也适用（服务按通用的“跳过”文案/资源 id 规则匹配），但未经实测不列入。
- 知乎早期版本曾无法跳过，原因是 `ACTION_CLICK` 假成功（详见下面“漏跳排查”第 5 条），已于 2026-12-28 修复。
- 新增测试通过的 App 时，按上表格式在 README 追加一行，并在 `.github/workflows/release.yml` 的 Release 说明里同步列出。

## 自动构建与下载（GitHub Actions / Releases）

每次推送到 `main` 分支（或在 Actions 页面手动触发 `Build Release APK`），`.github/workflows/release.yml` 会自动：

1. 安装 JDK 21 + Flutter 3.47.7，`flutter pub get`
2. 运行 `flutter analyze` 和 `flutter test`
3. 构建 release APK：`flutter build apk --release`
4. 创建 GitHub Release，把 APK 作为资产上传

**下载地址**：仓库的 [Releases](../../releases) 页面 → 最新一条 Release → 资产
`ad_skip-v1.0.0-build.<运行编号>.apk`（通用 APK，包含 arm64-v8a / armeabi-v7a / x86_64，使用 debug 签名，可直接侧载）。

- Release 标签格式：`v1.0.0-build.<run_number>`，`versionCode` 使用同一个运行编号，逐次递增
- CI 在 Ubuntu runner 上构建；仓库里的 `gradle-wrapper.properties` 为了国内网络用的是腾讯云镜像，
  workflow 里会临时换回 `services.gradle.org` 官方源
- `flutter build` 在缺少 `gradlew` / `gradle-wrapper.jar` 时会自动注入 Gradle Wrapper，所以这些文件没有提交
- 私有仓库的 Actions 会消耗账户的免费额度（每次构建约几分钟），在仓库 Settings → Billing 可查看

## 目录结构（与广告跳过相关的部分）

```
lib/main.dart                                             Flutter 界面（状态、开关、日志）
android/app/src/main/AndroidManifest.xml                  注册无障碍服务
android/app/src/main/res/xml/accessibility_service_config.xml   无障碍服务配置
android/app/src/main/res/values/strings.xml               服务名称与描述（会显示在系统设置里）
android/app/src/main/kotlin/com/example/ad_skip/
  AdSkipAccessibilityService.kt                           核心：监听事件 → 找“跳过” → 点击
  MainActivity.kt                                         MethodChannel / EventChannel 桥接
.github/workflows/release.yml                             CI：推送 main 自动构建 APK 并发布 Release
assets/icon/app_icon.svg                                  应用图标设计稿（矢量 SVG）
assets/icon/app_icon.png                                  应用图标母版（1024×1024，由 SVG 渲染）
tool/generate_icons.ps1                                   由母版生成各密度 mipmap 与自适应图标
```

## 应用图标

- **设计**：深靛蓝 → 紫 → 品红渐变背景，带柔和光晕、细环线与星芒点缀；中央是一位穿长裙、长发随风飘动的
  女性剪影（白色到淡紫渐变）。非性化、干净、有辨识度，符合无障碍工具类应用的调性。
- **自适应**：人物主体居中且约占画面高度 58%，位于 Android 8+ 自适应图标中央安全区内；同时提供传统图标与自适应图标。
- **文件**：
  - `assets/icon/app_icon.svg`：设计稿（可编辑）
  - `assets/icon/app_icon.png`：1024×1024 母版（Chrome 无头渲染 SVG 后裁切）
  - `res/mipmap-{m,h,xh,xxh,xxxh}dpi/ic_launcher.png`：传统图标 48 / 72 / 96 / 144 / 192 px
  - `res/mipmap-*dpi/ic_launcher_foreground.png`：自适应前景 108 / 162 / 216 / 324 / 432 px
  - `res/mipmap-anydpi-v26/ic_launcher.xml` + `res/values/colors.xml`：自适应图标描述与背景色（四角平均色 `#57298D`）
- **修改图标**：编辑 `assets/icon/app_icon.svg` 并重新导出 `app_icon.png`，然后运行：
  ```powershell
  powershell -ExecutionPolicy Bypass -File tool\generate_icons.ps1 -Source assets\icon\app_icon.png
  ```
  之后重新构建（CI 也会在推送后自动打包进 Release）。

## 运行

```bash
flutter pub get
flutter run                 # 连接真机后直接调试
flutter build apk --release # 生成安装包：build/app/outputs/flutter-apk/app-release.apk
```

构建产物：`build/app/outputs/flutter-apk/app-release.apk`（约 45.6 MB，release 构建、Dart AOT，使用 debug 签名，可直接侧载安装）。
安装到已开启 USB 调试的手机：`adb install -r build/app/outputs/flutter-apk/app-release.apk`，
或把 APK 发到手机手动安装；也可以直接下载 Releases 里的 CI 构建产物。

### 本机环境（已配置完成）

- Android SDK：`C:\Users\20178\AppData\Local\Android\Sdk`（platform-tools、platforms;android-36、build-tools;36.0.0、ndk;28.2.13676358）
- JDK：`D:\tools\jdk-21`（Microsoft OpenJDK 21）
- 已写入用户环境变量 `ANDROID_HOME`、`JAVA_HOME`，并在 PATH 中追加 JDK 的 `bin`、`platform-tools`、`cmdline-tools\latest\bin`
- 已执行 `flutter config --android-sdk` 与 `flutter config --jdk-dir`，Flutter 自身已能找到 SDK/JDK
- `android/gradle/wrapper/gradle-wrapper.properties` 的 `distributionUrl` 已换成腾讯云镜像
  （GitHub Releases 在国内下载 Gradle 9.3.1 会卡住；CI 里会自动换回官方源）
- 已经打开的 VS Code / 终端需要重启一次，才能读到新的环境变量

安装后首次使用：
1. 打开 App，点“去开启”，在系统无障碍列表里找到“广告跳过服务”并打开。
2. Android 13+ 侧载安装的 APK，如果开关置灰：应用信息 → 右上角菜单 → 允许受限设置，再回来开启。
3. 小米 / 红米：按上面“测试设备”一节的保活设置操作，并在覆盖安装后把开关关掉再打开一次。
4. 回到桌面，打开任意带开屏广告的 App 测试。

## 工作原理

1. `accessibility_service_config.xml` 声明监听 `typeWindowStateChanged | typeWindowContentChanged`，
   并开启 `canRetrieveWindowContent`（读节点树）和 `canPerformGestures`（模拟手势）。
2. `AdSkipAccessibilityService.onAccessibilityEvent` 收到窗口变化事件后，只遍历 `TYPE_APPLICATION`
   应用窗口（活动窗口 + 其他可见应用窗口，自动跳过状态栏/导航栏/通知栏），节点上限 1200、深度 30，
   同一包名 120ms 内最多扫描一次；自身包名、系统设置、各厂商桌面等都在忽略列表里，完全不扫描。
3. 节点 `text` / `contentDescription` 命中正则 `SKIP_LABEL_REGEX`（跳过 / 跳过广告 / 跳过 5 / 跳过广告 5s /
   跳过(3) / 5秒跳过 / Skip / Skip Ad / Skip 3s 等），或 `viewIdResourceName` 含 `skip` 等 token
   且对用户可见时：先尝试对节点或最近的可点击祖先 `performAction(ACTION_CLICK)`；
   不成功则在节点中心 `dispatchGesture` 模拟一次点击。
4. 点击成功后全局冷却 1.5 秒，通过 EventChannel 把“已跳过 X 的广告”推送给 Flutter 页面并计数。
5. 诊断日志（窗口切换、命中、未命中可疑节点）默认关闭；需要时在 App 最下方打开“记录诊断日志”。

## 常见扩展

- **识别更多广告**：在 `SKIP_LABEL_REGEX` 里加文案，或在 `isSkipViewId` 里加广告 SDK 的资源 id token。
- **按应用白名单**：在 `onAccessibilityEvent` 里判断 `pkg in allowedPackages`（存 SharedPreferences 或数据库）。
- **应用内广告 / 弹窗**：再加“关闭”“关闭广告”“我知道了”等规则，但误触风险显著上升，建议配合白名单和位置判断。
- **屏蔽广告 SDK 的网络请求**：那是另一条技术路线 —— 用 `VpnService` 建立本地 VPN，按域名/规则过滤 DNS 或连接
  （AdGuard、Blokada 的思路），与无障碍方案互补，但需要自己实现 VPN 授权、流量转发等，工作量大得多。
- **页面被系统销毁**：无障碍服务在原生侧独立运行，不依赖 Flutter 引擎存活；Flutter 页面再次打开时会重新拉取计数。

## 漏跳排查（诊断日志）

同一应用反复测试偶尔不成功，常见原因：

1. **不同广告素材的跳过按钮长得不一样**：文案可能是“跳过广告 5s”“跳过(3)”“跳过广告，5秒”，或倒计时期间显示“5秒后可跳过”，
   也可能是自定义 View / 图片按钮根本没有可访问文字。早期版本的正则只覆盖了“跳过 / 跳过广告 / 跳过 5 / 5秒跳过 / Skip”几种。
2. **跳过按钮在独立窗口里**：只读 `rootInActiveWindow` 可能拿到的是主界面窗口，拿不到广告窗口。
3. **按钮只有资源 id 含 `skip`（如 `tt_splash_skip_btn`）**，没有文字。
4. **节点太多**：主界面节点树很大时，600 个节点的上限可能没遍历到广告按钮。
5. **`ACTION_CLICK` 返回 true 但界面没反应**：Android 的 `View` 只要 `clickable=true`，`performAction(ACTION_CLICK)` 就返回 true，
   并不保证真的触发了跳过。典型例子：知乎开屏的 `btn_skip_hot_zone` 容器 id 含 `skip` 被先命中，往上找到全屏广告容器
   `launch_ad_layout` 点了一下 → 假成功，广告还在。现已改为：命中容器时先选内部带“跳过”文案的按钮子节点，
   并优先用 `dispatchGesture` 在按钮中心做真实触摸（对 `OnClickListener` / `OnTouchListener` 都生效），手势派发失败才回退 `ACTION_CLICK`。
6. **服务其实没在运行**：小米 HyperOS 覆盖安装或被系统清理后，设置里开关还在但服务没有绑定
   （App 状态卡片会显示“已开启，未连接”）。

现在的处理：
- 只扫描 `TYPE_APPLICATION` 应用窗口（活动窗口 + 其他应用窗口），不再把状态栏/导航栏节点带进来
- 忽略列表加入各厂商桌面与系统包（`com.miui.home`、`com.miui.securitycenter` 等），桌面和下拉状态栏时完全不扫描
- 正则支持更多文案；支持按资源 id（`skip` 等 token）匹配；节点上限 1200
- **诊断日志默认关闭**：关闭时不收集 hints、不写环形缓冲、不输出 logcat，减少日常 CPU/耗电；
  需要排查时在 App 最下方打开“记录诊断日志”开关再复现

如何定位仍未命中的情况：打开“记录诊断日志”后复现一次漏跳，回到 App 查看最下方 **诊断日志**（环形缓冲 150 条）：

- `窗口切换: com.sina.weibo / XxxActivity`：确认服务收到了微博的窗口事件
- `命中 [pkg] text='...' desc='...' id=... cls=...`：命中了哪个节点
- `ACTION_CLICK level=.. clicked=..` / `dispatchGesture (...) dispatched=..`：点击方式与结果
- `未命中 [pkg] 可疑节点(...)`：文案含“跳过/广告/关闭/skip/close”的短文本、id 含 `skip/splash/close` 的节点，
  以及**右上角区域**的小段文字（开屏跳过按钮通常在那里），包含 text、id、class、clickable、bounds

也可以用 `adb logcat -s AdSkip` 看同样的日志（TAG = `AdSkip`）。

## 注意事项

- 无障碍服务只能由用户在系统设置里手动开启，App 无法用代码打开；`disableSelf()` 只能关闭自己。
- 部分国产 ROM（包括 HyperOS / MIUI）会杀后台，需要在最近任务里锁定 App、关闭电池优化、允许自启动，否则服务可能被系统解绑。
- Google Play 对无障碍 API 的使用有严格审核（需说明用途、不能用于广告拦截等未声明用途），
  此类 App 通常通过官网/侧载分发；自用没有这个问题，但请勿用于读取他人输入、密码等隐私内容。
- 本示例只点击文案/id 匹配的“跳过”按钮，不读取输入框内容，不联网、不上传任何数据。
- Release 里的 APK 使用 Flutter 模板默认的 debug 签名，仅适合自用/侧载；要上架商店或长期分发请换成自己的 keystore。
