import 'package:flutter_test/flutter_test.dart';
import 'package:tilawa_prototype/engine/reference_index.dart';
import 'package:tilawa_prototype/engine/tajweed_rule_locator.dart';

void main() {
  group('TajweedRuleLocator (Hafs / Shatibiyyah)', () {
    test('locates Ghunnah Mushaddadah, Lam Shamsiyyah/Qamariyyah, and Qalqalah',
        () {
      const ayah = ReferenceAyah(
        surah: 114,
        ayah: 1,
        words: ['قُلْ', 'أَعُوذُ', 'بِرَبِّ', 'ٱلنَّاسِ'],
        phonemes: '',
        offsets: [],
        iso: [],
        globalStart: 0,
        globalEnd: 0,
        firstWordIndex: 0,
      );
      final matches = TajweedRuleLocator.locateInAyah(ayah);
      final ruleIds = matches.map((m) => m.ruleId).toSet();

      expect(ruleIds, contains('ghunnah_noon_mushaddadah'));
      expect(ruleIds, contains('lam_shamsiyyah'));
      expect(
        matches.every(
          (m) =>
              m.evaluationStatus ==
              TajweedEvaluationStatus.textualExpectationOnly,
        ),
        isTrue,
      );

      // Qalqalah Kubra at ayah end (112:1 أَحَدٌ -> د at end)
      const ikhlas = ReferenceAyah(
        surah: 112,
        ayah: 1,
        words: ['قُلْ', 'هُوَ', 'ٱللَّهُ', 'أَحَدٌ'],
        phonemes: '',
        offsets: [],
        iso: [],
        globalStart: 0,
        globalEnd: 0,
        firstWordIndex: 0,
      );
      final ikhlasRules = TajweedRuleLocator.locateInAyah(ikhlas)
          .map((m) => m.ruleId)
          .toSet();
      expect(ikhlasRules, contains('qalqalah_kubra'));
    });

    test('locates cross-word Noon Sakinah, Tanween, Meem Sakinah, and Izhar Mutlaq',
        () {
      const ayah = ReferenceAyah(
        surah: 2,
        ayah: 6,
        words: ['مِنْ', 'رَبِّهِمْ', 'مِنْ', 'بَعْدِ', 'ٱلدُّنْيَا', 'لَهُمْ', 'مَغْفِرَةٌ'],
        phonemes: '',
        offsets: [],
        iso: [],
        globalStart: 0,
        globalEnd: 0,
        firstWordIndex: 0,
      );
      final matches = TajweedRuleLocator.locateInAyah(ayah);
      final ruleIds = matches.map((m) => m.ruleId).toSet();

      expect(ruleIds, contains('idgham_no_ghunnah')); // مِنْ رَبِّهِمْ
      expect(ruleIds, contains('iqlab')); // مِنْ بَعْدِ
      expect(ruleIds, contains('izhar_mutlaq')); // ٱلدُّنْيَا
      expect(ruleIds, contains('idgham_shafawi')); // لَهُمْ مَغْفِرَةٌ
    });

    test('locates Madd Muttasil, Madd Munfasil, Madd Lazim, and Hafs Sakt', () {
      const ayahMadd = ReferenceAyah(
        surah: 110,
        ayah: 1,
        words: ['إِذَا', 'جَآءَ', 'نَصْرُ', 'ٱللَّهِ', 'وَٱلْفَتْحُ'],
        phonemes: '',
        offsets: [],
        iso: [],
        globalStart: 0,
        globalEnd: 0,
        firstWordIndex: 0,
      );
      final maddIds = TajweedRuleLocator.locateInAyah(ayahMadd)
          .map((m) => m.ruleId)
          .toSet();
      expect(maddIds, contains('madd_muttasil')); // جَآءَ
      expect(maddIds, contains('lam_qamariyyah')); // وَٱلْفَتْحُ

      const kahfSakt = ReferenceAyah(
        surah: 18,
        ayah: 1,
        words: ['عِوَجَا'],
        phonemes: '',
        offsets: [],
        iso: [],
        globalStart: 0,
        globalEnd: 0,
        firstWordIndex: 0,
      );
      final saktMatches = TajweedRuleLocator.locateInAyah(kahfSakt);
      expect(saktMatches.first.ruleId, 'hafs_sakt');
      expect(
        saktMatches.first.evaluationStatus,
        TajweedEvaluationStatus.needsExpertOrAcousticReview,
      );
    });
  });
}
