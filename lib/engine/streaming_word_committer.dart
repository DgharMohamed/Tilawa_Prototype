import 'word_matcher.dart';

/// Event emitted when a streaming partial hypothesis stabilizes or when a
/// final transcript (e.g. from Whisper) corrects previously committed words.
class CommitDecision {
  const CommitDecision({
    required this.newlyCommittedWords,
    required this.rollbackCount,
    required this.correctedWords,
    required this.committedPrefix,
    required this.unstableTail,
    required this.isFinal,
  });

  /// Words newly promoted from unstable partial to stable committed prefix.
  final List<String> newlyCommittedWords;

  /// Number of previously committed words in the current utterance that must
  /// be rolled back because the final transcript diverged.
  final int rollbackCount;

  /// Replacement words to apply after rolling back [rollbackCount] words.
  final List<String> correctedWords;

  /// Full normalized committed prefix for the current utterance so far.
  final List<String> committedPrefix;

  /// Remaining unverified tail words still flickering in partial output.
  final List<String> unstableTail;

  /// Whether this decision came from a finalization pass.
  final bool isFinal;

  bool get hasRollback => rollbackCount > 0;
  bool get hasNewCommits => newlyCommittedWords.isNotEmpty;
}

/// Stabilizes streaming ASR partial hypotheses before forwarding words to
/// [WordMatcher].
///
/// Prevents premature advancement on unstable trailing tokens, suppresses
/// duplicate emissions across consecutive partial frames, and supports
/// rollback/correction when a slower high-accuracy final pass (such as
/// Silero VAD + Whisper) disagrees with a preliminary committed prefix.
class StreamingWordCommitter {
  StreamingWordCommitter({
    this.requiredAgreementFrames = 2,
    this.holdBackTailWords = 1,
    this.strictNormalization = false,
  })  : assert(requiredAgreementFrames >= 1),
        assert(holdBackTailWords >= 0);

  /// Number of consecutive partial hypotheses that must agree on a prefix
  /// word before it is committed.
  final int requiredAgreementFrames;

  /// Number of trailing words in an active partial hypothesis to keep
  /// uncommitted while speech is still ongoing.
  final int holdBackTailWords;

  /// Whether to preserve Hamza/Alef distinctions during normalization.
  final bool strictNormalization;

  final List<String> _committedPrefix = <String>[];
  List<String> _previousPartialTokens = <String>[];
  final List<int> _tokenAgreementCounts = <int>[];

  int _partialCount = 0;
  int _committedCount = 0;
  int _duplicateSuppressedCount = 0;
  int _rollbackCount = 0;
  int _falseAdvancementPreventedCount = 0;

  List<String> get committedPrefix => List.unmodifiable(_committedPrefix);
  int get partialCount => _partialCount;
  int get committedCount => _committedCount;
  int get duplicateSuppressedCount => _duplicateSuppressedCount;
  int get rollbackCount => _rollbackCount;
  int get falseAdvancementPreventedCount => _falseAdvancementPreventedCount;

