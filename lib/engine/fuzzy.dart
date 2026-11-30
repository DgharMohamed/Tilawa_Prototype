import 'dart:math' as math;

/// Integer cost units matching tilawa-core/src/engine/fuzzy.ts; one plain edit costs [unit].
const int unit = 10;
const int _lengthChange = 2;
const int _tajweedCost = 2;
const int _confusableCost = 5;
const int _shortVowelCost = 5;

const Set<String> _maddLetters = {'ا', 'ۦ', 'ۥ'};
const Set<String> _shortVowels = {'َ', 'ُ', 'ِ'};
const Set<String> _ghunnaRuns = {'ں', '۾'};
const Set<String> _ghunnaDoubled = {'ن', 'م'};
const Set<String> _held = {'ا', 'ۦ', 'ۥ', 'ں', '۾'};
// Letters commonly assimilated, nasalized, or elided by Tajweed rules
// (Idgham, Ikhfa, Iqlab, Lam Shamsiyyah, Waqf).
const Set<String> _tajweedElidable = {
  'ن',
  'ں',
  'م',
  '۾',
  'ل',
  'ت',
  'ة',
  'ه',
  'د',
  'ط',
  'ذ',
  'ظ',
  'ث',
  'ء',
  'ا',
  'و',
  'ي',
  'ى',
  'ْ',
};

const List<String> _tajweedPairs = [
  'نں', // Noon / Tanween -> Ikhfa / Ghunna
  'م۾', // Meem -> Ikhfa Shafawi / Idgham Shafawi
  'ن۾', // Iqlab (Noon -> Meem)
  'نم', // Iqlab / Idgham
  'ںم',
  'ں۾',
  'ني', // Idgham with Ya
  'نر', // Idgham with Ra
  'نل', // Idgham with Lam
  'نو', // Idgham with Waw
  'لر', // Idgham Mutaqaribayn (Qul Rabbi)
  'دت', // Idgham Mutajanisayn (Qad tabayyana)
  'طت',
  'تط',
  'ذظ',
  'ثذ',
  'بم', // Irkab ma'ana
  'ةه', // Ta Marbuta on Waqf
  'ةت', // Ta Marbuta on Wasl
  'ىا', // Alif Maqsura
  'وۥ', // Madd Waw
  'يۦ', // Madd Ya
];

final Set<String> _tajweedEquiv = {
  for (final pair in _tajweedPairs) ...[pair, '${pair[1]}${pair[0]}'],
};

const List<String> _confusablePairs = [
  'هح',
  'عء',
  'صس',
  'ضد',
  'طت',
  'قك',
  'ذز',
  'ثس',
];

final Set<String> _confusable = {
  for (final pair in _confusablePairs) ...[pair, '${pair[1]}${pair[0]}'],
};

int subCost(String ref, String obs) {
  if (ref == obs) return 0;
  if (_tajweedEquiv.contains('$ref$obs')) return _tajweedCost;
  if (_confusable.contains('$ref$obs')) return _confusableCost;
  if (_shortVowels.contains(ref) && _shortVowels.contains(obs)) {
    return _shortVowelCost;
  }
  return unit;
}

bool _isLengthening(String p, int run) {
  if (_maddLetters.contains(p) || _ghunnaRuns.contains(p)) return run >= 2;
  if (_ghunnaDoubled.contains(p)) return run >= 3;
  return false;
}

int _indelCost(String p, bool lengthening) {
  if (lengthening) return _lengthChange;
  if (_tajweedElidable.contains(p)) return _tajweedCost;
  if (_shortVowels.contains(p)) return _shortVowelCost;
  return unit;
}

int _runAt(String s, int k) {
  int a = k;
  int b = k;
  final ch = s[k];
  while (a > 0 && s[a - 1] == ch) {
    a--;
  }
  while (b + 1 < s.length && s[b + 1] == ch) {
    b++;
  }
  return b - a + 1;
}

