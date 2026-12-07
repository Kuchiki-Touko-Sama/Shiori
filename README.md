# Shiori 栞

[![CI](https://github.com/Kuchiki-Touko-Sama/Shiori/actions/workflows/ci.yml/badge.svg)](https://github.com/Kuchiki-Touko-Sama/Shiori/actions/workflows/ci.yml)
[![Release](https://github.com/Kuchiki-Touko-Sama/Shiori/actions/workflows/release.yml/badge.svg)](https://github.com/Kuchiki-Touko-Sama/Shiori/actions/workflows/release.yml)

面向**河北大学（HBU）新版 URP 综合教务系统**的第三方 Android 客户端，基于 Flutter 与 Material 3 构建。

仓库地址：[Kuchiki-Touko-Sama/Shiori](https://github.com/Kuchiki-Touko-Sama/Shiori) · [Releases 下载](https://github.com/Kuchiki-Touko-Sama/Shiori/releases) · [问题反馈](https://github.com/Kuchiki-Touko-Sama/Shiori/issues)

软件采用**纯客户端架构**，不设任何后端服务器：所有网络请求仅在你的手机与学校网关/教务系统之间直连发生，账号密码与会话 Cookie 仅加密保存在本地设备中。

> [!NOTE]
> 本项目仅供学习与日常课表、成绩、考试查询交流使用，不收集或上传任何个人数据；请勿用于抢课等高频自动化请求场景。

---

## 核心特性

### 1. 复杂认证链路与本地凭据管理
- **双接入模式**：支持**校外 WebVPN 模式**（内置网瑞达 AES-128-CFB URL 加密改写与网关协议段持久化）与**校园网直连模式**切换。
- **分段引导式登录**：通过内置 WebView 自动识别并串接 **WebVPN 网关 → CAS 统一身份认证 → 融合门户（ePortal）→ 二次 CAS 短信验证码 → 新版 URP 教务**完整登录链，自动填充本地凭据，仅将算术图形验证码与手机短信验证码保留给用户确认。
- **原生无损 Cookie 桥接与会话探活**：通过 Android 原生 `CookieManager` 通道实现按域名隔离同步与持久化落盘（避免特殊字符截断与跨域污染）；冷启动及请求期自动校验真实 URP 会话状态。
- **分级退出机制**：支持常规退出（保留设备信任与本地加密保存的学号/密码）与「切换账号」（彻底清除 Cookie 与加密凭据）。

### 2. 课表查看与教学周自动校准
- **Material 3 周课表视图**：按周渲染课程网格卡片，点击课程查看教师、教室、节次、学分与周次详情，弹窗层级位于悬浮底栏之上。
- **当前教学周自动识别**：登录及拉取课表/成绩数据时自动提取 URP 校历头部周次并本地锚定第 1 周起始日期，后续按自然周自动推算当前周，支持手动切换任意周次与一键「回到本周」。
- **系统日历导出**：支持将当前课表导出为标准 `.ics`（RFC 5545）日历文件，便于导入手机系统日历并设置上课提醒。

### 3. 历年成绩、挂科展示与 GPA 引擎
- **全量成绩聚合**：并行拉取 URP「全部及格成绩」「不及格成绩（含尚不及格与曾不及格记录）」及「本学期已出分成绩」，按课程、学期与成绩去重合并展示。
- **精准 GPA 核算**：
  - 默认内置**河北大学官方 5.0 制**（依据教务处官方对照表：`0~59` 为 `0`，`60~64` 每 1 分区间步进 `+0.2`，`65~94` 每 1 分区间步进 `+0.1`，`95~100` 为 `5.0`；等级制 `优=4.5 / 良=3.5 / 中=2.5 / 及格=1.0 / 不及格=0`），并优先采用教务返回的官方 `gradePointScore`；
  - 支持在**河北大学 5.0 制**（默认）、**标准 4.0 阶梯制**、**北大 4.0 曲线制**与 **WES 4.0 制**（`85~100 -> 4.0`、`75~84 -> 3.0`、`60~74 -> 2.0`）间实时切换对比；
  - **未及格记录（尚不及格与曾不及格）不计入已获学分、加权均分与 GPA**，教务标记为不计绩点的网上通识选修课亦不稀释 GPA 分母；重修通过科目、未及格科目与不计绩点科目均在卡片中明确标识。
- **学期筛选与走势曲线**：支持按学期过滤与历年总体汇总，并通过 `fl_chart` 绘制历年各学期 GPA / 均分走势折线图。

### 4. 考试安排与教学评估
- **考试安排**：解析新版 URP 考试时间轴（`.timeline-item` / `.widget-box`）及传统表格数据，展示考试时间、地点、座位号、考试形式与倒计时，已考完科目保留展示并附带状态标识。
- **教学评估**：展示待评教与已评教课程清单，解析问卷结构与提交参数，支持单门及批量教学评价。

### 5. 现代视觉与系统适配
- **Material 3 设计**：支持多套绿色系预设主题色板、Android Material You 动态取色、浅色 / 深色 / OLED 纯黑模式，以及无厚重阴影的平面化成绩卡片。
- **全面屏 Edge-to-Edge**：原生开启透明状态栏与透明底部手势导航条适配。

---

## 技术栈与目录结构

- **框架与语言**：Flutter（Dart `^3.13.7`）、Material 3
- **状态与路由**：`flutter_riverpod`、`go_router`
- **网络与逆向传输**：`dio`、`cookie_jar`、`dio_cookie_manager`、`webview_flutter`、`pointycastle`、`html`、`fast_gbk`
- **安全与本地存储**：`flutter_secure_storage`、`shared_preferences`、`drift` / `sqlite3_flutter_libs`
- **图表与主题**：`fl_chart`、`dynamic_color`

```text
lib/
├── app/            # 应用入口壳层、路由配置与底部悬浮导航 RootShell
├── core/
│   ├── calculator/ # GPA 换算与学分汇总引擎（HBU 5.0 等多种模式）
│   ├── calendar/   # 教学周自动识别、ICS 日历导出
│   ├── network/    # Dio 客户端、WebVPN 拦截器、Android 原生 Cookie 桥接
│   ├── session/    # 登录状态机与真实会话探活
│   ├── storage/    # SecureStorage 加密凭据存储、SharedPreferences 封装
│   ├── transport/  # WebVPN URL 加解密改写（AES-128-CFB）
│   └── updater/    # GitHub Releases 更新检查
├── data/
│   ├── gateway/    # HbuUrpGateway（URP 课表/成绩/考试/评教接口封装）
│   ├── models/     # Course、GradeItem、ExamItem、EvaluationItem 等数据模型
│   └── parsers/    # JSON 与 HTML 容错解析器
├── features/       # auth、timetable、grades、exam、evaluation、settings 页面与控制器
└── shared/         # 主题配置（AppTheme / ThemeController）与公共组件
```

更多协议抓包与逆向细节可参考 [docs/protocol.md](docs/protocol.md)。

---

## 构建与开发指南

### 环境要求
- Flutter SDK（Dart `^3.13.7`）
- Android Studio / Android SDK，以及配套 JDK（项目 Gradle 配置使用 `Android Studio JBR 21`）
- Android 构建工具链：`Gradle 9.5.0` / `AGP 9.3.1` / `Kotlin 2.4.20`

### 本地开发与验证

```bash
# 1. 拉取依赖
flutter pub get

# 2. 静态分析（very_good_analysis）
dart analyze

# 3. 运行全量单元测试与组件测试
flutter test --no-pub

# 4. 运行调试版
flutter run
```

### 构建 Release APK
项目已在 [android/app/build.gradle.kts](android/app/build.gradle.kts) 中默认对 `release` 构建开启 **R8 代码混淆与资源压缩**，并限定仅打包 **64 位 ARM（`arm64-v8a`）** 原生库以减小安装包体积：

```bash
flutter build apk --release
```

构建产物输出于 `build/app/outputs/flutter-apk/app-release.apk`，R8 混淆映射文件位于 `build/app/outputs/mapping/release/mapping.txt`。如需对 Dart 代码符号一并混淆，可附加 `--obfuscate --split-debug-info=build/app/outputs/symbols`。

### GitHub Actions 自动构建与发布
项目已配置两套 GitHub Actions 工作流：
- **持续集成（[.github/workflows/ci.yml](.github/workflows/ci.yml)）**：在推送或 PR 至 `main` 分支时自动执行 `dart analyze --fatal-warnings`、`flutter test --no-pub` 与 `flutter build apk --release`，并上传 CI 构建产物（`app-release.apk`）。
- **版本发布（[.github/workflows/release.yml](.github/workflows/release.yml)）**：在推送 `v*` 标签（如 `git tag v1.0.4 && git push origin v1.0.4`）或手动触发时自动完成静态分析、测试、Dart 符号混淆与 Release APK 构建，生成 `.sha256` 校验文件并自动发布至 [GitHub Releases](https://github.com/Kuchiki-Touko-Sama/Shiori/releases)（应用内「关于 → 检查更新」直接对接该 Releases）。
  - **发版说明来源**：工作流自动读取 [CHANGELOG.md](CHANGELOG.md) 中对应版本章节（若尚未补充则依次回退 `[Unreleased]` 或 `git log` 摘要），并附带安装包体积与校验摘要。发版前可手工维护 `CHANGELOG.md`，或运行 `python .github/scripts/changelog.py prepare --tag vX.Y.Z --write` 一键起草。
  - **持久化发布签名**：在仓库 Settings → Secrets 中配置 `ANDROID_KEYSTORE_BASE64`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`；正式发布 Release 时强制使用持久化 Keystore 签名并校验签名证书指纹，保证应用内更新可无痛覆盖安装（仅首次从旧版随机测试签名迁移时需卸载重装一次）。

---

## 致谢与参考

- [Kazumi](https://github.com/Predidit/Kazumi)（UI 与主题风格参考）
- [webvpn-dlut](https://github.com/ESWZY/webvpn-dlut)（网瑞达 WebVPN URL 加密算法参考）
- [JLU_schedule](https://github.com/JFyuhong/JLU_schedule)（高校客户端会话管理思路）
- [sachet](https://github.com/wyvern1723/sachet)（Flutter 教务客户端架构参考）
