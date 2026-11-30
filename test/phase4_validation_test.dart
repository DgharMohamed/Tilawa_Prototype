import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tilawa_prototype/engine/device_profiler.dart';
import 'package:tilawa_prototype/engine/pipeline_evaluator.dart';
import 'package:tilawa_prototype/engine/recording_dataset_manager.dart';
import 'package:tilawa_prototype/engine/reference_index.dart';
import 'package:tilawa_prototype/engine/tilawa_tracker.dart';
import 'package:tilawa_prototype/engine/word_matcher.dart';

ReferenceIndex _buildLongSessionIndex() {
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

  addAyah(1, 1, ['بِسْمِ', 'ٱللَّهِ', 'ٱلرَّحْمَـٰنِ', 'ٱلرَّحِيمِ']);
  addAyah(1, 2, ['ٱلْحَمْدُ', 'لِلَّهِ', 'رَبِّ', 'ٱلْعَـٰلَمِينَ']);
  addAyah(1, 3, ['ٱلرَّحْمَـٰنِ', 'ٱلرَّحِيمِ']);
  addAyah(1, 4, ['مَـٰلِكِ', 'يَوْمِ', 'ٱلدِّينِ']);
  addAyah(1, 5, ['إِيَّاكَ', 'نَعْبُدُ', 'وَإِيَّاكَ', 'نَسْتَعِينُ']);
  addAyah(1, 6, ['ٱهْدِنَا', 'ٱلصِّرَٰطَ', 'ٱلْمُسْتَقِيمَ']);
  addAyah(1, 7, [
    'صِرَٰطَ',
    'ٱلَّذِينَ',
    'أَنْعَمْتَ',
    'عَلَيْهِمْ',
    'غَيْرِ',
    'ٱلْمَغْضُوبِ',
    'عَلَيْهِمْ',
    'وَلَا',
    'ٱلضَّآلِّينَ',
  ]);

  return ReferenceIndex(
    version: 'v2-phase4-test',
    phonemes: '',
    grams: const {},
    ayahs: ayahs,
    words: words,
    ayahsBySurah: bySurah,
  );
}

