import 'dart:math' as math;
import 'reference_index.dart';
import 'tilawa_tracker.dart';

/// Confidence-aware Word & Diacritic Aligner that aligns VAD-segmented
/// utterances (or streaming text) against the active Surah in [ReferenceIndex].
class WordMatcher {
  final ReferenceIndex index;
  TilawaMode mode;
  int targetSurah;
  int? fromAyah;
  int? toAyah;

  final Map<String, WordStatus> _wordStatuses = {};
  int _rangeStartWordIdx = 0;
  int _rangeEndWordIdx = 0;
  int _cursorWordIdx = 0;
  int _verifiedCursorIdx = 0;
  bool _cursorWordMatched = false;
  int _mismatchStreak = 0;
  int _uncertainStreak = 0;
  String _lastMismatchSpoken = '';
  bool _locked = false;
  TrackingPhase _phase = TrackingPhase.idle;
  double _lastConfidence = 0.0;
  String? _lastError;
  String _lastText = '';
  /// Tracks index and timestamp of the last flagged mistake in Memorization mode,
  /// allowing an immediate self-correction within 3.5 seconds to overwrite the mistake.
  int? _pendingMistakeWordIdx;
  int _pendingMistakeTimestampMs = 0;
  int _selfCorrectionCount = 0;

  int get selfCorrectionCount => _selfCorrectionCount;

  WordMatcher({
    required this.index,
    this.mode = TilawaMode.free,
    this.targetSurah = 1,
    this.fromAyah,
    this.toAyah,
  }) {
    _computeRange();
  }

  void reset({
    TilawaMode? newMode,
    int? surah,
    int? startAyah,
    int? endAyah,
    WordRef? startWord,
  }) {
    if (newMode != null) mode = newMode;
    if (surah != null) targetSurah = surah;
    fromAyah = startAyah;
    toAyah = endAyah;
    if (startWord == null) {
      _wordStatuses.clear();
    }
    _cursorWordMatched = false;
    _mismatchStreak = 0;
    _uncertainStreak = 0;
    _lastMismatchSpoken = '';
    _locked = false;
    _phase = TrackingPhase.listening;
    _lastConfidence = 0.0;
    _lastError = null;
    _lastText = '';
    _pendingMistakeWordIdx = null;
    _pendingMistakeTimestampMs = 0;
    _selfCorrectionCount = 0;
    _computeRange(startWord: startWord);

    if (mode == TilawaMode.memorization && _rangeStartWordIdx <= _rangeEndWordIdx) {
      _locked = true;
      final w = index.words[_cursorWordIdx];
      _wordStatuses[w.ref.key] = WordStatus.current;
    }
  }

  void _computeRange({WordRef? startWord}) {
    final ayahs = index.ayahsBySurah[targetSurah];
    if (ayahs == null || ayahs.isEmpty) {
      _rangeStartWordIdx = 0;
      _rangeEndWordIdx = -1;
      _cursorWordIdx = 0;
      return;
    }

    final minAyah = fromAyah ?? ayahs.first.ayah;
    final maxAyah = toAyah ?? ayahs.last.ayah;
    final firstAyah = ayahs.firstWhere(
      (a) => a.ayah >= minAyah,
      orElse: () => ayahs.first,
    );
    final lastAyah = ayahs.lastWhere(
      (a) => a.ayah <= maxAyah,
      orElse: () => ayahs.last,
    );

    _rangeStartWordIdx = firstAyah.firstWordIndex;
    _rangeEndWordIdx = lastAyah.firstWordIndex + lastAyah.words.length - 1;

    if (startWord != null) {
      final targetAyah = ayahs.firstWhere(
        (a) => a.ayah >= startWord.ayah,
        orElse: () => firstAyah,
      );
      final offset = (startWord.word - 1).clamp(0, targetAyah.words.length - 1);
      _cursorWordIdx = (targetAyah.firstWordIndex + offset)
          .clamp(_rangeStartWordIdx, _rangeEndWordIdx);
    } else {
      _cursorWordIdx = _rangeStartWordIdx;
    }
    _verifiedCursorIdx = _cursorWordIdx;
  }

