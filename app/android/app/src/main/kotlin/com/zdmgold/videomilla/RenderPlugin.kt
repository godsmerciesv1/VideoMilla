package com.zdmgold.videomilla

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.MediaCodecList
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.MediaStore
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** Where the service reports to. Events are dropped while no screen is listening; the files on disk are the truth. */
object RenderEvents {
    @Volatile
    var sink: EventChannel.EventSink? = null
    private val main = Handler(Looper.getMainLooper())

    fun emit(event: Map<String, Any?>) {
        main.post { sink?.success(event) }
    }
}

/**
 * The bridge to Dart (blueprint F140). Channel `videomilla/render` takes the calls below; `videomilla/render/progress`
 * carries the events. The names and shapes are the contract in app/lib/platform/android/render_bridge.dart.
 */
class RenderPlugin(private val moveToBack: () -> Unit = {}) : FlutterPlugin, MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private lateinit var context: Context
    private lateinit var methods: MethodChannel
    private lateinit var events: EventChannel
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        methods = MethodChannel(binding.binaryMessenger, "videomilla/render")
        events = EventChannel(binding.binaryMessenger, "videomilla/render/progress")
        methods.setMethodCallHandler(this)
        events.setStreamHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        RenderEvents.sink = null
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
        RenderEvents.sink = sink
    }

    override fun onCancel(arguments: Any?) {
        RenderEvents.sink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startService" -> startFg(
                Intent(RenderForegroundService.ACTION_KEEP_ALIVE)
                    .putExtra(RenderForegroundService.EXTRA_PREPARING, call.argument<String>("preparing"))
                    .putExtra(RenderForegroundService.EXTRA_RENDERING, call.argument<String>("rendering")),
                result,
            )
            "moveToBack" -> {
                moveToBack()
                result.success(null)
            }
            "stopService" -> {
                context.stopService(Intent(context, RenderForegroundService::class.java))
                result.success(null)
            }
            "startRender" -> {
                val path = call.argument<String>("specPath")
                if (path == null) {
                    result.error("bad_args", "specPath is required", null)
                } else {
                    startFg(Intent(RenderForegroundService.ACTION_START).putExtra(RenderForegroundService.EXTRA_SPEC, path), result)
                }
            }
            "cancel" -> {
                try {
                    context.startService(serviceIntent(RenderForegroundService.ACTION_CANCEL))
                    result.success(null)
                } catch (e: Exception) {
                    result.success(null) // nothing was running
                }
            }
            "saveToGallery" -> {
                val path = call.argument<String>("path")
                val name = call.argument<String>("displayName")
                if (path == null || name == null) result.error("bad_args", "path and displayName are required", null) else saveToGallery(path, name, result)
            }
            "supportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
            "freeBytes" -> result.success(StatFs(context.filesDir.path).availableBytes)
            "hasHardwareEncoder" -> result.success(hasHardwareH264Encoder())
            else -> result.notImplemented()
        }
    }

    private fun serviceIntent(action: String) = Intent(context, RenderForegroundService::class.java).setAction(action)

    private fun startFg(partial: Intent, result: MethodChannel.Result) {
        val intent = serviceIntent(partial.action ?: "").apply { partial.extras?.let { putExtras(it) } }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(intent) else context.startService(intent)
            result.success(null)
        } catch (e: Exception) {
            result.error("service_start_failed", e.message, null)
        }
    }

    private fun hasHardwareH264Encoder(): Boolean =
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { info ->
            info.isEncoder && info.supportedTypes.any { it.equals("video/avc", ignoreCase = true) } &&
                if (Build.VERSION.SDK_INT >= 29) info.isHardwareAccelerated
                else !info.name.startsWith("OMX.google.") && !info.name.startsWith("c2.android.")
        }

    /** Copies the video into Movies/VideoMilla through MediaStore, which needs no storage permission (Android 10+). */
    private fun saveToGallery(path: String, name: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.error("gallery_unsupported", "Saving to the gallery needs Android 10 or newer", null)
            return
        }
        io.execute {
            try {
                val resolver = context.contentResolver
                val values = ContentValues().apply {
                    put(MediaStore.Video.Media.DISPLAY_NAME, name)
                    put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                    put(MediaStore.Video.Media.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/VideoMilla")
                    put(MediaStore.Video.Media.IS_PENDING, 1)
                }
                val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
                    ?: throw IllegalStateException("the gallery refused the file")
                resolver.openOutputStream(uri)?.use { out ->
                    File(path).inputStream().use { it.copyTo(out) }
                } ?: throw IllegalStateException("could not open the gallery file")
                val done = ContentValues().apply { put(MediaStore.Video.Media.IS_PENDING, 0) }
                resolver.update(uri, done, null, null)
                main.post { result.success(name) }
            } catch (e: Exception) {
                main.post { result.error("gallery_failed", e.message, null) }
            }
        }
    }
}
