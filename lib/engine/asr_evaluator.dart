import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'streaming_word_committer.dart';
import 'wav_decoder.dart';
import 'word_matcher.dart';

/// A single authorized audio evaluation sample with a verified Quranic
/// transcript.
class AsrBenchmarkSample {
  const AsrBenchmarkSample({
    required this.id,
    required this.audioPath,
    required this.referenceText,
    this.split = 'default',
    this.reciter = '',
    this.surah,
    this.ayah,
    this.durationSec,
  });

  final String id;
  final String audioPath;
  final String referenceText;

  /// Split identifier, e.g. `everyayah_heldout` (studio), `qul_alnufais`,
  /// or `tlog_holdout` (real user phone microphone recordings).
  final String split;
  final String reciter;
  final int? surah;
  final int? ayah;
  final double? durationSec;
}

/// Output returned by an [AsrBackend] for a single audio sample.
class AsrInferenceOutput {
  const AsrInferenceOutput({
    required this.transcript,
    required this.inferenceLatencyMs,
    this.firstPartialLatencyMs,
    this.stableWordLatencyMs,
    this.partialHypotheses = const <String>[],
    this.error,
  });

  final String transcript;
  final double inferenceLatencyMs;
  final double? firstPartialLatencyMs;
  final double? stableWordLatencyMs;
  final List<String> partialHypotheses;
  final String? error;

  bool get isSuccess => error == null;
}

/// Per-sample evaluation metrics comparing ASR hypothesis against reference.
class AsrSampleResult {
  const AsrSampleResult({
    required this.sample,
    required this.hypothesis,
    required this.wer,
    required this.alefNormalizedWer,
    required this.cer,
    required this.inferenceLatencyMs,
    this.firstPartialLatencyMs,
    this.stableWordLatencyMs,
    this.falseAdvancementRate = 0.0,
    this.recoveryAccuracy = 1.0,
    this.error,
  });

  final AsrBenchmarkSample sample;
  final String hypothesis;
  final double wer;
  final double alefNormalizedWer;
  final double cer;
  final double inferenceLatencyMs;
  final double? firstPartialLatencyMs;
  final double? stableWordLatencyMs;
  final double falseAdvancementRate;
  final double recoveryAccuracy;
  final String? error;

  bool get failed => error != null;
}

/// Aggregated metrics for a benchmark split or overall run.
class AsrSplitMetrics {
  const AsrSplitMetrics({
    required this.split,
    required this.sampleCount,
    required this.failureCount,
    required this.meanWer,
    required this.meanAlefNormalizedWer,
    required this.meanCer,
    required this.meanInferenceLatencyMs,
    required this.p95InferenceLatencyMs,
    this.meanFirstPartialLatencyMs,
    this.meanStableWordLatencyMs,
    this.meanFalseAdvancementRate = 0.0,
    this.meanRecoveryAccuracy = 1.0,
  });

  final String split;
  final int sampleCount;
  final int failureCount;
  final double meanWer;
  final double meanAlefNormalizedWer;
  final double meanCer;
  final double meanInferenceLatencyMs;
  final double p95InferenceLatencyMs;
  final double? meanFirstPartialLatencyMs;
  final double? meanStableWordLatencyMs;
  final double meanFalseAdvancementRate;
  final double meanRecoveryAccuracy;
}

/// Complete evaluation report for a single ASR backend.
class AsrBenchmarkReport {
  const AsrBenchmarkReport({
    required this.backendName,
    required this.initTimeMs,
    required this.peakRssBytes,
    required this.overall,
    required this.bySplit,
    required this.results,
    this.initError,
  });

  final String backendName;
  final double initTimeMs;
  final int peakRssBytes;
  final AsrSplitMetrics overall;
  final Map<String, AsrSplitMetrics> bySplit;
  final List<AsrSampleResult> results;
  final String? initError;
}

/// Common contract for independent ASR backends evaluated under identical
/// audio and normalization conditions.
abstract class AsrBackend {
  String get name;

  /// Initializes the recognizer and returns any initialization failure message,
  /// or `null` on success.
  Future<String?> initialize();

  /// Transcribes 16 kHz mono float samples in [-1.0, 1.0].
  Future<AsrInferenceOutput> transcribe(Float32List samples,
      {int sampleRate = 16000});

  Future<void> dispose();
}

/// Baseline Whisper ONNX backend (`tarteel-ai/whisper-base-ar-quran`).
class WhisperBaselineBackend implements AsrBackend {
  WhisperBaselineBackend({
    required this.encoderPath,
    required this.decoderPath,
    required this.tokensPath,
    this.numThreads = 2,
    this.maxTokensPerSecond = 24,
  });

