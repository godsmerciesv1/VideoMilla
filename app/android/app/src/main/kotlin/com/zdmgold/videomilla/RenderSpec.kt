package com.zdmgold.videomilla

import org.json.JSONArray
import org.json.JSONObject

/** The render spec the Dart side writes (app/lib/core/logic/native_render_spec.dart). Times are milliseconds. */
class Caption(val startMs: Long, val endMs: Long, val text: String)

class Segment(
    val type: String,
    val path: String,
    val durationMs: Long,
    val scale0: Float,
    val scale1: Float,
    val x0: Float,
    val x1: Float,
    val captions: List<Caption>,
) {
    val isStill: Boolean get() = type == "still"
}

/** A voice file, or silence that fills a gap. A set [trimMs] means only that much of the file is used. */
class AudioItem(val kind: String, val path: String, val durationMs: Long, val trimMs: Long?)

class SoundSpec(val path: String, val volume: Float, val fadeMs: Long)

class Group(
    val index: Int,
    val startMs: Long,
    val durationMs: Long,
    val checkpointFile: String,
    val segments: List<Segment>,
    val audio: List<AudioItem>,
    val soundFadeStartMs: Long?,
)

class RenderSpec(
    val width: Int,
    val height: Int,
    val fps: Int,
    val rtl: Boolean,
    val captionStyle: String,
    val fontPaths: List<String>,
    val gradeMatrix: FloatArray,
    val outputPath: String,
    val checkpointDir: String,
    val groups: List<Group>,
    val sound: SoundSpec?,
) {
    val totalMs: Long get() = groups.sumOf { it.durationMs }

    companion object {
        fun parse(text: String): RenderSpec {
            val o = JSONObject(text)
            val matrix = o.getJSONArray("gradeMatrix")
            val grade = FloatArray(16) { i -> if (i < matrix.length()) matrix.getDouble(i).toFloat() else if (i % 5 == 0) 1f else 0f }
            return RenderSpec(
                width = o.getInt("width"),
                height = o.getInt("height"),
                fps = o.getInt("fps"),
                rtl = o.optBoolean("rtl", false),
                captionStyle = o.optString("captionStyle", "bold"),
                fontPaths = strings(o.optJSONArray("fontPaths")),
                gradeMatrix = grade,
                outputPath = o.getString("outputPath"),
                checkpointDir = o.getString("checkpointDir"),
                groups = objects(o.getJSONArray("groups")).map(::group),
                sound = if (o.isNull("sound")) null else o.getJSONObject("sound").let {
                    SoundSpec(it.getString("path"), it.getDouble("volume").toFloat(), it.getLong("fadeMs"))
                },
            )
        }

        private fun group(g: JSONObject) = Group(
            index = g.getInt("index"),
            startMs = g.getLong("startMs"),
            durationMs = g.getLong("durationMs"),
            checkpointFile = g.getString("checkpointFile"),
            segments = objects(g.getJSONArray("segments")).map(::segment),
            audio = objects(g.getJSONArray("audio")).map {
                AudioItem(
                    kind = it.getString("kind"),
                    path = it.getString("path"),
                    durationMs = it.getLong("durationMs"),
                    trimMs = if (it.has("trimMs") && !it.isNull("trimMs")) it.getLong("trimMs") else null,
                )
            },
            soundFadeStartMs = if (g.has("soundFadeStartMs") && !g.isNull("soundFadeStartMs")) g.getLong("soundFadeStartMs") else null,
        )

        private fun segment(s: JSONObject): Segment {
            val m = s.optJSONObject("motion")
            return Segment(
                type = s.getString("type"),
                path = s.getString("path"),
                durationMs = s.getLong("durationMs"),
                scale0 = m?.optDouble("scale0", 1.0)?.toFloat() ?: 1f,
                scale1 = m?.optDouble("scale1", 1.0)?.toFloat() ?: 1f,
                x0 = m?.optDouble("x0", 0.0)?.toFloat() ?: 0f,
                x1 = m?.optDouble("x1", 0.0)?.toFloat() ?: 0f,
                captions = objects(s.optJSONArray("captions")).map {
                    Caption(it.getLong("startMs"), it.getLong("endMs"), it.getString("text"))
                },
            )
        }

        private fun objects(a: JSONArray?): List<JSONObject> = if (a == null) emptyList() else List(a.length()) { a.getJSONObject(it) }

        private fun strings(a: JSONArray?): List<String> = if (a == null) emptyList() else List(a.length()) { a.getString(it) }
    }
}
