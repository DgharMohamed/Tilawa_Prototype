import 'dart:math' as math;
import 'dart:typed_data';

import 'reference_index.dart';
import 'streaming_word_committer.dart';
import 'tilawa_tracker.dart';
import 'word_matcher.dart';

/// A. Audio capture quality diagnostics for 16 kHz mono PCM audio.
class AudioQualityMetrics {
  const AudioQualityMetrics({
    required this.durationSec,
    required this.rmsDbfs,
    required this.peakAmplitude,
    required this.clippingRatio,
    required this.silenceRatio,
    required this.dcOffset,
  });

  final double durationSec;
  final double rmsDbfs;
  final double peakAmplitude;
  final double clippingRatio;
  final double silenceRatio;
  final double dcOffset;

  bool get isClipped => clippingRatio > 0.005;
  bool get isTooQuiet => rmsDbfs < -40.0;
}

/// B. Speech segmentation summary for an utterance.
class VadSegmentationMetrics {
  const VadSegmentationMetrics({
    required this.segmentCount,
    required this.totalSpeechSec,
    required this.speechRatio,
    required this.maxSilenceGapSec,
  });

  final int segmentCount;
  final double totalSpeechSec;
  final double speechRatio;
  final double maxSilenceGapSec;
}

/// D/F/G. Word matching, cursor accuracy, and recovery diagnostics separated
/// from raw ASR transcription errors.
class MatchingDiagnostic {
  const MatchingDiagnostic({
    required this.oracleMatchAccuracy,
    required this.asrMatchAccuracy,
    required this.cursorReachedExpectedEnd,
    required this.falseAdvancementCount,
    required this.recoveredFromFailure,
    required this.finalPhase,
    required this.finalWord,
  });

  /// Word accuracy when feeding the ground-truth transcript to [WordMatcher].
  /// Any error below 1.0 here is a pure matching/normalization issue.
  final double oracleMatchAccuracy;

  /// Word accuracy when feeding the ASR transcript to [WordMatcher].
  final double asrMatchAccuracy;

  final bool cursorReachedExpectedEnd;
  final int falseAdvancementCount;
  final bool recoveredFromFailure;
  final TrackingPhase finalPhase;
  final WordRef? finalWord;

  /// Pure ASR degradation = oracleMatchAccuracy - asrMatchAccuracy.
  double get asrDegradationGap =>
      (oracleMatchAccuracy - asrMatchAccuracy).clamp(0.0, 1.0);
}

/// Configuration & measured trade-off for [StreamingWordCommitter].
class CommitterSweepResult {
  const CommitterSweepResult({
    required this.requiredAgreementFrames,
    required this.holdBackTailWords,
    required this.wordTrackingAccuracy,
    required this.falseAdvancementRate,
    required this.rollbackRate,
    required this.duplicateSuppressionCount,
    required this.meanCommitDelayFrames,
  });

  final int requiredAgreementFrames;
  final int holdBackTailWords;
  final double wordTrackingAccuracy;
  final double falseAdvancementRate;
  final double rollbackRate;
  final int duplicateSuppressionCount;
  final double meanCommitDelayFrames;

  /// Accuracy-First composite score:
  /// 1. Word tracking accuracy (weight 100)
  /// 2. False advancement reduction (penalty 60)
  /// 3. Rollback reduction (penalty 25)
  /// 4. Delay tie-breaker (penalty 0.5 per frame)
  double get accuracyFirstScore =>
      (wordTrackingAccuracy * 100.0) -
      (falseAdvancementRate * 60.0) -
      (rollbackRate * 25.0) -
      (meanCommitDelayFrames * 0.5);
}

/// Hard acceptance thresholds required before selecting a production
/// [StreamingWordCommitter] configuration.
class AccuracyFirstConstraints {
  const AccuracyFirstConstraints({
    this.minWordTrackingAccuracy = 0.90,
    this.maxFalseAdvancementRate = 0.05,
    this.maxRollbackRate = 0.10,
  });

  final double minWordTrackingAccuracy;
  final double maxFalseAdvancementRate;
  final double maxRollbackRate;

  bool passes(CommitterSweepResult candidate) {
    return candidate.wordTrackingAccuracy >= minWordTrackingAccuracy &&
        candidate.falseAdvancementRate <= maxFalseAdvancementRate &&
        candidate.rollbackRate <= maxRollbackRate;
  }
}

/// Versioned Accuracy-First configuration selection result with evidence.
class ValidatedCommitterConfig {
  const ValidatedCommitterConfig({
    required this.configVersion,
    required this.validated,
    required this.selectedConfig,
    required this.passingCandidates,
    required this.allCandidates,
    required this.evaluatedAtIso,
    this.failureReason,
  });

