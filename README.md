# 广告跳过（Flutter + Android 无障碍服务）

一个可运行的示例项目：用 Flutter 写界面，用 Android 原生 `AccessibilityService` 监听窗口内容，
自动点击开屏广告里的“跳过”按钮。思路类似“李跳跳 / GKD”。

## 目录结构（与广告跳过相关的部分）

```
lib/main.dart                                             Flutter 界面（状态、开关、日志）
android/app/src/main/AndroidManifest.xml                  注册无障碍服务
android/app/src/main/res/xml/accessibility_service_config.xml   无障碍服务配置
android/app/src/main/res/values/strings.xml               服务名称与描述（会显示在系统设置里）
android/app/src/main/kotlin/com/example/ad_skip/
  AdSkipAccessibilityService.kt                           核心：监听事件 → 找“跳过” → 点击
  MainActivity.kt                                         MethodChannel / EventChannel 桥接
```

## 运行

```bash
flutter pub get
flutter run                # 连接真机后直接调试
flutter build apk --debug  # 生成安装包：build/app/outputs/flutter-apk/app-debug.apk
```

构建产物：`build/app/outputs/flutter-apk/app-release.apk`（约 43 MB，使用 debug 签名，可直接侧载安装）。
安装到已开启 USB 调试的手机：`adb install -r build/app/outputs/flutter-apk/app-release.apk`，
或把 APK 发到手机手动安装。

### 本机环境（已配置完成）

- Android SDK：`C:\Users\20178\AppData\Local\Android\Sdk`（platform-tools、platforms;android-36、build-tools;36.0.0、ndk;28.2.13676358）
- JDK：`D:\tools\jdk-21`（Microsoft OpenJDK 21）
- 已写入用户环境变量 `ANDROID_HOME`、`JAVA_HOME`，并在 PATH 中追加 JDK 的 `bin`、`platform-tools`、`cmdline-tools\latest\bin`
- 已执行 `flutter config --android-sdk` 与 `flutter config --jdk-dir`，Flutter 自身已能找到 SDK/JDK
- `android/gradle/wrapper/gradle-wrapper.properties` 的 `distributionUrl` 已换成腾讯云镜像
  （GitHub Releases 在国内下载 Gradle 9.3.1 会卡住；如在网络正常的环境可改回 `https\://services.gradle.org/distributions/gradle-9.3.1-all.zip`）
- 已经打开的 VS Code / 终端需要重启一次，才能读到新的环境变量

安装后首次使用：
1. 打开 App，点“去开启”，在系统无障碍列表里开启“广告跳过服务”。
2. Android 13+ 侧载安装的 APK，如果开关置灰：应用信息 → 右上角菜单 → 允许受限设置，再回来开启。
3. 回到桌面，打开任意带开屏广告的 App 测试。

## 工作原理

1. `accessibility_service_config.xml` 声明监听 `typeWindowStateChanged | typeWindowContentChanged`，
   并开启 `canRetrieveWindowContent`（读节点树）和 `canPerformGestures`（模拟手势）。
2. `AdSkipAccessibilityService.onAccessibilityEvent` 收到窗口变化事件后，从 `rootInActiveWindow`
   遍历节点树（限制深度 30、最多 600 个节点、同一包名 120ms 最多扫描一次）。
3. 节点 `text` 或 `contentDescription` 命中正则 `SKIP_LABEL_REGEX`（跳过 / 跳过广告 / 3秒跳过 / Skip Ad 等）
   且对用户可见时，先尝试对节点或其可点击祖先 `performAction(ACTION_CLICK)`；
   不成功则在节点中心 `dispatchGesture` 模拟一次点击。
4. 点击成功后全局冷却 1.5 秒，通过 EventChannel 把“已跳过 X 的广告”推送给 Flutter 页面并计数。

## 常见扩展

- **识别更多广告**：改 `SKIP_LABEL_REGEX`；很多广告 SDK 的按钮 `viewIdResourceName` 固定（含 `skip`），
  可在 `findSkipNode` 里加 `node.viewIdResourceName` 匹配，更准。
- **按应用白名单**：在 `onAccessibilityEvent` 里判断 `pkg in allowedPackages`（存 SharedPreferences 或数据库）。
- **应用内广告 / 弹窗**：再加“关闭”“关闭广告”“我知道了”等规则，但误触风险显著上升，建议配合白名单和位置判断。
- **屏蔽广告 SDK 的网络请求**：那是另一条技术路线 —— 用 `VpnService` 建立本地 VPN，按域名/规则过滤 DNS 或连接
  （AdGuard、Blokada 的思路），与无障碍方案互补，但需要自己实现 VPN 授权、流量转发等，工作量大得多。
- **页面被系统销毁**：无障碍服务在原生侧独立运行，不依赖 Flutter 引擎存活；Flutter 页面再次打开时会重新拉取计数。

## 漏跳排查（诊断日志）

同一应用反复测试只偶尔成功，常见原因：

1. **不同广告素材的跳过按钮长得不一样**：文案可能是“跳过广告 5s”“跳过(3)”“跳过广告，5秒”，或倒计时期间显示“5秒后可跳过”，
   也可能是自定义 View / 图片按钮根本没有可访问文字。旧版正则只覆盖了“跳过 / 跳过广告 / 跳过 5 / 5秒跳过 / Skip”几种。
2. **跳过按钮在独立窗口里**：只读 `rootInActiveWindow` 可能拿到的是主界面窗口，拿不到广告窗口。
3. **按钮只有资源 id 含 `skip`（如 `tt_splash_skip_btn`）**，没有文字。
4. **节点太多**：主界面节点树很大时，原 600 个节点的上限可能没遍历到广告按钮。
5. **`ACTION_CLICK` 返回 true 但界面没反应**：广告自己消费了点击事件。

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
- 部分国产 ROM 会杀后台，需要在最近任务里锁定 App、关闭电池优化，否则服务可能被系统解绑。
- Google Play 对无障碍 API 的使用有严格审核（需说明用途、不能用于广告拦截等未声明用途），
  此类 App 通常通过官网/侧载分发；自用没有这个问题，但请勿用于读取他人输入、密码等隐私内容。
- 本示例只点击文案精确匹配的“跳过”按钮，不读取输入框内容，不联网、不上传任何数据。
