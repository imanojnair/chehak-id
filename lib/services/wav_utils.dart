import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

/// Parsed `fmt `/`data` chunk metadata of a WAV file.
///
/// Lets streaming decoders (file analysis, FLAC conversion) work from the
/// file directly instead of loading the whole payload into memory.
class WavHeaderInfo {
  final int audioFormat;
  final int numChannels;
  final int sampleRate;
  final int bitsPerSample;

  /// Byte offset of the `data` chunk payload.
  final int dataOffset;

  /// Payload size in bytes, clamped to the file size when known.
  final int dataLength;

  const WavHeaderInfo({
    required this.audioFormat,
    required this.numChannels,
    required this.sampleRate,
    required this.bitsPerSample,
    required this.dataOffset,
    required this.dataLength,
  });

  int get frameSize => (bitsPerSample ~/ 8) * numChannels;

  int get totalFrames => frameSize <= 0 ? 0 : dataLength ~/ frameSize;
}

abstract final class WavUtils {
  static const int targetSampleRate = 32000;

  /// Opens a streaming mono PCM16 WAV sink. The 44-byte header is patched
  /// when [close] is called, so captures do not retain an entire session in RAM.
  static Future<WavStreamWriter> openWavStream(
    String path, {
    int sampleRate = targetSampleRate,
  }) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    final raf = await file.open(mode: FileMode.write);
    await raf.writeFrom(
      buildPcm16WavHeader(dataLength: 0, sampleRate: sampleRate),
    );
    return WavStreamWriter(file, raf, sampleRate);
  }

  /// Encodes mono little-endian 16-bit PCM bytes into an RFC 9639 lossless FLAC stream.
  ///
  /// For long recordings prefer [FlacFrameBuilder], which produces identical
  /// frames incrementally so encoding can be streamed block-by-block.
  static Uint8List encodePcm16AsFlac(
    Uint8List pcmBytes, {
    int sampleRate = targetSampleRate,
  }) {
    final totalSamples = pcmBytes.length ~/ 2;
    final builder = FlacFrameBuilder(
      sampleRate: sampleRate,
      totalSamples: totalSamples,
    );
    final out = BytesBuilder(copy: false);
    out.add(builder.headerBytes());

    var sampleOffset = 0;
    var frameIndex = 0;
    while (sampleOffset < totalSamples) {
      final blockSamples = math.min(
        FlacFrameBuilder.fixedBlockSize,
        totalSamples - sampleOffset,
      );
      out.add(
        builder.buildFrame(
          frameIndex,
          blockSamples,
          pcmBytes,
          sampleOffset * 2,
        ),
      );
      sampleOffset += blockSamples;
      frameIndex++;
    }

    return out.toBytes();
  }

  static void _writeFlacUtf8Int(BytesBuilder out, int value) {
    if (value < 0x80) {
      out.addByte(value);
    } else if (value < 0x800) {
      out.addByte(0xC0 | (value >> 6));
      out.addByte(0x80 | (value & 0x3F));
    } else if (value < 0x10000) {
      out.addByte(0xE0 | (value >> 12));
      out.addByte(0x80 | ((value >> 6) & 0x3F));
      out.addByte(0x80 | (value & 0x3F));
    } else if (value < 0x200000) {
      out.addByte(0xF0 | (value >> 18));
      out.addByte(0x80 | ((value >> 12) & 0x3F));
      out.addByte(0x80 | ((value >> 6) & 0x3F));
      out.addByte(0x80 | (value & 0x3F));
    } else if (value < 0x4000000) {
      out.addByte(0xF8 | (value >> 24));
      out.addByte(0x80 | ((value >> 18) & 0x3F));
      out.addByte(0x80 | ((value >> 12) & 0x3F));
      out.addByte(0x80 | ((value >> 6) & 0x3F));
      out.addByte(0x80 | (value & 0x3F));
    } else {
      out.addByte(0xFC | (value >> 30));
      out.addByte(0x80 | ((value >> 24) & 0x3F));
      out.addByte(0x80 | ((value >> 18) & 0x3F));
      out.addByte(0x80 | ((value >> 12) & 0x3F));
      out.addByte(0x80 | ((value >> 6) & 0x3F));
      out.addByte(0x80 | (value & 0x3F));
    }
  }

  static int _crc8Flac(Uint8List bytes) {
    var crc = 0;
    for (final b in bytes) {
      crc ^= b;
      for (var bit = 0; bit < 8; bit++) {
        crc = ((crc & 0x80) != 0)
            ? ((crc << 1) ^ 0x07) & 0xFF
            : (crc << 1) & 0xFF;
      }
    }
    return crc;
  }

  static int _crc16Flac(Uint8List bytes) {
    var crc = 0;
    for (final b in bytes) {
      crc ^= (b << 8);
      for (var bit = 0; bit < 8; bit++) {
        crc = ((crc & 0x8000) != 0)
            ? ((crc << 1) ^ 0x8005) & 0xFFFF
            : (crc << 1) & 0xFFFF;
      }
    }
    return crc;
  }

  static Uint8List buildWavHeader({
    required int dataLength,
    required int sampleRate,
    int channels = 1,
    int bitsPerSample = 16,
  }) {
    final byteRate = sampleRate * channels * bitsPerSample ~/ 8;
    final blockAlign = channels * bitsPerSample ~/ 8;
    final header = ByteData(44);
    // "RIFF"
    header.setUint8(0, 0x52);
    header.setUint8(1, 0x49);
    header.setUint8(2, 0x46);
    header.setUint8(3, 0x46);
    header.setUint32(4, 36 + dataLength, Endian.little);
    // "WAVE"
    header.setUint8(8, 0x57);
    header.setUint8(9, 0x41);
    header.setUint8(10, 0x56);
    header.setUint8(11, 0x45);
    // "fmt "
    header.setUint8(12, 0x66);
    header.setUint8(13, 0x6D);
    header.setUint8(14, 0x74);
    header.setUint8(15, 0x20);
    header.setUint32(16, 16, Endian.little); // PCM fmt chunk size
    header.setUint16(20, 1, Endian.little); // PCM format
    header.setUint16(22, channels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, blockAlign, Endian.little);
    header.setUint16(34, bitsPerSample, Endian.little);
    // "data"
    header.setUint8(36, 0x64);
    header.setUint8(37, 0x61);
    header.setUint8(38, 0x74);
    header.setUint8(39, 0x61);
    header.setUint32(40, dataLength, Endian.little);
    return header.buffer.asUint8List();
  }

  static Uint8List buildPcm16WavHeader({
    required int dataLength,
    required int sampleRate,
  }) => buildWavHeader(
    dataLength: dataLength,
    sampleRate: sampleRate,
    channels: 1,
    bitsPerSample: 16,
  );

  static Uint8List float32ToPcm16Bytes(Float32List samples) {
    final bytes = Uint8List(samples.length * 2);
    final pcm = bytes.buffer.asInt16List(bytes.offsetInBytes, samples.length);
    for (var i = 0; i < samples.length; i++) {
      final clamped = samples[i].clamp(-1.0, 1.0);
      pcm[i] = (clamped * 32767.0).round().clamp(-32768, 32767);
    }
    return bytes;
  }

  static Float32List pcm16BytesToFloat32(Uint8List bytes) {
    final count = bytes.length ~/ 2;
    final out = Float32List(count);
    for (var i = 0; i < count; i++) {
      final offset = i * 2;
      final unsignedSample = bytes[offset] | (bytes[offset + 1] << 8);
      final signedSample = unsignedSample >= 0x8000
          ? unsignedSample - 0x10000
          : unsignedSample;
      out[i] = signedSample / 32768.0;
    }
    return out;
  }

  /// Parses a WAV header (`fmt `/`data` chunks) from the first bytes of a file.
  ///
  /// Returns `null` when the prefix is too short to decide, so callers can
  /// read more bytes and retry; throws [FormatException] for definitively
  /// invalid files. [fileSize], when known, clamps the `data` chunk size and
  /// allows reporting a missing data chunk.
  static WavHeaderInfo? tryParseWavHeader(Uint8List prefix, {int? fileSize}) {
    if (prefix.length < 12) {
      if (fileSize != null && fileSize < 12) {
        throw const FormatException(
          'File is too small to be a valid WAV file.',
        );
      }
      return null;
    }
    final riff = String.fromCharCodes(prefix.sublist(0, 4));
    final wave = String.fromCharCodes(prefix.sublist(8, 12));
    if (riff != 'RIFF' || wave != 'WAVE') {
      throw const FormatException('Invalid WAV header (missing RIFF/WAVE).');
    }

    final bd = ByteData.sublistView(prefix);
    int offset = 12;
    int audioFormat = 1;
    int numChannels = 1;
    int sampleRate = 32000;
    int bitsPerSample = 16;

    while (offset + 8 <= prefix.length) {
      final chunkId = String.fromCharCodes(prefix.sublist(offset, offset + 4));
      final chunkSize = bd.getUint32(offset + 4, Endian.little);
      final payloadStart = offset + 8;

      if (chunkId == 'fmt ' && payloadStart + 16 <= prefix.length) {
        audioFormat = bd.getUint16(payloadStart, Endian.little);
        numChannels = bd.getUint16(payloadStart + 2, Endian.little);
        sampleRate = bd.getUint32(payloadStart + 4, Endian.little);
        bitsPerSample = bd.getUint16(payloadStart + 14, Endian.little);
      } else if (chunkId == 'data') {
        if (numChannels <= 0 || sampleRate <= 0) {
          throw const FormatException(
            'Invalid WAV channel count or sample rate.',
          );
        }
        final dataLength = fileSize == null
            ? chunkSize
            : math.min(chunkSize, fileSize - payloadStart);
        return WavHeaderInfo(
          audioFormat: audioFormat,
          numChannels: numChannels,
          sampleRate: sampleRate,
          bitsPerSample: bitsPerSample,
          dataOffset: payloadStart,
          dataLength: dataLength,
        );
      }

      // Chunks are word-aligned (even byte boundary); a chunk extending past
      // the prefix means more bytes are needed to continue the walk.
      final nextOffset = payloadStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
      if (nextOffset > prefix.length) return null;
      offset = nextOffset;
    }

    if (fileSize != null && prefix.length >= fileSize) {
      throw const FormatException('WAV file contains no audio data chunk.');
    }
    return null;
  }

  /// Decodes [frameCount] interleaved WAV frames into mono normalized float32
  /// samples (per-frame channel average), matching the historical whole-file
  /// decoder semantics.
  static Float32List decodeFramesToMono(
    Uint8List bytes,
    int frameCount,
    WavHeaderInfo header,
  ) {
    final bd = ByteData.sublistView(bytes);
    final out = Float32List(frameCount);
    final bytesPerSample = header.bitsPerSample ~/ 8;
    for (var i = 0; i < frameCount; i++) {
      double sum = 0.0;
      final frameStart = i * header.frameSize;
      for (var c = 0; c < header.numChannels; c++) {
        sum += readSampleValue(
          bd,
          frameStart + c * bytesPerSample,
          header.audioFormat,
          header.bitsPerSample,
        );
      }
      out[i] = sum / header.numChannels;
    }
    return out;
  }

  /// Reads one normalized float32 sample (PCM 8/16/24/32 or IEEE Float32).
  static double readSampleValue(
    ByteData bd,
    int pos,
    int audioFormat,
    int bitsPerSample,
  ) {
    if (audioFormat == 3 && bitsPerSample == 32) {
      return bd.getFloat32(pos, Endian.little).clamp(-1.0, 1.0);
    }
    switch (bitsPerSample) {
      case 8:
        return (bd.getUint8(pos) - 128) / 128.0;
      case 16:
        return bd.getInt16(pos, Endian.little) / 32768.0;
      case 24:
        final b0 = bd.getUint8(pos);
        final b1 = bd.getUint8(pos + 1);
        final b2 = bd.getUint8(pos + 2);
        var value = b0 | (b1 << 8) | (b2 << 16);
        if ((value & 0x800000) != 0) {
          value |= ~0xFFFFFF;
        }
        return value / 8388608.0;
      case 32:
        return bd.getInt32(pos, Endian.little) / 2147483648.0;
      default:
        throw FormatException('Unsupported WAV bit depth: $bitsPerSample');
    }
  }

  static Float32List resampleLinear(
    Float32List input,
    int srcRate,
    int dstRate,
  ) {
    if (srcRate == dstRate || input.isEmpty) return input;
    final ratio = srcRate / dstRate;
    final outLength = (input.length / ratio).ceil();
    final out = Float32List(outLength);
    for (var i = 0; i < outLength; i++) {
      final srcIdx = i * ratio;
      final i0 = srcIdx.floor();
      final i1 = math.min(i0 + 1, input.length - 1);
      final frac = srcIdx - i0;
      out[i] = input[i0] * (1.0 - frac) + input[i1] * frac;
    }
    return out;
  }

  /// Creates a peak-normalized temporary WAV copy for louder playback without
  /// modifying the original scientific recording on disk.
  /// Returns [sourcePath] unchanged for non-WAV files, already-loud audio, or
  /// when the temporary copy cannot be written.
  /// Creates a peak-normalized temporary WAV copy of a quiet clip (`.wav` or
  /// Chehak-encoded `.flac`) for playback so birdsong is clearly audible
  /// without modifying the original recording.
  static Future<String> prepareLoudPlaybackPath(
    String sourcePath, {
    String? tempDirectoryPath,
  }) async {
    final lower = sourcePath.toLowerCase();
    final isWav = lower.endsWith('.wav');
    final isFlac = lower.endsWith('.flac');
    if (!isWav && !isFlac) return sourcePath;
    try {
      final src = File(sourcePath);
      if (!await src.exists()) return sourcePath;
      final size = await src.length();
      // Skip very large full-session files (> 25 MB) to keep playback snappy.
      if (size <= 44 || size > 25 * 1024 * 1024) return sourcePath;

      final tempDir = tempDirectoryPath ?? Directory.systemTemp.path;
      final pathHash = sourcePath.hashCode.toUnsigned(32).toRadixString(16);
      final outPath =
          '$tempDir${Platform.pathSeparator}chehak_play_$pathHash.wav';
      return await _normalizeAudioFileInIsolate(sourcePath, outPath, isFlac);
    } catch (_) {
      return sourcePath;
    }
  }

  static Future<String> _normalizeAudioFileInIsolate(
    String sourcePath,
    String outPath,
    bool isFlac,
  ) {
    return Isolate.run(() {
      try {
        final rawBytes = File(sourcePath).readAsBytesSync();
        final bytes = isFlac ? _decodeChehakFlacToWav(rawBytes) : rawBytes;
        if (bytes == null || bytes.length <= 44) return sourcePath;
        // Locate 'fmt ' and 'data' chunks; only normalize 16-bit integer PCM.
        var offset = 12;
        var dataOffset = -1;
        var dataSize = 0;
        var audioFormat = 0;
        var bitsPerSample = 0;
        while (offset + 8 <= bytes.length) {
          final id = String.fromCharCodes(
            bytes.sublist(offset, offset + 4),
          );
          final chunkLen = ByteData.sublistView(
            bytes,
            offset + 4,
            offset + 8,
          ).getUint32(0, Endian.little);
          if (id == 'fmt ' && chunkLen >= 16 && offset + 24 <= bytes.length) {
            final fmt = ByteData.sublistView(
              bytes,
              offset + 8,
              offset + 24,
            );
            audioFormat = fmt.getUint16(0, Endian.little);
            bitsPerSample = fmt.getUint16(14, Endian.little);
          } else if (id == 'data') {
            dataOffset = offset + 8;
            dataSize = math.min(chunkLen, bytes.length - dataOffset);
          }
          offset += 8 + chunkLen + (chunkLen.isOdd ? 1 : 0);
        }
        if (audioFormat != 1 || bitsPerSample != 16) return sourcePath;
        if (dataOffset < 0 || dataSize < 2) return sourcePath;

        final outBytes = isFlac ? bytes : Uint8List.fromList(bytes);
        final pcm = ByteData.sublistView(
          outBytes,
          dataOffset,
          dataOffset + dataSize,
        );
        final sampleCount = dataSize ~/ 2;
        var peak = 0;
        for (var i = 0; i < sampleCount; i++) {
          final s = pcm.getInt16(i * 2, Endian.little).abs();
          if (s > peak) peak = s;
        }
        // If virtually silent (< -50 dBFS) or already loud (> -3 dBFS), skip.
        if (peak < 100 || peak > 23000) return sourcePath;

        const targetPeak = 29500.0; // ~0.90 full scale
        final gain = math.min(targetPeak / peak, 20.0); // cap at +26 dB
        for (var i = 0; i < sampleCount; i++) {
          final v = (pcm.getInt16(i * 2, Endian.little) * gain).round().clamp(
            -32768,
            32767,
          );
          pcm.setInt16(i * 2, v, Endian.little);
        }
        final out = File(outPath);
        out.parent.createSync(recursive: true);
        out.writeAsBytesSync(outBytes, flush: true);
        return outPath;
      } catch (_) {
        return sourcePath;
      }
    });
  }

  /// Decodes mono 16-bit PCM FLAC files produced by [FlacFrameBuilder]
  /// (CONSTANT and VERBATIM subframes) into a standard RIFF WAV byte buffer.
  /// Returns `null` for unsupported/third-party FLAC streams.
  static Uint8List? _decodeChehakFlacToWav(Uint8List flac) {
    if (flac.length < 42) return null;
    // Check "fLaC" magic + last-metadata-block STREAMINFO (0x80, 0x00, 0x00, 0x22).
    if (flac[0] != 0x66 ||
        flac[1] != 0x4C ||
        flac[2] != 0x61 ||
        flac[3] != 0x43 ||
        flac[4] != 0x80 ||
        flac[5] != 0x00 ||
        flac[6] != 0x00 ||
        flac[7] != 0x22) {
      return null;
    }
    final sampleRate =
        (flac[18] << 12) | (flac[19] << 4) | ((flac[20] >> 4) & 0x0F);
    if (sampleRate <= 0) return null;

    var pos = 42;
    final pcmOut = BytesBuilder(copy: false);
    while (pos < flac.length) {
      if (pos + 5 > flac.length) return null;
      if (flac[pos] != 0xFF || flac[pos + 1] != 0xF8) return null;
      final bsCode = (flac[pos + 2] >> 4) & 0x0F;
      pos += 4; // sync(2) + bs/sr(1) + ch/bps(1)

      // Skip UTF-8 coded frame index.
      if (pos >= flac.length) return null;
      final first = flac[pos++];
      int extraBytes;
      if ((first & 0x80) == 0) {
        extraBytes = 0;
      } else if ((first & 0xE0) == 0xC0) {
        extraBytes = 1;
      } else if ((first & 0xF0) == 0xE0) {
        extraBytes = 2;
      } else if ((first & 0xF8) == 0xF0) {
        extraBytes = 3;
      } else if ((first & 0xFC) == 0xF8) {
        extraBytes = 4;
      } else if ((first & 0xFE) == 0xFC) {
        extraBytes = 5;
      } else {
        return null;
      }
      if (pos + extraBytes > flac.length) return null;
      pos += extraBytes;

      int blockSamples;
      if (bsCode == 0x0C) {
        blockSamples = FlacFrameBuilder.fixedBlockSize;
      } else if (bsCode == 0x07) {
        if (pos + 2 > flac.length) return null;
        blockSamples = ((flac[pos] << 8) | flac[pos + 1]) + 1;
        pos += 2;
      } else {
        return null;
      }

      if (pos + 2 > flac.length) return null;
      pos += 1; // CRC-8
      final subframeHeader = flac[pos++];
      if (subframeHeader == 0x00) {
        // CONSTANT subframe: 1 big-endian int16 sample repeated blockSamples times.
        if (pos + 2 > flac.length) return null;
        final hi = flac[pos++];
        final lo = flac[pos++];
        final repeated = Uint8List(blockSamples * 2);
        for (var i = 0; i < blockSamples; i++) {
          repeated[i * 2] = lo;
          repeated[i * 2 + 1] = hi;
        }
        pcmOut.add(repeated);
      } else if (subframeHeader == 0x02) {
        // VERBATIM subframe: blockSamples big-endian int16 samples.
        final byteCount = blockSamples * 2;
        if (pos + byteCount > flac.length) return null;
        final swapped = Uint8List(byteCount);
        for (var i = 0; i < blockSamples; i++) {
          swapped[i * 2] = flac[pos + i * 2 + 1];
          swapped[i * 2 + 1] = flac[pos + i * 2];
        }
        pos += byteCount;
        pcmOut.add(swapped);
      } else {
        return null;
      }
      if (pos + 2 > flac.length) return null;
      pos += 2; // CRC-16 footer
    }

    final pcmBytes = pcmOut.toBytes();
    final header = ByteData(44);
    final headerBytes = header.buffer.asUint8List();
    headerBytes.setAll(0, const [0x52, 0x49, 0x46, 0x46]); // RIFF
    header.setUint32(4, 36 + pcmBytes.length, Endian.little);
    headerBytes.setAll(8, const [0x57, 0x41, 0x56, 0x45]); // WAVE
    headerBytes.setAll(12, const [0x66, 0x6D, 0x74, 0x20]); // fmt 
    header.setUint32(16, 16, Endian.little); // PCM chunk size
    header.setUint16(20, 1, Endian.little); // PCM format
    header.setUint16(22, 1, Endian.little); // Mono
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, sampleRate * 2, Endian.little); // byte rate
    header.setUint16(32, 2, Endian.little); // block align
    header.setUint16(34, 16, Endian.little); // bits per sample
    headerBytes.setAll(36, const [0x64, 0x61, 0x74, 0x61]); // data
    header.setUint32(40, pcmBytes.length, Endian.little);

    final wav = Uint8List(44 + pcmBytes.length);
    wav.setAll(0, headerBytes);
    wav.setAll(44, pcmBytes);
    return wav;
  }
}