  /// Aligns a complete VAD-segmented utterance (transcribed with diacritics
  /// by Whisper) against upcoming words starting from `_cursorWordIdx`, with
  /// explicit confidence gating (`uncertain` / `recovering`) and Surah-wide
  /// recovery for mid-verse starts or repetitions.
  TrackingUpdate alignUtterance(String rawText, {bool tentative = false}) {
    _lastText = rawText;
    if (_rangeEndWordIdx < _rangeStartWordIdx) {
      return _snapshot();
    }

    // In Hybrid mode: NEVER preemptively delete wordStatuses or rewind the streaming
    // cursor. Real-time streaming (Zipformer) has already matched spoken words smoothly.
    // Whisper's role is strictly to confirm verified words or flag mistakes, never to
    // wipe out the user's progress if a Whisper chunk encounters noise or a partial breath.
    final preVerifyCursorIdx = _cursorWordIdx;

    final strict = mode == TilawaMode.memorization;
    final spokenRaw = rawText
        .split(RegExp(r'\s+'))
        .map((w) => w.trim())
        .where((w) => w.isNotEmpty)
        .toList();
    if (spokenRaw.isEmpty) return _snapshot();

    final spokenNormRaw =
        spokenRaw.map((w) => normalizeArabic(w, strict: strict)).toList();
    final hasDiacritics = RegExp(r'[\u064B-\u0652]').hasMatch(rawText);

    // Ignore Isti'adha / Bismillah at the start of non-Fatiha surahs.
    if (!_locked && _cursorWordIdx == _rangeStartWordIdx && targetSurah != 1) {
      final joined = spokenNormRaw.join(' ');
      if (joined.contains('اعوذ بالله') ||
          (joined.contains('بسم الله') && spokenNormRaw.length <= 5)) {
        _phase = TrackingPhase.listening;
        return _snapshot();
      }
    }

    // Local forward window: tightly bounded to prevent jumping over unrecited verses
    // in repetitive chapters (such as Al-Kafirun, At-Tahrim, Ar-Rahman).
    final searchStart = (!_locked && mode == TilawaMode.free)
        ? _rangeStartWordIdx
        : (!tentative && _verifiedCursorIdx < _cursorWordIdx)
            ? _verifiedCursorIdx
            : math.max(_rangeStartWordIdx, _cursorWordIdx - 1);
    final lookahead = tentative
        ? math.min(4, spokenNormRaw.length + 1)
        : (spokenNormRaw.length + 5);
    final localEnd = math.min(
      _rangeEndWordIdx,
      math.max(_cursorWordIdx, preVerifyCursorIdx) + lookahead,
    );

    final spokenNorm = _collapseMuqattaatInWindow(
      spokenNormRaw,
      searchStart,
      localEnd,
      strict: strict,
    );

    var result = _runWordDp(
      spokenNorm,
      searchStart,
      localEnd,
      strict: strict,
      startBias: _locked ? 3 : 1,
    );

    // Backward-overlap check: if the user repeats a few words before the
    // cursor to complete the end of an ayah (e.g. cursor at 110:2:7 and user
    // recites "في دين الله أفواجا"), allow matching from slightly behind cursor
    // as long as the match reaches or advances past _cursorWordIdx.
    if ((result == null || result.confidence < 0.58) &&
        _locked &&
        spokenNorm.length >= 2 &&
        _cursorWordIdx > _rangeStartWordIdx) {
      final overlapStart =
          math.max(_rangeStartWordIdx, _cursorWordIdx - spokenNorm.length);
      final overlapResult = _runWordDp(
        spokenNorm,
        overlapStart,
        localEnd,
        strict: strict,
        startBias: 1,
      );
      if (overlapResult != null &&
          overlapResult.confidence >= 0.68 &&
          overlapResult.lastMatchedRefIdx >= _cursorWordIdx) {
        result = overlapResult;
      }
    }

    // Contextual recovery: only allowed for offline Whisper verification (!tentative),
    // NEVER during real-time streaming, preventing premature leaps over unrecited verses.
    if ((result == null || result.confidence < 0.58) &&
        !tentative &&
        mode == TilawaMode.free &&
        (_uncertainStreak >= 2 || !_locked) &&
        spokenNorm.length >= 3) {
      final ctxStart = math.max(_rangeStartWordIdx, _cursorWordIdx - 8);
      final ctxEnd =
          math.min(_rangeEndWordIdx, _cursorWordIdx + spokenNorm.length + 15);
      final ctxResult = _runWordDp(
        spokenNorm,
        ctxStart,
        ctxEnd,
        strict: strict,
        startBias: 0,
      );
      if (ctxResult != null && ctxResult.confidence >= 0.64) {
        result = ctxResult;
        _phase = TrackingPhase.recovering;
      } else if (!_locked || (spokenNorm.length >= 4 && _uncertainStreak >= 3)) {
        final fullResult = _runWordDp(
          spokenNorm,
          _rangeStartWordIdx,
          _rangeEndWordIdx,
          strict: strict,
          startBias: 0,
        );
        if (fullResult != null &&
            fullResult.confidence >= 0.75 &&
            !_isAmbiguousMatch(
              spokenNorm,
              fullResult.firstMatchedRefIdx,
              fullResult.lastMatchedRefIdx,
              fullResult.confidence,
              strict: strict,
            )) {
          result = fullResult;
          _phase = TrackingPhase.recovering;
        }
      }
    }

    if (result == null ||
        result.confidence < 0.58 ||
        (!_locked &&
            mode == TilawaMode.free &&
            _isAmbiguousMatch(
              spokenNorm,
              result.firstMatchedRefIdx,
              result.lastMatchedRefIdx,
              result.confidence,
              strict: strict,
            ))) {
      _uncertainStreak++;
      _lastConfidence = result?.confidence ?? 0.0;
      _phase = _uncertainStreak >= 2
          ? TrackingPhase.recovering
          : TrackingPhase.uncertain;
      return _snapshot();
    }

    _uncertainStreak = 0;
    _lastConfidence = result.confidence;
    if (_phase != TrackingPhase.recovering) {
      _phase = TrackingPhase.matched;
    }

    final wasLocked = _locked;
    _locked = true;
    _lastError = null;

    final lastMatchedRefIdx = result.lastMatchedRefIdx;
    final firstMatchedRefIdx = result.firstMatchedRefIdx;

    // Strict forward-anchor guard against leaping over identical/repeated verses
    // (المتشابهات اللفظية مثل الكافرون والتحريم والرحمن):
    // In continuous recitation, a match cannot leap > 2 words ahead of the current cursor.
    if (wasLocked && firstMatchedRefIdx > _cursorWordIdx + 2) {
      _uncertainStreak++;
      return _snapshot();
    }

    // Evaluate exclusively starting from firstMatchedRefIdx:
    // Unspoken gap words before firstMatchedRefIdx must NEVER be marked as correct!
    final evalStart = firstMatchedRefIdx;

    // Invariant: Any word previously marked as WordStatus.current that is strictly
    // before the new evaluation window (firstMatchedRefIdx) has been completed and
    // must be promoted to WordStatus.correct. This prevents trailing words at the end
    // of an ayah (e.g. عَبَدتُّم) from staying stuck in WordStatus.current!
    for (int k = _rangeStartWordIdx; k < firstMatchedRefIdx; k++) {
      final key = index.words[k].ref.key;
      if (_wordStatuses[key] == WordStatus.current) {
        _wordStatuses[key] = WordStatus.correct;
      }
    }

    int? firstMistakeRefIdx;
    for (int k = evalStart; k <= lastMatchedRefIdx; k++) {
      final w = index.words[k];
      final spokenIdx = result.alignedSpokenForRef[k];
      final isAyahEnd = (k + 1 >= index.words.length) ||
          (index.words[k + 1].ref.ayah != w.ref.ayah);
      if (spokenIdx == null) {
        if (!tentative) {
          _wordStatuses[w.ref.key] = WordStatus.mistake;
          _lastError = 'كلمة منسية أو تخطي: ${w.text}';
          firstMistakeRefIdx ??= k;
          break;
        }
        // In tentative streaming, do NOT mark skipped words as correct!
        continue;
      } else {
        final sim = _wordSim(
          spokenNorm[spokenIdx],
          normalizeArabic(w.text, strict: strict),
          phoneticRelaxed: true,
        );
        if (!tentative) {
          if (sim < 0.60) {
            _wordStatuses[w.ref.key] = WordStatus.mistake;
            _lastError = 'خطأ في النطق عند: ${w.text}';
            firstMistakeRefIdx ??= k;
            break;
          } else if (hasDiacritics &&
              _harakatMismatch(
                _extractCoreHarakat(w.text),
                _extractCoreHarakat(spokenRaw[spokenIdx]),
                isAyahEnd: isAyahEnd,
                allowWaqf: k == lastMatchedRefIdx,
              )) {
            _wordStatuses[w.ref.key] = WordStatus.mistake;
            _lastError = 'خطأ تشكيل/حركة عند: ${w.text}';
            firstMistakeRefIdx ??= k;
            break;
          } else {
            // If this word was previously flagged as mistake within the self-correction
            // grace period (3.5 seconds) and the reciter immediately re-recited it correctly:
            if (_pendingMistakeWordIdx == k) {
              final now = DateTime.now().millisecondsSinceEpoch;
              if (now - _pendingMistakeTimestampMs <= 3500) {
                _selfCorrectionCount++;
                _pendingMistakeWordIdx = null;
                _pendingMistakeTimestampMs = 0;
              }
            }
            if (k == lastMatchedRefIdx && tentative) {
              _wordStatuses[w.ref.key] = WordStatus.current;
            } else {
              _wordStatuses[w.ref.key] = WordStatus.correct;
            }
          }
        } else {
          if (k == lastMatchedRefIdx && tentative) {
            _wordStatuses[w.ref.key] = WordStatus.current;
          } else {
            _wordStatuses[w.ref.key] = WordStatus.correct;
          }
        }
      }
    }

    if (firstMistakeRefIdx != null) {
      // Set the pending mistake marker with current timestamp for grace window
      _pendingMistakeWordIdx = firstMistakeRefIdx;
      _pendingMistakeTimestampMs = DateTime.now().millisecondsSinceEpoch;
      // Only pull cursor back to the mistaken word if live streaming hasn't
      // already cleanly progressed well beyond it (prevents lagging Whisper
      // noise from yanking the active cursor backwards).
      if (preVerifyCursorIdx <= firstMistakeRefIdx + 1) {
        _cursorWordIdx = firstMistakeRefIdx;
      } else {
        _cursorWordIdx = preVerifyCursorIdx;
      }
    } else if (tentative) {
      // During live recitation, cursor highlights the word being spoken, never leaping ahead!
      final targetKey = index.words[lastMatchedRefIdx].ref.key;
      for (final key in _wordStatuses.keys.toList()) {
        if (key != targetKey && _wordStatuses[key] == WordStatus.current) {
          _wordStatuses[key] = WordStatus.correct;
        }
      }
      _cursorWordIdx = lastMatchedRefIdx;
      _wordStatuses[targetKey] = WordStatus.current;
    } else if (lastMatchedRefIdx + 1 < preVerifyCursorIdx) {
      // Stale/lagging segment: whether in Free mode or Memorization mode,
      // never allow an older partial chunk from the past to pull the live forward
      // cursor backwards. Keep the forward streaming cursor position intact!
      _cursorWordIdx = preVerifyCursorIdx;
    } else if (lastMatchedRefIdx + 1 <= _rangeEndWordIdx) {
      _cursorWordIdx = lastMatchedRefIdx + 1;
      final nextW = index.words[_cursorWordIdx];
      final targetKey = nextW.ref.key;
      for (final key in _wordStatuses.keys.toList()) {
        if (key != targetKey && _wordStatuses[key] == WordStatus.current) {
          _wordStatuses[key] = WordStatus.correct;
        }
      }
      if (_wordStatuses[targetKey] != WordStatus.mistake) {
        _wordStatuses[targetKey] = WordStatus.current;
      }
    } else {
      _cursorWordIdx = lastMatchedRefIdx;
      // Entire range / Surah completed! Ensure the final word and all prior words
      // are marked correct, with zero words stuck in WordStatus.current!
      for (final key in _wordStatuses.keys.toList()) {
        if (_wordStatuses[key] == WordStatus.current) {
          _wordStatuses[key] = WordStatus.correct;
        }
      }
    }
    if (!tentative) {
      _verifiedCursorIdx = math.min(
        _rangeEndWordIdx,
        math.max(_verifiedCursorIdx, lastMatchedRefIdx + 1),
      );
    }
    _cursorWordMatched = false;
    return _snapshot();
  }

