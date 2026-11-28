package com.orchardatlas.orchard_atlas

import android.app.Activity
import android.content.Intent
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.widget.Toast
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Ciphertext and incoming links live in noBackupFilesDir, never in Drive/OS backups. */
class AssistantChannel(private val activity: Activity) {
    private val directory get() = File(activity.noBackupFilesDir, "orchard-assistant").apply { mkdirs() }
    private val inbox get() = File(directory, "links.json")
    private fun settingsFile(user: String): File {
        require(user.isNotBlank() && user.length <= 500)
        val hash = MessageDigest.getInstance("SHA-256").digest(user.toByteArray()).joinToString("") { "%02x".format(it) }
        return File(directory, "settings-$hash.json")
    }
    private fun atomicWrite(file: File, text: String) {
        val atomic = android.util.AtomicFile(file)
        val stream = atomic.startWrite()
        try { stream.write(text.toByteArray(Charsets.UTF_8)); atomic.finishWrite(stream) }
        catch (e: Exception) { atomic.failWrite(stream); throw e }
    }
    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey("orchard-ai-v1", null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder("orchard-ai-v1", KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    private fun rows(): JSONArray = if (inbox.exists()) JSONArray(inbox.readText()) else JSONArray()
    @Synchronized private fun add(text: String) {
        require(text.length <= 10000 && Regex("https?://", RegexOption.IGNORE_CASE).containsMatchIn(text))
        val rows = rows()
        for (i in 0 until rows.length()) if (rows.getJSONObject(i).getString("text") == text) return
        check(rows.length() < 50) { "Inbox full" }
        rows.put(JSONObject().put("id", UUID.randomUUID().toString()).put("text", text))
        atomicWrite(inbox, rows.toString())
    }
    fun capture(intent: Intent?) {
        if (intent?.action != Intent.ACTION_SEND || intent.type?.startsWith("text/") != true) return
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            ?: intent.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.toString()
        if (text.isNullOrBlank()) return
        try {
            add(text)
            intent.removeExtra(Intent.EXTRA_TEXT)
            intent.clipData = null
            intent.action = Intent.ACTION_MAIN
        } catch (_: Exception) {
            Toast.makeText(activity, "Could not keep shared link. Check the link or clear space in the OrchardAtlas inbox.", Toast.LENGTH_LONG).show()
        }
    }
    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "loadSettings" -> {
                    val file = settingsFile(call.argument<String>("userId").orEmpty())
                    if (!file.exists()) { result.success(null); return }
                    val row = JSONObject(file.readText())
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                    cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, Base64.decode(row.getString("iv"), Base64.NO_WRAP)))
                    val data = JSONObject(String(cipher.doFinal(Base64.decode(row.getString("data"), Base64.NO_WRAP)), Charsets.UTF_8))
                    result.success(mapOf("apiKey" to data.getString("apiKey"), "model" to data.getString("model")))
                }
                "saveSettings" -> {
                    val file = settingsFile(call.argument<String>("userId").orEmpty())
                    val apiKey = call.argument<String>("apiKey").orEmpty()
                    val model = call.argument<String>("model").orEmpty()
                    require(apiKey.isNotBlank() && apiKey.length <= 1000 && model.length in 1..100)
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                    cipher.init(Cipher.ENCRYPT_MODE, key())
                    val data = cipher.doFinal(JSONObject().put("apiKey", apiKey).put("model", model).toString().toByteArray(Charsets.UTF_8))
                    atomicWrite(file, JSONObject().put("iv", Base64.encodeToString(cipher.iv, Base64.NO_WRAP)).put("data", Base64.encodeToString(data, Base64.NO_WRAP)).toString())
                    result.success(null)
                }
                "clearSettings" -> {
                    val file = settingsFile(call.argument<String>("userId").orEmpty())
                    if (file.exists() && !file.delete()) error("Could not remove settings")
                    result.success(null)
                }
                "readInbox" -> {
                    val data = rows()
                    result.success((0 until data.length()).map { i -> data.getJSONObject(i).let { mapOf("id" to it.getString("id"), "text" to it.getString("text")) } })
                }
                "addLink" -> { add(call.argument<String>("text").orEmpty()); result.success(null) }
                "dismissLink" -> {
                    val id = call.argument<String>("id").orEmpty()
                    val kept = JSONArray(); val data = rows()
                    for (i in 0 until data.length()) if (data.getJSONObject(i).getString("id") != id) kept.put(data.getJSONObject(i))
                    atomicWrite(inbox, kept.toString()); result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            result.error("assistant_storage", "Could not access secure settings or shared links", null)
        }
    }
}