/// Incremental FLAC frame builder for mono 16-bit PCM.
///
/// Produces byte-identical output to [WavUtils.encodePcm16AsFlac] but lets
/// callers stream long recordings block-by-block (capture WAV, ring buffer,
/// worker isolate) without materializing the whole encoded file in RAM.
class FlacFrameBuilder {
  FlacFrameBuilder({required this.sampleRate, required int totalSamples})
    : _totalSamples = totalSamples {
    if (totalSamples <= fixedBlockSize) {
      minBlockSize = math.max(16, totalSamples);
      maxBlockSize = math.max(16, totalSamples);
    } else {
      maxBlockSize = fixedBlockSize;
      final remainder = totalSamples % fixedBlockSize;
      final lastBlockSize = remainder == 0 ? fixedBlockSize : remainder;
      minBlockSize = math.max(16, lastBlockSize);
    }
  }

  static const int fixedBlockSize = 4096;

  static const Map<int, int> _sampleRateCodes = {
    88200: 0x01,
    176400: 0x02,
    192000: 0x03,
    8000: 0x04,
    16000: 0x05,
    22050: 0x06,
    24000: 0x07,
    32000: 0x08,
    44100: 0x09,
    48000: 0x0A,
    96000: 0x0B,
  };

  final int sampleRate;
  final int _totalSamples;

