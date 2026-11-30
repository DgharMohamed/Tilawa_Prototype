import 'dart:math' as math;
import 'dart:typed_data';

/// Decodes a RIFF/WAVE PCM16 byte buffer into mono 16 kHz float samples in [-1, 1].
Float32List decodeWavTo16kMono(Uint8List bytes) {
  if (bytes.lengthInBytes < 44) {
    throw const FormatException('ملف WAV غير صالح أو قصير جداً');
  }

  final bd = ByteData.sublistView(bytes);
  final riff = String.fromCharCodes(bytes.sublist(0, 4));
  final wave = String.fromCharCodes(bytes.sublist(8, 12));
  if (riff != 'RIFF' || wave != 'WAVE') {
    throw const FormatException('الملف ليس بصيغة WAVE قياسية');
  }

  int audioFormat = 1;
  int numChannels = 1;
  int sampleRate = 16000;
  int bitsPerSample = 16;
  int? dataOffset;
  int dataSize = 0;

  int offset = 12;
  while (offset + 8 <= bytes.lengthInBytes) {
    final chunkId = String.fromCharCodes(bytes.sublist(offset, offset + 4));
    final chunkSize = bd.getUint32(offset + 4, Endian.little);
    final payloadStart = offset + 8;

    if (chunkId == 'fmt ' && payloadStart + 16 <= bytes.lengthInBytes) {
      audioFormat = bd.getUint16(payloadStart, Endian.little);
      numChannels = bd.getUint16(payloadStart + 2, Endian.little);
      sampleRate = bd.getUint32(payloadStart + 4, Endian.little);
      bitsPerSample = bd.getUint16(payloadStart + 14, Endian.little);
    } else if (chunkId == 'data') {
      dataOffset = payloadStart;
      dataSize = math.min(chunkSize, bytes.lengthInBytes - payloadStart);
      break;
    }

    offset = payloadStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
  }

  if (dataOffset == null || dataSize <= 0) {
    throw const FormatException('لم يتم العثور على بيانات صوتية داخل ملف WAV');
  }
  if (audioFormat != 1 || bitsPerSample != 16) {
    throw FormatException(
      'يدعم الاختبار ملفات PCM 16-bit فقط (الحالي: $bitsPerSample-bit)',
    );
  }

  final frameBytes = 2 * numChannels;
  final totalFrames = dataSize ~/ frameBytes;
  final mono = Float32List(totalFrames);

  for (int i = 0; i < totalFrames; i++) {
    double sum = 0;
    final frameStart = dataOffset + i * frameBytes;
    for (int ch = 0; ch < numChannels; ch++) {
      sum += bd.getInt16(frameStart + ch * 2, Endian.little) / 32768.0;
    }
    mono[i] = sum / numChannels;
  }

  if (sampleRate == 16000 || totalFrames == 0) {
    return mono;
  }

  // Linear resample to 16 kHz
  final targetLen = (totalFrames * 16000 / sampleRate).round();
  final resampled = Float32List(targetLen);
  final ratio = (totalFrames - 1) / math.max(1, targetLen - 1);
  for (int i = 0; i < targetLen; i++) {
    final srcPos = i * ratio;
    final idx = srcPos.floor();
    final frac = srcPos - idx;
    final a = mono[idx];
    final b = idx + 1 < totalFrames ? mono[idx + 1] : a;
    resampled[i] = a + (b - a) * frac;
  }
  return resampled;
}