  final String configVersion;
  final bool validated;
  final CommitterSweepResult? selectedConfig;
  final List<CommitterSweepResult> passingCandidates;
  final List<CommitterSweepResult> allCandidates;
  final String evaluatedAtIso;
  final String? failureReason;

  Map<String, dynamic> toJson() => {
        'configVersion': configVersion,
        'validated': validated,
        'evaluatedAtIso': evaluatedAtIso,
        'failureReason': failureReason,
        'selectedConfig': selectedConfig == null
            ? null
            : {
                'requiredAgreementFrames':
                    selectedConfig!.requiredAgreementFrames,
                'holdBackTailWords': selectedConfig!.holdBackTailWords,
                'wordTrackingAccuracy': selectedConfig!.wordTrackingAccuracy,
                'falseAdvancementRate': selectedConfig!.falseAdvancementRate,
                'rollbackRate': selectedConfig!.rollbackRate,
                'meanCommitDelayFrames': selectedConfig!.meanCommitDelayFrames,
              },
        'passingCount': passingCandidates.length,
        'totalCandidates': allCandidates.length,
      };
}

/// Input sequence for evaluating [StreamingWordCommitter] configurations
/// deterministically against identical partial hypotheses and final transcript.
class StreamingUtteranceTrace {
  const StreamingUtteranceTrace({
    required this.id,
    required this.partialHypotheses,
    required this.finalTranscript,
    required this.referenceTranscript,
  });

  final String id;
  final List<String> partialHypotheses;
  final String finalTranscript;
  final String referenceTranscript;
}

/// Independent evaluator for every stage of the live tracking pipeline.
class PipelineEvaluator {
  const PipelineEvaluator._();

  /// A. Computes audio capture quality metrics from normalized [-1, 1] PCM.
  static AudioQualityMetrics analyzeAudioQuality(
    Float32List samples, {
    int sampleRate = 16000,
  }) {
    if (samples.isEmpty) {
      return const AudioQualityMetrics(
        durationSec: 0.0,
        rmsDbfs: -96.0,
        peakAmplitude: 0.0,
        clippingRatio: 0.0,
        silenceRatio: 1.0,
        dcOffset: 0.0,
      );
    }

    double sum = 0.0;
    double sumSq = 0.0;
    double peak = 0.0;
    int clipped = 0;
    int silent = 0;

    for (var i = 0; i < samples.length; i++) {
      final x = samples[i];
      final absX = x.abs();
      sum += x;
      sumSq += x * x;
      if (absX > peak) peak = absX;
      if (absX >= 0.99) clipped++;
      if (absX < 0.005) silent++;
    }

    final n = samples.length;
    final rms = math.sqrt(sumSq / n);
    final rmsDbfs = rms > 1e-6 ? 20.0 * math.log(rms) / math.ln10 : -96.0;

    return AudioQualityMetrics(
      durationSec: sampleRate > 0 ? n / sampleRate : 0.0,
      rmsDbfs: rmsDbfs,
      peakAmplitude: peak,
      clippingRatio: clipped / n,
      silenceRatio: silent / n,
      dcOffset: sum / n,
    );
  }

  /// B. Computes energy-based VAD segmentation diagnostics (32 ms frames)
  /// to inspect natural pauses and speech density independently of Silero FFI.
  static VadSegmentationMetrics analyzeVadSegmentation(
    Float32List samples, {
    int sampleRate = 16000,
    double energyThreshold = 0.012,
    double minSilenceGapSec = 0.35,
  }) {
    if (samples.isEmpty || sampleRate <= 0) {
      return const VadSegmentationMetrics(
        segmentCount: 0,
        totalSpeechSec: 0.0,
        speechRatio: 0.0,
        maxSilenceGapSec: 0.0,
      );
    }

    final frameSize = (sampleRate * 0.032).round(); // 512 samples @ 16kHz
    final frameSec = frameSize / sampleRate;
    final totalFrames = samples.length ~/ frameSize;
    if (totalFrames == 0) {
      return const VadSegmentationMetrics(
        segmentCount: 0,
        totalSpeechSec: 0.0,
        speechRatio: 0.0,
        maxSilenceGapSec: 0.0,
      );
    }

    int speechFrames = 0;
    int segments = 0;
    bool inSpeech = false;
    double currentSilenceSec = 0.0;
    double maxSilenceGap = 0.0;

    for (var f = 0; f < totalFrames; f++) {
      final start = f * frameSize;
      double sumSq = 0.0;
      for (var i = 0; i < frameSize; i++) {
        final s = samples[start + i];
        sumSq += s * s;
      }
      final rms = math.sqrt(sumSq / frameSize);
      final isSpeech = rms >= energyThreshold;

      if (isSpeech) {
        speechFrames++;
        if (!inSpeech) {
          segments++;
          inSpeech = true;
        }
        if (currentSilenceSec > maxSilenceGap) {
          maxSilenceGap = currentSilenceSec;
        }
        currentSilenceSec = 0.0;
      } else {
        currentSilenceSec += frameSec;
        if (inSpeech && currentSilenceSec >= minSilenceGapSec) {
          inSpeech = false;
        }
      }
    }

    final totalSpeechSec = speechFrames * frameSec;
    final totalSec = totalFrames * frameSec;
    return VadSegmentationMetrics(
      segmentCount: segments,
      totalSpeechSec: totalSpeechSec,
      speechRatio: totalSec > 0 ? totalSpeechSec / totalSec : 0.0,
      maxSilenceGapSec: maxSilenceGap,
    );
  }