  /// Block-size range advertised in STREAMINFO (same rules the historical
  /// whole-file encoder used).
  late final int minBlockSize;
  late final int maxBlockSize;

  /// "fLaC" stream marker + STREAMINFO metadata block.
  Uint8List headerBytes() {
    const int bitsPerSample = 16;
    const int channels = 1;

    final out = BytesBuilder(copy: false);
    // "fLaC" stream marker + last-metadata-block STREAMINFO (34 bytes).
    out.add(const [0x66, 0x4C, 0x61, 0x43, 0x80, 0x00, 0x00, 0x22]);

    final streamInfo = Uint8List(34);
    final siData = ByteData.view(streamInfo.buffer);
    siData.setUint16(0, minBlockSize, Endian.big);
    siData.setUint16(2, maxBlockSize, Endian.big);
    // Bytes 4..9 = 0 (minFrameSize/maxFrameSize unknown).
    streamInfo[10] = (sampleRate >> 12) & 0xFF;
    streamInfo[11] = (sampleRate >> 4) & 0xFF;
    streamInfo[12] =
        ((sampleRate & 0xF) << 4) |
        (((channels - 1) & 0x7) << 1) |
        (((bitsPerSample - 1) >> 4) & 0x1);
    streamInfo[13] =
        (((bitsPerSample - 1) & 0xF) << 4) | ((_totalSamples >> 32) & 0xF);
    streamInfo[14] = (_totalSamples >> 24) & 0xFF;
    streamInfo[15] = (_totalSamples >> 16) & 0xFF;
    streamInfo[16] = (_totalSamples >> 8) & 0xFF;
    streamInfo[17] = _totalSamples & 0xFF;
    // Bytes 18..33 remain zero (uncomputed MD5 per RFC 9639).
    out.add(streamInfo);
    return out.toBytes();
  }

