package com.friendsheet.journal

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.util.concurrent.Executors

/**
 * The first version's copy picked in the system "open" window (Storage Access Framework), for the import on the
 * "Stan danych" screen (ISSUE-005). Taken from Grobing's BackupDocuments.kt and cut down to reading: the app gets a
 * one-time read grant to the one file the author picks, keeps nothing and asks for no permission.
 *
 * Errors carry a code and the exception type only, never a path or file content.
 */
class CopyDocuments(
    private val context: Context,
    messenger: BinaryMessenger,
    private val startForResult: (Intent, Int) -> Unit,
) : MethodChannel.MethodCallHandler {
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    /** The answer the open window is waiting for; one window at a time. */
    private var pending: MethodChannel.Result? = null

    init {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "openDocument" -> openDocument(result)
            "documentInfo" -> documentInfo(Uri.parse(call.argument<String>("uri")!!), result)
            "readFile" -> readFile(
                Uri.parse(call.argument<String>("uri")!!),
                File(call.argument<String>("path")!!),
                call.argument<Number>("maxBytes")!!.toLong(),
                result,
            )
            else -> result.notImplemented()
        }
    }

    /** The "open" window, for any type: Drive may label a JSON file either way. */
    private fun openDocument(result: MethodChannel.Result) {
        if (pending != null) {
            result.error("busy", "A system window is already open", null)
            return
        }
        pending = result
        startForResult(
            Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
            },
            REQUEST_OPEN,
        )
    }

    /** Called from [MainActivity.onActivityResult]; true when the result was ours. Null = the window was closed. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_OPEN) return false
        val result = pending ?: return true
        pending = null
        val uri = data?.data
        result.success(if (resultCode == Activity.RESULT_OK && uri != null) uri.toString() else null)
        return true
    }

    /** The name the window showed and the size in bytes; either may be null when the provider does not know it. */
    private fun documentInfo(uri: Uri, result: MethodChannel.Result) {
        try {
            var size: Long? = null
            var name: String? = null
            context.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.SIZE, OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    if (!cursor.isNull(0)) size = cursor.getLong(0)
                    if (!cursor.isNull(1)) name = cursor.getString(1)
                }
            }
            result.success(mapOf("size" to size, "name" to name))
        } catch (e: SecurityException) {
            result.error("no_access", e.javaClass.simpleName, null)
        } catch (e: Exception) {
            result.error("read_failed", e.javaClass.simpleName, null)
        }
    }

    /**
     * Copies [uri] to [target], stopping past [maxBytes]: the provider may not know the size, so the budget is
     * enforced while reading. A partial target is deleted.
     */
    private fun readFile(uri: Uri, target: File, maxBytes: Long, result: MethodChannel.Result) {
        io.execute {
            val error: Pair<String, String>? = try {
                val input = context.contentResolver.openInputStream(uri)
                    ?: throw IOException("No input stream")
                var copied = 0L
                input.use { source ->
                    target.outputStream().use { out ->
                        val buffer = ByteArray(64 * 1024)
                        while (true) {
                            val n = source.read(buffer)
                            if (n < 0) break
                            copied += n
                            if (copied > maxBytes) throw TooLargeException()
                            out.write(buffer, 0, n)
                        }
                        out.fd.sync()
                    }
                }
                null
            } catch (e: TooLargeException) {
                "too_large" to e.javaClass.simpleName
            } catch (e: FileNotFoundException) {
                "not_found" to e.javaClass.simpleName
            } catch (e: SecurityException) {
                "no_access" to e.javaClass.simpleName
            } catch (e: Exception) {
                "read_failed" to e.javaClass.simpleName
            }
            if (error != null) target.delete()
            main.post {
                if (error == null) result.success(null) else result.error(error.first, error.second, null)
            }
        }
    }

    private class TooLargeException : IOException()

    companion object {
        const val CHANNEL = "com.friendsheet.journal/documents"
        private const val REQUEST_OPEN = 5101
    }
}
