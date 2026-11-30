import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:quranlab_tajweedformer/quranlab_tajweedformer.dart';

/// Service managing the Quran Lab TajweedFormer SDK integration.
class TajweedFormerService {
  static const String keyFromEnv = String.fromEnvironment('QURANLAB_KEY');

  TajweedClient? _client;
  TajweedModel? _model;
  TajweedSession? _session;
  StreamSubscription? _chunksSub;

  TajweedClient? get client => _client;
  TajweedModel? get model => _model;
  bool get isModelReady => _model != null;

  /// Initializes the client and prefetches the model.
  Future<void> initialize({String? customKey}) async {
    final effectiveKey = customKey ?? keyFromEnv;
    if (effectiveKey.isEmpty) {
      debugPrint('[TajweedFormer] Warning: QURANLAB_KEY is empty. Pass via --dart-define-from-file=quranlab.json');
      return;
    }

    try {
      _client = await TajweedClient.create(effectiveKey);
      debugPrint('[TajweedFormer] Client created successfully');
      
      // Load model (first call downloads and verifies encrypted model)
      _model = await _client!.model();
      debugPrint('[TajweedFormer] Model loaded and ready');
    } catch (e) {
      debugPrint('[TajweedFormer] Init failed: $e');
      rethrow;
    }
  }

  /// Listens to live microphone audio through the SDK's built-in microphone.
  Future<void> startListening({
    required void Function(String text, bool isFinal) onChunk,
    Duration endOnSilence = const Duration(milliseconds: 1500),
  }) async {
    if (_model == null) {
      throw StateError('TajweedFormer model not loaded. Call initialize() first.');
    }

    await stopListening();

    final options = TajweedSessionOptions(
      endOnSilenceMs: endOnSilence.inMilliseconds,
    );

    _session = await _model!.listen(options: options);

    _chunksSub = _session!.chunks.listen(
      (chunk) {
        onChunk(chunk.decoded.text, chunk.decoded.isFinal);
      },
      onError: (e) {
        debugPrint('[TajweedFormer] Session error: $e');
      },
    );
  }

  /// Runs a sample clip without a microphone (offline simulation for testing/verification).
  Future<String> runSampleClip({
    void Function(String text)? onProgress,
  }) async {
    if (_model == null) {
      throw StateError('TajweedFormer model not loaded. Call initialize() first.');
    }

    await stopListening();

    final clips = _model!.sampleClips;
    if (clips.isEmpty) {
      throw StateError('No sample clips available in TajweedModel.');
    }

    final clip = clips.first;
    debugPrint('[TajweedFormer] Running sample clip: ${clip.name} (${clip.kind}, ${clip.durationMs}ms)');

    final session = await _model!.listenFrom(clip);
    String finalText = '';

    await for (final chunk in session.chunks) {
      finalText = chunk.decoded.text;
      onProgress?.call(finalText);
      if (chunk.decoded.isFinal) {
        break;
      }
    }

    debugPrint('[TajweedFormer] Sample clip final result: "$finalText"');
    return finalText;
  }

  /// Runs client diagnosis and returns structured diagnostic info.
  Future<TajweedDiagnosis?> diagnose() async {
    if (_client == null) return null;
    try {
      final report = await _client!.diagnose();
      debugPrint('[TajweedFormer] Diagnosis: $report');
      return report;
    } catch (e) {
      debugPrint('[TajweedFormer] Diagnose failed: $e');
      return null;
    }
  }

  /// Stops any running session.
  Future<void> stopListening() async {
    await _chunksSub?.cancel();
    _chunksSub = null;
    if (_session != null) {
      try {
        await _session!.finish();
      } catch (_) {}
      _session = null;
    }
  }

  void dispose() {
    stopListening();
    _client = null;
    _model = null;
  }
}