  /// Builds one complete frame (header, CRC-8, subframe, CRC-16 footer).
  ///
  /// [pcmBytes] holds little-endian PCM16 samples; [byteOffset] points at the
  /// first sample of the block and [blockSamples] is the block length.
  Uint8List buildFrame(
    int frameIndex,
    int blockSamples,
    Uint8List pcmBytes,
    int byteOffset,
  ) {
    final frame = BytesBuilder(copy: false);

    // Frame sync (14 bits) + reserved (0) + fixed blocking strategy (0).
    frame.addByte(0xFF);
    frame.addByte(0xF8);

    final sampleRateCode = _sampleRateCodes[sampleRate] ?? 0x00;

    final isStandard4096 = blockSamples == fixedBlockSize;
    final blockSizeCode = isStandard4096 ? 0x0C : 0x07;
    frame.addByte((blockSizeCode << 4) | sampleRateCode);
    // Mono (0000) + 16-bit (100) + reserved (0).
    frame.addByte(0x08);

    WavUtils._writeFlacUtf8Int(frame, frameIndex);
    if (!isStandard4096) {
      final bsMinusOne = blockSamples - 1;
      frame.addByte((bsMinusOne >> 8) & 0xFF);
      frame.addByte(bsMinusOne & 0xFF);
    }

    final headerBytes = frame.toBytes();
    final crc8 = WavUtils._crc8Flac(headerBytes);
    final frameWithCrc = BytesBuilder(copy: false);
    frameWithCrc.add(headerBytes);
    frameWithCrc.addByte(crc8);

    final firstLo = pcmBytes[byteOffset];
    final firstHi = pcmBytes[byteOffset + 1];
    var allEqual = true;
    for (var i = 1; i < blockSamples; i++) {
      final idx = byteOffset + i * 2;
      if (pcmBytes[idx] != firstLo || pcmBytes[idx + 1] != firstHi) {
        allEqual = false;
        break;
      }
    }

    if (allEqual) {
      // CONSTANT subframe (type 0) + 1 big-endian int16 sample.
      frameWithCrc.addByte(0x00);
      frameWithCrc.addByte(firstHi);
      frameWithCrc.addByte(firstLo);
    } else {
      // VERBATIM subframe (type 1 => header byte 0x02) + big-endian samples.
      frameWithCrc.addByte(0x02);
      final payload = Uint8List(blockSamples * 2);
      for (var i = 0; i < blockSamples; i++) {
        final src = byteOffset + i * 2;
        final dst = i * 2;
        payload[dst] = pcmBytes[src + 1];
        payload[dst + 1] = pcmBytes[src];
      }
      frameWithCrc.add(payload);
    }

    final preFooter = frameWithCrc.toBytes();
    final crc16 = WavUtils._crc16Flac(preFooter);
    final out = BytesBuilder(copy: false);
    out.add(preFooter);
    out.addByte((crc16 >> 8) & 0xFF);
    out.addByte(crc16 & 0xFF);
    return out.toBytes();
  }
}

class WavStreamWriter {
  final File file;
  final RandomAccessFile raf;
  final int sampleRate;
  int _dataLength = 0;
  bool _closed = false;

  WavStreamWriter(this.file, this.raf, this.sampleRate);

  /// PCM16 data bytes written so far (excludes the 44-byte header).
  int get dataBytes => _dataLength;

  Future<void> writePcm16(Uint8List pcmBytes) async {
    if (_closed || pcmBytes.isEmpty) return;
    await raf.writeFrom(pcmBytes);
    _dataLength += pcmBytes.length;
  }

  Future<File> close() async {
    if (!_closed) {
      await raf.setPosition(0);
      await raf.writeFrom(
        WavUtils.buildPcm16WavHeader(
          dataLength: _dataLength,
          sampleRate: sampleRate,
        ),
      );
      await raf.flush();
      await raf.close();
      _closed = true;
    }
    return file;
  }

  Future<void> abort() async {
    if (_closed) return;
    await raf.close();
    _closed = true;
  }
}
