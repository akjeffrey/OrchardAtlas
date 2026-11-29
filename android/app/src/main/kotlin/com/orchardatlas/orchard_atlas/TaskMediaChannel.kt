package com.orchardatlas.orchard_atlas

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

class TaskMediaChannel(private val activity: Activity) {
    private val worker = Executors.newSingleThreadExecutor()
    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "open") {
            try {
                val uri = Uri.parse(call.argument<String>("url").orEmpty())
                require(uri.scheme in listOf("http", "https") && !uri.host.isNullOrBlank() && uri.userInfo == null)
                activity.startActivity(Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE))
                result.success(null)
            } catch (_: Exception) { result.error("task_link", "Could not open link. Install or enable a browser.", null) }
            return
        }
        if (call.method !in listOf("image", "videoFrame")) { result.notImplemented(); return }
        val bytes = call.arguments as? ByteArray
        if (bytes == null || bytes.size > 12 * 1024 * 1024) {result.error("task_image", "Unsupported task image", null); return}
        worker.execute {
            try {
                val bitmap = if (call.method == "videoFrame") {
                    val file = File.createTempFile("task-frame-", ".video", activity.cacheDir)
                    val retriever = MediaMetadataRetriever()
                    try {file.writeBytes(bytes); retriever.setDataSource(file.absolutePath); retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC) ?: error("No frame")}
                    finally {retriever.release(); file.delete()}
                } else {
                    val options = BitmapFactory.Options().apply {inJustDecodeBounds = true}
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
                    require(options.outWidth > 0 && options.outHeight > 0)
                    options.inSampleSize = max(1, max(options.outWidth, options.outHeight) / 512)
                    options.inJustDecodeBounds = false
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options) ?: error("No image")
                }
                val scale = 192.0 / max(bitmap.width, bitmap.height).coerceAtLeast(192)
                val thumb = Bitmap.createScaledBitmap(bitmap, (bitmap.width * scale).roundToInt().coerceAtLeast(1), (bitmap.height * scale).roundToInt().coerceAtLeast(1), true)
                val output = ByteArrayOutputStream()
                thumb.compress(Bitmap.CompressFormat.JPEG, 80, output)
                if (thumb != bitmap) bitmap.recycle()
                thumb.recycle()
                require(output.size() <= 32768)
                activity.runOnUiThread { result.success(output.toByteArray()) }
            } catch (_: Exception) {activity.runOnUiThread {result.error("task_image", "Could not use this media. Try a different image or the gallery.", null)}}
        }
    }
}
