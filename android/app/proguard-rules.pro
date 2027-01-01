# Flutter & Android release R8 / ProGuard rules
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep flutter_local_notifications broadcast receivers
-keep class com.dexterous.flutterlocalnotifications.** { *; }

# Google Sign-In 7.2+ & Android Credential Manager (prevent R8 stripping reflection classes)
-if class androidx.credentials.CredentialManager
-keep class androidx.credentials.playservices.** { *; }
-keep class androidx.credentials.** { *; }
-keep class com.google.android.libraries.identity.** { *; }
-keepattributes *Annotation*,Signature,EnclosingMethod

# Suppress missing-class warnings for optional Play Core / deferred components
-dontwarn com.google.android.play.core.**