  final String encoderPath;
  final String decoderPath;
  final String tokensPath;
  final int numThreads;
  final int maxTokensPerSecond;

  sherpa.OfflineRecognizer? _recognizer;

  @override
  String get name => 'whisper-base-ar-quran-int8';

  @override
  Future<String?> initialize() async {
    for (final path in [encoderPath, decoderPath, tokensPath]) {
      if (!File(path).existsSync()) {
        return 'Missing Whisper asset: $path';
      }
    }
    try {
      sherpa.initBindings();
      final config = sherpa.OfflineRecognizerConfig(
        model: sherpa.OfflineModelConfig(
          whisper: sherpa.OfflineWhisperModelConfig(
            encoder: encoderPath,
            decoder: decoderPath,
            language: 'ar',
            task: 'transcribe',
          ),
          tokens: tokensPath,
          numThreads: numThreads,
          provider: 'cpu',
          debug: false,
        ),
        decodingMethod: 'greedy_search',
      );
      _recognizer = sherpa.OfflineRecognizer(config);
      return null;
    } catch (e) {
      return 'Whisper init failed: $e';
    }
  }

  @override
  Future<AsrInferenceOutput> transcribe(
    Float32List samples, {
    int sampleRate = 16000,
  }) async {
    final recognizer = _recognizer;
    if (recognizer == null) {
      return const AsrInferenceOutput(
        transcript: '',
        inferenceLatencyMs: 0,
        error: 'Whisper recognizer not initialized',
      );
    }

    final sw = Stopwatch()..start();
    try {
      final stream = recognizer.createStream();
      stream.setOption(
        key: 'max_tokens_per_second',
        value: '$maxTokensPerSecond',
      );
      stream.acceptWaveform(samples: samples, sampleRate: sampleRate);
      recognizer.decode(stream);
      final result = recognizer.getResult(stream);
      stream.free();
      sw.stop();
      return AsrInferenceOutput(
        transcript: result.text.trim(),
        inferenceLatencyMs: sw.elapsedMicroseconds / 1000.0,
      );
    } catch (e) {
      sw.stop();
      return AsrInferenceOutput(
        transcript: '',
        inferenceLatencyMs: sw.elapsedMicroseconds / 1000.0,
        error: 'Whisper decode failed: $e',
      );
    }
  }

  @override
  Future<void> dispose() async {
    _recognizer?.free();
    _recognizer = null;
  }
}

/// Experimental streaming FastConformer RNN-T prototype backend
/// (`mohammed/fastconformer-quran-ar-onnx-int8`).
///
/// NOTE: FastConformer requires NeMo streaming cache dimensions
/// (`cache_last_channel`: 17x70x512, `cache_last_time`: 17x512x8). If the
/// native `sherpa_onnx` runtime rejects the model or cache config, [initialize]
/// returns a structured error rather than throwing.
class StreamingFastConformerPrototypeBackend implements AsrBackend {
  StreamingFastConformerPrototypeBackend({
    required this.encoderPath,
    required this.decoderPath,
    required this.joinerPath,
    required this.tokensPath,
    this.numThreads = 2,
    this.chunkSamples = 2560, // 160 ms at 16 kHz
  });

  final String encoderPath;
  final String decoderPath;
  final String joinerPath;
  final String tokensPath;
  final int numThreads;
  final int chunkSamples;

  sherpa.OnlineRecognizer? _recognizer;

  @override
  String get name => 'fastconformer-quran-ar-onnx-int8';

  @override
  Future<String?> initialize() async {
    for (final path in [encoderPath, decoderPath, joinerPath, tokensPath]) {
      if (!File(path).existsSync()) {
        return 'Missing FastConformer asset: $path';
      }
    }
    try {
      sherpa.initBindings();
      final config = sherpa.OnlineRecognizerConfig(
        feat: const sherpa.FeatureConfig(sampleRate: 16000, featureDim: 80),
        model: sherpa.OnlineModelConfig(
          transducer: sherpa.OnlineTransducerModelConfig(
            encoder: encoderPath,
            decoder: decoderPath,
            joiner: joinerPath,
          ),
          tokens: tokensPath,
          numThreads: numThreads,
          provider: 'cpu',
          debug: false,
          modelType: 'nemo_transducer',
        ),
        decodingMethod: 'greedy_search',
        enableEndpoint: true,
      );
      _recognizer = sherpa.OnlineRecognizer(config);
      return null;
    } catch (e) {
      return 'FastConformer init failed (verify sherpa-onnx NeMo cache compatibility): $e';
    }
  }

