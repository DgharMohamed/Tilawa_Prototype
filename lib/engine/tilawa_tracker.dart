import 'dart:math' as math;
import 'fuzzy.dart';
import 'reference_index.dart';

class DecodedPhoneme {
  final String phoneme;
  final int startFrame;
  int endFrame;
  double confidence;

  DecodedPhoneme({
    required this.phoneme,
    required this.startFrame,
    required this.endFrame,
    required this.confidence,
  });
}

enum TilawaMode { free, memorization }

enum WordStatus { unread, current, correct, mistake }

enum TrackingPhase {
  idle,
  listening,
  recognizing,
  matched,
  uncertain,
  paused,
  recovering,
}

class TrackingUpdate {
  final bool locked;
  final WordRef? currentWord;
  final Map<String, WordStatus> wordStatuses;
  final String recentPhonemes;
  final String? lastError;
  final TrackingPhase phase;
  final double confidence;

  const TrackingUpdate({
    required this.locked,
    required this.currentWord,
    required this.wordStatuses,
    required this.recentPhonemes,
    this.lastError,
    this.phase = TrackingPhase.idle,
    this.confidence = 0.0,
  });
}

class TilawaTracker {
  final ReferenceIndex index;
  TilawaMode mode;
  int targetSurah;
  int? fromAyah;
  int? toAyah;

  final StringBuffer _observed = StringBuffer();
  final Map<String, WordStatus> _wordStatuses = {};

  bool _locked = false;
  bool _hasStarted = false;
  int? _anchorOffset; // global phoneme offset in index.phonemes
  int _lastMatchedRefEnd = 0;
  int _lastMatchedObsLen = 0;
  int? _currentGlobalWordIdx;
  int _localWindowStartObs = 0;
  String? _lastError;

  TilawaTracker({
    required this.index,
    this.mode = TilawaMode.free,
    this.targetSurah = 1,
    this.fromAyah,
    this.toAyah,
  });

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
    _observed.clear();
    _wordStatuses.clear();
    _locked = false;
    _hasStarted = false;
    _anchorOffset = null;
    _lastMatchedRefEnd = 0;
    _lastMatchedObsLen = 0;
    _currentGlobalWordIdx = null;
    _localWindowStartObs = 0;
    _lastError = null;

