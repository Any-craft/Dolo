# Flutter & Android release R8 / ProGuard rules
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep flutter_local_notifications broadcast receivers
-keep class com.dexterous.flutterlocalnotifications.** { *; }

# Suppress missing-class warnings for optional Play Core / deferred components
-dontwarn com.google.android.play.core.**
