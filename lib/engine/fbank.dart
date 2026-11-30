import 'dart:math' as math;
import 'dart:typed_data';

/// Streaming 80-dim log-mel fbank at 16 kHz, matching tilawa-core/src/runtime/fbank.ts:
/// 25 ms povey window, 10 ms shift, snip_edges, per-frame DC removal, pre-emphasis 0.97.
class Fbank {
  static const int sampleRate = 16000;
  static const int _win = 400;
  static const int _hop = 160;
  static const int _nfft = 512;
  static const int mels = 80;
  static const double _eps = 1.1920928955078125e-7;

  static double _mel(double hz) => 1127.0 * math.log(1.0 + hz / 700.0);

  static final Float64List _povey = Float64List.fromList(
    List.generate(
      _win,
      (i) => math.pow(0.5 - 0.5 * math.cos((2 * math.pi * i) / (_win - 1)), 0.85).toDouble(),
    ),
  );

  static final List<_MelFilter> _melBank = _makeMelBank(sampleRate / 2 - 400);

  static List<_MelFilter> _makeMelBank(double highFrequency) {
    final lo = _mel(20);
    final hi = _mel(highFrequency);
    final step = (hi - lo) / (mels + 1);
    return List.generate(mels, (m) {
      final l = lo + m * step;
      final c = lo + (m + 1) * step;
      final r = lo + (m + 2) * step;
      final bins = <int>[];
      final weights = <double>[];
      for (int k = 0; k < _nfft ~/ 2; k++) {
        final f = _mel((k * sampleRate) / _nfft);
        final v = math.min((f - l) / (c - l), (r - f) / (r - c));
        if (v > 0) {
          bins.add(k);
          weights.add(v);
        }
      }
      return _MelFilter(
        bins.isEmpty ? 0 : bins.first,
        Float64List.fromList(weights),
      );
    });
  }

  static final Float64List _cos = Float64List.fromList(
    List.generate(_nfft ~/ 2, (k) => math.cos((-2 * math.pi * k) / _nfft)),
  );
  static final Float64List _sin = Float64List.fromList(
    List.generate(_nfft ~/ 2, (k) => math.sin((-2 * math.pi * k) / _nfft)),
  );
  static final Uint16List _reversed = Uint16List.fromList(
    List.generate(_nfft, (i) {
      int r = 0;
      int x = i;
      for (int b = 1; b < _nfft; b <<= 1, x >>= 1) {
        r = (r << 1) | (x & 1);
      }
      return r;
    }),
  );

  static void _fft(Float64List re, Float64List im) {
    for (int i = 0; i < _nfft; i++) {
      final j = _reversed[i];
      if (i < j) {
        final tr = re[i];
        re[i] = re[j];
        re[j] = tr;
        final ti = im[i];
        im[i] = im[j];
        im[j] = ti;
      }
    }
    for (int len = 2; len <= _nfft; len <<= 1) {
      final half = len >> 1;
      final stride = _nfft ~/ len;
      for (int i = 0; i < _nfft; i += len) {
        for (int k = 0; k < half; k++) {
          final wr = _cos[k * stride];
          final wi = _sin[k * stride];
          final a = i + k;
          final b = a + half;
          final xr = re[b] * wr - im[b] * wi;
          final xi = re[b] * wi + im[b] * wr;
          re[b] = re[a] - xr;
          im[b] = im[a] - xi;
          re[a] += xr;
          im[a] += xi;
        }
      }
    }
  }

  Float32List _pending = Float32List(0);
  final Float64List _re = Float64List(_nfft);
  final Float64List _im = Float64List(_nfft);

  /// Resets the internal pending audio buffer.
  void reset() {
    _pending = Float32List(0);
  }

  /// Accepts 16 kHz float samples in [-1, 1]; returns every newly complete 80-dim frame.
  List<Float32List> push(Float32List samples) {
    final buf = Float32List(_pending.length + samples.length);
    buf.setAll(0, _pending);
    buf.setAll(_pending.length, samples);

    final out = <Float32List>[];
    int off = 0;
    while (off + _win <= buf.length) {
      _re.fillRange(0, _nfft, 0.0);
      _im.fillRange(0, _nfft, 0.0);

      double mean = 0;
      for (int i = 0; i < _win; i++) {
        mean += buf[off + i];
      }
      mean /= _win;

      for (int i = _win - 1; i >= 0; i--) {
        final x = buf[off + i] - mean;
        final prev = i > 0 ? buf[off + i - 1] - mean : x;
        _re[i] = (x - 0.97 * prev) * _povey[i];
      }

      _fft(_re, _im);

      final frame = Float32List(mels);
      for (int m = 0; m < mels; m++) {
        final filter = _melBank[m];
        final start = filter.start;
        final weights = filter.weights;
        double e = 0;
        for (int j = 0; j < weights.length; j++) {
          final k = start + j;
          e += weights[j] * (_re[k] * _re[k] + _im[k] * _im[k]);
        }
        frame[m] = math.log(math.max(e, _eps));
      }
      out.add(frame);
      off += _hop;
    }

    _pending = Float32List.fromList(buf.sublist(off));
    return out;
  }
}

class _MelFilter {
  final int start;
  final Float64List weights;
  const _MelFilter(this.start, this.weights);
}
