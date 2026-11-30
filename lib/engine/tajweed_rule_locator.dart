import 'reference_index.dart';

/// Explicit scope guard: text-only rule location NEVER claims acoustic Tajweed
/// verification without a specialized acoustic model & expert dataset.
enum TajweedEvaluationStatus {
  textualExpectationOnly,
  needsExpertOrAcousticReview,
}

enum TajweedRuleCategory {
  noonMushaddadah,
  meemMushaddadah,
  noonSakinahTanween,
  meemSakinah,
  lamRule,
  qalqalah,
  madd,
  hafsSpecial,
}

/// Structured schema matching Section 21.1 of `TAJWEED_REFERENCE_HAFS.md`.
class TajweedRuleMatch {
  const TajweedRuleMatch({
    required this.ruleId,
    required this.ruleNameAr,
    required this.category,
    required this.wordRef,
    required this.matchedText,
    this.riwaya = 'hafs',
    this.tariq = 'shatibiyyah',
    this.expectedBeats,
    this.evaluationStatus = TajweedEvaluationStatus.textualExpectationOnly,
    this.note,
  });

  final String ruleId;
  final String ruleNameAr;
  final TajweedRuleCategory category;
  final WordRef wordRef;
  final String matchedText;
  final String riwaya;
  final String tariq;
  final String? expectedBeats;
  final TajweedEvaluationStatus evaluationStatus;
  final String? note;

  Map<String, dynamic> toJson() => {
        'rule_id': ruleId,
        'rule_name_ar': ruleNameAr,
        'category': category.name,
        'riwaya': riwaya,
        'tariq': tariq,
        'word_ref': wordRef.key,
        'matched_text': matchedText,
        if (expectedBeats != null) 'expected_beats': expectedBeats,
        'evaluation_status': evaluationStatus.name,
        if (note != null) 'note': note,
      };
}

/// Deterministic textual Tajweed rule locator for Hafs 'an 'Asim (Shatibiyyah).
///
/// Identifies *expected* Tajweed rule locations from Uthmani Quranic text
/// (including cross-word boundaries) for educational display and future
/// acoustic dataset annotation. Does NOT grade acoustic pronunciation.
class TajweedRuleLocator {
  const TajweedRuleLocator._();

  static const Set<String> _izharHalqiLetters = {
    'ء',
    'أ',
    'إ',
    'آ',
    'ٱ',
    'ه',
    'ع',
    'ح',
    'غ',
    'خ',
  };
  static const Set<String> _idghamGhunnahLetters = {'ي', 'ن', 'م', 'و'};
  static const Set<String> _idghamNoGhunnahLetters = {'ل', 'ر'};
  static const Set<String> _ikhfaLetters = {
    'ص',
    'ذ',
    'ث',
    'ك',
    'ج',
    'ش',
    'ق',
    'س',
    'د',
    'ط',
    'ز',
    'ف',
    'ت',
    'ض',
    'ظ',
  };
  static const Set<String> _sunLetters = {
    'ت',
    'ث',
    'د',
    'ذ',
    'ر',
    'ز',
    'س',
    'ش',
    'ص',
    'ض',
    'ط',
    'ظ',
    'ن',
    'ل',
  };
  static const Set<String> _qalqalahLetters = {'ق', 'ط', 'ب', 'ج', 'د'};
  static const Set<String> _hamzaChars = {'ء', 'أ', 'إ', 'آ', 'ؤ', 'ئ'};
  static const Set<String> _izharMutlaqWords = {
    'الدنيا',
    'بنيان',
    'صنوان',
    'قنوان',
  };

  /// Analyzes all words of an [ayah] (with optional [nextAyahFirstWord] for
  /// cross-ayah context) and returns expected Tajweed rule occurrences.
  static List<TajweedRuleMatch> locateInAyah(
    ReferenceAyah ayah, {
    String? nextAyahFirstWord,
  }) {
    final results = <TajweedRuleMatch>[];
    for (var i = 0; i < ayah.words.length; i++) {
      final word = ayah.words[i];
      final nextWord = (i + 1 < ayah.words.length)
          ? ayah.words[i + 1]
          : nextAyahFirstWord;
      final isAyahEnd = i == ayah.words.length - 1;
      final ref = WordRef(surah: ayah.surah, ayah: ayah.ayah, word: i + 1);

      results.addAll(
        locateInWord(
          word,
          ref: ref,
          nextWord: nextWord,
          isAyahEnd: isAyahEnd,
        ),
      );
    }
    return results;
  }

