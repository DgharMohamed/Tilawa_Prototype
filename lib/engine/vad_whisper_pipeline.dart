import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

class VadSpeechEvent {
  final String text;
  final bool isSpeechActive;
  final int inferenceMs;
  final int vadMs;
  final int droppedSamples;
  final int bufferOverflows;

  const VadSpeechEvent({
    required this.text,
    required this.isSpeechActive,
    this.inferenceMs = 0,
    this.vadMs = 0,
    this.droppedSamples = 0,
    this.bufferOverflows = 0,
  });
}

enum _WorkerCmd { audio, reset, flush, dispose }

class _WorkerMsg {
  final _WorkerCmd cmd;
  final Float32List? samples;
  const _WorkerMsg(this.cmd, [this.samples]);
}

/// On-device Silero VAD + `tarteel-ai/whisper-base-ar-quran` pipeline running
/// inside a dedicated background [Isolate].
///
/// Audio streams into Silero VAD (512-sample / 32 ms frames). Whenever the
/// user pauses naturally after a phrase or ayah, the clean speech segment is
/// transcribed with full Arabic diacritics by Whisper and emitted as a
/// [VadSpeechEvent].
class VadWhisperPipeline {
  final Isolate _isolate;
  final SendPort _sendPort;
  final ReceivePort _receivePort;
  final StreamController<VadSpeechEvent> _events =
      StreamController<VadSpeechEvent>.broadcast();
  Completer<void>? _flushCompleter;

  Stream<VadSpeechEvent> get events => _events.stream;

  VadWhisperPipeline._(this._isolate, this._sendPort, this._receivePort) {
    _receivePort.listen((msg) {
      if (msg is Map<String, dynamic>) {
        if (msg['flushed'] == true) {
          _flushCompleter?.complete();
          _flushCompleter = null;
          return;
        }
        _events.add(VadSpeechEvent(
          text: msg['text'] as String? ?? '',
          isSpeechActive: msg['speech'] as bool? ?? false,
          inferenceMs: msg['ms'] as int? ?? 0,
          vadMs: msg['vadMs'] as int? ?? 0,
          droppedSamples: msg['droppedSamples'] as int? ?? 0,
          bufferOverflows: msg['bufferOverflows'] as int? ?? 0,
        ));
      }
    });
  }

  static Future<VadWhisperPipeline> create({
    String vadAsset = 'assets/sherpa/silero_vad.onnx',
    String encoderAsset = 'assets/sherpa_whisper/encoder.int8.onnx',
    String decoderAsset = 'assets/sherpa_whisper/decoder.int8.onnx',
    String tokensAsset = 'assets/sherpa_whisper/tokens.txt',
  }) async {
    final dir = Directory('${Directory.systemTemp.path}/sherpa_vad_whisper');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final vadFile = await _copyAssetIfNeeded(vadAsset, '${dir.path}/silero_vad.onnx');
    final encoderFile = await _copyAssetIfNeeded(encoderAsset, '${dir.path}/encoder.int8.onnx');
    final decoderFile = await _copyAssetIfNeeded(decoderAsset, '${dir.path}/decoder.int8.onnx');
    final tokensFile = await _copyAssetIfNeeded(tokensAsset, '${dir.path}/tokens.txt');

    final receivePort = ReceivePort();
    final readyCompleter = Completer<SendPort>();

    final isolate = await Isolate.spawn(_workerMain, (
      receivePort.sendPort,
      vadFile.path,
      encoderFile.path,
      decoderFile.path,
      tokensFile.path,
    ));

    late final StreamSubscription sub;
    final eventPort = ReceivePort();
    sub = receivePort.listen((msg) {
      if (msg is SendPort && !readyCompleter.isCompleted) {
        readyCompleter.complete(msg);
      } else if (msg is Map<String, dynamic>) {
        eventPort.sendPort.send(msg);
      }
    });

    final sendPort = await readyCompleter.future;
    await sub.cancel();
    // Re-route incoming messages through a fresh wrapper? Simpler: use a dedicated
    // ReceivePort for events by sending it on handshake. Let's use eventPort directly.
    receivePort.close();
    sendPort.send(eventPort.sendPort);

    return VadWhisperPipeline._(isolate, sendPort, eventPort);
  }