  /// D/F/G. Evaluates [WordMatcher] separately on oracle reference text and
  /// ASR hypothesis text so matching errors are isolated from ASR errors.
  static MatchingDiagnostic evaluateMatching({
    required ReferenceIndex index,
    required int surah,
    required int startAyah,
    required int endAyah,
    required String referenceText,
    required String asrText,
    TilawaMode mode = TilawaMode.free,
  }) {
    final oracleMatcher = WordMatcher(
      index: index,
      mode: mode,
      targetSurah: surah,
      fromAyah: startAyah,
      toAyah: endAyah,
    );
    final oracleUpdate = oracleMatcher.alignUtterance(referenceText);

    final asrMatcher = WordMatcher(
      index: index,
      mode: mode,
      targetSurah: surah,
      fromAyah: startAyah,
      toAyah: endAyah,
    );
    final asrUpdate = asrMatcher.alignUtterance(asrText);

    final expectedKeys = <String>[];
    final ayahs = index.ayahsBySurah[surah] ?? const <ReferenceAyah>[];
    for (final ayah in ayahs) {
      if (ayah.ayah >= startAyah && ayah.ayah <= endAyah) {
        for (var i = 0; i < ayah.words.length; i++) {
          expectedKeys.add('$surah:${ayah.ayah}:${i + 1}');
        }
      }
    }

    double accuracyFor(TrackingUpdate u) {
      if (expectedKeys.isEmpty) return 1.0;
      var correct = 0;
      for (final k in expectedKeys) {
        if (u.wordStatuses[k] == WordStatus.correct) {
          correct++;
        }
      }
      return correct / expectedKeys.length;
    }

    final expectedLastKey = expectedKeys.isEmpty ? null : expectedKeys.last;
    final reachedEnd = expectedLastKey != null &&
        asrUpdate.currentWord?.key == expectedLastKey;

    var falseAdvancements = 0;
    if (expectedKeys.isNotEmpty && asrUpdate.currentWord != null) {
      final curIdx = expectedKeys.indexOf(asrUpdate.currentWord!.key);
      final oracleIdx = oracleUpdate.currentWord == null
          ? -1
          : expectedKeys.indexOf(oracleUpdate.currentWord!.key);
      if (curIdx > oracleIdx && oracleIdx >= 0) {
        falseAdvancements = curIdx - oracleIdx;
      }
    }

    return MatchingDiagnostic(
      oracleMatchAccuracy: accuracyFor(oracleUpdate),
      asrMatchAccuracy: accuracyFor(asrUpdate),
      cursorReachedExpectedEnd: reachedEnd,
      falseAdvancementCount: falseAdvancements,
      recoveredFromFailure: asrUpdate.phase == TrackingPhase.matched ||
          asrUpdate.phase == TrackingPhase.recovering,
      finalPhase: asrUpdate.phase,
      finalWord: asrUpdate.currentWord,
    );
  }

