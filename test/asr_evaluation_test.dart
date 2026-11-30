import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tilawa_prototype/engine/asr_evaluator.dart';
import 'package:tilawa_prototype/engine/reference_index.dart';
import 'package:tilawa_prototype/engine/streaming_word_committer.dart';
import 'package:tilawa_prototype/engine/tilawa_tracker.dart';
import 'package:tilawa_prototype/engine/word_matcher.dart';

class _FakeAsrBackend implements AsrBackend {
  _FakeAsrBackend({
    required this.name,
    required this.responses,
  });

  @override
  final String name;
  final Map<int, AsrInferenceOutput> responses;
  int _callIndex = 0;

  @override
  Future<String?> initialize() async => null;

  @override
  Future<AsrInferenceOutput> transcribe(
    Float32List samples, {
    int sampleRate = 16000,
  }) async {
    final output = responses[_callIndex] ??
        const AsrInferenceOutput(transcript: '', inferenceLatencyMs: 10);
    _callIndex++;
    return output;
  }

  @override
  Future<void> dispose() async {}
}

Uint8List _buildMinimal16kMonoWav({int numSamples = 1600}) {
  final dataBytes = numSamples * 2;
  final byteData = ByteData(44 + dataBytes);
  void writeAscii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      byteData.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  writeAscii(0, 'RIFF');
  byteData.setUint32(4, 36 + dataBytes, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  byteData.setUint32(16, 16, Endian.little); // PCM chunk size
  byteData.setUint16(20, 1, Endian.little); // PCM format
  byteData.setUint16(22, 1, Endian.little); // mono
  byteData.setUint32(24, 16000, Endian.little); // sample rate
  byteData.setUint32(28, 32000, Endian.little); // byte rate
  byteData.setUint16(32, 2, Endian.little); // block align
  byteData.setUint16(34, 16, Endian.little); // bits per sample
  writeAscii(36, 'data');
  byteData.setUint32(40, dataBytes, Endian.little);
  return byteData.buffer.asUint8List();
}

void main() {
  group('StreamingWordCommitter', () {
    test('holds back unstable tail and commits only after 2-frame agreement',
        () {
      final committer = StreamingWordCommitter(
        requiredAgreementFrames: 2,
        holdBackTailWords: 1,
      );

      // Frame 1: "بسم الله" -> "الله" is held back, "بسم" has only 1 frame.
      final d1 = committer.onPartial('بسم الله');
      expect(d1.newlyCommittedWords, isEmpty);
      expect(d1.committedPrefix, isEmpty);
      expect(d1.unstableTail, ['بسم', 'الله']);

      // Frame 2: "بسم الله الرحمن" -> "بسم" & "الله" both appear before tail,
      // "بسم" now has 2 frames agreement -> committed! "الله" has 2 frames too.
      final d2 = committer.onPartial('بسم الله الرحمن');
      expect(d2.newlyCommittedWords, ['بسم', 'الله']);
      expect(d2.committedPrefix, ['بسم', 'الله']);
      expect(d2.unstableTail, ['الرحمن']);

      // Frame 3: Duplicate partial does not re-emit already committed words.
      final d3 = committer.onPartial('بسم الله الرحمن');
      expect(d3.newlyCommittedWords, isEmpty);
      expect(committer.duplicateSuppressedCount, 1);
    });

    test('triggers exact rollback and correction when final Whisper disagrees',
        () {
      final committer = StreamingWordCommitter(
        requiredAgreementFrames: 2,
        holdBackTailWords: 1,
      );

      committer.onPartial('الحمد لله رب');
      final d2 = committer.onPartial('الحمد لله العالمين');
      expect(d2.committedPrefix, ['الحمد', 'لله']);

      // Suppose final Whisper transcript corrects "لله" -> "لله رب العالمين"
      // or diverges at index 1:
      final finalDecision = committer.onFinal('الحمد لرب العالمين');
      expect(finalDecision.isFinal, isTrue);
      expect(finalDecision.rollbackCount, 1);
      expect(finalDecision.correctedWords, ['لرب', 'العالمين']);
      expect(finalDecision.committedPrefix, ['الحمد', 'لرب', 'العالمين']);
      expect(committer.committedPrefix, isEmpty); // reset for next utterance
    });
  });

  group('AsrMetrics & AsrEvaluator', () {
    test('computes WER, Alef-normalized WER, and CER accurately', () {
      const ref = 'بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ';
      const hypExactNorm = 'بسم الله الرحمان الرحيم';
      const hypOneSub = 'بسم الله الرحمن الكريم';

      expect(
        AsrMetrics.computeWer(ref, hypExactNorm, alefNormalized: true),
        0.0,
      );
      expect(
        AsrMetrics.computeWer(ref, hypOneSub, alefNormalized: true),
        closeTo(0.25, 1e-6),
      );
      expect(
        AsrMetrics.computeCer(ref, hypExactNorm, alefNormalized: true),
        0.0,
      );
    });

    test('parses authorized Quran-Lab JSONL and evaluates splits side-by-side',
        () async {
      final tempDir = Directory.systemTemp.createTempSync('asr_eval_test_');
      try {
        final wav1 = File('${tempDir.path}/studio_1.wav')
          ..writeAsBytesSync(_buildMinimal16kMonoWav());
        final wav2 = File('${tempDir.path}/phone_1.wav')
          ..writeAsBytesSync(_buildMinimal16kMonoWav());

        final jsonlFile = File('${tempDir.path}/metadata.jsonl');
        jsonlFile.writeAsStringSync([
          jsonEncode({
            'id': 's1',
            'audio_path': 'studio_1.wav',
            'text': 'الحمد لله رب العالمين',
            'split': 'everyayah_heldout',
          }),
          jsonEncode({
            'id': 'p1',
            'audio_path': 'phone_1.wav',
            'text': 'مالك يوم الدين',
            'split': 'tlog_holdout',
          }),
        ].join('\n'));

        expect(wav1.existsSync(), isTrue);
        expect(wav2.existsSync(), isTrue);

        final samples = AsrMetrics.loadAuthorizedJsonlSamples(
          jsonlFile.path,
          audioRootDir: tempDir.path,
        );
        expect(samples.length, 2);
        expect(samples[0].split, 'everyayah_heldout');
        expect(samples[1].split, 'tlog_holdout');

        const evaluator = AsrEvaluator();
        final whisperFake = _FakeAsrBackend(
          name: 'whisper-baseline',
          responses: {
            0: const AsrInferenceOutput(
              transcript: 'الحمد لله رب العالمين',
              inferenceLatencyMs: 280.0,
            ),
            1: const AsrInferenceOutput(
              transcript: 'ملك يوم الدين',
              inferenceLatencyMs: 310.0,
            ),
          },
        );
        final streamingFake = _FakeAsrBackend(
          name: 'fastconformer-streaming',
          responses: {
            0: const AsrInferenceOutput(
              transcript: 'الحمد لله رب العالمين',
              inferenceLatencyMs: 95.0,
              firstPartialLatencyMs: 42.0,
              stableWordLatencyMs: 70.0,
              partialHypotheses: [
                'الحمد لله',
                'الحمد لله رب',
                'الحمد لله رب العالمين',
              ],
            ),
            1: const AsrInferenceOutput(
              transcript: 'مالك يوم الدين',
              inferenceLatencyMs: 110.0,
              firstPartialLatencyMs: 48.0,
              stableWordLatencyMs: 80.0,
              partialHypotheses: [
                'مالك يوم',
                'مالك يوم الدين',
              ],
            ),
          },
        );

        final whisperReport =
            await evaluator.evaluateBackend(whisperFake, samples);
        final streamingReport =
            await evaluator.evaluateBackend(streamingFake, samples);

        expect(whisperReport.overall.meanAlefNormalizedWer, closeTo(1 / 6, 1e-6));
        expect(streamingReport.overall.meanAlefNormalizedWer, 0.0);
        expect(
          streamingReport.overall.meanAlefNormalizedWer,
          lessThan(whisperReport.overall.meanAlefNormalizedWer),
        );
        expect(
          streamingReport.bySplit['tlog_holdout']?.meanFirstPartialLatencyMs,
          48.0,
        );
        expect(
          streamingReport.overall.meanInferenceLatencyMs,
          lessThan(whisperReport.overall.meanInferenceLatencyMs),
        );
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('preserves baseline WordMatcher API compatibility', () {
      const w1 = 'بِسْمِ';
      const w2 = 'ٱللَّهِ';
      final words = <ReferenceWord>[
        const ReferenceWord(
          ref: WordRef(surah: 1, ayah: 1, word: 1),
          text: w1,
          start: 0,
          end: 0,
          isolatedPhonemes: '',
        ),
        const ReferenceWord(
          ref: WordRef(surah: 1, ayah: 1, word: 2),
          text: w2,
          start: 0,
          end: 0,
          isolatedPhonemes: '',
        ),
      ];
      const ayah = ReferenceAyah(
        surah: 1,
        ayah: 1,
        words: [w1, w2],
        phonemes: '',
        offsets: [],
        iso: [],
        globalStart: 0,
        globalEnd: 0,
        firstWordIndex: 0,
      );
      final ref = ReferenceIndex(
        version: 'v2-test',
        phonemes: '',
        grams: const {},
        ayahs: const [ayah],
        words: words,
        ayahsBySurah: const {1: [ayah]},
      );
      final matcher = WordMatcher(index: ref, targetSurah: 1);
      final update = matcher.alignUtterance('بسم الله');
      expect(update.phase, TrackingPhase.matched);
      expect(update.currentWord?.ayah, 1);
      expect(update.currentWord?.word, 2);
    });
  });
}
