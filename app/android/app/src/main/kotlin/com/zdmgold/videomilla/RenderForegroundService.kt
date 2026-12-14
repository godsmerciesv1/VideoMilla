package com.zdmgold.videomilla

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.media3.common.MimeTypes
import androidx.media3.transformer.Composition
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import java.io.File

/**
 * Keeps rendering alive in the background (blueprint F143): a foreground service of type `mediaProcessing`.
 *
 * It owns the Media3 [Transformer] on the main looper and works through the spec one checkpoint group at a time:
 * each group is exported to `grp_<i>.mp4` and kept, then the groups are joined into the final video. A group
 * whose file already exists is skipped, so a stopped render resumes where it stopped. Android 15 may end the
 * service with [onTimeout]; the work done so far is already on disk.
 */
class RenderForegroundService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private var spec: RenderSpec? = null
    private var activeSpecPath: String? = null
    private var transformer: Transformer? = null
    private var running = false
    private var stage = 0
    private val holder = ProgressHolder()
    private var ticker: Runnable? = null
    private var preparingText = "Getting ready"
    private var renderingText = "Rendering your video"

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // The words come from the app in the person's language; they are kept for the notifications that follow.
        intent?.getStringExtra(EXTRA_PREPARING)?.let { preparingText = it }
        intent?.getStringExtra(EXTRA_RENDERING)?.let { renderingText = it }
        when (intent?.action) {
            ACTION_KEEP_ALIVE -> enterForeground(preparingText)
            ACTION_START -> {
                enterForeground(renderingText)
                val path = intent?.getStringExtra(EXTRA_SPEC)
                if (path == null) fail("bad_spec", "no spec path") else start(path)
            }
            ACTION_CANCEL -> cancelAll()
        }
        return START_NOT_STICKY
    }

    /** Android 15: the system ran out of background time for this service. Stop at once; progress is on disk. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopWork()
        RenderEvents.emit(mapOf("type" to "timeout"))
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        stopWork()
        super.onDestroy()
    }

    // ---- work ----

    private fun start(specPath: String) {
        if (running && specPath == activeSpecPath) return // already doing exactly this; events keep flowing
        if (running) stopWork()
        val parsed = try {
            RenderSpec.parse(File(specPath).readText())
        } catch (e: Exception) {
            fail("bad_spec", e.message)
            return
        }
        spec = parsed
        activeSpecPath = specPath
        running = true
        File(parsed.checkpointDir).mkdirs()
        File(parsed.outputPath).parentFile?.mkdirs()
        exportFrom(0)
    }

    private fun checkpoint(s: RenderSpec, g: Group) = File(s.checkpointDir, g.checkpointFile)

    private fun exportFrom(from: Int) {
        val s = spec ?: return
        var i = from
        while (i < s.groups.size && checkpoint(s, s.groups[i]).let { it.exists() && it.length() > 0 }) i++
        if (i >= s.groups.size) join() else exportGroup(i)
    }

    private fun newTransformer(): Transformer =
        Transformer.Builder(this)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .build()

    private fun exportGroup(i: Int) {
        val s = spec ?: return
        val g = s.groups[i]
        stage = i
        val finalFile = checkpoint(s, g)
        val temp = File(s.checkpointDir, g.checkpointFile + ".part.mp4")
        temp.delete()
        val composition = try {
            CompositionBuilder.group(s, g)
        } catch (e: Exception) {
            fail("composition_failed", e.message)
            return
        }
        val t = newTransformer()
        transformer = t
        t.addListener(object : Transformer.Listener {
            override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                if (!running) return
                if (!temp.renameTo(finalFile)) {
                    fail("checkpoint_failed", "could not save ${g.checkpointFile}")
                    return
                }
                RenderEvents.emit(mapOf("type" to "group", "index" to g.index, "path" to finalFile.absolutePath))
                exportFrom(i + 1)
            }

            override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                temp.delete()
                fail("export_${exportException.errorCode}", exportException.message)
            }
        })
        try {
            t.start(composition, temp.absolutePath)
        } catch (e: Exception) {
            fail("start_failed", e.message)
            return
        }
        startTicker(t)
    }

    private fun join() {
        val s = spec ?: return
        stage = s.groups.size
        val temp = File(s.outputPath + ".part.mp4")
        temp.delete()
        val composition = try {
            CompositionBuilder.join(s.groups.map { checkpoint(s, it) })
        } catch (e: Exception) {
            fail("join_failed", e.message)
            return
        }
        val t = newTransformer()
        transformer = t
        t.addListener(object : Transformer.Listener {
            override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                if (!running) return
                val out = File(s.outputPath)
                out.delete()
                if (!temp.renameTo(out)) {
                    fail("output_failed", "could not save the video")
                    return
                }
                RenderEvents.emit(mapOf("type" to "done", "path" to out.absolutePath, "durationMs" to s.totalMs))
                finish()
            }

            override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                temp.delete()
                fail("join_${exportException.errorCode}", exportException.message)
            }
        })
        try {
            t.start(composition, temp.absolutePath)
        } catch (e: Exception) {
            fail("start_failed", e.message)
            return
        }
        startTicker(t)
    }

    /** Reports overall progress twice a second: the groups count as one unit each, the join as a fifth of one. */
    private fun startTicker(t: Transformer) {
        stopTicker()
        val tick = object : Runnable {
            override fun run() {
                val s = spec ?: return
                if (!running || transformer !== t) return
                if (t.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) {
                    val part = holder.progress / 100f
                    val n = s.groups.size
                    val overall = if (stage < n) (stage + part) / (n + 0.2f) else (n + part * 0.2f) / (n + 0.2f)
                    RenderEvents.emit(mapOf("type" to "progress", "fraction" to overall.toDouble(), "groupIndex" to minOf(stage, n - 1)))
                    notify(renderingText, (overall * 100).toInt())
                }
                main.postDelayed(this, 500)
            }
        }
        ticker = tick
        main.postDelayed(tick, 500)
    }

    private fun stopTicker() {
        ticker?.let { main.removeCallbacks(it) }
        ticker = null
    }

    private fun stopWork() {
        stopTicker()
        running = false
        activeSpecPath = null
        try {
            transformer?.cancel()
        } catch (_: Exception) {
            // already finished
        }
        transformer = null
    }

    private fun finish() {
        stopWork()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun fail(code: String, message: String?) {
        stopWork()
        RenderEvents.emit(mapOf("type" to "error", "code" to code, "message" to (message ?: "")))
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun cancelAll() {
        val s = spec
        stopWork()
        s?.groups?.forEach { File(s.checkpointDir, it.checkpointFile + ".part.mp4").delete() }
        s?.let { File(it.outputPath + ".part.mp4").delete() }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    // ---- notification ----

    private fun manager() = getSystemService(NOTIFICATION_SERVICE) as NotificationManager

    private fun enterForeground(text: String) {
        val n = buildNotification(text, -1)
        if (Build.VERSION.SDK_INT >= 35) {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING)
        } else {
            startForeground(NOTIF_ID, n)
        }
    }

    private fun notify(text: String, percent: Int) {
        manager().notify(NOTIF_ID, buildNotification(text, percent))
    }

    private fun buildNotification(text: String, percent: Int): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(CHANNEL_ID, "Video rendering", NotificationManager.IMPORTANCE_LOW)
            manager().createNotificationChannel(channel)
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        builder.setSmallIcon(applicationInfo.icon)
            .setContentTitle("VideoMilla")
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
        if (percent >= 0) builder.setProgress(100, percent.coerceIn(0, 100), false)
        return builder.build()
    }

    companion object {
        const val ACTION_KEEP_ALIVE = "com.zdmgold.videomilla.KEEP_ALIVE"
        const val ACTION_START = "com.zdmgold.videomilla.START_RENDER"
        const val ACTION_CANCEL = "com.zdmgold.videomilla.CANCEL_RENDER"
        const val EXTRA_SPEC = "specPath"
        const val EXTRA_PREPARING = "preparingText"
        const val EXTRA_RENDERING = "renderingText"
        private const val NOTIF_ID = 4107
        private const val CHANNEL_ID = "render"
    }
}
