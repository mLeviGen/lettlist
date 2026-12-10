package app.lettcups.lettlist

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.lettcups.lettlist/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "storage" -> result.success(filesDir.absolutePath)
                    "updateInfo" -> {
                        @Suppress("DEPRECATION")
                        val version = packageManager.getPackageInfo(packageName, 0).versionName
                        result.success(mapOf("version" to version, "abis" to Build.SUPPORTED_ABIS.toList()))
                    }
                    "openUrl" -> {
                        val uri = Uri.parse(call.arguments as? String ?: "")
                        if (uri.scheme !in setOf("https", "http") || uri.host.isNullOrEmpty()) {
                            result.error("link", "Неверная ссылка", null)
                        } else {
                            try {
                                startActivity(Intent(Intent.ACTION_VIEW, uri))
                                result.success(null)
                            } catch (_: android.content.ActivityNotFoundException) {
                                result.error("browser", "Не найден браузер", null)
                            }
                        }
                    }
                    "enableAlerts" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                        ) {
                            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7)
                        }
                        result.success(null)
                    }
                    "alerts" -> {
                        val records = (call.arguments as? List<*>).orEmpty().mapNotNull { item ->
                            val entry = item as? Map<*, *> ?: return@mapNotNull null
                            val id = entry["id"] as? String ?: return@mapNotNull null
                            val at = (entry["at"] as? Number)?.toLong() ?: return@mapNotNull null
                            val title = entry["title"] as? String ?: return@mapNotNull null
                            val body = entry["name"] as? String ?: return@mapNotNull null
                            ReminderReceiver.Alert(id, at, title, body)
                        }
                        ReminderReceiver.update(this, records)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
