import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tilawa_prototype/engine/pipeline_evaluator.dart';
import 'package:tilawa_prototype/engine/recording_dataset_manager.dart';
import 'package:tilawa_prototype/engine/reference_index.dart';
import 'package:tilawa_prototype/engine/tilawa_tracker.dart';
import 'package:tilawa_prototype/engine/wav_decoder.dart';
import 'package:tilawa_prototype/engine/word_matcher.dart';

ReferenceIndex _buildPhase3Index() {
  final ayahs = <ReferenceAyah>[];
  final words = <ReferenceWord>[];
  final bySurah = <int, List<ReferenceAyah>>{};

  void addAyah(int s, int a, List<String> wList) {
    final firstIdx = words.length;
    for (var i = 0; i < wList.length; i++) {
      words.add(ReferenceWord(
        ref: WordRef(surah: s, ayah: a, word: i + 1),
        text: wList[i],
        start: 0,
        end: 0,
        isolatedPhonemes: '',
      ));
    }
    final ayah = ReferenceAyah(
      surah: s,
      ayah: a,
      words: wList,
      phonemes: '',
      offsets: const [],
      iso: const [],
      globalStart: 0,
      globalEnd: 0,
      firstWordIndex: firstIdx,
    );
    ayahs.add(ayah);
    bySurah.putIfAbsent(s, () => []).add(ayah);
  }

  // Surah 2 sample ayahs with Uthmani forms & repeated phrase
  addAyah(2, 1, ['الٓمٓ']);
  addAyah(2, 2, ['ذَٰلِكَ', 'ٱلْكِتَـٰبُ', 'لَا', 'رَيْبَ', 'فِيهِ']);
  addAyah(2, 3, ['وَيُقِيمُونَ', 'ٱلصَّلَوٰةَ', 'وَءَاتُوا۟', 'ٱلزَّكَوٰةَ']);
  addAyah(2, 10, ['لَهُمْ', 'عَذَابٌ', 'أَلِيمٌ']);
  addAyah(2, 104, ['لَهُمْ', 'عَذَابٌ', 'أَلِيمٌ']);

  return ReferenceIndex(
    version: 'v2-phase3-test',
    phonemes: '',
    grams: const {},
    ayahs: ayahs,
    words: words,
    ayahsBySurah: bySurah,
  );
}

