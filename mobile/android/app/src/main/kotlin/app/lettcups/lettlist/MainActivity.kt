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
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.max
import kotlin.math.min

class MainActivity : FlutterActivity() {
    companion object {
        private const val REQUEST_PICK_AVATAR = 19
        private const val REQUEST_PICK_IMAGE = 20
        private const val MAX_AVATAR_BYTES = 256 * 1024
        private const val MAX_IMAGE_BYTES = 10 * 1024 * 1024
    }

    private var pendingAvatarResult: MethodChannel.Result? = null
    private var pendingImageResult: MethodChannel.Result? = null

    /// Открывает системную установку скачанного APK, если это действительно более новая сборка LettList.
    @Suppress("DEPRECATION")
    private fun installUpdate(version: String?, result: MethodChannel.Result) {
        try {
            val apk = File(cacheDir, "updates/LettList-update.apk")
            val candidate = if (apk.isFile) packageManager.getPackageArchiveInfo(apk.absolutePath, 0) else null
            val installed = packageManager.getPackageInfo(packageName, 0)
            if (candidate == null || version == null || candidate.packageName != packageName ||
                candidate.versionName != version || candidate.versionCode < installed.versionCode) {
                result.error("invalid_update", "APK не подходит для обновления LettList", null)
                return
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
            startActivity(Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            })
            result.success(true)
        } catch (_: Exception) {
            result.error("installer", "Не удалось открыть установщик Android", null)
        }
    }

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
                    // обновление внутри приложения: APK качается в кэш и отдаётся системному установщику
                    "updateDirectory" -> result.success(File(cacheDir, "updates").absolutePath)
                    "canInstallUpdates" -> result.success(
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()
                    )
                    "openInstallSettings" -> try {
                        startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("settings", e.message, null)
                    }
                    "installUpdate" -> installUpdate(call.arguments as? String, result)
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
                    "pickImage" -> {
                        if (pendingImageResult != null) {
                            result.error("busy", "Выбор изображения уже открыт", null)
                        } else {
                            val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
                                type = "image/*"
                                addCategory(Intent.CATEGORY_OPENABLE)
                            }
                            pendingImageResult = result
                            try {
                                @Suppress("DEPRECATION")
                                startActivityForResult(intent, REQUEST_PICK_IMAGE)
                            } catch (_: android.content.ActivityNotFoundException) {
                                pendingImageResult = null
                                result.error("picker", "Выбор изображения недоступен на этом устройстве", null)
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
        when (requestCode) {
            REQUEST_PICK_AVATAR -> {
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
            REQUEST_PICK_IMAGE -> {
                val pending = pendingImageResult ?: return
                pendingImageResult = null
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    pending.success(null)
                    return
                }
                Thread {
                    try {
                        val bytes = contentResolver.openInputStream(uri)?.use { input ->
                            val out = ByteArrayOutputStream()
                            val buf = ByteArray(16 * 1024)
                            while (out.size() <= MAX_IMAGE_BYTES) {
                                val remaining = (MAX_IMAGE_BYTES + 1) - out.size()
                                val read = input.read(buf, 0, min(buf.size, remaining))
                                if (read <= 0) break
                                out.write(buf, 0, read)
                            }
                            out.toByteArray()
                        }
                        if (bytes == null || bytes.isEmpty()) {
                            runOnUiThread {
                                pending.error("image", "Не удалось прочитать изображение", null)
                            }
                        } else if (bytes.size > MAX_IMAGE_BYTES) {
                            runOnUiThread {
                                pending.error("image", "Изображение превышает 10 МиБ", null)
                            }
                        } else {
                            runOnUiThread { pending.success(bytes) }
                        }
                    } catch (ex: Exception) {
                        runOnUiThread {
                            pending.error("image", ex.message ?: "Не удалось прочитать изображение", null)
                        }
                    }
                }.start()
            }
            else -> super.onActivityResult(requestCode, resultCode, data)
        }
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