  /// Rolls back up to [wordCount] previously advanced words from the cursor
  /// (e.g. when a final Whisper pass contradicts a preliminary streaming commit)
  /// and optionally re-aligns [correctedWords].
  TrackingUpdate rollbackAndRealign(
    int wordCount, {
    List<String> correctedWords = const <String>[],
  }) {
    if (wordCount > 0 && _cursorWordIdx > _rangeStartWordIdx) {
      final targetIdx = math.max(_rangeStartWordIdx, _cursorWordIdx - wordCount);
      for (int idx = targetIdx; idx <= _cursorWordIdx; idx++) {
        if (idx < index.words.length) {
          _wordStatuses.remove(index.words[idx].ref.key);
        }
      }
      _cursorWordIdx = targetIdx;
      _wordStatuses[index.words[_cursorWordIdx].ref.key] = WordStatus.current;
      _phase = TrackingPhase.recovering;
    }
    if (correctedWords.isNotEmpty) {
      return alignUtterance(correctedWords.join(' '));
    }
    return _snapshot();
  }

  bool _isAmbiguousMatch(
    List<String> spokenNorm,
    int bestStart,
    int bestEnd,
    double bestConfidence, {
    required bool strict,
  }) {
    if (bestStart - 1 >= _rangeStartWordIdx) {
      final before = _runWordDp(
        spokenNorm,
        _rangeStartWordIdx,
        bestStart - 1,
        strict: strict,
        startBias: 0,
      );
      if (before != null && (bestConfidence - before.confidence).abs() <= 0.05) {
        return true;
      }
    }
    if (bestEnd + 1 <= _rangeEndWordIdx) {
      final after = _runWordDp(
        spokenNorm,
        bestEnd + 1,
        _rangeEndWordIdx,
        strict: strict,
        startBias: 0,
      );
      if (after != null && (bestConfidence - after.confidence).abs() <= 0.05) {
        return true;
      }
    }
    return false;
  }