  @override
  Future<AsrInferenceOutput> transcribe(
    Float32List samples, {
    int sampleRate = 16000,
  }) async {
    final recognizer = _recognizer;
    if (recognizer == null) {
      return const AsrInferenceOutput(
        transcript: '',
        inferenceLatencyMs: 0,
        error: 'FastConformer recognizer not initialized',
      );
    }

    final sw = Stopwatch()..start();
    double? firstPartialMs;
    double? stableWordMs;
    final partials = <String>[];
    final committer = StreamingWordCommitter();

    try {
      final stream = recognizer.createStream();
      for (var offset = 0; offset < samples.length; offset += chunkSamples) {
        final end = math.min(offset + chunkSamples, samples.length);
        final chunk = Float32List.sublistView(samples, offset, end);
        stream.acceptWaveform(samples: chunk, sampleRate: sampleRate);
        while (recognizer.isReady(stream)) {
          recognizer.decode(stream);
        }
        final text = recognizer.getResult(stream).text.trim();
        if (text.isNotEmpty) {
          firstPartialMs ??= sw.elapsedMicroseconds / 1000.0;
          partials.add(text);
          final decision = committer.onPartial(text);
          if (decision.hasNewCommits && stableWordMs == null) {
            stableWordMs = sw.elapsedMicroseconds / 1000.0;
          }
        }
      }

      stream.inputFinished();
      while (recognizer.isReady(stream)) {
        recognizer.decode(stream);
      }
      final finalResult = recognizer.getResult(stream).text.trim();
      stream.free();
      sw.stop();

      return AsrInferenceOutput(
        transcript: finalResult,
        inferenceLatencyMs: sw.elapsedMicroseconds / 1000.0,
        firstPartialLatencyMs: firstPartialMs,
        stableWordLatencyMs: stableWordMs,
        partialHypotheses: partials,
      );
    } catch (e) {
      sw.stop();
      return AsrInferenceOutput(
        transcript: '',
        inferenceLatencyMs: sw.elapsedMicroseconds / 1000.0,
        error: 'FastConformer decode failed: $e',
      );
    }
  }

  @override
  Future<void> dispose() async {
    _recognizer?.free();
    _recognizer = null;
  }
}

/// Deterministic text metrics and authorized JSONL benchmark loader.
class AsrMetrics {
  const AsrMetrics._();

  /// Computes Word Error Rate (WER) between [reference] and [hypothesis].
  ///
  /// When [alefNormalized] is `true`, uses [WordMatcher.normalizeArabic] with
  /// `strict: false` (unifying Alef/Hamza forms, Teh Marbuta, and Uthmani
  /// spellings). When `false`, uses `strict: true`.
  static double computeWer(
    String reference,
    String hypothesis, {
    bool alefNormalized = true,
  }) {
    final refWords = _normalizeWords(reference, alefNormalized: alefNormalized);
    final hypWords = _normalizeWords(hypothesis, alefNormalized: alefNormalized);
    if (refWords.isEmpty) {
      return hypWords.isEmpty ? 0.0 : 1.0;
    }
    return _levenshtein<String>(refWords, hypWords) / refWords.length;
  }

  /// Computes Character Error Rate (CER) between [reference] and [hypothesis].
  static double computeCer(
    String reference,
    String hypothesis, {
    bool alefNormalized = true,
  }) {
    final refChars = WordMatcher.normalizeArabic(
      reference,
      strict: !alefNormalized,
    ).replaceAll(' ', '').split('');
    final hypChars = WordMatcher.normalizeArabic(
      hypothesis,
      strict: !alefNormalized,
    ).replaceAll(' ', '').split('');
    if (refChars.isEmpty) {
      return hypChars.isEmpty ? 0.0 : 1.0;
    }
    return _levenshtein<String>(refChars, hypChars) / refChars.length;
  }

  static List<String> _normalizeWords(
    String text, {
    required bool alefNormalized,
  }) {
    final norm = WordMatcher.normalizeArabic(text, strict: !alefNormalized);
    if (norm.isEmpty) return const <String>[];
    return norm.split(' ').where((w) => w.isNotEmpty).toList(growable: false);
  }

  static int _levenshtein<T>(List<T> a, List<T> b) {
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    var curr = List<int>.filled(b.length + 1, 0);

    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        curr[j] = math.min(
          math.min(curr[j - 1] + 1, prev[j] + 1),
          prev[j - 1] + cost,
        );
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[b.length];
  }

