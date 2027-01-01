package com.chehak.chehak_app

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.BatteryManager
import android.os.Debug
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.StatFs
import android.os.SystemClock
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {
    private val decoderChannelName = "com.chehak.chehak_app/audio_decoder"
    private val healthChannelName = "com.chehak.chehak_app/device_health"
    // Separate executors so long audio decodes never stall device telemetry.
    private val executor = Executors.newSingleThreadExecutor()
    private val decoderExecutor = Executors.newSingleThreadExecutor()
    private val decodeCancelRequested = AtomicBoolean(false)
    private val mainHandler = Handler(Looper.getMainLooper())

    private var lastCpuTimeMs: Long = 0L
    private var lastWallTimeMs: Long = 0L

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.getInsetsController(window, window.decorView)
            .isAppearanceLightStatusBars = true
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, decoderChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "decodeToMonoWav" -> {
                        val inputPath = call.argument<String>("inputPath")
                        val outputPath = call.argument<String>("outputPath")
                        if (inputPath == null || outputPath == null) {
                            result.error("INVALID_ARGS", "inputPath and outputPath are required", null)
                            return@setMethodCallHandler
                        }
                        decodeCancelRequested.set(false)
                        decoderExecutor.execute {
                            try {
                                val info = decodeAudioToMonoWav(inputPath, outputPath)
                                mainHandler.post { result.success(info) }
                            } catch (e: InterruptedException) {
                                mainHandler.post {
                                    result.error("CANCELLED", "Audio decode cancelled", null)
                                }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error("DECODE_ERROR", e.message ?: "Failed to decode audio", null)
                                }
                            }
                        }
                    }
                    "cancelDecode" -> {
                        decodeCancelRequested.set(true)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, healthChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceHealth" -> executeOnIo(result, "HEALTH_ERROR") {
                        readDeviceHealth()
                    }
                    "getAudioInputs" -> executeOnIo(result, "AUDIO_INPUTS_ERROR") {
                        readAudioInputs()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun <T> executeOnIo(
        result: MethodChannel.Result,
        errorCode: String,
        action: () -> T,
    ) {
        executor.execute {
            try {
                val value = action()
                mainHandler.post { result.success(value) }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error(errorCode, e.message ?: "Device query failed", null)
                }
            }
        }
    }

    private fun readDeviceHealth(): Map<String, Any> {
        val batteryIntent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val batteryPct = if (level >= 0 && scale > 0) (level * 100) / scale else -1
        val status = batteryIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val isCharging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL
        val tempTenths = batteryIntent?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) ?: 0
        val tempC = tempTenths / 10.0

        val statFs = StatFs(filesDir.absolutePath)
        val availBytes = statFs.availableBytes
        val totalBytes = statFs.totalBytes

        val runtime = Runtime.getRuntime()
        val jvmUsedBytes = runtime.totalMemory() - runtime.freeMemory()
        val nativeBytes = Debug.getNativeHeapAllocatedSize()
        val appMemoryMb = (jvmUsedBytes + nativeBytes) / (1024.0 * 1024.0)

        val nowWall = SystemClock.elapsedRealtime()
        val nowCpu = Process.getElapsedCpuTime()
        val cores = runtime.availableProcessors().coerceAtLeast(1)
        var cpuPct = 0.0
        if (lastWallTimeMs > 0 && nowWall > lastWallTimeMs) {
            val wallDelta = (nowWall - lastWallTimeMs).toDouble()
            val cpuDelta = (nowCpu - lastCpuTimeMs).toDouble().coerceAtLeast(0.0)
            cpuPct = ((cpuDelta / (wallDelta * cores)) * 100.0).coerceIn(0.0, 100.0)
        }
        lastWallTimeMs = nowWall
        lastCpuTimeMs = nowCpu

        return mapOf(
            "batteryLevel" to batteryPct,
            "isCharging" to isCharging,
            "temperatureC" to tempC,
            "availableStorageBytes" to availBytes,
            "totalStorageBytes" to totalBytes,
            "appMemoryMb" to appMemoryMb,
            "cpuCores" to cores,
            "cpuLoadPercent" to cpuPct,
        )
    }

    private fun readAudioInputs(): List<Map<String, Any>> {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val devices = am.getDevices(AudioManager.GET_DEVICES_INPUTS)
        return devices.map { d ->
            val typeLabel = when (d.type) {
                AudioDeviceInfo.TYPE_BUILTIN_MIC -> "Built-in Mic"
                AudioDeviceInfo.TYPE_WIRED_HEADSET -> "Wired Headset"
                AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "Bluetooth SCO"
                AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET -> "USB Audio"
                AudioDeviceInfo.TYPE_BLE_HEADSET -> "BLE Audio"
                else -> "Input (${d.type})"
            }
            val product = d.productName?.toString()?.trim().orEmpty()
            val label = if (product.isNotEmpty()) "$typeLabel • $product" else typeLabel
            mapOf(
                "id" to d.id.toString(),
                "name" to label,
                "type" to typeLabel,
            )
        }
    }

    private fun decodeAudioToMonoWav(inputPath: String, outputPath: String): Map<String, Any> {
        val extractor = MediaExtractor()
        extractor.setDataSource(inputPath)

        var audioTrackIndex = -1
        var format: MediaFormat? = null
        for (i in 0 until extractor.trackCount) {
            val trackFormat = extractor.getTrackFormat(i)
            val mime = trackFormat.getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith("audio/")) {
                audioTrackIndex = i
                format = trackFormat
                break
            }
        }
        if (audioTrackIndex < 0 || format == null) {
            extractor.release()
            throw IllegalArgumentException("No audio track found in file")
        }

        extractor.selectTrack(audioTrackIndex)
        val mime = format.getString(MediaFormat.KEY_MIME)!!
        var sampleRate = if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
            format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        } else 32000
        var channelCount = if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
            format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        } else 1

        val codec = MediaCodec.createDecoderByType(mime)
        codec.configure(format, null, null, 0)
        codec.start()

        val outFile = File(outputPath)
        outFile.parentFile?.mkdirs()
        val bufferInfo = MediaCodec.BufferInfo()
        var sawInputEOS = false
        var sawOutputEOS = false
        var pcmEncoding = AudioFormat.ENCODING_PCM_16BIT
        if (format.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
            pcmEncoding = format.getInteger(MediaFormat.KEY_PCM_ENCODING)
        }
        var pcmSize = 0L

        // Stream decoded PCM through a buffered writer to avoid thousands of
        // tiny flash writes, then patch the 44-byte WAV header at the end.
        var completed = false
        try {
            BufferedOutputStream(FileOutputStream(outFile), 64 * 1024).use { bos ->
                bos.write(ByteArray(44))
                try {
                    while (!sawOutputEOS) {
                        if (decodeCancelRequested.get()) {
                            throw InterruptedException("Decode cancelled")
                        }
                        if (!sawInputEOS) {
                            val inputIdx = codec.dequeueInputBuffer(10_000)
                            if (inputIdx >= 0) {
                                val inputBuf = codec.getInputBuffer(inputIdx)!!
                                val sampleSize = extractor.readSampleData(inputBuf, 0)
                                if (sampleSize < 0) {
                                    codec.queueInputBuffer(
                                        inputIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM
                                    )
                                    sawInputEOS = true
                                } else {
                                    codec.queueInputBuffer(
                                        inputIdx, 0, sampleSize, extractor.sampleTime, 0
                                    )
                                    extractor.advance()
                                }
                            }
                        }

                        val outputIdx = codec.dequeueOutputBuffer(bufferInfo, 10_000)
                        if (outputIdx >= 0) {
                            val outBuf = codec.getOutputBuffer(outputIdx)
                            if (outBuf != null && bufferInfo.size > 0) {
                                outBuf.position(bufferInfo.offset)
                                outBuf.limit(bufferInfo.offset + bufferInfo.size)
                                val chunk = ByteArray(bufferInfo.size)
                                outBuf.get(chunk)
                                val mono = convertToMonoPcm16(chunk, channelCount, pcmEncoding)
                                bos.write(mono)
                                pcmSize += mono.size
                            }
                            codec.releaseOutputBuffer(outputIdx, false)
                            if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                                sawOutputEOS = true
                            }
                        } else if (outputIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                            val newFormat = codec.outputFormat
                            if (newFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                                sampleRate = newFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                            }
                            if (newFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                                channelCount = newFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                            }
                            if (newFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                                pcmEncoding = newFormat.getInteger(MediaFormat.KEY_PCM_ENCODING)
                            }
                        }
                    }
                } finally {
                    codec.stop()
                    codec.release()
                    extractor.release()
                }
                bos.flush()
            }
            RandomAccessFile(outFile, "rw").use { raf ->
                raf.seek(0)
                raf.write(buildWavHeaderBytes(pcmSize, sampleRate))
            }
            completed = true
        } finally {
            if (!completed && outFile.exists()) {
                outFile.delete()
            }
        }

        val sampleCount = (pcmSize / 2).toInt()
        val durationMs = if (sampleRate > 0) (sampleCount * 1000L) / sampleRate else 0L
        return mapOf(
            "outputPath" to outputPath,
            "sampleRate" to sampleRate,
            "channels" to 1,
            "durationMs" to durationMs,
        )
    }

    private fun convertToMonoPcm16(chunk: ByteArray, channels: Int, pcmEncoding: Int): ByteArray {
        val safeChannels = channels.coerceAtLeast(1)
        return when (pcmEncoding) {
            AudioFormat.ENCODING_PCM_FLOAT -> {
                val bb = ByteBuffer.wrap(chunk).order(ByteOrder.LITTLE_ENDIAN)
                val frameBytes = safeChannels * 4
                val frames = chunk.size / frameBytes
                val monoBuf = ByteArray(frames * 2)
                var outPos = 0
                var pos = 0
                for (f in 0 until frames) {
                    var sum = 0f
                    for (c in 0 until safeChannels) {
                        sum += bb.getFloat(pos + c * 4)
                    }
                    val avg = (sum / safeChannels).coerceIn(-1f, 1f)
                    val s = (avg * 32767f).toInt().coerceIn(-32768, 32767)
                    monoBuf[outPos++] = (s and 0xFF).toByte()
                    monoBuf[outPos++] = ((s shr 8) and 0xFF).toByte()
                    pos += frameBytes
                }
                monoBuf
            }
            AudioFormat.ENCODING_PCM_16BIT -> {
                if (safeChannels == 1) return chunk
                mixMono(chunk, safeChannels)
            }
            else -> throw IllegalStateException("Unsupported PCM encoding: $pcmEncoding")
        }
    }

    private fun mixMono(chunk: ByteArray, channels: Int): ByteArray {
        val bb = ByteBuffer.wrap(chunk).order(ByteOrder.LITTLE_ENDIAN)
        val frameBytes = channels * 2
        val frames = chunk.size / frameBytes
        val monoBuf = ByteArray(frames * 2)
        var outPos = 0
        var pos = 0
        for (f in 0 until frames) {
            var sum = 0
            for (c in 0 until channels) {
                sum += bb.getShort(pos + c * 2).toInt()
            }
            val avg = (sum / channels).coerceIn(-32768, 32767)
            monoBuf[outPos++] = (avg and 0xFF).toByte()
            monoBuf[outPos++] = ((avg shr 8) and 0xFF).toByte()
            pos += frameBytes
        }
        return monoBuf
    }

    private fun buildWavHeaderBytes(pcmDataSize: Long, sampleRate: Int): ByteArray {
        val byteRate = sampleRate * 1 * 16 / 8
        val totalDataLen = pcmDataSize + 36
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray(Charsets.US_ASCII))
        header.putInt(totalDataLen.toInt())
        header.put("WAVE".toByteArray(Charsets.US_ASCII))
        header.put("fmt ".toByteArray(Charsets.US_ASCII))
        header.putInt(16)
        header.putShort(1.toShort())
        header.putShort(1.toShort())
        header.putInt(sampleRate)
        header.putInt(byteRate)
        header.putShort((1 * 16 / 8).toShort())
        header.putShort(16.toShort())
        header.put("data".toByteArray(Charsets.US_ASCII))
        header.putInt(pcmDataSize.toInt())
        return header.array()
    }
}