void main() {
  group('Task 2 – PipelineProfiler', () {
    test('distinguishes unsupported telemetry (null) and computes P50/P95',
        () async {
      final profiler = PipelineProfiler(appVersion: '1.0.0+1');
      await profiler.markSessionStart();
      profiler.recordModelInit(420.0);
      profiler.recordFirstAsrResultLatency(180.0);
      profiler.recordFirstStableWordLatency(260.0);
      profiler.recordFinalUtteranceLatency(510.0);

      for (final ms in [200.0, 250.0, 300.0, 450.0, 800.0]) {
        profiler.recordSample(PipelineTimingSample(
          vadDurationMs: 4.0,
          whisperDurationMs: ms - 10.0,
          matchingDurationMs: 6.0,
          totalPipelineDurationMs: ms,
          droppedFrames: 0,
          bufferOverflows: 0,
        ));
      }

      final report = await profiler.buildReport();
      expect(report.modelInitTimeMs, 420.0);
      expect(report.firstAsrResultLatencyMs, 180.0);
      expect(report.firstStableWordLatencyMs, 260.0);
      expect(report.finalUtteranceLatencyMs, 510.0);
      expect(report.p50PipelineLatencyMs, 300.0);
      expect(report.p95PipelineLatencyMs, 800.0);
      expect(report.peakRssBytes, greaterThan(0));
      // On non-Android test host, Android-specific RAM/CPU fields are null.
      if (!Platform.isAndroid) {
        expect(report.deviceInfo.totalRamBytes, isNull);
        expect(report.cpuTimeDeltaMs, isNull);
      }
    });
  });

  group('Task 3 – DatasetIntegrityValidator', () {
    test('detects missing files, bad headers, wrong sample rate, duplicates & bad refs',
        () async {
      final tempDir = Directory.systemTemp.createTempSync('ds_integrity_');
      try {
        final manager = RecordingDatasetManager(rootDir: tempDir.path);
        final validPcm = Uint8List(3200);
        await manager.savePcm16Recording(
          recordingId: 'valid_1',
          surah: 1,
          startAyah: 1,
          endAyah: 2,
          pcm16Bytes: validPcm,
          referenceTranscript: 'بسم الله الرحمن الرحيم',
          sampleRate: 16000,
        );

        final okReport = await DatasetIntegrityValidator.validate(manager);
        expect(okReport.isValid, isTrue);
        expect(okReport.validEntries, 1);

        // Append corrupted entries to manifest
        final badWavFile = File('${tempDir.path}/bad_header.wav')
          ..writeAsBytesSync(Uint8List(20));
        final wrongRateFile = File('${tempDir.path}/wrong_rate.wav')
          ..writeAsBytesSync(RecordingDatasetManager.encodePcm16ToWav(
            Uint8List(1600),
            sampleRate: 8000,
          ));
        expect(badWavFile.existsSync(), isTrue);
        expect(wrongRateFile.existsSync(), isTrue);

        final lines = <String>[
          ...File(manager.manifestPath).readAsLinesSync(),
          jsonEncode(const LocalRecordingEntry(
            recordingId: 'valid_1', // duplicate ID
            surah: 0, // invalid surah
            startAyah: 2,
            endAyah: 1, // invalid range
            audioFilePath: 'missing.wav', // missing file
            sampleRate: 16000,
            durationSec: 1.0,
            referenceTranscript: '', // empty transcript
          ).toJson()),
          jsonEncode(const LocalRecordingEntry(
            recordingId: 'bad_hdr',
            surah: 1,
            startAyah: 1,
            endAyah: 1,
            audioFilePath: 'bad_header.wav',
            sampleRate: 16000,
            durationSec: 1.0,
            referenceTranscript: 'بسم الله',
          ).toJson()),
          jsonEncode(const LocalRecordingEntry(
            recordingId: 'wrong_sr',
            surah: 1,
            startAyah: 1,
            endAyah: 1,
            audioFilePath: 'wrong_rate.wav',
            sampleRate: 8000,
            durationSec: 1.0,
            referenceTranscript: 'بسم الله',
          ).toJson()),
        ];
        File(manager.manifestPath).writeAsStringSync('${lines.join('\n')}\n');

        final badReport = await DatasetIntegrityValidator.validate(manager);
        expect(badReport.isValid, isFalse);
        final issueTypes = badReport.issues.map((i) => i.type).toSet();
        expect(issueTypes, contains(DatasetIssueType.duplicateRecordingId));
        expect(issueTypes, contains(DatasetIssueType.missingAudioFile));
        expect(issueTypes, contains(DatasetIssueType.invalidWavHeader));
        expect(issueTypes, contains(DatasetIssueType.incorrectSampleRate));
        expect(issueTypes, contains(DatasetIssueType.emptyTranscript));
        expect(issueTypes, contains(DatasetIssueType.invalidQuranReference));
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });
  });

  group('Task 5 – Constrained Accuracy-First Selector', () {
    test('enforces hard constraints and refuses to pick winner when none pass',
        () {
      const noisyTrace = [
        StreamingUtteranceTrace(
          id: 'noisy',
          partialHypotheses: ['كلام غير صحيح', 'نص مختلف تماما'],
          finalTranscript: 'كلام غير صحيح',
          referenceTranscript: 'بسم الله الرحمن الرحيم',
        ),
      ];

      final rejected = PipelineEvaluator.selectAccuracyFirstConfig(
        noisyTrace,
        configVersion: 'phase4-v1',
        constraints: const AccuracyFirstConstraints(
          minWordTrackingAccuracy: 0.90,
        ),
      );
      expect(rejected.validated, isFalse);
      expect(rejected.selectedConfig, isNull);
      expect(rejected.failureReason, isNotNull);
    });
  });

  group('Task 6 & 7 – Long-Session, Recovery & Text Preservation', () {
    test('tracks full Fatiha session with pause, noise, and restart cleanly',
        () {
      final index = _buildLongSessionIndex();
      final matcher = WordMatcher(index: index, targetSurah: 1);

      // Ayah 1-3 continuous
      var u = matcher.alignUtterance('بسم الله الرحمن الرحيم');
      expect(u.phase, TrackingPhase.matched);
      u = matcher.alignUtterance('الحمد لله رب العالمين');
      expect(u.currentWord?.ayah, 3);

      // Pause / noise utterance should not jump cursor
      final beforeNoise = u.currentWord;
      u = matcher.alignUtterance('همهمة غير مفهومة');
      expect(u.phase, TrackingPhase.uncertain);
      expect(u.currentWord?.key, beforeNoise?.key);

      // Resume at Ayah 3-7
      u = matcher.alignUtterance('الرحمن الرحيم مالك يوم الدين');
      expect(u.currentWord?.ayah, 5);

      // Stop and restart session
      matcher.reset(surah: 1);
      final restarted = matcher.alignUtterance('بسم الله');
      expect(restarted.currentWord?.ayah, 1);
      expect(restarted.currentWord?.word, 3);

      // Verify original Uthmani text in ReferenceIndex is untouched
      expect(index.words.first.text, 'بِسْمِ');
    });

    test('tracks Muqattaat including spelled-out and Whisper phonetic variants',
        () {
      final ayahs = <ReferenceAyah>[];
      final words = <ReferenceWord>[];
      final bySurah = <int, List<ReferenceAyah>>{};

      void add(int s, int a, List<String> wList) {
        final first = words.length;
        for (var i = 0; i < wList.length; i++) {
          words.add(ReferenceWord(
            ref: WordRef(surah: s, ayah: a, word: i + 1),
            text: wList[i],
            start: 0,
            end: 0,
            isolatedPhonemes: '',
          ));
        }
        final ay = ReferenceAyah(
          surah: s,
          ayah: a,
          words: wList,
          phonemes: '',
          offsets: const [],
          iso: const [],
          globalStart: 0,
          globalEnd: 0,
          firstWordIndex: first,
        );
        ayahs.add(ay);
        bySurah.putIfAbsent(s, () => []).add(ay);
      }

      add(19, 1, ['كٓهيعٓصٓ']);
      add(19, 2, ['ذِكْرُ', 'رَحْمَتِ', 'رَبِّكَ']);
      add(2, 1, ['الٓمٓ']);
      add(2, 2, ['ذَٰلِكَ', 'ٱلْكِتَـٰبُ']);
      add(42, 1, ['حمٓ']);
      add(42, 2, ['عٓسٓقٓ']);
      add(42, 3, ['كَذَٰلِكَ', 'يُوحِىٓ']);

      final idx = ReferenceIndex(
        version: 'v2-muqattaat',
        phonemes: '',
        grams: const {},
        ayahs: ayahs,
        words: words,
        ayahsBySurah: bySurah,
      );

      // Surah 19: Whisper real-device phonetic output "كَافَى يَا عِصَى"
      final m19 = WordMatcher(index: idx, targetSurah: 19);
      final u19 = m19.alignUtterance('كَافَى يَا عِصَى');
      expect(u19.phase, TrackingPhase.matched);
      expect(u19.wordStatuses['19:1:1'], WordStatus.correct);
      expect(u19.currentWord?.ayah, 2);

      // Surah 2: Spelled-out "ألف لام ميم"
      final m2 = WordMatcher(index: idx, targetSurah: 2);
      final u2 = m2.alignUtterance('ألف لام ميم');
      expect(u2.phase, TrackingPhase.matched);
      expect(u2.wordStatuses['2:1:1'], WordStatus.correct);
      expect(u2.currentWord?.ayah, 2);

      // Surah 42: "حا ميم عين سين قاف"
      final m42 = WordMatcher(index: idx, targetSurah: 42);
      final u42 = m42.alignUtterance('حا ميم عين سين قاف');
      expect(u42.phase, TrackingPhase.matched);
      expect(u42.wordStatuses['42:1:1'], WordStatus.correct);
      expect(u42.wordStatuses['42:2:1'], WordStatus.correct);
      expect(u42.currentWord?.ayah, 3);
    });

    test('returns cursor to mistaken word and resumes reading from it', () {
      final index = _buildLongSessionIndex();
      final matcher = WordMatcher(
        index: index,
        mode: TilawaMode.memorization,
        targetSurah: 1,
        fromAyah: 2,
      );

      // Mispronounce "رَبِّ" (1:2:3) as "فسبح"
      final err = matcher.alignUtterance('الحمد لله فسبح العالمين');
      expect(err.wordStatuses['1:2:3'], WordStatus.mistake);
      expect(err.currentWord?.key, '1:2:3');

      // Re-read starting from the mistaken word "رب العالمين"
      final fixed = matcher.alignUtterance('رب العالمين');
      expect(fixed.wordStatuses['1:2:3'], WordStatus.correct);
      expect(fixed.wordStatuses['1:2:4'], WordStatus.correct);
      expect(fixed.currentWord?.key, '1:3:1');
    });

    test('matches Uthmani dotless-Ya (فِى / ٱلَّذِى) with Imlai ي in memorization',
        () {
      const w1 = 'فِى';
      const w2 = 'جِيدِهَا';
      const ay = ReferenceAyah(
        surah: 111,
        ayah: 5,
        words: [w1, w2],
        phonemes: '',
        offsets: [],
        iso: [],
        globalStart: 0,
        globalEnd: 0,
        firstWordIndex: 0,
      );
      final idx = ReferenceIndex(
        version: 'v2-uthmani-ya',
        phonemes: '',
        grams: const {},
        ayahs: const [ay],
        words: const [
          ReferenceWord(
            ref: WordRef(surah: 111, ayah: 5, word: 1),
            text: w1,
            start: 0,
            end: 0,
            isolatedPhonemes: '',
          ),
          ReferenceWord(
            ref: WordRef(surah: 111, ayah: 5, word: 2),
            text: w2,
            start: 0,
            end: 0,
            isolatedPhonemes: '',
          ),
        ],
        ayahsBySurah: const {111: [ay]},
      );

      final matcher = WordMatcher(
        index: idx,
        mode: TilawaMode.memorization,
        targetSurah: 111,
      );
      final u = matcher.alignUtterance('فِي جِيدِهَا');
      expect(u.wordStatuses['111:5:1'], WordStatus.correct);
      expect(u.wordStatuses['111:5:2'], WordStatus.correct);
    });

    test('Hybrid mode: tentative streaming advances, Whisper verifies & catches mistakes',
        () {
      final index = _buildLongSessionIndex();
      final matcher = WordMatcher(
        index: index,
        mode: TilawaMode.memorization,
        targetSurah: 1,
        fromAyah: 2,
      );

      // 1. Tentative Zipformer pass advances cursor smoothly during speech
      final tent = matcher.alignUtterance(
        'الحمد لله رب العالمين',
        tentative: true,
      );
      expect(tent.currentWord?.key, '1:3:1');

      // 2. Authoritative Whisper pass at pause detects Harakat mistake on "رُبُّ"
      // and rolls back cursor to 1:2:3!
      final verified = matcher.alignUtterance(
        'الْحَمْدُ لِلَّهِ رُبُّ الْعَالَمِينَ',
        tentative: false,
      );
      expect(verified.wordStatuses['1:2:3'], WordStatus.mistake);
      expect(verified.currentWord?.key, '1:2:3');
    });

    test('recovers when user repeats phrase behind cursor to finish last word',
        () {
      final index = _buildLongSessionIndex();
      final matcher = WordMatcher(
        index: index,
        mode: TilawaMode.memorization,
        targetSurah: 1,
        fromAyah: 2,
      );

      // Advance to 1:2:4 ("ٱلْعَـٰلَمِينَ")
      final partial = matcher.alignUtterance('الْحَمْدُ لِلَّهِ رَبِّ');
      expect(partial.currentWord?.key, '1:2:4');

      // User repeats whole ayah 2 to finish the last word 1:2:4
      final completed = matcher.alignUtterance('الْحَمْدُ لِلَّهِ رَبِّ الْعَالَمِينَ');
      expect(completed.wordStatuses['1:2:4'], WordStatus.correct);
      expect(completed.currentWord?.key, '1:3:1');
    });

    test('Hybrid Free mode: stale Whisper segment does not pull live cursor back',
        () {
      final index = _buildLongSessionIndex();
      final matcher = WordMatcher(
        index: index,
        mode: TilawaMode.free,
        targetSurah: 1,
      );

      // Zipformer has already moved cursor to Ayah 3 (1:3:1)
      matcher.alignUtterance('بسم الله الرحمن الرحيم', tentative: true);
      final tent =
          matcher.alignUtterance('الحمد لله رب العالمين', tentative: true);
      expect(tent.currentWord?.key, '1:3:1');

      // Lagging Whisper segment arrives for Ayah 1 -> must NOT pull cursor back to 1:2:1
      final stale = matcher.alignUtterance(
        'بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ',
        tentative: false,
      );
      expect(stale.currentWord?.key, '1:3:1');
    });

    test('Free mode phonetic relaxation tolerates near-homophone ASR slips',
        () {
      const ay = ReferenceAyah(
        surah: 10,
        ayah: 4,
        words: ['وَعَمِلُوا۟', 'ٱلصَّـٰلِحَـٰتِ', 'بِٱلْقِسْطِ'],
        phonemes: '',
        offsets: [],
        iso: [],
        globalStart: 0,
        globalEnd: 0,
        firstWordIndex: 0,
      );
      final idx = ReferenceIndex(
        version: 'v2-phonetic',
        phonemes: '',
        grams: const {},
        ayahs: const [ay],
        words: const [
          ReferenceWord(
            ref: WordRef(surah: 10, ayah: 4, word: 1),
            text: 'وَعَمِلُوا۟',
            start: 0,
            end: 0,
            isolatedPhonemes: '',
          ),
          ReferenceWord(
            ref: WordRef(surah: 10, ayah: 4, word: 2),
            text: 'ٱلصَّـٰلِحَـٰتِ',
            start: 0,
            end: 0,
            isolatedPhonemes: '',
          ),
          ReferenceWord(
            ref: WordRef(surah: 10, ayah: 4, word: 3),
            text: 'بِٱلْقِسْطِ',
            start: 0,
            end: 0,
            isolatedPhonemes: '',
          ),
        ],
        ayahsBySurah: const {10: [ay]},
      );

      final freeMatcher = WordMatcher(
        index: idx,
        mode: TilawaMode.free,
        targetSurah: 10,
      );
      // "بالقسد" (د/ط confusion) is tolerated in Free mode
      final uFree = freeMatcher.alignUtterance('وعملوا الصلحت بالقسد');
      expect(uFree.phase, TrackingPhase.matched);
      expect(uFree.wordStatuses['10:4:3'], WordStatus.correct);
    });
  });
}