  /// Loads authorized local WAV samples from a JSONL file compatible with
  /// `Quran-Lab/quranic-asr-benchmark` (`metadata.jsonl` / `benchmark.jsonl`).
  static List<AsrBenchmarkSample> loadAuthorizedJsonlSamples(
    String jsonlPath, {
    required String audioRootDir,
  }) {
    final file = File(jsonlPath);
    if (!file.existsSync()) {
      throw FileSystemException('JSONL benchmark file not found', jsonlPath);
    }

    final samples = <AsrBenchmarkSample>[];
    final lines = file.readAsLinesSync();
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      final map = jsonDecode(line) as Map<String, dynamic>;

      final rawAudio = (map['audio_path'] ??
              map['audio'] ??
              map['path'] ??
              map['file_name'] ??
              '')
          .toString();
      final resolvedAudio = _resolvePath(audioRootDir, rawAudio);

      final referenceText =
          (map['text'] ?? map['transcript'] ?? map['reference'] ?? '')
              .toString();
      final split = (map['split'] ?? map['subset'] ?? 'default').toString();
      final id = (map['id'] ?? map['utt_id'] ?? 'sample_$i').toString();

      samples.add(AsrBenchmarkSample(
        id: id,
        audioPath: resolvedAudio,
        referenceText: referenceText,
        split: split,
        reciter: (map['reciter'] ?? '').toString(),
        surah: map['surah'] is int ? map['surah'] as int : null,
        ayah: map['ayah'] is int ? map['ayah'] as int : null,
        durationSec: (map['duration'] as num?)?.toDouble(),
      ));
    }
    return samples;
  }

  static String _resolvePath(String rootDir, String relativeOrAbsolute) {
    if (relativeOrAbsolute.isEmpty) return '';
    final file = File(relativeOrAbsolute);
    if (file.isAbsolute) return relativeOrAbsolute;
    final sep = Platform.pathSeparator;
    final normalizedRoot = rootDir.endsWith(sep)
        ? rootDir.substring(0, rootDir.length - 1)
        : rootDir;
    return '$normalizedRoot$sep$relativeOrAbsolute';
  }
}

/// Runs controlled side-by-side ASR evaluations across identical audio samples.
class AsrEvaluator {
  const AsrEvaluator();

  Future<AsrBenchmarkReport> evaluateBackend(
    AsrBackend backend,
    List<AsrBenchmarkSample> samples,
  ) async {
    final initSw = Stopwatch()..start();
    final initError = await backend.initialize();
    initSw.stop();

    var peakRss = ProcessInfo.currentRss;
    final results = <AsrSampleResult>[];

    if (initError != null) {
      for (final sample in samples) {
        results.add(AsrSampleResult(
          sample: sample,
          hypothesis: '',
          wer: 1.0,
          alefNormalizedWer: 1.0,
          cer: 1.0,
          inferenceLatencyMs: 0,
          falseAdvancementRate: 0.0,
          recoveryAccuracy: 0.0,
          error: initError,
        ));
      }
    } else {
      for (final sample in samples) {
        final audioFile = File(sample.audioPath);
        if (!audioFile.existsSync()) {
          results.add(AsrSampleResult(
            sample: sample,
            hypothesis: '',
            wer: 1.0,
            alefNormalizedWer: 1.0,
            cer: 1.0,
            inferenceLatencyMs: 0,
            falseAdvancementRate: 0.0,
            recoveryAccuracy: 0.0,
            error: 'Audio file not found: ${sample.audioPath}',
          ));
          continue;
        }

        final wavBytes = audioFile.readAsBytesSync();
        final pcm = decodeWavTo16kMono(wavBytes);
        final output = await backend.transcribe(pcm, sampleRate: 16000);
        peakRss = math.max(peakRss, ProcessInfo.currentRss);

        final streamingEval = _evaluateStreamingStability(
          sample.referenceText,
          output.partialHypotheses,
          output.transcript,
        );

        results.add(AsrSampleResult(
          sample: sample,
          hypothesis: output.transcript,
          wer: AsrMetrics.computeWer(
            sample.referenceText,
            output.transcript,
            alefNormalized: false,
          ),
          alefNormalizedWer: AsrMetrics.computeWer(
            sample.referenceText,
            output.transcript,
            alefNormalized: true,
          ),
          cer: AsrMetrics.computeCer(
            sample.referenceText,
            output.transcript,
            alefNormalized: true,
          ),
          inferenceLatencyMs: output.inferenceLatencyMs,
          firstPartialLatencyMs: output.firstPartialLatencyMs,
          stableWordLatencyMs: output.stableWordLatencyMs,
          falseAdvancementRate: streamingEval.falseAdvancementRate,
          recoveryAccuracy: streamingEval.recoveryAccuracy,
          error: output.error,
        ));
      }
      await backend.dispose();
    }

    final bySplit = <String, AsrSplitMetrics>{};
    final grouped = <String, List<AsrSampleResult>>{};
    for (final r in results) {
      grouped.putIfAbsent(r.sample.split, () => <AsrSampleResult>[]).add(r);
    }
    for (final entry in grouped.entries) {
      bySplit[entry.key] = _aggregateSplit(entry.key, entry.value);
    }

    return AsrBenchmarkReport(
      backendName: backend.name,
      initTimeMs: initSw.elapsedMicroseconds / 1000.0,
      peakRssBytes: peakRss,
      overall: _aggregateSplit('overall', results),
      bySplit: bySplit,
      results: results,
      initError: initError,
    );
  }