    if (mode == TilawaMode.memorization) {
      final ayahs = index.ayahsBySurah[targetSurah];
      if (ayahs != null && ayahs.isNotEmpty) {
        final targetAyahNum = startWord?.ayah ?? fromAyah ?? ayahs.first.ayah;
        final startAyahObj = ayahs.firstWhere(
          (a) => a.ayah >= targetAyahNum,
          orElse: () => ayahs.first,
        );
        final wordOffsetInAyah = startWord != null
            ? (startWord.word - 1).clamp(0, startAyahObj.words.length - 1)
            : 0;
        final wordIdx = startAyahObj.firstWordIndex + wordOffsetInAyah;
        final w = index.words[wordIdx];
        _anchorOffset = w.start;
        _lastMatchedRefEnd = w.start;
        _currentGlobalWordIdx = wordIdx;
        _locked = true;
        _wordStatuses[w.ref.key] = WordStatus.current;
      }
    }
  }

  TrackingUpdate pushPhonemes(List<DecodedPhoneme> phonemes) {
    for (final p in phonemes) {
      _observed.write(p.phoneme);
    }

    final obs = _observed.toString();
    if (obs.length < 4) {
      return _snapshot(obs);
    }

    if (mode == TilawaMode.free) {
      _stepFree(obs);
    } else {
      _stepMemorization(obs);
    }

    return _snapshot(obs);
  }

  void _stepFree(String obs) {
    if (!_locked || _anchorOffset == null) {
      // Prioritize the currently open surah before searching the entire Quran.
      final windowObs = obs.length > 48 ? obs.substring(obs.length - 48) : obs;
      if (windowObs.length < 8) return;

      final surahAyahs = index.ayahsBySurah[targetSurah];
      if (surahAyahs != null && surahAyahs.isNotEmpty) {
        final sStart = surahAyahs.first.globalStart;
        final sEnd = math.min(
          surahAyahs.last.globalEnd,
          sStart + windowObs.length + 120,
        );
        final localFit = alignSubstring(index.phonemes, sStart, sEnd, windowObs);
        if (localFit != null && localFit.per <= 0.44) {
          _locked = true;
          _anchorOffset = localFit.start;
          _lastMatchedRefEnd = localFit.end;
          _lastMatchedObsLen = obs.length;
          _lastError = null;
          _currentGlobalWordIdx = index.wordAt(localFit.start);
          _updateWordProgress(
            localFit.end - 1,
            matchedStartOffset: localFit.start,
            prevMatchedEndOffset: localFit.start,
            allowMistakes: false,
          );
          return;
        }
      }

      if (windowObs.length < 10) return;

      final candidateOffsets = _voteCandidates(windowObs);
      SpanAlignment? best;
      SpanAlignment? secondBest;

      for (final off in candidateOffsets) {
        final refStart = math.max(0, off - 12);
        final refEnd = math.min(index.phonemes.length, off + windowObs.length + 24);
        final fit = alignSubstring(index.phonemes, refStart, refEnd, windowObs);
        if (fit == null) continue;
        if (best == null || fit.cost < best.cost) {
          if (best != null && (fit.start - best.start).abs() > 20) {
            secondBest = best;
          }
          best = fit;
        } else if ((fit.start - best.start).abs() > 20 &&
            (secondBest == null || fit.cost < secondBest.cost)) {
          secondBest = fit;
        }
      }

      if (best != null && best.per <= 0.40) {
        final margin = secondBest == null
            ? 999.0
            : (secondBest.cost - best.cost) / unit;
        if (margin >= 1.5 || windowObs.length >= 16) {
          _locked = true;
          _anchorOffset = best.start;
          _lastMatchedRefEnd = best.end;
          _lastMatchedObsLen = obs.length;
          _lastError = null;
          _currentGlobalWordIdx = index.wordAt(best.start);
          _updateWordProgress(
            best.end - 1,
            matchedStartOffset: best.start,
            prevMatchedEndOffset: best.start,
            allowMistakes: false,
          );
        }
      }
    } else {
      // Local tracking from _lastMatchedRefEnd with forward jump recovery
      final safeObsLen = _lastMatchedObsLen.clamp(0, obs.length);
      final freshObs = obs.substring(safeObsLen);
      if (freshObs.length < 3) return;

      final tailObs = freshObs.length > 32
          ? freshObs.substring(freshObs.length - 32)
          : freshObs;

      final currentWordIdx = _currentGlobalWordIdx;
      final currentWord =
          (currentWordIdx != null && currentWordIdx < index.words.length)
              ? index.words[currentWordIdx]
              : null;

      final searchStart = math.max(0, _lastMatchedRefEnd - 4);
      final searchEnd = math.min(
        index.phonemes.length,
        _lastMatchedRefEnd + tailObs.length + 36,
      );

      final fit = alignSubstring(index.phonemes, searchStart, searchEnd, tailObs);
      if (fit != null && fit.per <= 0.45) {
        _lastError = null;
        _updateWordProgress(
          fit.end - 1,
          matchedStartOffset: fit.start,
          prevMatchedEndOffset: _lastMatchedRefEnd,
        );
        _lastMatchedRefEnd = fit.end;
        _lastMatchedObsLen = obs.length;
      } else {
        final expLen = currentWord != null
            ? (currentWord.end - currentWord.start)
            : 6;
        if (freshObs.length >= math.max(6, expLen + 2)) {
          // Check ahead for skips/jumps
          final aheadEnd =
              math.min(index.phonemes.length, _lastMatchedRefEnd + 110);
          final recovery =
              alignSubstring(index.phonemes, searchStart, aheadEnd, tailObs);
          if (recovery != null &&
              recovery.per <= 0.45 &&
              recovery.start > _lastMatchedRefEnd + 2) {
            _updateWordProgress(
              recovery.end - 1,
              matchedStartOffset: recovery.start,
              prevMatchedEndOffset: _lastMatchedRefEnd,
              allowMistakes: false,
            );
            _lastMatchedRefEnd = recovery.end;
            _lastMatchedObsLen = obs.length;
          } else if (freshObs.length >= 36) {
            _lastMatchedObsLen = obs.length;
            _locked = false;
            _anchorOffset = null;
          }
        }
      }
    }
  }

  void _stepMemorization(String obs) {
    final surahAyahs = index.ayahsBySurah[targetSurah];
    if (surahAyahs == null || surahAyahs.isEmpty) return;

    final minAyah = fromAyah ?? surahAyahs.first.ayah;
    final maxAyah = toAyah ?? surahAyahs.last.ayah;
    final rangeAyahs = surahAyahs
        .where((a) => a.ayah >= minAyah && a.ayah <= maxAyah)
        .toList();
    if (rangeAyahs.isEmpty) return;

    final surahStart = rangeAyahs.first.globalStart;
    final surahEnd = rangeAyahs.last.globalEnd;

    // Before the reciter actually begins the passage (e.g. Isti'adha, Bismillah,
    // or initial mic noise), wait for a clean match on the opening words instead
    // of flagging a false mistake on the first word.
    if (!_hasStarted) {
      final localObs = obs.substring(_localWindowStartObs);
      if (localObs.length < 5) return;
      final probe =
          localObs.length > 20 ? localObs.substring(localObs.length - 20) : localObs;
      final openEnd = math.min(surahEnd, surahStart + 45);
      final fit = alignSubstring(
        index.phonemes,
        surahStart,
        openEnd,
        probe,
        strictStart: true,
      );
      if (fit != null && fit.per <= 0.40 && probe.length >= 5) {
        _hasStarted = true;
        _lastError = null;
        _updateWordProgress(
          fit.end - 1,
          surahOnly: targetSurah,
          matchedStartOffset: fit.start,
          prevMatchedEndOffset: surahStart,
        );
        _lastMatchedRefEnd = fit.end;
        _lastMatchedObsLen = obs.length;
      } else if (localObs.length > 16) {
        _localWindowStartObs = obs.length - 10;
      }
      return;
    }

    final freshObs = obs.substring(_lastMatchedObsLen);
    if (freshObs.length < 3) return;

    final tailObs = freshObs.length > 32
        ? freshObs.substring(freshObs.length - 32)
        : freshObs;

    final currentWordIdx = _currentGlobalWordIdx;
    final currentWord =
        (currentWordIdx != null && currentWordIdx < index.words.length)
            ? index.words[currentWordIdx]
            : null;

    final searchStart = math.max(surahStart, _lastMatchedRefEnd - 4);
    final searchEnd =
        math.min(surahEnd, _lastMatchedRefEnd + tailObs.length + 32);

    final fit = alignSubstring(index.phonemes, searchStart, searchEnd, tailObs);
    if (fit != null && fit.per <= 0.42) {
      _lastError = null;
      _updateWordProgress(
        fit.end - 1,
        surahOnly: targetSurah,
        matchedStartOffset: fit.start,
        prevMatchedEndOffset: _lastMatchedRefEnd,
      );
      _lastMatchedRefEnd = fit.end;
      _lastMatchedObsLen = obs.length;
    } else {
      final expLen = currentWord != null
          ? (currentWord.end - currentWord.start)
          : 6;
      if (freshObs.length >= math.max(5, expLen)) {
        // Check for skipped words / jump ahead
        final aheadEnd = math.min(surahEnd, _lastMatchedRefEnd + 90);
        final recovery =
            alignSubstring(index.phonemes, searchStart, aheadEnd, tailObs);
        if (recovery != null &&
            recovery.per <= 0.42 &&
            recovery.start > _lastMatchedRefEnd + 3) {
          _updateWordProgress(
            recovery.end - 1,
            surahOnly: targetSurah,
            matchedStartOffset: recovery.start,
            prevMatchedEndOffset: _lastMatchedRefEnd,
          );
          _lastMatchedRefEnd = recovery.end;
          _lastMatchedObsLen = obs.length;
        } else {
          // Flag slip or mistake on the current word immediately
          if (currentWord != null && currentWord.ref.surah == targetSurah) {
            _wordStatuses[currentWord.ref.key] = WordStatus.mistake;
            _lastError = 'هفوة أو خطأ عند: ${currentWord.text}';
          }
          _lastMatchedObsLen = obs.length;
        }
      }
    }
  }

  void _updateWordProgress(
    int phonemeEndOffset, {
    int? surahOnly,
    int? matchedStartOffset,
    int? prevMatchedEndOffset,
    bool allowMistakes = true,
  }) {
    final clamped = phonemeEndOffset.clamp(0, index.phonemes.length - 1);
    final wordIdx = index.wordAt(clamped);
    final w = index.words[wordIdx];
    if (surahOnly != null && w.ref.surah != surahOnly) return;

    final prevIdx = _currentGlobalWordIdx;

    if (prevIdx != null && prevIdx < wordIdx) {
      for (int k = prevIdx; k < wordIdx; k++) {
        final wAtK = index.words[k];
        if (surahOnly != null && wAtK.ref.surah != surahOnly) continue;

        // A word was skipped if the current speech match started strictly after it:
        final wordWasSkipped = allowMistakes &&
            matchedStartOffset != null &&
            matchedStartOffset >= wAtK.end - 2;

        if (wordWasSkipped) {
          if (_wordStatuses[wAtK.ref.key] != WordStatus.correct) {
            _wordStatuses[wAtK.ref.key] = WordStatus.mistake;
            _lastError = 'نسيان أو تخطي: ${wAtK.text}';
          }
        } else {
          // Multi-word phrase covered this word
          _wordStatuses[wAtK.ref.key] = WordStatus.correct;
        }
      }
    }

    final remainingChars = index.phonemes.substring(
      (phonemeEndOffset + 1).clamp(w.start, w.end),
      w.end,
    );
    final onlyShortVowelsLeft = remainingChars.isEmpty ||
        remainingChars.split('').every((ch) =>
            ch == 'َ' || ch == 'ُ' || ch == 'ِ' || ch == 'ْ');
    final wordCompleted =
        phonemeEndOffset >= w.end - 2 || onlyShortVowelsLeft;

    if (wordCompleted) {
      _wordStatuses[w.ref.key] = WordStatus.correct;
      if (wordIdx + 1 < index.words.length) {
        final nextW = index.words[wordIdx + 1];
        if (surahOnly == null || nextW.ref.surah == surahOnly) {
          _currentGlobalWordIdx = wordIdx + 1;
          if (_wordStatuses[nextW.ref.key] != WordStatus.mistake) {
            _wordStatuses[nextW.ref.key] = WordStatus.current;
          }
          return;
        }
      }
      _currentGlobalWordIdx = wordIdx;
    } else {
      _currentGlobalWordIdx = wordIdx;
      if (_wordStatuses[w.ref.key] != WordStatus.mistake) {
        _wordStatuses[w.ref.key] = WordStatus.current;
      }
    }
  }

  List<int> _voteCandidates(String obs) {
    final votes = <int, int>{};
    for (int i = 0; i + ReferenceIndex.gramSize <= obs.length; i += 2) {
      final gram = obs.substring(i, i + ReferenceIndex.gramSize);
      final hits = index.grams[gram];
      if (hits == null || hits.length > 80) continue;
      for (final pos in hits) {
        final bucket = ((pos - i) ~/ 16) * 16;
        votes[bucket] = (votes[bucket] ?? 0) + 1;
      }
    }

    final sorted = votes.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted.take(12).map((e) => math.max(0, e.key)).toList();
  }

  TrackingUpdate _snapshot(String obs) {
    final currentRef = (_currentGlobalWordIdx != null &&
            _currentGlobalWordIdx! < index.words.length)
        ? index.words[_currentGlobalWordIdx!].ref
        : null;
    final recent = obs.length > 40 ? obs.substring(obs.length - 40) : obs;
    return TrackingUpdate(
      locked: _locked,
      currentWord: currentRef,
      wordStatuses: Map.unmodifiable(_wordStatuses),
      recentPhonemes: recent,
      lastError: _lastError,
    );
  }
}