  /// Locates deterministic textual Tajweed rules in [word] given optional
  /// [nextWord] context.
  static List<TajweedRuleMatch> locateInWord(
    String word, {
    required WordRef ref,
    String? nextWord,
    bool isAyahEnd = false,
  }) {
    final matches = <TajweedRuleMatch>[];

    // 1. Hafs special performance positions (Shatibiyyah)
    _checkHafsSpecial(word, ref, matches);

    // 2. Noon & Meem Mushaddadah
    if (RegExp(r'ن\u0651').hasMatch(word)) {
      matches.add(TajweedRuleMatch(
        ruleId: 'ghunnah_noon_mushaddadah',
        ruleNameAr: 'غنة نون مشددة',
        category: TajweedRuleCategory.noonMushaddadah,
        wordRef: ref,
        matchedText: word,
        expectedBeats: '2',
      ));
    }
    if (RegExp(r'م\u0651').hasMatch(word)) {
      matches.add(TajweedRuleMatch(
        ruleId: 'ghunnah_meem_mushaddadah',
        ruleNameAr: 'غنة ميم مشددة',
        category: TajweedRuleCategory.meemMushaddadah,
        wordRef: ref,
        matchedText: word,
        expectedBeats: '2',
      ));
    }

    // 3. Lam Al-Ta'rif (Shamsiyyah vs Qamariyyah)
    _checkLamTarif(word, ref, matches);

    // 4. Noon Sakinah & Tanween (intra-word and cross-word)
    _checkNoonSakinahAndTanween(word, ref, nextWord, matches);

    // 5. Meem Sakinah (cross-word)
    _checkMeemSakinah(word, ref, nextWord, matches);

    // 6. Qalqalah (Sughra mid-word vs Kubra at ayah end)
    _checkQalqalah(word, ref, isAyahEnd, matches);

    // 7. Madd expectations (Muttasil, Munfasil, Lazim)
    _checkMadd(word, ref, nextWord, matches);

    return matches;
  }

  static void _checkHafsSpecial(
    String word,
    WordRef ref,
    List<TajweedRuleMatch> out,
  ) {
    final key = '${ref.surah}:${ref.ayah}';
    if ((key == '18:1' && word.contains('عِوَج')) ||
        (key == '36:52' && word.contains('مَرْقَدِنَا')) ||
        (key == '75:27' && word.contains('مَنْ')) ||
        (key == '83:14' && word.contains('بَلْ'))) {
      out.add(TajweedRuleMatch(
        ruleId: 'hafs_sakt',
        ruleNameAr: 'سكت واجب لحفص (الشاطبية)',
        category: TajweedRuleCategory.hafsSpecial,
        wordRef: ref,
        matchedText: word,
        evaluationStatus: TajweedEvaluationStatus.needsExpertOrAcousticReview,
        note: 'قطع الصوت زمناً لطيفاً من غير تنفس',
      ));
    } else if (key == '11:41' && word.contains('مَجْر')) {
      out.add(TajweedRuleMatch(
        ruleId: 'hafs_imalah',
        ruleNameAr: 'إمالة كبرى (مجرىها)',
        category: TajweedRuleCategory.hafsSpecial,
        wordRef: ref,
        matchedText: word,
        evaluationStatus: TajweedEvaluationStatus.needsExpertOrAcousticReview,
      ));
    } else if (key == '12:11' && word.contains('تَأْمَ')) {
      out.add(TajweedRuleMatch(
        ruleId: 'hafs_ishmam',
        ruleNameAr: 'إشمام / روم (تأمنا)',
        category: TajweedRuleCategory.hafsSpecial,
        wordRef: ref,
        matchedText: word,
        evaluationStatus: TajweedEvaluationStatus.needsExpertOrAcousticReview,
      ));
    } else if (key == '41:44' && word.contains('عْجَمِي')) {
      out.add(TajweedRuleMatch(
        ruleId: 'hafs_tasheel',
        ruleNameAr: 'تسهيل الهمزة الثانية (أأعجمي)',
        category: TajweedRuleCategory.hafsSpecial,
        wordRef: ref,
        matchedText: word,
        evaluationStatus: TajweedEvaluationStatus.needsExpertOrAcousticReview,
      ));
    }
  }

  static void _checkLamTarif(
    String word,
    WordRef ref,
    List<TajweedRuleMatch> out,
  ) {
    var clean = _stripDiacritics(word);
    if (clean.length >= 4 &&
        (clean[0] == 'و' || clean[0] == 'ف' || clean[0] == 'ب' || clean[0] == 'ك') &&
        (clean.substring(1).startsWith('ال') ||
            clean.substring(1).startsWith('ٱل'))) {
      clean = clean.substring(1);
    }
    if ((clean.startsWith('ال') || clean.startsWith('ٱل')) &&
        clean.length >= 3) {
      final third = clean[2];
      if (_sunLetters.contains(third)) {
        out.add(TajweedRuleMatch(
          ruleId: 'lam_shamsiyyah',
          ruleNameAr: 'لام شمسية مدغمة',
          category: TajweedRuleCategory.lamRule,
          wordRef: ref,
          matchedText: word,
        ));
      } else {
        out.add(TajweedRuleMatch(
          ruleId: 'lam_qamariyyah',
          ruleNameAr: 'لام قمرية مظهرة',
          category: TajweedRuleCategory.lamRule,
          wordRef: ref,
          matchedText: word,
        ));
      }
    }
  }

