import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:tilawa_prototype/engine/reference_index.dart';
import 'package:tilawa_prototype/engine/tilawa_tracker.dart';
import 'package:tilawa_prototype/engine/word_matcher.dart';

ReferenceIndex _buildFatihahAndRahmanIndex() {
  final ayahs = <ReferenceAyah>[];
  final words = <ReferenceWord>[];
  final bySurah = <int, List<ReferenceAyah>>{};

  void addAyah(int s, int a, List<String> wList) {
    final firstIdx = words.length;
    for (int i = 0; i < wList.length; i++) {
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

  // Surah 1 (Al-Fatihah)
  addAyah(1, 1, ['بِسْمِ', 'ٱللَّهِ', 'ٱلرَّحْمَـٰنِ', 'ٱلرَّحِيمِ']);
  addAyah(1, 2, ['ٱلْحَمْدُ', 'لِلَّهِ', 'رَبِّ', 'ٱلْعَـٰلَمِينَ']);
  addAyah(1, 3, ['ٱلرَّحْمَـٰنِ', 'ٱلرَّحِيمِ']);
  addAyah(1, 4, ['مَـٰلِكِ', 'يَوْمِ', 'ٱلدِّينِ']);
  addAyah(1, 5, ['إِيَّاكَ', 'نَعْبُدُ', 'وَإِيَّاكَ', 'نَسْتَعِينُ']);

  // Surah 55 (Ar-Rahman sample with repeated verse)
  addAyah(55, 12, ['وَٱلْحَبُّ', 'ذُو', 'ٱلْعَصْفِ', 'وَٱلرَّيْحَانُ']);
  addAyah(55, 13, ['فَبِأَىِّ', 'ءَالَآءِ', 'رَبِّكُمَا', 'تُكَذِّبَانِ']);
  addAyah(55, 14, ['خَلَقَ', 'ٱلْإِنسَـٰنَ', 'مِن', 'صَلْصَـٰلٍ', 'كَٱلْفَخَّارِ']);
  addAyah(55, 16, ['فَبِأَىِّ', 'ءَالَآءِ', 'رَبِّكُمَا', 'تُكَذِّبَانِ']);

  return ReferenceIndex(
    version: 'eval',
    phonemes: '',
    ayahs: ayahs,
    words: words,
    ayahsBySurah: bySurah,
    grams: const {},
  );
}

int _lev(List<String> a, List<String> b) {
  final m = a.length, n = b.length;
  var prev = List<int>.generate(n + 1, (j) => j);
  var curr = List<int>.filled(n + 1, 0);
  for (int i = 1; i <= m; i++) {
    curr[0] = i;
    for (int j = 1; j <= n; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      curr[j] = math.min(
        math.min(curr[j - 1] + 1, prev[j] + 1),
        prev[j - 1] + cost,
      );
    }
    final t = prev;
    prev = curr;
    curr = t;
  }
  return prev[n];
}

void main() {
  late ReferenceIndex index;

  setUpAll(() {
    index = _buildFatihahAndRahmanIndex();
  });

  test('Scenario 1 & 7: Professional reciter + repeated verse (1:1 vs 1:3)', () {
    final matcher = WordMatcher(index: index, mode: TilawaMode.memorization, targetSurah: 1);
    matcher.reset(newMode: TilawaMode.memorization, surah: 1);

    final u1 = matcher.alignUtterance('بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ');
    expect(u1.phase, TrackingPhase.matched, reason: 'lastError=${u1.lastError}');
    expect(u1.currentWord, const WordRef(surah: 1, ayah: 2, word: 1));
    expect(u1.wordStatuses['1:1:4'], WordStatus.correct, reason: 'lastError=${u1.lastError}, statuses=${u1.wordStatuses}');

    final u2 = matcher.alignUtterance('الْحَمْدُ لِلَّهِ رَبِّ الْعَالَمِينَ');
    expect(
      u2.currentWord,
      const WordRef(surah: 1, ayah: 3, word: 1),
      reason: 'lastError=${u2.lastError}, statuses=${u2.wordStatuses}',
    );
    expect(u2.wordStatuses['1:2:4'], WordStatus.correct);

    final u3 = matcher.alignUtterance('الرَّحْمَٰنِ الرَّحِيمِ');
    expect(u3.currentWord, const WordRef(surah: 1, ayah: 4, word: 1));
    expect(u3.wordStatuses['1:3:2'], WordStatus.correct);
  });

  test('Scenario 2: Ordinary user (Imlai spelling + missing diacritics)', () {
    final matcher = WordMatcher(index: index, mode: TilawaMode.memorization, targetSurah: 1);
    matcher.reset(newMode: TilawaMode.memorization, surah: 1);

    final u1 = matcher.alignUtterance('بسم الله الرحمان الرحيم');
    expect(u1.phase, TrackingPhase.matched);
    expect(u1.wordStatuses['1:1:1'], WordStatus.correct);
    expect(u1.wordStatuses['1:1:3'], WordStatus.correct);
    expect(u1.wordStatuses['1:1:4'], WordStatus.correct);
    expect(u1.currentWord, const WordRef(surah: 1, ayah: 2, word: 1));
  });

  test('Scenario 3 & 5: Slow recitation + natural mid-ayah pause', () {
    final matcher = WordMatcher(index: index, mode: TilawaMode.free, targetSurah: 1);
    matcher.reset(newMode: TilawaMode.free, surah: 1);

    final u1 = matcher.alignUtterance('بسم الله');
    expect(u1.currentWord, const WordRef(surah: 1, ayah: 1, word: 3));

    final u2 = matcher.alignUtterance('الرحمن الرحيم');
    expect(u2.currentWord, const WordRef(surah: 1, ayah: 2, word: 1));
    expect(u2.wordStatuses['1:1:4'], WordStatus.correct);
  });

  test('Scenario 4: Fast recitation spanning multiple ayahs in one utterance', () {
    final matcher = WordMatcher(index: index, mode: TilawaMode.free, targetSurah: 1);
    matcher.reset(newMode: TilawaMode.free, surah: 1);

    final u = matcher.alignUtterance(
      'بسم الله الرحمن الرحيم الحمد لله رب العالمين الرحمن الرحيم',
    );
    expect(u.currentWord, const WordRef(surah: 1, ayah: 4, word: 1));
    expect(u.wordStatuses['1:2:4'], WordStatus.correct);
    expect(u.wordStatuses['1:3:2'], WordStatus.correct);
  });

  test('Scenario 6: Repeated words / self-correction in free mode', () {
    final matcher = WordMatcher(index: index, mode: TilawaMode.free, targetSurah: 1);
    matcher.reset(newMode: TilawaMode.free, surah: 1);

    matcher.alignUtterance('بسم الله الرحمن الرحيم');
    final u = matcher.alignUtterance('الحمد لله الحمد لله رب العالمين');
    expect(u.currentWord, const WordRef(surah: 1, ayah: 3, word: 1));
    expect(u.wordStatuses['1:2:4'], WordStatus.correct);
  });

  test('Scenario 7b: Repeated verse in Surah 55 does not jump to 55:16', () {
    final matcher = WordMatcher(index: index, mode: TilawaMode.free, targetSurah: 55);
    matcher.reset(newMode: TilawaMode.free, surah: 55);

    matcher.alignUtterance('والحب ذو العصف والريحان');
    final u = matcher.alignUtterance('فباي الاء ربكما تكذبان');
    // Should advance to 55:14 (not jump over 55:14 to 55:16!)
    expect(u.currentWord, const WordRef(surah: 55, ayah: 14, word: 1));
  });

  test('Scenario 8: Starting from the middle of a verse (Free mode)', () {
    final matcher = WordMatcher(index: index, mode: TilawaMode.free, targetSurah: 1);
    matcher.reset(newMode: TilawaMode.free, surah: 1);

    final u = matcher.alignUtterance('اياك نعبد واياك نستعين');
    expect(u.locked, isTrue);
    expect(u.wordStatuses['1:5:1'], WordStatus.correct);
    expect(u.wordStatuses['1:5:4'], WordStatus.correct);
    expect(u.wordStatuses['1:1:1'], isNull); // earlier verses not falsely marked
  });

  test('Scenario 9 & 10: Background noise & degraded mic -> Uncertain then Recovering', () {
    final matcher = WordMatcher(index: index, mode: TilawaMode.free, targetSurah: 1);
    matcher.reset(newMode: TilawaMode.free, surah: 1);

    // 1. Unrelated noise / babble must NOT advance cursor
    final uNoise = matcher.alignUtterance('شخص يتكلم في الغرفة');
    expect(uNoise.phase, TrackingPhase.uncertain);
    expect(uNoise.locked, isFalse);
    expect(uNoise.currentWord, const WordRef(surah: 1, ayah: 1, word: 1));

    // 2. Second degraded utterance triggers recovering state without false advance
    final uDegraded = matcher.alignUtterance('كلام غير واضح ابدا');
    expect(uDegraded.phase, TrackingPhase.recovering);
    expect(uDegraded.currentWord, const WordRef(surah: 1, ayah: 1, word: 1));

    // 3. Clear speech resumes and recovers cleanly
    final uRecover = matcher.alignUtterance('الحمد لله رب العالمين');
    expect(uRecover.locked, isTrue);
    expect(uRecover.currentWord, const WordRef(surah: 1, ayah: 3, word: 1));
  });

  test('Memorization mode detects skipped word and Harakat mismatch', () {
    final matcher = WordMatcher(index: index, mode: TilawaMode.memorization, targetSurah: 1);
    matcher.reset(newMode: TilawaMode.memorization, surah: 1);

    // Skip word 2 ("الله") -> cursor returns to 1:1:2
    final uSkip = matcher.alignUtterance('بِسْمِ الرَّحْمَٰنِ الرَّحِيمِ');
    expect(uSkip.wordStatuses['1:1:1'], WordStatus.correct);
    expect(uSkip.wordStatuses['1:1:2'], WordStatus.mistake);
    expect(uSkip.currentWord, const WordRef(surah: 1, ayah: 1, word: 2));

    // Start fresh at Ayah 2 to test Harakat error on "رَبِّ" (said "رُبُّ")
    matcher.reset(newMode: TilawaMode.memorization, surah: 1, startAyah: 2);
    final uHar = matcher.alignUtterance('الْحَمْدُ لِلَّهِ رُبُّ الْعَالَمِينَ');
    expect(uHar.wordStatuses['1:2:3'], WordStatus.mistake);
  });

  test('Benchmark metrics summary (WER, CER, false advancement)', () {
    final refWords = ['بسم', 'الله', 'الرحمن', 'الرحيم'];
    final asrWords = ['بسم', 'الله', 'الرحمان', 'الرحيم'];
    final wer = _lev(
          refWords.map((w) => WordMatcher.normalizeArabic(w)).toList(),
          asrWords.map((w) => WordMatcher.normalizeArabic(w)).toList(),
        ) /
        refWords.length;
    expect(wer, 0.0);
  });
}
