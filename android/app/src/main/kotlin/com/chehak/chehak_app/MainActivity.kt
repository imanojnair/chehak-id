package com.chehak.chehak_app

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.BatteryManager
import android.os.Build
import android.os.Debug
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.StatFs
import android.os.SystemClock
import android.view.View
import android.view.WindowInsetsController
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val decoderChannelName = "com.chehak.chehak_app/audio_decoder"
    private val healthChannelName = "com.chehak.chehak_app/device_health"
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var lastCpuTimeMs: Long = 0L
    private var lastWallTimeMs: Long = 0L

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.insetsController?.setSystemBarsAppearance(
                WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS,
                WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS,
            )
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility =
                window.decorView.systemUiVisibility or View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, decoderChannelName)
            .setMethodCallHandler { call, result ->
                if (call.method == "decodeToMonoWav") {
                    val inputPath = call.argument<String>("inputPath")
                    val outputPath = call.argument<String>("outputPath")
                    if (inputPath == null || outputPath == null) {
                        result.error("INVALID_ARGS", "inputPath and outputPath are required", null)
                        return@setMethodCallHandler
                    }
                    executor.execute {
                        try {
                            val info = decodeAudioToMonoWav(inputPath, outputPath)
                            mainHandler.post { result.success(info) }
                        } catch (e: Exception) {
                            mainHandler.post {
                                result.error("DECODE_ERROR", e.message ?: "Failed to decode audio", null)
                            }
                        }
                    }
                } else {
                    result.notImplemented()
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

        val pcmOut = ByteArrayOutputStream()
        val bufferInfo = MediaCodec.BufferInfo()
        var sawInputEOS = false
        var sawOutputEOS = false

        try {
            while (!sawOutputEOS) {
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
                        writeMonoSamples(chunk, channelCount, pcmOut)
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
                }
            }
        } finally {
            codec.stop()
            codec.release()
            extractor.release()
        }

        val monoBytes = pcmOut.toByteArray()
        val outFile = File(outputPath)
        outFile.parentFile?.mkdirs()
        FileOutputStream(outFile).use { fos ->
            writeWavHeader(fos, monoBytes.size, sampleRate, 1, 16)
            fos.write(monoBytes)
        }

        val sampleCount = monoBytes.size / 2
        val durationMs = (sampleCount * 1000L) / sampleRate
        return mapOf(
            "outputPath" to outputPath,
            "sampleRate" to sampleRate,
            "channels" to 1,
            "durationMs" to durationMs,
        )
    }

    private fun writeMonoSamples(chunk: ByteArray, channels: Int, out: ByteArrayOutputStream) {
        if (channels <= 1) {
            out.write(chunk)
            return
        }
        val bb = ByteBuffer.wrap(chunk).order(ByteOrder.LITTLE_ENDIAN)
        val monoBuf = ByteArray(chunk.size / channels)
        var outPos = 0
        val frameBytes = channels * 2
        var pos = 0
        while (pos + frameBytes <= chunk.size) {
            var sum = 0
            for (c in 0 until channels) {
                sum += bb.getShort(pos + c * 2).toInt()
            }
            val avg = (sum / channels).coerceIn(-32768, 32767).toShort()
            monoBuf[outPos++] = (avg.toInt() and 0xFF).toByte()
            monoBuf[outPos++] = ((avg.toInt() shr 8) and 0xFF).toByte()
            pos += frameBytes
        }
        out.write(monoBuf, 0, outPos)
    }

    private fun writeWavHeader(
        out: FileOutputStream,
        pcmDataSize: Int,
        sampleRate: Int,
        channels: Int,
        bitsPerSample: Int,
    ) {
        val byteRate = sampleRate * channels * bitsPerSample / 8
        val totalDataLen = pcmDataSize + 36
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray(Charsets.US_ASCII))
        header.putInt(totalDataLen)
        header.put("WAVE".toByteArray(Charsets.US_ASCII))
        header.put("fmt ".toByteArray(Charsets.US_ASCII))
        header.putInt(16)
        header.putShort(1.toShort())
        header.putShort(channels.toShort())
        header.putInt(sampleRate)
        header.putInt(byteRate)
        header.putShort((channels * bitsPerSample / 8).toShort())
        header.putShort(bitsPerSample.toShort())
        header.put("data".toByteArray(Charsets.US_ASCII))
        header.putInt(pcmDataSize)
        out.write(header.array())
    }
}