  static void _checkNoonSakinahAndTanween(
    String word,
    WordRef ref,
    String? nextWord,
    List<TajweedRuleMatch> out,
  ) {
    final bare = _stripDiacritics(word).replaceAll('ٱ', 'ا');
    if (_izharMutlaqWords.contains(bare)) {
      out.add(TajweedRuleMatch(
        ruleId: 'izhar_mutlaq',
        ruleNameAr: 'إظهار مطلق',
        category: TajweedRuleCategory.noonSakinahTanween,
        wordRef: ref,
        matchedText: word,
      ));
      return;
    }

    // Intra-word Noon Sakinah: نْ followed by base letter
    final intraMatch = RegExp(r'ن\u0652([^\u064B-\u0670])').firstMatch(word);
    if (intraMatch != null) {
      final nextChar = intraMatch.group(1)!;
      _classifyNoonFollowing(word, ref, nextChar, out, isCrossWord: false);
    }

    // Cross-word Tanween or trailing Noon Sakinah
    if (nextWord != null && nextWord.isNotEmpty) {
      final firstNext = _firstBaseChar(nextWord);
      if (firstNext == null) return;

      final hasTanween = RegExp(r'[\u064B\u064C\u064D]').hasMatch(word);
      final endsWithNoonSakin =
          RegExp(r'ن\u0652?$').hasMatch(word) && !word.endsWith('ن\u0651');
      if (hasTanween || endsWithNoonSakin) {
        _classifyNoonFollowing(word, ref, firstNext, out, isCrossWord: true);
      }
    }
  }

  static void _classifyNoonFollowing(
    String word,
    WordRef ref,
    String nextChar,
    List<TajweedRuleMatch> out, {
    required bool isCrossWord,
  }) {
    if (_izharHalqiLetters.contains(nextChar)) {
      out.add(TajweedRuleMatch(
        ruleId: 'izhar_halqi',
        ruleNameAr: 'إظهار حلقي',
        category: TajweedRuleCategory.noonSakinahTanween,
        wordRef: ref,
        matchedText: word,
      ));
    } else if (nextChar == 'ب') {
      out.add(TajweedRuleMatch(
        ruleId: 'iqlab',
        ruleNameAr: 'إقلاب',
        category: TajweedRuleCategory.noonSakinahTanween,
        wordRef: ref,
        matchedText: word,
        expectedBeats: '2',
      ));
    } else if (isCrossWord && _idghamGhunnahLetters.contains(nextChar)) {
      out.add(TajweedRuleMatch(
        ruleId: 'idgham_ghunnah',
        ruleNameAr: 'إدغام بغنة',
        category: TajweedRuleCategory.noonSakinahTanween,
        wordRef: ref,
        matchedText: word,
        expectedBeats: '2',
      ));
    } else if (isCrossWord && _idghamNoGhunnahLetters.contains(nextChar)) {
      out.add(TajweedRuleMatch(
        ruleId: 'idgham_no_ghunnah',
        ruleNameAr: 'إدغام بغير غنة',
        category: TajweedRuleCategory.noonSakinahTanween,
        wordRef: ref,
        matchedText: word,
      ));
    } else if (_ikhfaLetters.contains(nextChar)) {
      out.add(TajweedRuleMatch(
        ruleId: 'ikhfa_haqiqi',
        ruleNameAr: 'إخفاء حقيقي',
        category: TajweedRuleCategory.noonSakinahTanween,
        wordRef: ref,
        matchedText: word,
        expectedBeats: '2',
      ));
    }
  }

  static void _checkMeemSakinah(
    String word,
    WordRef ref,
    String? nextWord,
    List<TajweedRuleMatch> out,
  ) {
    if (nextWord == null || nextWord.isEmpty) return;
    final endsMeemSakin = RegExp(r'م\u0652?$').hasMatch(word) &&
        !RegExp(r'م[\u064E\u064F\u0650\u064B\u064C\u064D\u0651]$')
            .hasMatch(word);
    if (!endsMeemSakin) return;

    final firstNext = _firstBaseChar(nextWord);
    if (firstNext == null) return;
    if (firstNext == 'ب') {
      out.add(TajweedRuleMatch(
        ruleId: 'ikhfa_shafawi',
        ruleNameAr: 'إخفاء شفوي',
        category: TajweedRuleCategory.meemSakinah,
        wordRef: ref,
        matchedText: word,
        expectedBeats: '2',
      ));
    } else if (firstNext == 'م') {
      out.add(TajweedRuleMatch(
        ruleId: 'idgham_shafawi',
        ruleNameAr: 'إدغام شفوي (مثلين صغير)',
        category: TajweedRuleCategory.meemSakinah,
        wordRef: ref,
        matchedText: word,
        expectedBeats: '2',
      ));
    } else {
      out.add(TajweedRuleMatch(
        ruleId: 'izhar_shafawi',
        ruleNameAr: 'إظهار شفوي',
        category: TajweedRuleCategory.meemSakinah,
        wordRef: ref,
        matchedText: word,
      ));
    }
  }