  /// Processes an interim partial hypothesis from a streaming ASR engine.
  CommitDecision onPartial(String rawPartial) {
    _partialCount++;
    final tokens = _tokenize(rawPartial);
    if (tokens.isEmpty) {
      return CommitDecision(
        newlyCommittedWords: const <String>[],
        rollbackCount: 0,
        correctedWords: const <String>[],
        committedPrefix: List.unmodifiable(_committedPrefix),
        unstableTail: const <String>[],
        isFinal: false,
      );
    }

    // Update per-position agreement counts with the previous partial frame.
    while (_tokenAgreementCounts.length < tokens.length) {
      _tokenAgreementCounts.add(0);
    }
    if (_tokenAgreementCounts.length > tokens.length) {
      _tokenAgreementCounts.removeRange(
        tokens.length,
        _tokenAgreementCounts.length,
      );
    }

    for (var i = 0; i < tokens.length; i++) {
      if (i < _previousPartialTokens.length &&
          _previousPartialTokens[i] == tokens[i]) {
        _tokenAgreementCounts[i] = _tokenAgreementCounts[i] + 1;
      } else {
        _tokenAgreementCounts[i] = 1;
        if (i >= _committedPrefix.length &&
            i < _previousPartialTokens.length) {
          _falseAdvancementPreventedCount++;
        }
      }
    }
    _previousPartialTokens = List<String>.from(tokens);

    // Determine longest stable prefix excluding the held-back tail.
    final maxCommittableLength =
        (tokens.length - holdBackTailWords).clamp(0, tokens.length);

    var stableEnd = _committedPrefix.length;
    if (stableEnd > maxCommittableLength) {
      stableEnd = maxCommittableLength;
    }

    // Only advance past already committed words if they match and meet the
    // required agreement frame threshold.
    final newlyCommitted = <String>[];
    for (var i = _committedPrefix.length; i < maxCommittableLength; i++) {
      if (_tokenAgreementCounts[i] >= requiredAgreementFrames) {
        _committedPrefix.add(tokens[i]);
        newlyCommitted.add(tokens[i]);
        _committedCount++;
      } else {
        break;
      }
    }

    // Track duplicate partials where no new words were committed even though
    // tokens overlapped with the committed prefix.
    if (newlyCommitted.isEmpty &&
        _committedPrefix.isNotEmpty &&
        tokens.length >= _committedPrefix.length) {
      var prefixMatches = true;
      for (var i = 0; i < _committedPrefix.length; i++) {
        if (tokens[i] != _committedPrefix[i]) {
          prefixMatches = false;
          break;
        }
      }
      if (prefixMatches) {
        _duplicateSuppressedCount++;
      }
    }

    final unstableTail = tokens.length > _committedPrefix.length
        ? List<String>.unmodifiable(tokens.sublist(_committedPrefix.length))
        : const <String>[];

    return CommitDecision(
      newlyCommittedWords: List.unmodifiable(newlyCommitted),
      rollbackCount: 0,
      correctedWords: const <String>[],
      committedPrefix: List.unmodifiable(_committedPrefix),
      unstableTail: unstableTail,
      isFinal: false,
    );
  }

  /// Reconciles the committed prefix against a final authoritative transcript
  /// (for example from Silero VAD + Whisper or a streaming endpoint).
  ///
  /// If the final transcript diverges from [_committedPrefix], computes the
  /// exact [CommitDecision.rollbackCount] and [CommitDecision.correctedWords]
  /// from the first diverging word, then resets internal utterance buffers.
  CommitDecision onFinal(String rawFinal) {
    final finalTokens = _tokenize(rawFinal);

    var commonPrefix = 0;
    final minLen = _committedPrefix.length < finalTokens.length
        ? _committedPrefix.length
        : finalTokens.length;
    while (commonPrefix < minLen &&
        _committedPrefix[commonPrefix] == finalTokens[commonPrefix]) {
      commonPrefix++;
    }

    final rollback = _committedPrefix.length - commonPrefix;
    final corrected = finalTokens.sublist(commonPrefix);
    final newlyCommitted =
        rollback == 0 ? corrected : const <String>[];

    if (rollback > 0) {
      _rollbackCount += rollback;
    }
    _committedCount += corrected.length;

    final finalPrefixSnapshot = List<String>.unmodifiable(finalTokens);

    // Reset utterance state for the next speech segment.
    resetUtterance();

    return CommitDecision(
      newlyCommittedWords: List.unmodifiable(newlyCommitted),
      rollbackCount: rollback,
      correctedWords: List.unmodifiable(corrected),
      committedPrefix: finalPrefixSnapshot,
      unstableTail: const <String>[],
      isFinal: true,
    );
  }

  /// Clears per-utterance partial tracking state.
  void resetUtterance() {
    _committedPrefix.clear();
    _previousPartialTokens = <String>[];
    _tokenAgreementCounts.clear();
  }

  List<String> _tokenize(String rawText) {
    final normalized =
        WordMatcher.normalizeArabic(rawText, strict: strictNormalization);
    if (normalized.isEmpty) return const <String>[];
    return normalized
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList(growable: false);
  }
}