  static const Set<String> _muqattaatTokens = {
    'الم',
    'المص',
    'الر',
    'المر',
    'كهيعص',
    'طه',
    'طسم',
    'طس',
    'يس',
    'ص',
    'حم',
    'عسق',
    'ق',
    'ن',
  };

  static const Map<String, List<String>> _muqattaatExactNames = {
    'صاد': ['ص'],
    'قاف': ['ق'],
    'نون': ['ن'],
    'طاها': ['طه'],
    'ياسين': ['يس'],
    'حاميم': ['حم'],
    'حام': ['حم'],
  };

  /// Collapses spelled-out or phonetically split Muqatta'at (e.g., "الف لام ميم"
  /// -> "الم", or Whisper's "كافى يا عصى" -> "كهيعص") ONLY when the target
  /// window actually contains that Muqatta'at word.
  List<String> _collapseMuqattaatInWindow(
    List<String> spokenNorm,
    int startIdx,
    int endIdx, {
    required bool strict,
  }) {
    if (spokenNorm.isEmpty || endIdx < startIdx) return spokenNorm;

    final windowMuqattaat = <String>{};
    for (int idx = startIdx; idx <= endIdx && idx < index.words.length; idx++) {
      final norm = normalizeArabic(index.words[idx].text, strict: strict);
      if (_muqattaatTokens.contains(norm)) {
        windowMuqattaat.add(norm);
      }
    }
    if (windowMuqattaat.isEmpty) return spokenNorm;

    final out = <String>[];
    int i = 0;
    while (i < spokenNorm.length) {
      var matched = false;

      // Single-word fused letter-name variants (e.g. "ياسين" -> "يس", "صاد" -> "ص")
      final singleMapped = _muqattaatExactNames[spokenNorm[i]];
      if (singleMapped != null && windowMuqattaat.contains(singleMapped.first)) {
        out.add(singleMapped.first);
        i++;
        continue;
      }

      // Multi-word Muqatta'at span (up to 6 words)
      for (final target in windowMuqattaat) {
        final maxSpan = math.min(6, spokenNorm.length - i);
        for (int span = maxSpan; span >= 1; span--) {
          if (span == 1 && target.length > 2) continue;
          final slice = spokenNorm.sublist(i, i + span);
          if (_matchesMuqattaatSlice(slice, target)) {
            out.add(target);
            i += span;
            matched = true;
            break;
          }
        }
        if (matched) break;
      }

      if (!matched) {
        out.add(spokenNorm[i]);
        i++;
      }
    }
    return out;
  }

