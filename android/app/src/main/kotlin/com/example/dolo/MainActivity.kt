package com.example.dolo

import android.content.ComponentName
import android.content.pm.PackageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // App icon switcher (Settings -> Appearance). Each icon is an
        // <activity-alias> named ".Icon_<id>" in AndroidManifest.xml; exactly
        // one is enabled at a time.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dolo/app_icon")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setIcon" -> {
                        val id = call.argument<String>("id")
                        val all = call.argument<List<String>>("all")
                        if (id == null || all == null || id !in all) {
                            result.error("bad_args", "Unknown icon id", null)
                            return@setMethodCallHandler
                        }
                        try {
                            setIcon(id, all)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // Aliases are declared relative to the code namespace (com.example.dolo),
    // which can differ from the application ID once that is renamed.
    private fun aliasClass(id: String): String =
        "${MainActivity::class.java.`package`!!.name}.Icon_$id"

    private fun setIcon(id: String, all: List<String>) {
        val pm = packageManager
        // Enable the new one first so the app always has a launcher entry.
        pm.setComponentEnabledSetting(
            ComponentName(packageName, aliasClass(id)),
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
            PackageManager.DONT_KILL_APP,
        )
        for (other in all) {
            if (other == id) continue
            pm.setComponentEnabledSetting(
                ComponentName(packageName, aliasClass(other)),
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP,
            )
        }
    }
}