  /// Evaluates multiple [StreamingWordCommitter] configurations on identical
  /// partial hypothesis traces and sorts them by [CommitterSweepResult.accuracyFirstScore].
  static List<CommitterSweepResult> optimizeCommitter(
    List<StreamingUtteranceTrace> traces, {
    List<int> agreementOptions = const [1, 2, 3, 4],
    List<int> holdBackOptions = const [0, 1, 2],
  }) {
    final results = <CommitterSweepResult>[];

    for (final agreement in agreementOptions) {
      for (final holdBack in holdBackOptions) {
        int totalRefWords = 0;
        int totalCorrectCommitted = 0;
        int totalRollbacks = 0;
        int totalCommittedEvents = 0;
        int totalDuplicates = 0;
        int totalFalseAdvancements = 0;
        int delayedFrameSum = 0;
        int committedWordCountForDelay = 0;

        for (final trace in traces) {
          final committer = StreamingWordCommitter(
            requiredAgreementFrames: agreement,
            holdBackTailWords: holdBack,
          );

          final refNorm =
              WordMatcher.normalizeArabic(trace.referenceTranscript)
                  .split(' ')
                  .where((w) => w.isNotEmpty)
                  .toList();
          totalRefWords += refNorm.length;

          final firstSeenFrame = <int, int>{};
          for (var f = 0; f < trace.partialHypotheses.length; f++) {
            final partial = trace.partialHypotheses[f];
            final tokens = WordMatcher.normalizeArabic(partial)
                .split(' ')
                .where((w) => w.isNotEmpty)
                .toList();
            for (var idx = 0; idx < tokens.length; idx++) {
              firstSeenFrame.putIfAbsent(idx, () => f);
            }

            final prevLen = committer.committedPrefix.length;
            final decision = committer.onPartial(partial);

            // Check if newly committed words diverge from reference at that index
            for (var k = 0; k < decision.newlyCommittedWords.length; k++) {
              final wordIdx = prevLen + k;
              final committedWord = decision.newlyCommittedWords[k];
              if (wordIdx >= refNorm.length ||
                  refNorm[wordIdx] != committedWord) {
                totalFalseAdvancements++;
              }
              final seen = firstSeenFrame[wordIdx] ?? f;
              delayedFrameSum += (f - seen);
              committedWordCountForDelay++;
            }
          }

          final finalDecision = committer.onFinal(trace.finalTranscript);
          totalRollbacks += finalDecision.rollbackCount;
          totalCommittedEvents += committer.committedCount;
          totalDuplicates += committer.duplicateSuppressedCount;

          final finalCommitted = finalDecision.committedPrefix;
          final minLen = math.min(refNorm.length, finalCommitted.length);
          for (var i = 0; i < minLen; i++) {
            if (refNorm[i] == finalCommitted[i]) {
              totalCorrectCommitted++;
            }
          }
        }

        final accuracy =
            totalRefWords == 0 ? 1.0 : totalCorrectCommitted / totalRefWords;
        final falseAdvRate = totalCommittedEvents == 0
            ? 0.0
            : totalFalseAdvancements / totalCommittedEvents;
        final rollbackRate = totalCommittedEvents == 0
            ? 0.0
            : totalRollbacks / totalCommittedEvents;
        final meanDelay = committedWordCountForDelay == 0
            ? 0.0
            : delayedFrameSum / committedWordCountForDelay;

        results.add(CommitterSweepResult(
          requiredAgreementFrames: agreement,
          holdBackTailWords: holdBack,
          wordTrackingAccuracy: accuracy.clamp(0.0, 1.0),
          falseAdvancementRate: falseAdvRate.clamp(0.0, 1.0),
          rollbackRate: rollbackRate.clamp(0.0, 1.0),
          duplicateSuppressionCount: totalDuplicates,
          meanCommitDelayFrames: meanDelay,
        ));
      }
    }

    results.sort(
      (a, b) => b.accuracyFirstScore.compareTo(a.accuracyFirstScore),
    );
    return results;
  }

  /// Evaluates candidate configurations and applies hard [constraints] before
  /// comparing latency.
  ///
  /// If no configuration passes all constraints, [ValidatedCommitterConfig.validated]
  /// is `false` and [ValidatedCommitterConfig.selectedConfig] is `null`.
  static ValidatedCommitterConfig selectAccuracyFirstConfig(
    List<StreamingUtteranceTrace> traces, {
    required String configVersion,
    AccuracyFirstConstraints constraints = const AccuracyFirstConstraints(),
    List<int> agreementOptions = const [1, 2, 3, 4],
    List<int> holdBackOptions = const [0, 1, 2],
  }) {
    final all = optimizeCommitter(
      traces,
      agreementOptions: agreementOptions,
      holdBackOptions: holdBackOptions,
    );
    final passing = all.where(constraints.passes).toList();
    final nowIso = DateTime.now().toUtc().toIso8601String();

    if (passing.isEmpty) {
      return ValidatedCommitterConfig(
        configVersion: configVersion,
        validated: false,
        selectedConfig: null,
        passingCandidates: const <CommitterSweepResult>[],
        allCandidates: all,
        evaluatedAtIso: nowIso,
        failureReason:
            'No configuration satisfied all Accuracy-First constraints '
            '(minAcc=${constraints.minWordTrackingAccuracy}, '
            'maxFalseAdv=${constraints.maxFalseAdvancementRate}, '
            'maxRollback=${constraints.maxRollbackRate}).',
      );
    }

    // Among configurations passing all accuracy/safety constraints, pick the
    // best practical latency (lowest delay, tie-broken by accuracyFirstScore).
    passing.sort((a, b) {
      final cmpDelay = a.meanCommitDelayFrames.compareTo(b.meanCommitDelayFrames);
      if (cmpDelay != 0) return cmpDelay;
      return b.accuracyFirstScore.compareTo(a.accuracyFirstScore);
    });

    return ValidatedCommitterConfig(
      configVersion: configVersion,
      validated: true,
      selectedConfig: passing.first,
      passingCandidates: passing,
      allCandidates: all,
      evaluatedAtIso: nowIso,
    );
  }
}