  static bool _matchesMuqattaatSlice(List<String> slice, String target) {
    final joined = slice.join('');
    if (joined == target) return true;

    // Exact letter-name map per letter
    const letterNames = <String, List<String>>{
      'ا': ['الف', 'ا'],
      'ل': ['لام', 'ل'],
      'م': ['ميم', 'م'],
      'ص': ['صاد', 'صا', 'ص'],
      'ر': ['را', 'راء', 'ر'],
      'ك': ['كاف', 'كافي', 'كافى', 'ك'],
      'ه': ['ها', 'هاء', 'ه'],
      'ي': ['يا', 'ياء', 'ي'],
      'ع': ['عين', 'ع'],
      'ط': ['طا', 'طاء', 'ط'],
      'س': ['سين', 'سن', 'س'],
      'ح': ['حا', 'حاء', 'ح'],
      'ق': ['قاف', 'ق'],
      'ن': ['نون', 'ن'],
    };

    // 1. Direct word-by-word letter name match
    if (slice.length == target.length) {
      var allMatch = true;
      for (int k = 0; k < target.length; k++) {
        final ch = target[k];
        final allowed = letterNames[ch];
        if (allowed == null || !allowed.contains(slice[k])) {
          allMatch = false;
          break;
        }
      }
      if (allMatch) return true;
    }

    // 2. LCS + first-letter guard for phonetic ASR outputs like "كافى يا عصى"
    // or "كافى يعيصى" against "كهيعص", while never collapsing ordinary words.
    if (target.length >= 2) {
      final cleanJoined = joined
          .replaceAll('ى', 'ي')
          .replaceAll('ة', 'ه')
          .replaceAll('أ', 'ا')
          .replaceAll('إ', 'ا');
      if (cleanJoined.length > target.length * 3) return false;

      var startsInTarget = 0;
      for (final w in slice) {
        final cw = w
            .replaceAll('ى', 'ي')
            .replaceAll('أ', 'ا')
            .replaceAll('إ', 'ا');
        if (cw.isNotEmpty && target.contains(cw[0])) {
          startsInTarget++;
        }
      }
      if (startsInTarget < slice.length) return false;

      final lcs = _lcsLength(cleanJoined, target);
      if (lcs / target.length >= 0.75) {
        return true;
      }
    }

    return false;
  }

  static int _lcsLength(String a, String b) {
    final m = a.length;
    final n = b.length;
    var prev = List<int>.filled(n + 1, 0);
    var curr = List<int>.filled(n + 1, 0);
    for (int i = 1; i <= m; i++) {
      for (int j = 1; j <= n; j++) {
        if (a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1)) {
          curr[j] = prev[j - 1] + 1;
        } else {
          curr[j] = math.max(prev[j], curr[j - 1]);
        }
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[n];
  }

  ({
    Map<int, int> alignedSpokenForRef,
    int firstMatchedRefIdx,
    int lastMatchedRefIdx,
    double confidence,
  })? _runWordDp(
    List<String> spokenNorm,
    int startWordIdx,
    int endWordIdx, {
    required bool strict,
    required int startBias,
  }) {
    if (endWordIdx < startWordIdx || spokenNorm.isEmpty) return null;

    final refIndices = <int>[];
    final refNorm = <String>[];
    for (int idx = startWordIdx; idx <= endWordIdx; idx++) {
      final norm = normalizeArabic(index.words[idx].text, strict: strict);
      if (norm.isNotEmpty) {
        refIndices.add(idx);
        refNorm.add(norm);
      }
    }
    if (refNorm.isEmpty) return null;

    final m = spokenNorm.length;
    final n = refNorm.length;
    const inf = 1 << 28;
    final dp = List.generate(m + 1, (_) => List<int>.filled(n + 1, inf));
    final op = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));

    for (int j = 0; j <= n; j++) {
      dp[0][j] = j * startBias;
      op[0][j] = 0;
    }

    for (int i = 1; i <= m; i++) {
      dp[i][0] = dp[i - 1][0] + 10;
      op[i][0] = 3;
      for (int j = 1; j <= n; j++) {
        final sim = _wordSim(
          spokenNorm[i - 1],
          refNorm[j - 1],
          phoneticRelaxed: !strict,
        );
        final subCost = sim >= 0.78
            ? ((1.0 - sim) * 10).round()
            : (sim >= 0.55 ? 5 : 14);
        final diag = dp[i - 1][j - 1] + subCost;
        final skipRef = dp[i][j - 1] + 9;
        final extraSpoken = dp[i - 1][j] + 9;

        if (diag <= skipRef && diag <= extraSpoken) {
          dp[i][j] = diag;
          op[i][j] = 1;
        } else if (skipRef <= extraSpoken) {
          dp[i][j] = skipRef;
          op[i][j] = 2;
        } else {
          dp[i][j] = extraSpoken;
          op[i][j] = 3;
        }
      }
    }

    int bestJ = 1;
    int bestCost = dp[m][1];
    for (int j = 2; j <= n; j++) {
      if (dp[m][j] < bestCost) {
        bestCost = dp[m][j];
        bestJ = j;
      }
    }

    final alignedSpokenForRef = <int, int>{};
    int ci = m;
    int cj = bestJ;
    int firstMatchedJ = bestJ;
    int lastMatchedJ = 0;
    int startPenalty = 0;
    while (ci > 0 && cj > 0) {
      final move = op[ci][cj];
      if (move == 1) {
        alignedSpokenForRef[refIndices[cj - 1]] = ci - 1;
        firstMatchedJ = cj - 1;
        if (cj - 1 > lastMatchedJ) lastMatchedJ = cj - 1;
        ci--;
        cj--;
      } else if (move == 2) {
        cj--;
      } else {
        ci--;
      }
    }
    startPenalty = cj * startBias;