  static Future<void> _workerMain(
    (SendPort, String, String, String, String) init,
  ) async {
    final (handshakePort, vadPath, encoderPath, decoderPath, tokensPath) = init;
    sherpa.initBindings();

    final vad = sherpa.VoiceActivityDetector(
      config: sherpa.VadModelConfig(
        sileroVad: sherpa.SileroVadModelConfig(
          model: vadPath,
          threshold: 0.28,
          // Lower silence threshold from 0.28s to 0.18s: detects pauses 100ms
          // faster so the user gets near-instant verification at phrase ends.
          minSilenceDuration: 0.18,
          minSpeechDuration: 0.14,
          maxSpeechDuration: 3.2,
          windowSize: 512,
        ),
        sampleRate: 16000,
        numThreads: 1,
        debug: false,
      ),
      bufferSizeInSeconds: 30,
    );

    final recognizer = sherpa.OfflineRecognizer(
      sherpa.OfflineRecognizerConfig(
        model: sherpa.OfflineModelConfig(
          whisper: sherpa.OfflineWhisperModelConfig(
            encoder: encoderPath,
            decoder: decoderPath,
            language: 'ar',
            task: 'transcribe',
          ),
          tokens: tokensPath,
          // 3 threads yields 25-30% faster inference on 8-core Xiaomi Snapdragon
          // while leaving plenty of headroom for the UI and Zipformer threads.
          numThreads: 3,
        ),
      ),
    );

    final inbox = ReceivePort();
    handshakePort.send(inbox.sendPort);

    SendPort? eventPort;
    final vadPending = <double>[];
    bool lastSpeechState = false;
    const maxPendingSamples = 16000 * 30; // 30s safety cap to prevent OOM
    int droppedSamples = 0;
    int bufferOverflows = 0;
    int lastVadMs = 0;

    String transcribeSegment(Float32List samples) {
      if (samples.length < 2400) return '';
      final stream = recognizer.createStream();
      try {
        stream.setOption(key: 'max_tokens_per_second', value: '28');
        stream.acceptWaveform(samples: samples, sampleRate: 16000);
        recognizer.decode(stream);
        return recognizer.getResult(stream).text.trim();
      } catch (_) {
        return '';
      } finally {
        stream.free();
      }
    }

    void drainVadSegments() {
      while (!vad.isEmpty()) {
        final seg = vad.front();
        vad.pop();
        final sw = Stopwatch()..start();
        final text = transcribeSegment(seg.samples);
        sw.stop();
        if (text.isNotEmpty) {
          eventPort?.send({
            'text': text,
            'speech': vad.isDetected(),
            'ms': sw.elapsedMilliseconds,
            'vadMs': lastVadMs,
            'droppedSamples': droppedSamples,
            'bufferOverflows': bufferOverflows,
          });
        }
      }
    }

    await for (final msg in inbox) {
      if (msg is SendPort) {
        eventPort = msg;
      } else if (msg is _WorkerMsg) {
        switch (msg.cmd) {
          case _WorkerCmd.audio:
            final samples = msg.samples;
            if (samples == null || samples.isEmpty) break;
            if (vadPending.length + samples.length > maxPendingSamples) {
              final overflow =
                  (vadPending.length + samples.length) - maxPendingSamples;
              final removeCount = overflow.clamp(0, vadPending.length);
              if (removeCount > 0) {
                vadPending.removeRange(0, removeCount);
                droppedSamples += removeCount;
              }
              bufferOverflows++;
            }
            for (int i = 0; i < samples.length; i++) {
              vadPending.add(samples[i]);
            }
            final vadSw = Stopwatch()..start();
            while (vadPending.length >= 512) {
              final frame = Float32List.fromList(vadPending.sublist(0, 512));
              vadPending.removeRange(0, 512);
              vad.acceptWaveform(frame);
            }
            vadSw.stop();
            lastVadMs = vadSw.elapsedMilliseconds;
            final detected = vad.isDetected();
            if (detected != lastSpeechState) {
              lastSpeechState = detected;
              eventPort?.send({
                'text': '',
                'speech': detected,
                'ms': 0,
                'vadMs': lastVadMs,
                'droppedSamples': droppedSamples,
                'bufferOverflows': bufferOverflows,
              });
            }
            drainVadSegments();
          case _WorkerCmd.reset:
            vadPending.clear();
            vad.clear();
            lastSpeechState = false;
          case _WorkerCmd.flush:
            if (vadPending.isNotEmpty) {
              final padded = Float32List(512);
              for (int i = 0; i < vadPending.length && i < 512; i++) {
                padded[i] = vadPending[i];
              }
              vadPending.clear();
              vad.acceptWaveform(padded);
            }
            vad.flush();
            drainVadSegments();
            eventPort?.send({'flushed': true});
          case _WorkerCmd.dispose:
            vad.free();
            recognizer.free();
            inbox.close();
            return;
        }
      }
    }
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

  void pushSamples(Float32List samples) {
    _sendPort.send(_WorkerMsg(_WorkerCmd.audio, samples));
  }

  void reset() {
    _sendPort.send(const _WorkerMsg(_WorkerCmd.reset));
  }

  void flush() {
    _sendPort.send(const _WorkerMsg(_WorkerCmd.flush));
  }

  /// Flushes any pending audio through Silero VAD + Whisper and completes once
  /// all resulting events have been dispatched (bounded by [timeout]).
  Future<void> flushAndWait({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    _flushCompleter = Completer<void>();
    _sendPort.send(const _WorkerMsg(_WorkerCmd.flush));
    try {
      await _flushCompleter!.future.timeout(timeout);
    } catch (_) {
      _flushCompleter = null;
    }
  }

  void dispose() {
    _sendPort.send(const _WorkerMsg(_WorkerCmd.dispose));
    _receivePort.close();
    _events.close();
    _isolate.kill(priority: Isolate.beforeNextEvent);
  }
}