int insertionCost(String ref, int at, String p, [int? end]) {
  final lim = end ?? ref.length;
  final before = at > 0 && ref[at - 1] == p ? _runAt(ref, at - 1) : 0;
  final after = at < lim && ref[at] == p ? _runAt(ref, at) : 0;
  return _indelCost(p, _isLengthening(p, math.max(before, after) + 1));
}

int deletionCost(String ref, int at) {
  return _indelCost(ref[at], _isLengthening(ref[at], _runAt(ref, at)));
}

/// Collapses held-sound runs (madd/ghunna) for compact comparison.
String collapseHeld(String phonemes) {
  final sb = StringBuffer();
  int i = 0;
  while (i < phonemes.length) {
    final ch = phonemes[i];
    int j = i + 1;
    while (j < phonemes.length && phonemes[j] == ch) {
      j++;
    }
    final run = j - i;
    final keep = _held.contains(ch)
        ? 1
        : (_ghunnaDoubled.contains(ch) && run >= 3 ? 2 : run);
    for (int k = 0; k < keep; k++) {
      sb.write(ch);
    }
    i = j;
  }
  return sb.toString();
}

class SpanAlignment {
  final int start; // inclusive global/slice index
  final int end; // exclusive global/slice index
  final int cost; // weighted cost in [unit]s
  final double per; // normalized cost per observed phoneme

  const SpanAlignment({
    required this.start,
    required this.end,
    required this.cost,
    required this.per,
  });
}

/// Semi-global alignment: aligns all of [obs] against the best substring of [ref]
/// within `[refStart, refEnd)`.
SpanAlignment? alignSubstring(
  String ref,
  int refStart,
  int refEnd,
  String obs, {
  bool strictStart = false,
}) {
  if (obs.isEmpty || refEnd <= refStart) return null;
  final n = refEnd - refStart;
  final m = obs.length;
  const inf = 1 << 29;

  var prev = List<int>.filled(n + 1, inf);
  var prevStart = List<int>.filled(n + 1, 0);
  var curr = List<int>.filled(n + 1, inf);
  var currStart = List<int>.filled(n + 1, 0);

  if (strictStart) {
    prev[0] = 0;
    prevStart[0] = 0;
  } else {
    for (int j = 0; j <= n; j++) {
      prev[j] = 0;
      prevStart[j] = j;
    }
  }

  for (int i = 1; i <= m; i++) {
    final o = obs[i - 1];
    curr[0] = prev[0] + insertionCost(ref, refStart, o, refEnd);
    currStart[0] = prevStart[0];

    for (int j = 1; j <= n; j++) {
      final rIdx = refStart + j - 1;
      final r = ref[rIdx];

      final sub = prev[j - 1] + subCost(r, o);
      final del = curr[j - 1] + deletionCost(ref, rIdx);
      final ins = prev[j] + insertionCost(ref, refStart + j, o, refEnd);

      if (sub <= del && sub <= ins) {
        curr[j] = sub;
        currStart[j] = prevStart[j - 1];
      } else if (del <= ins) {
        curr[j] = del;
        currStart[j] = currStart[j - 1];
      } else {
        curr[j] = ins;
        currStart[j] = prevStart[j];
      }
    }

    final tmp = prev;
    prev = curr;
    curr = tmp;
    final tmpS = prevStart;
    prevStart = currStart;
    currStart = tmpS;
  }

  int bestJ = 1;
  int bestCost = inf;
  for (int j = 1; j <= n; j++) {
    if (prev[j] < bestCost) {
      bestCost = prev[j];
      bestJ = j;
    }
  }

  if (bestCost >= inf) return null;
  final matchedStart = refStart + prevStart[bestJ];
  final matchedEnd = refStart + bestJ;
  return SpanAlignment(
    start: matchedStart,
    end: matchedEnd,
    cost: bestCost,
    per: bestCost / (unit * m),
  );
}
