package com.zdmgold.videomilla

import android.graphics.Matrix
import android.media.MediaMetadataRetriever
import android.net.Uri
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.Presentation
import androidx.media3.effect.RgbMatrix
import androidx.media3.effect.TextureOverlay
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.effect.MatrixTransformation
import com.google.common.collect.ImmutableList
import java.io.File

/**
 * Turns the spec into Media3 compositions (blueprint F141): one per checkpoint group, plus the final join.
 *
 * A group has a video sequence (a still with its motion, or a clip, each scaled to the output size, graded and
 * captioned), ONE audio sequence of voice files and silence that is exactly as long as the video, and, when the
 * person chose one, a background-sound sequence.
 */
object CompositionBuilder {
    fun group(spec: RenderSpec, g: Group): Composition {
        val typeface = CaptionOverlay.loadTypeface(spec.fontPaths)
        val sequences = ArrayList<EditedMediaItemSequence>()
        // Effects are given the time since the start of the group, not of their own picture or clip, so each
        // segment is told where it starts. Without this only the first segment of a group moves and has captions.
        var startsAtUs = 0L
        val video = g.segments.map { s ->
            val item = segmentItem(spec, s, typeface, startsAtUs)
            startsAtUs += s.durationMs * 1000
            item
        }
        sequences.add(EditedMediaItemSequence.Builder(video).build())

        val voices = g.audio.map { audioItem(it) }
        if (voices.isNotEmpty()) sequences.add(EditedMediaItemSequence.Builder(voices).build())

        val sound = spec.sound
        if (sound != null) {
            val items = soundItems(sound, g)
            if (items.isNotEmpty()) sequences.add(EditedMediaItemSequence.Builder(items).build())
        }
        return Composition.Builder(sequences).build()
    }

    /** The final video: the group files one after another. */
    fun join(files: List<File>): Composition {
        val items = files.map { EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(it))).build() }
        return Composition.Builder(EditedMediaItemSequence.Builder(items).build()).build()
    }

    private fun segmentItem(spec: RenderSpec, s: Segment, typeface: android.graphics.Typeface, startUs: Long): EditedMediaItem {
        val video = ArrayList<Effect>()
        video.add(Presentation.createForWidthAndHeight(spec.width, spec.height, Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP))
        if (s.isStill) video.add(zoom(s, startUs))
        gradeEffect(spec.gradeMatrix)?.let { video.add(it) }
        if (s.captions.isNotEmpty()) {
            val overlay: TextureOverlay = CaptionOverlay(s.captions, spec.width, spec.height, spec.captionStyle, spec.rtl, typeface, startUs)
            video.add(OverlayEffect(ImmutableList.of(overlay)))
        }

        val uri = Uri.fromFile(File(s.path))
        val mediaItem = if (s.isStill) {
            MediaItem.Builder().setUri(uri).setImageDurationMs(s.durationMs).build()
        } else {
            // A clip plays for its planned length only, so the voices stay in step with the pictures.
            MediaItem.Builder().setUri(uri)
                .setClippingConfiguration(MediaItem.ClippingConfiguration.Builder().setEndPositionMs(s.durationMs).build())
                .build()
        }
        val builder = EditedMediaItem.Builder(mediaItem)
            .setFrameRate(spec.fps)
            .setEffects(Effects(listOf(), video))
        if (!s.isStill) builder.setRemoveAudio(true) // the provider's own audio is never used
        return builder.build()
    }

    /** Slow zoom or pan: scale and sideways shift as a function of the presentation time. */
    private fun zoom(s: Segment, startUs: Long): Effect {
        val duration = s.durationMs.toFloat()
        return MatrixTransformation { presentationTimeUs ->
            val t = ((presentationTimeUs - startUs) / 1000f / duration).coerceIn(0f, 1f)
            val scale = s.scale0 + (s.scale1 - s.scale0) * t
            val shift = (s.x0 + (s.x1 - s.x0) * t) * 2f // normalized coordinates span 2 across the width
            Matrix().apply {
                postScale(scale, scale)
                postTranslate(shift, 0f)
            }
        }
    }

    private fun gradeEffect(m: FloatArray): Effect? {
        val identity = floatArrayOf(1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f)
        if (m.size == 16 && m.indices.all { kotlin.math.abs(m[it] - identity[it]) < 1e-4f }) return null
        return RgbMatrix { _, _ -> m }
    }

    private fun audioItem(a: AudioItem): EditedMediaItem {
        val item = MediaItem.Builder().setUri(Uri.fromFile(File(a.path)))
        val trim = a.trimMs
        if (trim != null) {
            item.setClippingConfiguration(MediaItem.ClippingConfiguration.Builder().setEndPositionMs(trim).build())
        }
        return EditedMediaItem.Builder(item.build()).build()
    }

    /**
     * The background track for this group, as clipped pieces: the track carries on where the previous group left
     * off, restarts when it ends, and fades out only in the last group. A piece is played at [SoundSpec.volume].
     */
    private fun soundItems(sound: SoundSpec, g: Group): List<EditedMediaItem> {
        val length = trackLengthMs(sound.path) ?: return emptyList()
        if (length <= 0) return emptyList()
        val uri = Uri.fromFile(File(sound.path))
        val items = ArrayList<EditedMediaItem>()
        var position = g.startMs % length
        var filled = 0L
        while (filled < g.durationMs && items.size < 500) {
            val take = minOf(length - position, g.durationMs - filled)
            if (take <= 0) break
            val clip = MediaItem.ClippingConfiguration.Builder()
                .setStartPositionMs(position)
                .setEndPositionMs(position + take)
                .build()
            val gain = GainAudioProcessor(sound.volume, filled, g.soundFadeStartMs, sound.fadeMs)
            items.add(
                EditedMediaItem.Builder(MediaItem.Builder().setUri(uri).setClippingConfiguration(clip).build())
                    .setEffects(Effects(listOf(gain), listOf()))
                    .build(),
            )
            filled += take
            position = 0
        }
        return items
    }

    private fun trackLengthMs(path: String): Long? {
        val r = MediaMetadataRetriever()
        return try {
            r.setDataSource(path)
            r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
        } catch (_: Exception) {
            null
        } finally {
            r.release()
        }
    }
}