void main() {
  group('RecordingDatasetManager', () {
    test('saves local WAV, manifest JSONL, and manual word annotations',
        () async {
      final tempDir = Directory.systemTemp.createTempSync('rec_ds_test_');
      try {
        final manager = RecordingDatasetManager(rootDir: tempDir.path);
        // 0.5s of 16 kHz PCM16 silence/tone
        final pcm = Uint8List(16000);
        final entry = await manager.savePcm16Recording(
          recordingId: 'rec_001',
          surah: 1,
          startAyah: 1,
          endAyah: 2,
          pcm16Bytes: pcm,
          referenceTranscript: 'بسم الله الرحمن الرحيم',
          deviceInfo: 'Local Test Harness',
          reciterProfile: 'ordinary_user',
          notes: 'Natural pause before ayah 2',
          wordAnnotations: const [
            WordAnnotation(
              wordIndex: 2,
              wordText: 'الرحمن',
              category: 'pause',
            ),
          ],
        );

        expect(entry.durationSec, closeTo(0.5, 1e-6));
        expect(File('${tempDir.path}/rec_001.wav').existsSync(), isTrue);

        final updated = await manager.updateAnnotations(
          recordingId: 'rec_001',
          notes: 'Verified manually',
        );
        expect(updated?.notes, 'Verified manually');

        final samples = await manager.loadAsBenchmarkSamples();
        expect(samples.length, 1);
        expect(samples.first.surah, 1);
        expect(samples.first.split, 'ordinary_user');
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });
  });

  group('PipelineEvaluator & Committer Optimization', () {
    test('analyzes audio quality and VAD segmentation on real local asset WAV',
        () {
      final wavFile = File('assets/test_sample.wav');
      if (wavFile.existsSync()) {
        final samples = decodeWavTo16kMono(wavFile.readAsBytesSync());
        final quality = PipelineEvaluator.analyzeAudioQuality(samples);
        final vad = PipelineEvaluator.analyzeVadSegmentation(samples);
        expect(quality.durationSec, greaterThan(0.1));
        expect(quality.clippingRatio, lessThan(0.1));
        expect(vad.segmentCount, greaterThanOrEqualTo(0));
      }

      // Synthetic clipped/paused waveform check
      final synth = Float32List(16000);
      for (var i = 0; i < 4000; i++) {
        synth[i] = 0.2 * math.sin(2 * math.pi * 220 * i / 16000);
      }
      // 4000..12000 silence (0.5s pause)
      for (var i = 12000; i < 16000; i++) {
        synth[i] = 0.2 * math.sin(2 * math.pi * 220 * i / 16000);
      }
      final vadSynth = PipelineEvaluator.analyzeVadSegmentation(synth);
      expect(vadSynth.segmentCount, 2);
      expect(vadSynth.maxSilenceGapSec, greaterThanOrEqualTo(0.4));
    });

    test('separates ASR errors from WordMatcher errors', () {
      final idx = _buildPhase3Index();
      final diag = PipelineEvaluator.evaluateMatching(
        index: idx,
        surah: 2,
        startAyah: 2,
        endAyah: 3,
        referenceText: 'ذلك الكتاب لا ريب فيه ويقيمون الصلاة وآتوا الزكاة',
        asrText: 'ذلك الكتاب لا ريب فيه ويقيمون الصلاه واتو الزكاه',
      );
      expect(diag.oracleMatchAccuracy, 1.0);
      expect(diag.asrMatchAccuracy, greaterThanOrEqualTo(0.85));
      expect(diag.cursorReachedExpectedEnd, isTrue);
    });

    test('Accuracy-First sweep penalizes aggressive 1-frame 0-holdBack', () {
      const traces = [
        StreamingUtteranceTrace(
          id: 't1',
          partialHypotheses: [
            'بسم ال', // unstable tail
            'بسم الله الر', // unstable tail
            'بسم الله الرحمن',
            'بسم الله الرحمن الرحيم',
            'بسم الله الرحمن الرحيم',
          ],
          finalTranscript: 'بسم الله الرحمن الرحيم',
          referenceTranscript: 'بسم الله الرحمن الرحيم',
        ),
        StreamingUtteranceTrace(
          id: 't2',
          partialHypotheses: [
            'الحمد لله ربي', // unstable wrong word
            'الحمد لله رب',
            'الحمد لله رب العالمين',
            'الحمد لله رب العالمين',
          ],
          finalTranscript: 'الحمد لله رب العالمين',
          referenceTranscript: 'الحمد لله رب العالمين',
        ),
      ];

      final sweep = PipelineEvaluator.optimizeCommitter(traces);
      final best = sweep.first;
      final aggressive = sweep.firstWhere(
        (r) => r.requiredAgreementFrames == 1 && r.holdBackTailWords == 0,
      );

      expect(best.falseAdvancementRate, lessThanOrEqualTo(aggressive.falseAdvancementRate));
      expect(best.accuracyFirstScore, greaterThan(aggressive.accuracyFirstScore));
    });
  });

  group('WordMatcher Arabic Normalization, Ambiguity Guard & Rollback', () {
    test('normalizes expanded Uthmani/Imlai spellings without hiding strict mode',
        () {
      expect(WordMatcher.normalizeArabic('ٱلصَّلَوٰةَ'), 'الصلاه');
      expect(WordMatcher.normalizeArabic('ٱلزَّكَوٰةَ'), 'الزكاه');
      expect(WordMatcher.normalizeArabic('ٱلسَّمَـٰوَٰتِ'), 'السماوات');
      expect(WordMatcher.normalizeArabic('ذَٰلِكَ'), 'ذلك');
      expect(WordMatcher.normalizeArabic('ٱلَّيْلِ'), 'الليل');
      expect(
        WordMatcher.normalizeArabic('ٱلصَّلَوٰةَ', strict: true),
        'الصلاة',
      );
    });

    test('keeps cursor at confirmed position when phrase is ambiguous', () {
      final idx = _buildPhase3Index();
      final matcher = WordMatcher(index: idx, targetSurah: 2);
      // Not locked yet; "لهم عذاب اليم" appears identically in 2:10 and 2:104.
      final update = matcher.alignUtterance('لهم عذاب اليم');
      expect(update.phase, TrackingPhase.uncertain);
      expect(update.locked, isFalse);
    });

    test('rolls back preliminary words and realigns on final Whisper correction',
        () {
      final idx = _buildPhase3Index();
      final matcher = WordMatcher(index: idx, targetSurah: 2, fromAyah: 2, toAyah: 3);
      matcher.alignUtterance('ذلك الكتاب لا ريب');
      final rolled = matcher.rollbackAndRealign(
        1,
        correctedWords: ['ريب', 'فيه'],
      );
      expect(rolled.phase, TrackingPhase.recovering);
      expect(rolled.currentWord?.ayah, 3);
      expect(rolled.currentWord?.word, 1);
    });
  });
}