    if (alignedSpokenForRef.isEmpty) return null;

    final alignmentCost = (bestCost - startPenalty).clamp(0, m * 14);
    final rawConf = (1.0 - (alignmentCost / (m * 10.0))).clamp(0.0, 1.0);
    final coverage = (alignedSpokenForRef.length / m).clamp(0.0, 1.0);
    final confidence = (rawConf * 0.7 + coverage * 0.3).clamp(0.0, 1.0);

    return (
      alignedSpokenForRef: alignedSpokenForRef,
      firstMatchedRefIdx: refIndices[firstMatchedJ],
      lastMatchedRefIdx: refIndices[lastMatchedJ],
      confidence: confidence,
    );
  }

  static const List<Set<String>> _phoneticGroups = [
    {'ت', 'ط', 'د', 'ض'},
    {'س', 'ص', 'ث'},
    {'ذ', 'ز', 'ظ'},
    {'ق', 'ك'},
    {'ح', 'ه'},
    {'ع', 'ا'},
    {'غ', 'خ'},
  ];

  static bool _isPhoneticallyClose(String c1, String c2) {
    for (final g in _phoneticGroups) {
      if (g.contains(c1) && g.contains(c2)) return true;
    }
    return false;
  }

  static double _wordSim(String a, String b, {bool phoneticRelaxed = false}) {
    if (a == b) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;
    final m = a.length;
    final n = b.length;
    final maxLen = math.max(m, n);

    // Early Phoneme Trigger (Prefix Match):
    // In live streaming (phoneticRelaxed), if the spoken partial word is the opening
    // prefix (length >= 2) of the reference word b (e.g. spoken "الكا" for reference "الكافرون",
    // or "تعب" for "تعبدون", or "اعب" for "اعبد"), grant a high similarity (0.74) so the DP
    // highlights the word IMMEDIATELY at the onset of pronunciation!
    if (phoneticRelaxed && n >= 3 && m >= 2 && m <= n && b.startsWith(a)) {
      return 0.74;
    }

    // Suffix match for long Arabic words (e.g. ASR outputs short tail "ين"
    // or "مين" for long reference words like "المؤمنين" / "الصادقين"):
    // In relaxed (free) mode, if the spoken word is a suffix of length >= 2
    // of a long reference word (>= 6 chars), grant a minimum similarity of 0.62
    // so DP can align the word boundary rather than stalling.
    if (phoneticRelaxed && n >= 6 && m >= 2 && m <= 4 && b.endsWith(a)) {
      return 0.62;
    }

    if (!phoneticRelaxed) {
      final dist = _levenshtein(a, b);
      return 1.0 - (dist / maxLen);
    }

    var prev = List<double>.generate(n + 1, (j) => j.toDouble());
    var curr = List<double>.filled(n + 1, 0.0);
    for (int i = 1; i <= m; i++) {
      curr[0] = i.toDouble();
      final ca = a[i - 1];
      for (int j = 1; j <= n; j++) {
        final cb = b[j - 1];
        final subCost = ca == cb
            ? 0.0
            : (_isPhoneticallyClose(ca, cb) ? 0.4 : 1.0);
        curr[j] = math.min(
          math.min(curr[j - 1] + 1.0, prev[j] + 1.0),
          prev[j - 1] + subCost,
        );
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return (1.0 - prev[n] / maxLen).clamp(0.0, 1.0);
  }

  static String _extractCoreHarakat(String word) {
    // Normalize Shadda + vowel order on the SAME letter so `0651 064E` and
    // `064E 0651` match identically without swapping across base letters.
    final list = <int>[];
    var prevWasVowelHarakat = false;
    for (int i = 0; i < word.length; i++) {
      final c = word.codeUnitAt(i);
      int? norm;
      if (c == 0x064B) {
        norm = 0x064E;
      } else if (c == 0x064C) {
        norm = 0x064F;
      } else if (c == 0x064D) {
        norm = 0x0650;
      } else if (c == 0x064E || c == 0x064F || c == 0x0650 || c == 0x0651) {
        norm = c;
      }
      if (norm != null) {
        if (norm == 0x0651 && prevWasVowelHarakat && list.isNotEmpty) {
          final prev = list.removeLast();
          list.add(0x0651);
          list.add(prev);
          prevWasVowelHarakat = false;
        } else {
          list.add(norm);
          prevWasVowelHarakat = norm != 0x0651;
        }
      } else if (c < 0x064B || c > 0x065F) {
        prevWasVowelHarakat = false;
      }
    }
    return String.fromCharCodes(list);
  }

  /// Edit-distance Harakat comparison with full Quranic Waqf awareness:
  /// - Ayah ends (رؤوس الآيات) are always read with Waqf (final vowel/tanween dropped or converted to Alif).
  /// - Breath pauses at any word (allowWaqf or dropped final harakah) represent
  ///   the permissible Tajweed rule of الوقف على ساكن.
  /// - Internal stem vowel mismatch must be substantive (>= 2 differences, > 50% ratio).
  static bool _harakatMismatch(
    String refHar,
    String spokenHar, {
    bool isAyahEnd = false,
    bool allowWaqf = false,
  }) {
    if (spokenHar.isEmpty || refHar.isEmpty) return false;
    var r = refHar;
    var s = spokenHar;

    // Disregard the trailing case-ending vowel if at an Ayah end, a breath pause,
    // or when the reciter stopped on Sukun.
    if (isAyahEnd || allowWaqf || s.length == r.length - 1) {
      if (r.length > 1) r = r.substring(0, r.length - 1);
      if (s.length > 1 && s.length >= r.length) s = s.substring(0, s.length - 1);
    }
    if (r.isEmpty || s.isEmpty) return false;

    final dist = _levenshtein(r, s);
    final maxLen = math.max(r.length, s.length);
    return dist / maxLen > 0.50 && dist >= 2;
  }

  /// Streaming character-level Viterbi aligner for incremental text updates.
  TrackingUpdate pushRecognizedText(String rawText) {
    _lastText = rawText;
    if (_rangeEndWordIdx < _rangeStartWordIdx) {
      return _snapshot();
    }

    final strict = mode == TilawaMode.memorization;
    final obsNorm = normalizeArabic(rawText, strict: strict)
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (obsNorm.length < 3) return _snapshot();

    final obs = obsNorm.length > 14
        ? obsNorm.substring(obsNorm.length - 14).trimLeft()
        : obsNorm;
    if (obs.length < 3) return _snapshot();

    final windowEnd = math.min(_rangeEndWordIdx, _cursorWordIdx + 2);
    final refBuf = StringBuffer();
    final charToWord = <int>[];
    for (int idx = _cursorWordIdx; idx <= windowEnd; idx++) {
      final wNorm = normalizeArabic(index.words[idx].text, strict: strict);
      if (wNorm.isEmpty) continue;
      if (refBuf.isNotEmpty) {
        refBuf.write(' ');
        charToWord.add(idx);
      }
      for (int c = 0; c < wNorm.length; c++) {
        refBuf.write(wNorm[c]);
        charToWord.add(idx);
      }
    }

    final ref = refBuf.toString();
    if (ref.isEmpty) return _snapshot();

    final alignment = _viterbiAlign(ref, obs);
    if (alignment == null) return _snapshot();

    final errorRate = alignment.cost / (obs.length * 10.0);
    final matchedWordIdx =
        charToWord[alignment.endCol.clamp(0, charToWord.length - 1)];
    final distance = matchedWordIdx - _cursorWordIdx;

    final maxAllowedCer = distance >= 2 ? 0.25 : 0.35;
    final minObsForJump = distance >= 2 ? 6 : 3;

    if (errorRate <= maxAllowedCer && obs.length >= minObsForJump) {
      _locked = true;
      _phase = TrackingPhase.matched;
      _lastConfidence = (1.0 - errorRate).clamp(0.0, 1.0);
      _lastError = null;
      _mismatchStreak = 0;

      for (int k = _cursorWordIdx; k < matchedWordIdx; k++) {
        final w = index.words[k];
        if (mode == TilawaMode.memorization) {
          final wasAlreadyMatched = k == _cursorWordIdx && _cursorWordMatched;
          final wNorm = normalizeArabic(w.text, strict: strict);
          final heardInObs = wasAlreadyMatched ||
              obsNorm.contains(wNorm) ||
              (wNorm.length >= 3 && obsNorm.contains(wNorm.substring(0, 3)));
          if (!heardInObs) {
            if (_wordStatuses[w.ref.key] != WordStatus.correct) {
              _wordStatuses[w.ref.key] = WordStatus.mistake;
              _lastError = 'نسيان أو تخطي: ${w.text}';
            }
          } else {
            _wordStatuses[w.ref.key] = WordStatus.correct;
          }
        } else {
          _wordStatuses[w.ref.key] = WordStatus.correct;
        }
      }

      _cursorWordIdx = matchedWordIdx;
      _cursorWordMatched = true;
      final curW = index.words[_cursorWordIdx];
      if (_wordStatuses[curW.ref.key] != WordStatus.mistake) {
        _wordStatuses[curW.ref.key] = WordStatus.current;
      }
    } else if (mode == TilawaMode.memorization && !_cursorWordMatched) {
      final words = obs.split(' ');
      final lastWord = words.isNotEmpty ? words.last : '';
      if (lastWord.length >= 3 && lastWord != _lastMismatchSpoken) {
        _lastMismatchSpoken = lastWord;
        _mismatchStreak++;
        if (_mismatchStreak >= 2 && _cursorWordIdx <= _rangeEndWordIdx) {
          final curW = index.words[_cursorWordIdx];
          _wordStatuses[curW.ref.key] = WordStatus.mistake;
          _lastError = 'خطأ أو تبديل عند: ${curW.text}';
        }
      }
    }

    return _snapshot();
  }

  static ({int endCol, int cost})? _viterbiAlign(String ref, String obs) {
    final n = ref.length;
    final m = obs.length;
    if (n == 0 || m == 0) return null;

    const inf = 1 << 28;
    var prev = List<int>.filled(n + 1, 0);
    for (int j = 0; j <= n; j++) {
      prev[j] = j ~/ 4;
    }
    var curr = List<int>.filled(n + 1, inf);

    for (int i = 1; i <= m; i++) {
      final oc = obs.codeUnitAt(i - 1);
      curr[0] = prev[0] + (oc == 32 ? 2 : 10);
      for (int j = 1; j <= n; j++) {
        final rc = ref.codeUnitAt(j - 1);
        final sub = rc == oc ? 0 : ((rc == 32 || oc == 32) ? 4 : 10);
        final cSub = prev[j - 1] + sub;
        final cDel = curr[j - 1] + (rc == 32 ? 2 : 10);
        final cIns = prev[j] + (oc == 32 ? 2 : 10);
        var best = cSub;
        if (cDel < best) best = cDel;
        if (cIns < best) best = cIns;
        curr[j] = best;
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }

    int bestJ = 1;
    int bestCost = prev[1];
    for (int j = 2; j <= n; j++) {
      if (prev[j] < bestCost) {
        bestCost = prev[j];
        bestJ = j;
      }
    }
    return (endCol: bestJ - 1, cost: bestCost);
  }

  static int _levenshtein(String a, String b) {
    final m = a.length;
    final n = b.length;
    var prev = List<int>.generate(n + 1, (j) => j);
    var curr = List<int>.filled(n + 1, 0);
    for (int i = 1; i <= m; i++) {
      curr[0] = i;
      for (int j = 1; j <= n; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        curr[j] = math.min(
          math.min(curr[j - 1] + 1, prev[j] + 1),
          prev[j - 1] + cost,
        );
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[n];
  }

  TrackingUpdate _snapshot() {
    WordRef? curRef;
    if (_cursorWordIdx >= _rangeStartWordIdx &&
        _cursorWordIdx <= _rangeEndWordIdx &&
        _cursorWordIdx < index.words.length) {
      curRef = index.words[_cursorWordIdx].ref;
    }
    return TrackingUpdate(
      locked: _locked,
      currentWord: curRef,
      wordStatuses: Map<String, WordStatus>.from(_wordStatuses),
      recentPhonemes: _lastText,
      lastError: _lastError,
      phase: _phase,
      confidence: _lastConfidence,
    );
  }

  /// Normalizes Uthmani & standard Arabic text (including dagger-alif spellings
  /// like `كتاب` vs `كِتَٰب`, `الرحمان` vs `الرحمن`, and open-Taa `رحمت` vs `رحمة`)
  /// for forced alignment.
  static String normalizeArabic(String input, {bool strict = false}) {
    var s = input;

    // Convert Uthmani dagger-alif (ـٰ) to standard Alif (ا) before stripping marks,
    // except for words that traditionally omit Alif in modern Arabic (هذا, ذلك, etc.)
    // This allows words like كِتَٰبٌ -> كتاب, ءَايَٰتِ -> ايات, ٱلْعَٰلَمِينَ -> العالمين
    // to match Whisper's exact output with 100% precision.
    s = s.replaceAllMapped(RegExp(r'(\S*)\u0670(\S*)'), (m) {
      final whole = m.group(0)!;
      if (whole.contains('هٰذ') ||
          whole.contains('هٰؤ') ||
          whole.contains('ذٰل') ||
          whole.contains('الرَّحْمٰن') ||
          whole.contains('الرحمٰن') ||
          whole.contains('لٰكِن') ||
          whole.contains('لٰكن') ||
          whole.contains('طٰه')) {
        return whole.replaceAll('\u0670', '');
      }
      return whole.replaceAll('\u0670', 'ا');
    });

    s = s.replaceAll(
      RegExp(r'[\u0610-\u061A\u0640\u064B-\u065F\u0670\u06D6-\u06ED]'),
      '',
    );
    s = s
        .replaceAll('أ', 'ا')
        .replaceAll('إ', 'ا')
        .replaceAll('آ', 'ا')
        .replaceAll('ٱ', 'ا')
        .replaceAll('ؤ', 'و')
        .replaceAll('ئ', 'ي')
        .replaceAll('ء', '');

    // Map the 13 Uthmani open-Taa nouns to standard marbutah
    s = s
        .replaceAll('رحمت', 'رحمة')
        .replaceAll('نعمت', 'نعمة')
        .replaceAll('سنت', 'سنة')
        .replaceAll('امرات', 'امراة')
        .replaceAll('لعنت', 'لعنة')
        .replaceAll('معصيت', 'معصية')
        .replaceAll('شجرت', 'شجرة')
        .replaceAll('قرت', 'قرة')
        .replaceAll('جنت', 'جنة')
        .replaceAll('فطرت', 'فطرة')
        .replaceAll('بقيت', 'بقية')
        .replaceAll('ابنت', 'ابنة')
        .replaceAll('كلمت', 'كلمة');

    // Normalize common Uthmani vs Imla'i dagger-alif & rasm differences
    // (orthographic skeleton only; Harakat/Shadda are evaluated separately).
    s = s
        .replaceAll('الرحمان', 'الرحمن')
        .replaceAll('صلوة', 'صلاة')
        .replaceAll('زكوة', 'زكاة')
        .replaceAll('حيوة', 'حياة')
        .replaceAll('مشكوة', 'مشكاة')
        .replaceAll('غدوة', 'غداة')
        .replaceAll('السموات', 'السماوات')
        .replaceAll('سموات', 'سماوات')
        .replaceAll('سموت', 'سماوات')
        .replaceAll('اليل', 'الليل')
        .replaceAll('ذالك', 'ذلك')
        .replaceAll('هاذا', 'هذا')
        .replaceAll('هاؤلاء', 'هؤلاء')
        .replaceAll('اولائك', 'اولئك')
        .replaceAll('ياايها', 'يايها')
        // Uthmani Rasm writes final Ya without dots (ى, e.g. فِى / ٱلَّذِى / أَبِى)
        // whereas Imla'i ASR outputs dotted ي (فِي / الَّذِي / أَبِي).
        .replaceAll('ى', 'ي');
    if (!strict) {
      s = s.replaceAll('ة', 'ه');
    }
    return s.trim();
  }
}
