package com.example.tilawa_prototype

import android.app.ActivityManager
import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import android.os.Debug
import android.os.Process
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.nio.ByteOrder
import kotlin.math.max
import kotlin.math.min

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "tilawa/device_profiler"
        ).setMethodCallHandler { call, result ->
            if (call.method == "getInfo") {
                result.success(collectAndroidDeviceInfo())
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "tilawa/audio_decoder"
        ).setMethodCallHandler { call, result ->
            if (call.method == "decodeTo16kMono") {
                val path = call.argument<String>("path")
                if (path.isNullOrEmpty()) {
                    result.error("INVALID_ARGS", "Missing file path", null)
                    return@setMethodCallHandler
                }
                Thread {
                    try {
                        val pcmBytes = decodeAudioFileTo16kMonoPcm16(path)
                        runOnUiThread { result.success(pcmBytes) }
                    } catch (e: Exception) {
                        runOnUiThread {
                            result.error("DECODE_ERROR", e.message ?: "Decode failed", null)
                        }
                    }
                }.start()
            } else {
                result.notImplemented()
            }
        }
    }

    private fun collectAndroidDeviceInfo(): Map<String, Any?> {
        val activityManager = getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
        val memInfo = ActivityManager.MemoryInfo()
        val hasMem = activityManager != null
        if (hasMem) {
            activityManager!!.getMemoryInfo(memInfo)
        }
        val pkgVersion = try {
            packageManager.getPackageInfo(packageName, 0).versionName ?: "unknown"
        } catch (_: Exception) {
            "unknown"
        }
        val isEmu = (Build.FINGERPRINT.startsWith("generic")
            || Build.FINGERPRINT.startsWith("unknown")
            || Build.MODEL.contains("google_sdk")
            || Build.MODEL.contains("Emulator")
            || Build.MODEL.contains("Android SDK built for x86")
            || Build.MANUFACTURER.contains("Genymotion")
            || Build.PRODUCT.contains("sdk"))

        return mapOf(
            "deviceModel" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "osVersion" to "Android ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT})",
            "appVersion" to pkgVersion,
            "totalRamBytes" to if (hasMem) memInfo.totalMem else null,
            "availableRamBytes" to if (hasMem) memInfo.availMem else null,
            "nativeHeapBytes" to Debug.getNativeHeapAllocatedSize(),
            "cpuTimeMs" to Process.getElapsedCpuTime(),
            "isEmulator" to isEmu
        )
    }

    private fun decodeAudioFileTo16kMonoPcm16(path: String): ByteArray {
        val extractor = MediaExtractor()
        extractor.setDataSource(path)

        var trackIndex = -1
        var format: MediaFormat? = null
        for (i in 0 until extractor.trackCount) {
            val f = extractor.getTrackFormat(i)
            val mime = f.getString(MediaFormat.KEY_MIME) ?: ""
            if (mime.startsWith("audio/")) {
                trackIndex = i
                format = f
                break
            }
        }
        if (trackIndex < 0 || format == null) {
            extractor.release()
            throw IllegalArgumentException("No audio track found in $path")
        }

        extractor.selectTrack(trackIndex)
        val mime = format.getString(MediaFormat.KEY_MIME)!!
        var sampleRate = if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
            format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        } else 44100
        var channels = if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
            format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        } else 1

        val codec = MediaCodec.createDecoderByType(mime)
        codec.configure(format, null, null, 0)
        codec.start()

        val bufferInfo = MediaCodec.BufferInfo()
        val rawPcmOut = ByteArrayOutputStream()
        var inputDone = false
        var outputDone = false

        try {
            while (!outputDone) {
                if (!inputDone) {
                    val inIdx = codec.dequeueInputBuffer(10_000)
                    if (inIdx >= 0) {
                        val inBuf = codec.getInputBuffer(inIdx)!!
                        val sampleSize = extractor.readSampleData(inBuf, 0)
                        if (sampleSize < 0) {
                            codec.queueInputBuffer(
                                inIdx, 0, 0, 0L,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM
                            )
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(
                                inIdx, 0, sampleSize, extractor.sampleTime, 0
                            )
                            extractor.advance()
                        }
                    }
                }

                val outIdx = codec.dequeueOutputBuffer(bufferInfo, 10_000)
                if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val newFmt = codec.outputFormat
                    if (newFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                        sampleRate = newFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    }
                    if (newFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                        channels = newFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    }
                } else if (outIdx >= 0) {
                    val outBuf = codec.getOutputBuffer(outIdx)
                    if (outBuf != null && bufferInfo.size > 0) {
                        outBuf.position(bufferInfo.offset)
                        outBuf.limit(bufferInfo.offset + bufferInfo.size)
                        val chunk = ByteArray(bufferInfo.size)
                        outBuf.get(chunk)
                        rawPcmOut.write(chunk)
                    }
                    codec.releaseOutputBuffer(outIdx, false)
                    if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                        outputDone = true
                    }
                }
            }
        } finally {
            codec.stop()
            codec.release()
            extractor.release()
        }

        val rawBytes = rawPcmOut.toByteArray()
        val shortBuf = java.nio.ByteBuffer.wrap(rawBytes)
            .order(ByteOrder.LITTLE_ENDIAN)
            .asShortBuffer()
        val totalShorts = shortBuf.remaining()
        val totalFrames = totalShorts / max(1, channels)
        if (totalFrames == 0) return ByteArray(0)

        val mono = FloatArray(totalFrames)
        for (i in 0 until totalFrames) {
            var sum = 0f
            for (ch in 0 until channels) {
                sum += shortBuf.get(i * channels + ch) / 32768f
            }
            mono[i] = sum / channels
        }

        val resampled: FloatArray = if (sampleRate == 16000) {
            mono
        } else {
            val targetLen = ((totalFrames.toLong() * 16000L) / sampleRate).toInt().coerceAtLeast(1)
            val out = FloatArray(targetLen)
            val ratio = (totalFrames - 1).toDouble() / max(1, targetLen - 1).toDouble()
            for (i in 0 until targetLen) {
                val srcPos = i * ratio
                val idx = srcPos.toInt()
                val frac = (srcPos - idx).toFloat()
                val a = mono[idx]
                val b = if (idx + 1 < totalFrames) mono[idx + 1] else a
                out[i] = a + (b - a) * frac
            }
            out
        }

        val outBytes = ByteArray(resampled.size * 2)
        val outBb = java.nio.ByteBuffer.wrap(outBytes).order(ByteOrder.LITTLE_ENDIAN)
        for (s in resampled) {
            val clamped = min(1f, max(-1f, s))
            outBb.putShort((clamped * 32767f).toInt().toShort())
        }
        return outBytes
    }
}
