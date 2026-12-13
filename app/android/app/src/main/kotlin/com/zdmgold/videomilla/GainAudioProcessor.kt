package com.zdmgold.videomilla

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import java.nio.ByteBuffer

/**
 * Scales 16-bit audio by [volume] and fades it out at the end of the video (the background sound).
 *
 * [itemOffsetMs] is where this piece of the track starts on the group's timeline and [fadeStartMs] where the fade
 * begins on that same timeline (null: no fade in this group). One instance is used for one piece, once.
 */
class GainAudioProcessor(
    private val volume: Float,
    private val itemOffsetMs: Long,
    private val fadeStartMs: Long?,
    private val fadeMs: Long,
) : BaseAudioProcessor() {
    private var framesSeen = 0L

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT) {
            throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        }
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining == 0) return
        val out = replaceOutputBuffer(remaining)
        val channels = inputAudioFormat.channelCount
        val rate = inputAudioFormat.sampleRate
        val frameBytes = 2 * channels
        while (inputBuffer.remaining() >= frameBytes) {
            val gain = gainAt(itemOffsetMs + framesSeen * 1000L / rate)
            for (c in 0 until channels) {
                val scaled = (inputBuffer.getShort() * gain).toInt().coerceIn(-32768, 32767)
                out.putShort(scaled.toShort())
            }
            framesSeen++
        }
        if (inputBuffer.hasRemaining()) out.put(inputBuffer) // a partial frame is passed through untouched
        out.flip()
    }

    private fun gainAt(timeMs: Long): Float {
        val start = fadeStartMs ?: return volume
        if (timeMs < start || fadeMs <= 0) return volume
        val left = 1f - (timeMs - start).toFloat() / fadeMs
        return volume * left.coerceIn(0f, 1f)
    }
}