  static void _checkQalqalah(
    String word,
    WordRef ref,
    bool isAyahEnd,
    List<TajweedRuleMatch> out,
  ) {
    for (var i = 0; i < word.length - 1; i++) {
      final ch = word[i];
      if (_qalqalahLetters.contains(ch) && word[i + 1] == '\u0652') {
        out.add(TajweedRuleMatch(
          ruleId: 'qalqalah_sughra',
          ruleNameAr: 'قلقلة صغرى',
          category: TajweedRuleCategory.qalqalah,
          wordRef: ref,
          matchedText: word,
        ));
        break;
      }
    }
    if (isAyahEnd) {
      final bare = _stripDiacritics(word);
      if (bare.isNotEmpty && _qalqalahLetters.contains(bare[bare.length - 1])) {
        out.add(TajweedRuleMatch(
          ruleId: 'qalqalah_kubra',
          ruleNameAr: 'قلقلة كبرى (عند الوقف)',
          category: TajweedRuleCategory.qalqalah,
          wordRef: ref,
          matchedText: word,
        ));
      }
    }
  }

  static void _checkMadd(
    String word,
    WordRef ref,
    String? nextWord,
    List<TajweedRuleMatch> out,
  ) {
    // Madd Lazim Harfi (Muqatta'at with Maddah ~ \u0653)
    if (word.contains('\u0653') &&
        RegExp(r'^[المصركهيعسطحقن\u0653\u0670]+$').hasMatch(word)) {
      out.add(TajweedRuleMatch(
        ruleId: 'madd_lazim_harfi',
        ruleNameAr: 'مد لازم حرفي',
        category: TajweedRuleCategory.madd,
        wordRef: ref,
        matchedText: word,
        expectedBeats: '6',
      ));
      return;
    }

    // Madd Muttasil: Madd letter (ا/و/ي/\u0670) + optional \u0653 followed by Hamza in same word
    if (RegExp(r'[اوي\u0670]\u0653?[ءأإؤئ]').hasMatch(word)) {
      out.add(TajweedRuleMatch(
        ruleId: 'madd_muttasil',
        ruleNameAr: 'مد واجب متصل',
        category: TajweedRuleCategory.madd,
        wordRef: ref,
        matchedText: word,
        expectedBeats: '4-5',
      ));
    }

    // Madd Lazim Kalimi Muthaqqal: Madd letter + \u0653 followed by letter+shadda in same word
    if (RegExp(r'[اوي\u0670]\u0653[^\u064B-\u0670]\u0651').hasMatch(word)) {
      out.add(TajweedRuleMatch(
        ruleId: 'madd_lazim_kalimi',
        ruleNameAr: 'مد لازم كلمي مثقل',
        category: TajweedRuleCategory.madd,
        wordRef: ref,
        matchedText: word,
        expectedBeats: '6',
      ));
    }

    // Madd Munfasil: word ends in Madd letter (ا/و/ي/ى/\u0653) and next word starts with Hamza
    if (nextWord != null && nextWord.isNotEmpty) {
      final firstNext = _firstBaseChar(nextWord);
      final bare = _stripDiacritics(word);
      if (firstNext != null &&
          _hamzaChars.contains(firstNext) &&
          bare.isNotEmpty &&
          RegExp(r'[اويى]$').hasMatch(bare) &&
          word.contains('\u0653')) {
        out.add(TajweedRuleMatch(
          ruleId: 'madd_munfasil',
          ruleNameAr: 'مد جائز منفصل',
          category: TajweedRuleCategory.madd,
          wordRef: ref,
          matchedText: word,
          expectedBeats: '4-5',
        ));
      }
    }
  }

  static String _stripDiacritics(String input) {
    return input.replaceAll(
      RegExp(r'[\u0610-\u061A\u0640\u064B-\u065F\u0670\u06D6-\u06ED]'),
      '',
    );
  }

  static String? _firstBaseChar(String word) {
    final bare = _stripDiacritics(word);
    return bare.isEmpty ? null : bare[0];
  }
}
