package com.personal.transummap

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_NAME = "com.personal.transummap/assets"
        private const val STREAM_BUFFER_BYTES = 64 * 1024
    }

    // Executor tunggal menjaga urutan salin aset perdana tanpa memblokir UI thread atau membebani heap Dart.
    private val ioExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "copyAssetToFile" -> handleCopyAssetToFile(call, result)
                    "readAssetText" -> handleReadAssetText(call, result)
                    "assetExists" -> handleAssetExists(call, result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun handleCopyAssetToFile(call: MethodCall, result: MethodChannel.Result) {
        val assetName = call.argument<String>("assetName")?.trim()
        val destPath = call.argument<String>("destPath")?.trim()

        if (!isValidAssetName(assetName) || destPath.isNullOrEmpty()) {
            result.error("INVALID_ARGS", "Argumen assetName atau destPath tidak valid.", null)
            return
        }

        val safeAssetName = assetName!!
        ioExecutor.execute {
            try {
                val destFile = resolveAllowedDestination(destPath)
                val parentDir = destFile.parentFile
                    ?: throw IOException("Direktori tujuan tidak memiliki parent: $destPath")
                if (!parentDir.exists() && !parentDir.mkdirs()) {
                    throw IOException("Gagal membuat direktori tujuan: ${parentDir.absolutePath}")
                }

                val tmpFile = File(parentDir, "${destFile.name}.tmp")
                if (tmpFile.exists()) {
                    tmpFile.delete()
                }

                var totalBytes = 0L
                try {
                    val buffer = ByteArray(STREAM_BUFFER_BYTES)
                    assets.open(safeAssetName).use { input ->
                        FileOutputStream(tmpFile).use { output ->
                            while (true) {
                                val read = input.read(buffer)
                                if (read == -1) break
                                output.write(buffer, 0, read)
                                totalBytes += read
                            }
                            output.flush()
                            output.fd.sync()
                        }
                    }

                    if (destFile.exists() && !destFile.delete()) {
                        throw IOException("Gagal mengganti berkas tujuan lama: ${destFile.absolutePath}")
                    }
                    if (!tmpFile.renameTo(destFile)) {
                        throw IOException("Gagal memindahkan berkas sementara ke tujuan: ${destFile.absolutePath}")
                    }
                } catch (copyError: Exception) {
                    if (tmpFile.exists()) {
                        tmpFile.delete()
                    }
                    throw copyError
                }

                mainHandler.post { result.success(totalBytes) }
            } catch (error: SecurityException) {
                mainHandler.post {
                    result.error("FORBIDDEN_PATH", error.message ?: "Lokasi tujuan tidak diizinkan.", null)
                }
            } catch (error: Exception) {
                mainHandler.post {
                    result.error("COPY_FAILED", error.message ?: "Gagal menyalin aset $safeAssetName.", null)
                }
            }
        }
    }

    private fun handleReadAssetText(call: MethodCall, result: MethodChannel.Result) {
        val assetName = call.argument<String>("assetName")?.trim()
        if (!isValidAssetName(assetName)) {
            result.error("INVALID_ARGS", "Argumen assetName tidak valid.", null)
            return
        }

        val safeAssetName = assetName!!
        ioExecutor.execute {
            try {
                val text = assets.open(safeAssetName).bufferedReader(Charsets.UTF_8).use { it.readText() }
                mainHandler.post { result.success(text) }
            } catch (error: Exception) {
                mainHandler.post {
                    result.error("READ_FAILED", error.message ?: "Gagal membaca aset $safeAssetName.", null)
                }
            }
        }
    }

    private fun handleAssetExists(call: MethodCall, result: MethodChannel.Result) {
        val assetName = call.argument<String>("assetName")?.trim()
        if (!isValidAssetName(assetName)) {
            result.error("INVALID_ARGS", "Argumen assetName tidak valid.", null)
            return
        }

        val safeAssetName = assetName!!
        ioExecutor.execute {
            val exists = try {
                assets.open(safeAssetName).use { true }
            } catch (_: IOException) {
                false
            }
            mainHandler.post { result.success(exists) }
        }
    }

    private fun isValidAssetName(assetName: String?): Boolean {
        if (assetName.isNullOrEmpty()) return false
        if (assetName.startsWith("/") || assetName.contains("\\")) return false
        return assetName.split("/").none { it == ".." || it.isEmpty() }
    }

    private fun resolveAllowedDestination(destPath: String): File {
        val target = File(destPath).canonicalFile
        val filesRoot = filesDir.canonicalFile
        val cacheRoot = cacheDir.canonicalFile
        val allowedRoots = listOf(filesRoot, cacheRoot)
        val isAllowed = allowedRoots.any { root ->
            val rootPrefix = root.path.trimEnd(File.separatorChar) + File.separator
            target.path == root.path || target.path.startsWith(rootPrefix)
        }
        if (!isAllowed) {
            throw SecurityException("Tujuan salin berada di luar ruang penyimpanan aplikasi: ${target.path}")
        }
        return target
    }

    override fun onDestroy() {
        ioExecutor.shutdownNow()
        super.onDestroy()
    }
}
