package app.lettcups.lettlist

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.math.max
import kotlin.math.min

class MainActivity : FlutterActivity() {
    companion object {
        private const val REQUEST_PICK_AVATAR = 19
        private const val MAX_AVATAR_BYTES = 256 * 1024
    }

    private var pendingAvatarResult: MethodChannel.Result? = null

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
                    "pickAvatar" -> {
                        if (pendingAvatarResult != null) {
                            result.error("busy", "Выбор фото уже открыт", null)
                        } else {
                            val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
                                type = "image/*"
                                addCategory(Intent.CATEGORY_OPENABLE)
                            }
                            pendingAvatarResult = result
                            try {
                                @Suppress("DEPRECATION")
                                startActivityForResult(intent, REQUEST_PICK_AVATAR)
                            } catch (_: android.content.ActivityNotFoundException) {
                                pendingAvatarResult = null
                                result.error("picker", "Выбор фото недоступен на этом устройстве", null)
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

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQUEST_PICK_AVATAR) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val pending = pendingAvatarResult ?: return
        pendingAvatarResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pending.success(null)
            return
        }
        Thread {
            try {
                val bytes = prepareAvatar(uri)
                runOnUiThread { pending.success(bytes) }
            } catch (ex: Exception) {
                runOnUiThread {
                    pending.error("avatar", ex.message ?: "Не удалось обработать изображение", null)
                }
            }
        }.start()
    }

    private fun prepareAvatar(uri: Uri): ByteArray {
        val decoded: Bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val source = ImageDecoder.createSource(contentResolver, uri)
            ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                val w = info.size.width
                val h = info.size.height
                val maxDim = max(w, h)
                if (maxDim > 512 && w > 0 && h > 0) {
                    val scale = 512.0 / maxDim.toDouble()
                    decoder.setTargetSize(
                        max(1, (w * scale).toInt()),
                        max(1, (h * scale).toInt()),
                    )
                }
            }
        } else {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, bounds)
            } ?: throw IllegalStateException("Не удалось открыть изображение")
            var sample = 1
            val maxDim = max(bounds.outWidth, bounds.outHeight)
            while (maxDim / sample > 1024) {
                sample *= 2
            }
            val opts = BitmapFactory.Options().apply { inSampleSize = sample }
            contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, opts)
            } ?: throw IllegalStateException("Не удалось прочитать изображение")
        }

        val side = min(decoded.width, decoded.height)
        if (side <= 0) {
            decoded.recycle()
            throw IllegalStateException("Некорректный размер изображения")
        }
        val cropped = if (decoded.width != decoded.height) {
            val left = (decoded.width - side) / 2
            val top = (decoded.height - side) / 2
            Bitmap.createBitmap(decoded, left, top, side, side).also {
                if (it != decoded) decoded.recycle()
            }
        } else {
            decoded
        }
        val targetSide = min(side, 256)
        val scaled = if (side != targetSide) {
            Bitmap.createScaledBitmap(cropped, targetSide, targetSide, true).also {
                if (it != cropped) cropped.recycle()
            }
        } else {
            cropped
        }
        try {
            val out = ByteArrayOutputStream()
            for (quality in intArrayOf(88, 75, 60, 45)) {
                out.reset()
                scaled.compress(Bitmap.CompressFormat.JPEG, quality, out)
                val bytes = out.toByteArray()
                if (bytes.isNotEmpty() && bytes.size <= MAX_AVATAR_BYTES) {
                    return bytes
                }
            }
            throw IllegalStateException("Не удалось сжать изображение до 256 КиБ")
        } finally {
            scaled.recycle()
        }
    }
}
