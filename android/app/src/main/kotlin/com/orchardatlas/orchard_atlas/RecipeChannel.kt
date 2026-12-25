package com.orchardatlas.orchard_atlas

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.util.Base64
import android.widget.Toast
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

class RecipeChannel(private val activity: Activity): MethodChannel.MethodCallHandler {
    private var picker: MethodChannel.Result? = null
    private var received: String? = null

    @Suppress("DEPRECATION")
    fun capture(intent: Intent?) {
        if (intent?.type != "application/json") return
        val uri: Uri = when(intent.action) {
            Intent.ACTION_SEND -> intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
            Intent.ACTION_VIEW -> intent.data
            else -> null
        } ?: return
        if (uri.scheme != "content" || uri.authority == "${activity.packageName}.photos") return
        read(uri, null)
    }

    private fun read(uri: Uri, reply: MethodChannel.Result?) {
        Thread {
            val text = runCatching {
                require(uri.scheme == "content")
                val output = ByteArrayOutputStream()
                requireNotNull(activity.contentResolver.openInputStream(uri)).use { input ->
                    val buffer = ByteArray(8192)
                    while(true) {
                        val size = input.read(buffer)
                        if(size < 0) break
                        require(output.size()+size <= 940000)
                        output.write(buffer,0,size)
                    }
                }
                output.toString("UTF-8").also {
                    require(org.json.JSONObject(it).optString("format") == "OrchardAtlas.recipe.1")
                }
            }.getOrNull()
            activity.runOnUiThread {
                if(reply != null) {
                    if(text == null) reply.error("invalid","Invalid recipe file",null) else reply.success(text)
                } else {
                    if(text != null) received = text
                    Toast.makeText(activity, if(text==null) "Invalid recipe file" else "Open Recipes and tap Import to review the shared recipe", Toast.LENGTH_LONG).show()
                }
            }
        }.start()
    }

    fun result(code:Int, status:Int, data:Intent?):Boolean {
        if(code != 9456) return false
        val reply = picker ?: return true
        picker = null
        val uri=data?.data
        if(status == Activity.RESULT_OK && uri != null) read(uri,reply) else reply.success(null)
        return true
    }

    private fun attachment(bytes: ByteArray, suffix:String):Uri {
        val file=File.createTempFile("OrchardAtlas-",suffix,activity.cacheDir)
        file.writeBytes(bytes)
        return FileProvider.getUriForFile(activity,"${activity.packageName}.photos",file)
    }

    override fun onMethodCall(call:MethodCall, result:MethodChannel.Result) {
        try {
            when(call.method) {
                "import" -> {
                    if(received != null) { result.success(received); received=null; return }
                    if(picker != null) { result.error("busy","Picker already open",null); return }
                    activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        type="*/*"
                        addCategory(Intent.CATEGORY_OPENABLE)
                    },9456)
                    picker=result
                    return
                }
                "link" -> {
                    val uri=Uri.parse(call.argument<String>("url")!!)
                    require(uri.scheme=="https" || uri.scheme=="http")
                    activity.startActivity(Intent(Intent.ACTION_VIEW,uri))
                }
                "share" -> {
                    val file=call.argument<String>("file")
                    val photos=call.argument<List<String>>("photos").orEmpty()
                    val send=Intent(Intent.ACTION_SEND).apply {
                        type="text/plain"
                        if(file!=null) {
                            type="application/json"
                            putExtra(Intent.EXTRA_STREAM,attachment(file.toByteArray(),".recipe.json"))
                        } else {
                            putExtra(Intent.EXTRA_TEXT,call.argument<String>("text").orEmpty())
                            if(photos.isNotEmpty()) {
                                type="image/jpeg"
                                val uris=ArrayList(photos.map { attachment(Base64.decode(it,Base64.DEFAULT),".jpg") })
                                if(uris.size==1) putExtra(Intent.EXTRA_STREAM,uris.first())
                                else {
                                    action=Intent.ACTION_SEND_MULTIPLE
                                    putParcelableArrayListExtra(Intent.EXTRA_STREAM,uris)
                                }
                            }
                        }
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    activity.startActivity(Intent.createChooser(send,"Share recipe"))
                }
                else -> { result.notImplemented(); return }
            }
            result.success(null)
        } catch (_:Exception) { result.error("unavailable","Could not open that action",null) }
    }
}
