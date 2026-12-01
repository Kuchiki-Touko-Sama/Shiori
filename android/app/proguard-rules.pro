# Flutter & App R8 混淆保护规则
-keep class dev.shiori.shiori.MainActivity { *; }

# 保留 Flutter 引擎嵌入层与原生插件通信类
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }

# Flutter R8 默认会引用 Play Core 类，按官方推荐忽略缺失提示
-dontwarn com.google.android.play.core.splitcompat.**
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**
-dontwarn com.google.errorprone.annotations.**
