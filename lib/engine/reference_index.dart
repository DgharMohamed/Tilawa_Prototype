import 'dart:convert';
import 'package:flutter/services.dart';

class WordRef {
  final int surah;
  final int ayah;
  final int word; // 1-based within ayah

  const WordRef({
    required this.surah,
    required this.ayah,
    required this.word,
  });

  String get key => '$surah:$ayah:$word';

  @override
  bool operator ==(Object other) =>
      other is WordRef &&
      other.surah == surah &&
      other.ayah == ayah &&
      other.word == word;

  @override
  int get hashCode => Object.hash(surah, ayah, word);

  @override
  String toString() => 'S$surah:A$ayah:W$word';
}

class ReferenceWord {
  final WordRef ref;
  final String text;
  final int start; // start offset in global phonemes string
  final int end; // end offset (exclusive) in global phonemes string
  final String isolatedPhonemes;

  const ReferenceWord({
    required this.ref,
    required this.text,
    required this.start,
    required this.end,
    required this.isolatedPhonemes,
  });
}

class ReferenceAyah {
  final int surah;
  final int ayah;
  final List<String> words;
  final String phonemes;
  final List<int> offsets;
  final List<String> iso;
  final int globalStart;
  final int globalEnd;
  final int firstWordIndex; // index into ReferenceIndex.words

  const ReferenceAyah({
    required this.surah,
    required this.ayah,
    required this.words,
    required this.phonemes,
    required this.offsets,
    required this.iso,
    required this.globalStart,
    required this.globalEnd,
    required this.firstWordIndex,
  });
}

class ReferenceIndex {
  static const int gramSize = 4;

  final String version;
  final String phonemes;
  final List<ReferenceAyah> ayahs;
  final List<ReferenceWord> words;
  final Map<int, List<ReferenceAyah>> ayahsBySurah;
  final Map<String, List<int>> grams;

  ReferenceIndex({
    required this.version,
    required this.phonemes,
    required this.ayahs,
    required this.words,
    required this.ayahsBySurah,
    required this.grams,
  });

  static Future<ReferenceIndex> loadFromAsset([String assetPath = 'assets/ref-v2.json']) async {
    final raw = await rootBundle.loadString(assetPath);
    final jsonMap = json.decode(raw) as Map<String, dynamic>;
    final rawAyahs = jsonMap['ayahs'] as List<dynamic>;

    final ayahs = <ReferenceAyah>[];
    final words = <ReferenceWord>[];
    final ayahsBySurah = <int, List<ReferenceAyah>>{};
    final sb = StringBuffer();
    int currentLen = 0;

    for (final item in rawAyahs) {
      final m = item as Map<String, dynamic>;
      final s = m['s'] as int;
      final a = m['a'] as int;
      final w = (m['w'] as List<dynamic>).cast<String>();
      final p = m['p'] as String;
      final o = (m['o'] as List<dynamic>).cast<int>();
      final iso = (m['iso'] as List<dynamic>).cast<String>();

      final base = currentLen;
      final firstWordIdx = words.length;

      for (int i = 0; i < w.length; i++) {
        final end = i + 1 < o.length ? o[i + 1] : p.length;
        words.add(ReferenceWord(
          ref: WordRef(surah: s, ayah: a, word: i + 1),
          text: w[i],
          start: base + o[i],
          end: base + end,
          isolatedPhonemes: i < iso.length ? iso[i] : '',
        ));
      }

      final refAyah = ReferenceAyah(
        surah: s,
        ayah: a,
        words: w,
        phonemes: p,
        offsets: o,
        iso: iso,
        globalStart: base,
        globalEnd: base + p.length,
        firstWordIndex: firstWordIdx,
      );
      ayahs.add(refAyah);
      ayahsBySurah.putIfAbsent(s, () => []).add(refAyah);

      sb.write(p);
      currentLen += p.length;
    }

    final allPhonemes = sb.toString();
    final grams = <String, List<int>>{};
    for (int i = 0; i + gramSize <= allPhonemes.length; i++) {
      final g = allPhonemes.substring(i, i + gramSize);
      grams.putIfAbsent(g, () => []).add(i);
    }

    return ReferenceIndex(
      version: jsonMap['version'] as String? ?? 'ref-v2',
      phonemes: allPhonemes,
      ayahs: ayahs,
      words: words,
      ayahsBySurah: ayahsBySurah,
      grams: grams,
    );
  }

  /// Binary search for the word index covering a global phoneme offset.
  int wordAt(int offset) {
    int lo = 0;
    int hi = words.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (words[mid].start <= offset) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }
}

/// Arabic names of the 114 Surahs for UI display.
const List<String> surahNamesAr = [
  'الفاتحة', 'البقرة', 'آل عمران', 'النساء', 'المائدة', 'الأنعام', 'الأعراف', 'الأنفال',
  'التوبة', 'يونس', 'هود', 'يوسف', 'الرعد', 'إبراهيم', 'الحجر', 'النحل',
  'الإسراء', 'الكهف', 'مريم', 'طه', 'الأنبياء', 'الحج', 'المؤمنون', 'النور',
  'الفرقان', 'الشعراء', 'النمل', 'القصص', 'العنكبوت', 'الروم', 'لقمان', 'السجدة',
  'الأحزاب', 'سبأ', 'فاطر', 'يس', 'الصافات', 'ص', 'الزمر', 'غافر',
  'فصلت', 'الشورى', 'الزخرف', 'الدخان', 'الجاثية', 'الأحقاف', 'محمد', 'الفتح',
  'الحجرات', 'ق', 'الذاريات', 'الطور', 'النجم', 'القمر', 'الرحمن', 'الواقعة',
  'الحديد', 'المجادلة', 'الحشر', 'الممتحنة', 'الصف', 'الجمعة', 'المنافقون', 'التغابن',
  'الطلاق', 'التحريم', 'الملك', 'القلم', 'الحاقة', 'المعارج', 'نوح', 'الجن',
  'المزمل', 'المدثر', 'القيامة', 'الإنسان', 'المرسلات', 'النبأ', 'النازعات', 'عبس',
  'التكوير', 'الانفطار', 'المطففين', 'الانشقاق', 'البروج', 'الطارق', 'الأعلى', 'الغاشية',
  'الفجر', 'البلد', 'الشمس', 'الليل', 'الضحى', 'الشرح', 'التين', 'العلق',
  'القدر', 'البينة', 'الزلزلة', 'العاديات', 'القارعة', 'التكاثر', 'العصر', 'الهمزة',
  'الفيل', 'قريش', 'الماعون', 'الكوثر', 'الكافرون', 'النصر', 'المسد', 'الإخلاص',
  'الفلق', 'الناس',
];
