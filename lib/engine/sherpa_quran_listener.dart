import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

class _SherpaDecodeRequest {
  final Float32List samples;
  final SendPort replyPort;
  const _SherpaDecodeRequest(this.samples, this.replyPort);
}

/// On-device Quranic Arabic ASR using `Abdou/quran-asr-small` via `sherpa_onnx`
/// running inside a dedicated background [Isolate] with zero-queue latency:
/// if a decode is in flight, incoming audio simply updates the rolling buffer
/// so decoding always reflects the latest real-time audio.
class SherpaQuranListener {
  final Isolate _isolate;
  final SendPort _sendPort;
  final List<double> _buffer = [];
  int _samplesSinceDecode = 0;
  bool _isDecoding = false;

  static const int sampleRate = 16000;
  static const int _maxBufferSamples = (sampleRate * 28) ~/ 10; // 2.8 s
  static const int _decodeIntervalSamples = 2400; // 150 ms for ultra-fast word tracking
  static const int _minSamplesToDecode = 2400; // 150 ms initial responsiveness

  SherpaQuranListener._(this._isolate, this._sendPort);

  static Future<SherpaQuranListener> create({
    String modelAsset = 'assets/sherpa/model.int8.onnx',
    String tokensAsset = 'assets/sherpa/tokens.txt',
  }) async {
    final dir = Directory('${Directory.systemTemp.path}/sherpa_quran');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final modelFile = await _copyAssetIfNeeded(
      modelAsset,
      '${dir.path}/model.int8.onnx',
    );
    final tokensFile = await _copyAssetIfNeeded(
      tokensAsset,
      '${dir.path}/tokens.txt',
    );

    final readyPort = ReceivePort();
    final isolate = await Isolate.spawn(_workerMain, (
      readyPort.sendPort,
      modelFile.path,
      tokensFile.path,
    ));
    final sendPort = await readyPort.first as SendPort;
    readyPort.close();
    return SherpaQuranListener._(isolate, sendPort);
  }

  static Future<void> _workerMain((SendPort, String, String) init) async {
    final (readyPort, modelPath, tokensPath) = init;
    sherpa.initBindings();

    final config = sherpa.OfflineRecognizerConfig(
      model: sherpa.OfflineModelConfig(
        zipformerCtc: sherpa.OfflineZipformerCtcModelConfig(model: modelPath),
        tokens: tokensPath,
        numThreads: 3,
      ),
    );
    final recognizer = sherpa.OfflineRecognizer(config);

    final inbox = ReceivePort();
    readyPort.send(inbox.sendPort);

    await for (final msg in inbox) {
      if (msg is _SherpaDecodeRequest) {
        String text = '';
        final stream = recognizer.createStream();
        try {
          stream.acceptWaveform(samples: msg.samples, sampleRate: sampleRate);
          recognizer.decode(stream);
          text = recognizer
              .getResult(stream)
              .text
              .replaceAll('▁', ' ')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
        } catch (_) {
          text = '';
        } finally {
          stream.free();
        }
        msg.replyPort.send(text);
      } else if (msg == null) {
        break;
      }
    }

    recognizer.free();
    inbox.close();
  }

  static Future<File> _copyAssetIfNeeded(
    String assetPath,
    String outPath,
  ) async {
    final file = File(outPath);
    final data = await rootBundle.load(assetPath);
    final bytes = data.buffer.asUint8List();
    if (await file.exists() && await file.length() == bytes.lengthInBytes) {
      return file;
    }
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  void reset() {
    _buffer.clear();
    _samplesSinceDecode = 0;
  }

  /// Appends 16 kHz mono float samples and, if no decode is currently running
  /// and enough new audio has arrived, decodes the latest rolling window in
  /// the background isolate without blocking the UI or piling up stale frames.
  Future<String?> pushSamples(Float32List samples) async {
    if (samples.isEmpty) return null;
    for (int i = 0; i < samples.length; i++) {
      _buffer.add(samples[i]);
    }
    if (_buffer.length > _maxBufferSamples) {
      _buffer.removeRange(0, _buffer.length - _maxBufferSamples);
    }

    _samplesSinceDecode += samples.length;
    if (_isDecoding ||
        _buffer.length < _minSamplesToDecode ||
        _samplesSinceDecode < _decodeIntervalSamples) {
      return null;
    }

    _samplesSinceDecode = 0;

    // Skip decoding when the latest 200 ms of audio is silence/background noise
    // to prevent CTC hallucinating short tokens like "ين" or "ن".
    final tailStart = math.max(0, _buffer.length - 3200);
    double sumSq = 0;
    for (int i = tailStart; i < _buffer.length; i++) {
      sumSq += _buffer[i] * _buffer[i];
    }
    final tailRms = math.sqrt(sumSq / (_buffer.length - tailStart));
    if (tailRms < 0.006) {
      return null;
    }

    return _decodeBuffer();
  }

  Future<String?> flush() async {
    if (_buffer.length < 3200 || _isDecoding) return null;
    return _decodeBuffer();
  }

  Future<String> _decodeBuffer() async {
    _isDecoding = true;
    final snapshot = Float32List.fromList(_buffer);
    final replyPort = ReceivePort();
    try {
      _sendPort.send(_SherpaDecodeRequest(snapshot, replyPort.sendPort));
      final text = await replyPort.first as String;
      return text;
    } finally {
      replyPort.close();
      _isDecoding = false;
    }
  }

  void dispose() {
    _sendPort.send(null);
    _isolate.kill(priority: Isolate.beforeNextEvent);
  }
}
