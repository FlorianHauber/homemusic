package at.homemusic.homemusic

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Hands shared text/files, magnet links, .torrent files and app shortcuts to Dart. */
class MainActivity : AudioServiceActivity() {
    private var channel: MethodChannel? = null
    private var initial: Map<String, Any?>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "homemusic/share").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "initial") {
                    result.success(initial)
                    initial = null
                } else result.notImplemented()
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) initial = parse(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        parse(intent)?.let { channel?.invokeMethod("share", it) }
    }

    private fun parse(intent: Intent?): Map<String, Any?>? {
        intent ?: return null
        val files = mutableListOf<Map<String, Any?>>()
        var text: String? = null
        when (intent.action) {
            Intent.ACTION_SEND -> {
                text = intent.getStringExtra(Intent.EXTRA_TEXT)
                stream(intent)?.let { copy(it, intent.type)?.let(files::add) }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                text = intent.getStringExtra(Intent.EXTRA_TEXT)
                @Suppress("DEPRECATION")
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.forEach { u -> copy(u, null)?.let(files::add) }
            }
            Intent.ACTION_VIEW -> {
                val u = intent.data ?: return null
                when (u.scheme) {
                    "magnet", "homemusic", "http", "https" -> text = u.toString()
                    else -> copy(u, intent.type)?.let(files::add)
                }
            }
            else -> return null
        }
        if (text == null && files.isEmpty()) return null
        return mapOf("text" to text, "files" to files)
    }

    @Suppress("DEPRECATION")
    private fun stream(i: Intent): Uri? = i.getParcelableExtra(Intent.EXTRA_STREAM)

    /** Copies a content:// file into the cache so Dart can read it. */
    private fun copy(u: Uri, type: String?): Map<String, Any?>? = try {
        var name = "shared"
        contentResolver.query(u, null, null, null, null)?.use { c ->
            val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (idx >= 0 && c.moveToFirst()) name = c.getString(idx) ?: name
        }
        if (name == "shared") u.lastPathSegment?.let { name = it.substringAfterLast('/') }
        val dir = File(cacheDir, "shared").apply { mkdirs() }
        val out = File(dir, name.replace(Regex("[^\\w.\\- ]"), "_"))
        contentResolver.openInputStream(u)?.use { input -> out.outputStream().use { input.copyTo(it) } }
        mapOf("name" to name, "path" to out.absolutePath, "mime" to (type ?: contentResolver.getType(u)))
    } catch (e: Exception) {
        null
    }
}