  static ({double falseAdvancementRate, double recoveryAccuracy})
      _evaluateStreamingStability(
    String referenceText,
    List<String> partialHypotheses,
    String finalTranscript,
  ) {
    if (partialHypotheses.isEmpty) {
      final finalWer = AsrMetrics.computeWer(
        referenceText,
        finalTranscript,
        alefNormalized: true,
      );
      return (
        falseAdvancementRate: 0.0,
        recoveryAccuracy: (1.0 - finalWer).clamp(0.0, 1.0),
      );
    }

    final committer = StreamingWordCommitter();
    for (final p in partialHypotheses) {
      committer.onPartial(p);
    }
    final decision = committer.onFinal(finalTranscript);

    final refNorm = WordMatcher.normalizeArabic(referenceText, strict: false)
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList();
    final totalCommitted = committer.committedCount;
    final falseAdvRate = totalCommitted == 0
        ? 0.0
        : decision.rollbackCount / totalCommitted;

    var matchingPrefix = 0;
    final minLen = math.min(refNorm.length, decision.committedPrefix.length);
    for (var i = 0; i < minLen; i++) {
      if (refNorm[i] == decision.committedPrefix[i]) {
        matchingPrefix++;
      }
    }
    final recoveryAcc =
        refNorm.isEmpty ? 1.0 : matchingPrefix / refNorm.length;

    return (
      falseAdvancementRate: falseAdvRate.clamp(0.0, 1.0),
      recoveryAccuracy: recoveryAcc.clamp(0.0, 1.0),
    );
  }

  static AsrSplitMetrics _aggregateSplit(
    String split,
    List<AsrSampleResult> items,
  ) {
    if (items.isEmpty) {
      return AsrSplitMetrics(
        split: split,
        sampleCount: 0,
        failureCount: 0,
        meanWer: 0,
        meanAlefNormalizedWer: 0,
        meanCer: 0,
        meanInferenceLatencyMs: 0,
        p95InferenceLatencyMs: 0,
      );
    }

    final count = items.length;
    final failures = items.where((r) => r.failed).length;
    final latencies = items.map((r) => r.inferenceLatencyMs).toList()..sort();
    final p95Index = ((count - 1) * 0.95).round().clamp(0, count - 1);

    final firstPartials = items
        .map((r) => r.firstPartialLatencyMs)
        .whereType<double>()
        .toList();
    final stableWords = items
        .map((r) => r.stableWordLatencyMs)
        .whereType<double>()
        .toList();

    return AsrSplitMetrics(
      split: split,
      sampleCount: count,
      failureCount: failures,
      meanWer: items.fold<double>(0, (s, r) => s + r.wer) / count,
      meanAlefNormalizedWer:
          items.fold<double>(0, (s, r) => s + r.alefNormalizedWer) / count,
      meanCer: items.fold<double>(0, (s, r) => s + r.cer) / count,
      meanInferenceLatencyMs:
          items.fold<double>(0, (s, r) => s + r.inferenceLatencyMs) / count,
      p95InferenceLatencyMs: latencies[p95Index],
      meanFirstPartialLatencyMs: firstPartials.isEmpty
          ? null
          : firstPartials.reduce((a, b) => a + b) / firstPartials.length,
      meanStableWordLatencyMs: stableWords.isEmpty
          ? null
          : stableWords.reduce((a, b) => a + b) / stableWords.length,
      meanFalseAdvancementRate:
          items.fold<double>(0, (s, r) => s + r.falseAdvancementRate) / count,
      meanRecoveryAccuracy:
          items.fold<double>(0, (s, r) => s + r.recoveryAccuracy) / count,
    );
  }
}
