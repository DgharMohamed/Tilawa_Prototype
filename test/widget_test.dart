import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:tilawa_prototype/engine/fbank.dart';
import 'package:tilawa_prototype/engine/fuzzy.dart';
import 'package:tilawa_prototype/engine/reference_index.dart';
import 'package:tilawa_prototype/engine/tilawa_tracker.dart';

void main() {
  test('Fbank produces 80-dim frames for 16kHz audio', () {
    final fbank = Fbank();
    // 1600 samples = 100 ms -> (1600 - 400) / 160 + 1 = 8 frames
    final samples = Float32List(1600);
    for (int i = 0; i < samples.length; i++) {
      samples[i] = 0.1 * ((i % 32) - 16) / 16.0;
    }
    final frames = fbank.push(samples);
    expect(frames.length, 8);
    expect(frames.first.length, Fbank.mels);
  });

  test('alignSubstring matches exact and fuzzy phoneme spans', () {
    const ref = 'بِسمِللَااهِررَحمَاانِررَحِۦۦم';
    const obs = 'ررَحمَاان';
    final fit = alignSubstring(ref, 0, ref.length, obs);
    expect(fit, isNotNull);
    expect(fit!.cost, 0);
    expect(fit.per, 0.0);
  });

  test('Memorization tracker tolerates Istiadha/noise before first word', () {
    const ayahPhonemes = 'بِسمِللَااهِررَحمَاانِررَحِۦۦم';
    final ayah = ReferenceAyah(
      surah: 1,
      ayah: 1,
      words: ['بِسْمِ', 'ٱللَّهِ', 'ٱلرَّحْمَـٰنِ', 'ٱلرَّحِيمِ'],
      phonemes: ayahPhonemes,
      offsets: [0, 5, 12, 22],
      iso: ['بِسم', 'ءَللَااه', 'ءَررَحمَاان', 'ءَررَحِۦۦم'],
      globalStart: 0,
      globalEnd: ayahPhonemes.length,
      firstWordIndex: 0,
    );
    final words = [
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 1),
        text: 'بِسْمِ',
        start: 0,
        end: 5,
        isolatedPhonemes: 'بِسم',
      ),
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 2),
        text: 'ٱللَّهِ',
        start: 5,
        end: 12,
        isolatedPhonemes: 'ءَللَااه',
      ),
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 3),
        text: 'ٱلرَّحْمَـٰنِ',
        start: 12,
        end: 22,
        isolatedPhonemes: 'ءَررَحمَاان',
      ),
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 4),
        text: 'ٱلرَّحِيمِ',
        start: 22,
        end: ayahPhonemes.length,
        isolatedPhonemes: 'ءَررَحِۦۦم',
      ),
    ];
    final index = ReferenceIndex(
      version: 'test',
      phonemes: ayahPhonemes,
      ayahs: [ayah],
      words: words,
      ayahsBySurah: {
        1: [ayah],
      },
      grams: const {},
    );

    final tracker = TilawaTracker(
      index: index,
      mode: TilawaMode.memorization,
      targetSurah: 1,
    );
    tracker.reset(newMode: TilawaMode.memorization, surah: 1);

    // Feed Isti'adha/noise phonemes first, then Basmala (no spaces, as TilawaListener emits phonemes only)
    const stream = 'ءَعُۥۥذُبِللَااهِمِنَششَيطَاانِبِسمِللَااهِررَحمَاان';
    TrackingUpdate? last;
    for (int i = 0; i < stream.length; i += 4) {
      final chunk = stream.substring(i, (i + 4).clamp(0, stream.length));
      last = tracker.pushPhonemes(
        chunk
            .split('')
            .map(
              (c) => DecodedPhoneme(
                phoneme: c,
                startFrame: i,
                endFrame: i,
                confidence: 0.9,
              ),
            )
            .toList(),
      );
    }

    expect(last, isNotNull);
    expect(last!.lastError, isNull);
    expect(last.wordStatuses['1:1:1'], WordStatus.correct);
  });

  test('Memorization tracker flags intentionally skipped word as mistake', () {
    const ayahPhonemes = 'بِسمِللَااهِررَحمَاانِررَحِۦۦم';
    final ayah = ReferenceAyah(
      surah: 1,
      ayah: 1,
      words: ['بِسْمِ', 'ٱللَّهِ', 'ٱلرَّحْمَـٰنِ', 'ٱلرَّحِيمِ'],
      phonemes: ayahPhonemes,
      offsets: [0, 5, 12, 22],
      iso: ['بِسم', 'ءَللَااه', 'ءَررَحمَاان', 'ءَررَحِۦۦم'],
      globalStart: 0,
      globalEnd: ayahPhonemes.length,
      firstWordIndex: 0,
    );
    final words = [
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 1),
        text: 'بِسْمِ',
        start: 0,
        end: 5,
        isolatedPhonemes: 'بِسم',
      ),
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 2),
        text: 'ٱللَّهِ',
        start: 5,
        end: 12,
        isolatedPhonemes: 'ءَللَااه',
      ),
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 3),
        text: 'ٱلرَّحْمَـٰنِ',
        start: 12,
        end: 22,
        isolatedPhonemes: 'ءَررَحمَاان',
      ),
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 4),
        text: 'ٱلرَّحِيمِ',
        start: 22,
        end: ayahPhonemes.length,
        isolatedPhonemes: 'ءَررَحِۦۦم',
      ),
    ];
    final index = ReferenceIndex(
      version: 'test',
      phonemes: ayahPhonemes,
      ayahs: [ayah],
      words: words,
      ayahsBySurah: {
        1: [ayah],
      },
      grams: const {},
    );

    final tracker = TilawaTracker(
      index: index,
      mode: TilawaMode.memorization,
      targetSurah: 1,
    );
    tracker.reset(newMode: TilawaMode.memorization, surah: 1);

    // Recite word 1 ("بِسمِ"), skip word 2 ("ٱللَّهِ"), then recite word 3 ("ررَحمَاان")
    final parts = ['بِسمِ', 'ررَحمَاان'];
    TrackingUpdate? last;
    for (final part in parts) {
      last = tracker.pushPhonemes(
        part
            .split('')
            .map(
              (c) => DecodedPhoneme(
                phoneme: c,
                startFrame: 0,
                endFrame: 0,
                confidence: 0.9,
              ),
            )
            .toList(),
      );
    }

    expect(last, isNotNull);
    expect(last!.wordStatuses['1:1:1'], WordStatus.correct);
    expect(last.wordStatuses['1:1:2'], WordStatus.mistake);
  });

  test('Free Recitation tracker also flags intentionally skipped word as mistake', () {
    const ayahPhonemes = 'بِسمِللَااهِررَحمَاانِررَحِۦۦم';
    final ayah = ReferenceAyah(
      surah: 1,
      ayah: 1,
      words: ['بِسْمِ', 'ٱللَّهِ', 'ٱلرَّحْمَـٰنِ', 'ٱلرَّحِيمِ'],
      phonemes: ayahPhonemes,
      offsets: [0, 5, 12, 22],
      iso: ['بِسم', 'ءَللَااه', 'ءَررَحمَاان', 'ءَررَحِۦۦم'],
      globalStart: 0,
      globalEnd: ayahPhonemes.length,
      firstWordIndex: 0,
    );
    final words = [
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 1),
        text: 'بِسْمِ',
        start: 0,
        end: 5,
        isolatedPhonemes: 'بِسم',
      ),
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 2),
        text: 'ٱللَّهِ',
        start: 5,
        end: 12,
        isolatedPhonemes: 'ءَللَااه',
      ),
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 3),
        text: 'ٱلرَّحْمَـٰنِ',
        start: 12,
        end: 22,
        isolatedPhonemes: 'ءَررَحمَاان',
      ),
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 4),
        text: 'ٱلرَّحِيمِ',
        start: 22,
        end: ayahPhonemes.length,
        isolatedPhonemes: 'ءَررَحِۦۦم',
      ),
    ];

    final grams = <String, List<int>>{};
    for (int i = 0; i + ReferenceIndex.gramSize <= ayahPhonemes.length; i++) {
      final g = ayahPhonemes.substring(i, i + ReferenceIndex.gramSize);
      grams.putIfAbsent(g, () => []).add(i);
    }

    final index = ReferenceIndex(
      version: 'test',
      phonemes: ayahPhonemes,
      ayahs: [ayah],
      words: words,
      ayahsBySurah: {
        1: [ayah],
      },
      grams: grams,
    );

    final tracker = TilawaTracker(
      index: index,
      mode: TilawaMode.free,
      targetSurah: 1,
    );
    tracker.reset(newMode: TilawaMode.free, surah: 1);

    // Lock onto word 1 & 2? Wait: lock onto word 1 ("بِسمِللَااهِ" -> ends at 12, word 2)
    // Actually lock on "بِسمِللَااه" (10 chars -> locks at word 2), or "بِسمِ" (5 chars) + "ءَللَااه"
    // Better: lock on "بِسمِ" + "للَااه" = 11 chars (ends at 11 -> word 2), skip word 3 ("ررَحمَاان"), recite word 4 ("ررَحِۦۦم")!
    final parts = ['بِسمِللَااه', 'ررَحِۦۦم'];
    TrackingUpdate? last;
    for (final part in parts) {
      last = tracker.pushPhonemes(
        part
            .split('')
            .map(
              (c) => DecodedPhoneme(
                phoneme: c,
                startFrame: 0,
                endFrame: 0,
                confidence: 0.9,
              ),
            )
            .toList(),
      );
    }

    expect(last, isNotNull);
    expect(last!.locked, isTrue);
    expect(last.wordStatuses['1:1:1'], WordStatus.correct);
    expect(last.wordStatuses['1:1:3'], WordStatus.mistake);
  });

  test('Memorization tracker flags pronunciation slip/error on current word immediately', () {
    const ayahPhonemes = 'بِسمِللَااهِررَحمَاانِررَحِۦۦم';
    final ayah = ReferenceAyah(
      surah: 1,
      ayah: 1,
      words: ['بِسْمِ', 'ٱللَّهِ', 'ٱلرَّحْمَـٰنِ', 'ٱلرَّحِيمِ'],
      phonemes: ayahPhonemes,
      offsets: [0, 5, 12, 22],
      iso: ['بِسم', 'ءَللَااه', 'ءَررَحمَاان', 'ءَررَحِۦۦم'],
      globalStart: 0,
      globalEnd: ayahPhonemes.length,
      firstWordIndex: 0,
    );
    final words = [
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 1),
        text: 'بِسْمِ',
        start: 0,
        end: 5,
        isolatedPhonemes: 'بِسم',
      ),
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 2),
        text: 'ٱللَّهِ',
        start: 5,
        end: 12,
        isolatedPhonemes: 'ءَللَااه',
      ),
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 3),
        text: 'ٱلرَّحْمَـٰنِ',
        start: 12,
        end: 22,
        isolatedPhonemes: 'ءَررَحمَاان',
      ),
      const ReferenceWord(
        ref: WordRef(surah: 1, ayah: 1, word: 4),
        text: 'ٱلرَّحِيمِ',
        start: 22,
        end: ayahPhonemes.length,
        isolatedPhonemes: 'ءَررَحِۦۦم',
      ),
    ];
    final index = ReferenceIndex(
      version: 'test',
      phonemes: ayahPhonemes,
      ayahs: [ayah],
      words: words,
      ayahsBySurah: {
        1: [ayah],
      },
      grams: const {},
    );

    final tracker = TilawaTracker(
      index: index,
      mode: TilawaMode.memorization,
      targetSurah: 1,
    );
    tracker.reset(newMode: TilawaMode.memorization, surah: 1);

    // 1. Recite word 1 correctly ("بِسمِ")
    var update = tracker.pushPhonemes(
      'بِسمِ'.split('').map((c) => DecodedPhoneme(phoneme: c, startFrame: 0, endFrame: 0, confidence: 0.9)).toList(),
    );
    expect(update.wordStatuses['1:1:1'], WordStatus.correct);
    expect(update.currentWord?.word, 2);

    // 2. Make an intentional slip / wrong pronunciation on word 2 (say "قُدُّوس" instead of "ٱللَّهِ")
    const wrongPhonemes = 'قُددُۥۥس';
    update = tracker.pushPhonemes(
      wrongPhonemes.split('').map((c) => DecodedPhoneme(phoneme: c, startFrame: 0, endFrame: 0, confidence: 0.9)).toList(),
    );
    expect(update.wordStatuses['1:1:2'], WordStatus.mistake);
    expect(update.lastError, contains('هفوة أو خطأ عند: ٱللَّهِ'));

    // 3. User corrects themselves and recites word 2 properly ("للَااه")
    update = tracker.pushPhonemes(
      'للَااه'.split('').map((c) => DecodedPhoneme(phoneme: c, startFrame: 0, endFrame: 0, confidence: 0.9)).toList(),
    );
    expect(update.wordStatuses['1:1:2'], WordStatus.correct);
    expect(update.currentWord?.word, 3);
  });

  test('User skipping first word of Ayah 2 must be flagged as mistake', () {
    const ayah1Phonemes = 'بِسمِللَااهِررَحمَاانِررَحِۦۦم';
    const ayah2Phonemes = 'ءَلحَمدُلِللَااهِرَببِلعَاالَمِۦۦن';
    const allPhonemes = '$ayah1Phonemes$ayah2Phonemes';

    final ayah1 = ReferenceAyah(
      surah: 1,
      ayah: 1,
      words: ['بِسْمِ', 'ٱللَّهِ', 'ٱلرَّحْمَـٰنِ', 'ٱلرَّحِيمِ'],
      phonemes: ayah1Phonemes,
      offsets: [0, 5, 12, 22],
      iso: ['بِسم', 'ءَللَااه', 'ءَررَحمَاان', 'ءَررَحِۦۦم'],
      globalStart: 0,
      globalEnd: ayah1Phonemes.length,
      firstWordIndex: 0,
    );

    final ayah2 = ReferenceAyah(
      surah: 1,
      ayah: 2,
      words: ['ٱلْحَمْدُ', 'لِلَّهِ', 'رَبِّ', 'ٱلْعَـٰلَمِينَ'],
      phonemes: ayah2Phonemes,
      offsets: [0, 8, 17, 22],
      iso: ['ءَلحَمدڇ', 'لِللَااه', 'رَببڇ', 'ءَلعَاالَمِۦۦن'],
      globalStart: ayah1Phonemes.length,
      globalEnd: allPhonemes.length,
      firstWordIndex: 4,
    );

    final words = [
      const ReferenceWord(ref: WordRef(surah: 1, ayah: 1, word: 1), text: 'بِسْمِ', start: 0, end: 5, isolatedPhonemes: 'بِسم'),
      const ReferenceWord(ref: WordRef(surah: 1, ayah: 1, word: 2), text: 'ٱللَّهِ', start: 5, end: 12, isolatedPhonemes: 'ءَللَااه'),
      const ReferenceWord(ref: WordRef(surah: 1, ayah: 1, word: 3), text: 'ٱلرَّحْمَـٰنِ', start: 12, end: 22, isolatedPhonemes: 'ءَررَحمَاان'),
      const ReferenceWord(ref: WordRef(surah: 1, ayah: 1, word: 4), text: 'ٱلرَّحِيمِ', start: 22, end: 27, isolatedPhonemes: 'ءَررَحِۦۦم'),
      const ReferenceWord(ref: WordRef(surah: 1, ayah: 2, word: 1), text: 'ٱلْحَمْدُ', start: 27, end: 35, isolatedPhonemes: 'ءَلحَمدڇ'),
      const ReferenceWord(ref: WordRef(surah: 1, ayah: 2, word: 2), text: 'لِلَّهِ', start: 35, end: 44, isolatedPhonemes: 'لِللَااه'),
      const ReferenceWord(ref: WordRef(surah: 1, ayah: 2, word: 3), text: 'رَبِّ', start: 44, end: 49, isolatedPhonemes: 'رَببڇ'),
      const ReferenceWord(ref: WordRef(surah: 1, ayah: 2, word: 4), text: 'ٱلْعَـٰلَمِينَ', start: 49, end: 56, isolatedPhonemes: 'ءَلعَاالَمِۦۦن'),
    ];

    final index = ReferenceIndex(
      version: 'test',
      phonemes: allPhonemes,
      ayahs: [ayah1, ayah2],
      words: words,
      ayahsBySurah: {
        1: [ayah1, ayah2],
      },
      grams: const {},
    );

    final tracker = TilawaTracker(
      index: index,
      mode: TilawaMode.memorization,
      targetSurah: 1,
    );
    tracker.reset(newMode: TilawaMode.memorization, surah: 1);

    // 1. Recite all of Ayah 1
    for (final w in ['بِسمِ', 'للَااهِ', 'ررَحمَاانِ', 'ررَحِۦۦم']) {
      tracker.pushPhonemes(
        w.split('').map((c) => DecodedPhoneme(phoneme: c, startFrame: 0, endFrame: 0, confidence: 0.9)).toList(),
      );
    }

    // 2. Now skip first word of Ayah 2 ("ٱلْحَمْدُ"), recite second word ("لِللَااهِ")
    final update = tracker.pushPhonemes(
      'لِللَااهِ'.split('').map((c) => DecodedPhoneme(phoneme: c, startFrame: 0, endFrame: 0, confidence: 0.9)).toList(),
    );

    expect(update.wordStatuses['1:2:1'], WordStatus.mistake);
    expect(update.wordStatuses['1:2:2'], WordStatus.correct);
    expect(update.lastError, contains('نسيان أو تخطي: ٱلْحَمْدُ'));
  });
}
