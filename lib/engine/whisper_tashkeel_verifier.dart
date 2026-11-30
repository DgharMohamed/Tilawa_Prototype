import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;
import 'reference_index.dart';
import 'word_matcher.dart';

class TashkeelAuditResult {
  final String transcribedText;
  final List<WordRef> harakatMistakes;
  final List<String> mistakeLabels;

  const TashkeelAuditResult({
    required this.transcribedText,
    required this.harakatMistakes,
    required this.mistakeLabels,
  });
}

class _WorkerRequest {
  final Float32List samples;
  final SendPort replyPort;
  const _WorkerRequest(this.samples, this.replyPort);
}

/// On-device Ayah-level Tashkeel & Harakat verifier powered by
/// `tarteel-ai/whisper-base-ar-quran` running inside a dedicated background
/// [Isolate] so it never blocks the UI thread.
class WhisperTashkeelVerifier {
  final Isolate _isolate;
  final SendPort _sendPort;

  WhisperTashkeelVerifier._(this._isolate, this._sendPort);

  static Future<WhisperTashkeelVerifier> create({
    String encoderAsset = 'assets/sherpa_whisper/encoder.int8.onnx',
    String decoderAsset = 'assets/sherpa_whisper/decoder.int8.onnx',
    String tokensAsset = 'assets/sherpa_whisper/tokens.txt',
  }) async {
    final dir = Directory('${Directory.systemTemp.path}/sherpa_whisper_quran');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final encoderFile = await _copyAssetIfNeeded(
      encoderAsset,
      '${dir.path}/encoder.int8.onnx',
    );
    final decoderFile = await _copyAssetIfNeeded(
      decoderAsset,
      '${dir.path}/decoder.int8.onnx',
    );
    final tokensFile = await _copyAssetIfNeeded(
      tokensAsset,
      '${dir.path}/tokens.txt',
    );

    final readyPort = ReceivePort();
    final isolate = await Isolate.spawn(_workerMain, (
      readyPort.sendPort,
      encoderFile.path,
      decoderFile.path,
      tokensFile.path,
    ));

    final sendPort = await readyPort.first as SendPort;
    readyPort.close();
    return WhisperTashkeelVerifier._(isolate, sendPort);
  }

  static Future<void> _workerMain(
    (SendPort, String, String, String) init,
  ) async {
    final (readyPort, encoderPath, decoderPath, tokensPath) = init;
    sherpa.initBindings();

    final config = sherpa.OfflineRecognizerConfig(
      model: sherpa.OfflineModelConfig(
        whisper: sherpa.OfflineWhisperModelConfig(
          encoder: encoderPath,
          decoder: decoderPath,
          language: 'ar',
          task: 'transcribe',
        ),
        tokens: tokensPath,
        numThreads: 2,
      ),
    );
    final recognizer = sherpa.OfflineRecognizer(config);

    final inbox = ReceivePort();
    readyPort.send(inbox.sendPort);

    await for (final msg in inbox) {
      if (msg is _WorkerRequest) {
        String text = '';
        final stream = recognizer.createStream();
        try {
          stream.acceptWaveform(samples: msg.samples, sampleRate: 16000);
          recognizer.decode(stream);
          text = recognizer.getResult(stream).text.trim();
        } catch (_) {
          text = '';
        } finally {
          stream.free();
        }
        msg.replyPort.send(text);
      } else if (msg == null) {
        break;
      }
    }

    recognizer.free();
    inbox.close();
  }

  static Future<File> _copyAssetIfNeeded(
    String assetPath,
    String outPath,
  ) async {
    final file = File(outPath);
    final data = await rootBundle.load(assetPath);
    final bytes = data.buffer.asUint8List();
    if (await file.exists() && await file.length() == bytes.lengthInBytes) {
      return file;
    }
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Transcribes [samples] (16 kHz mono) asynchronously in the background
  /// isolate and checks each word in [ayah] for Harakat / Shadda mismatches.
  Future<TashkeelAuditResult> verifyAyah(
    Float32List samples,
    ReferenceAyah ayah,
  ) async {
    if (samples.length < 8000 || ayah.words.isEmpty) {
      return const TashkeelAuditResult(
        transcribedText: '',
        harakatMistakes: [],
        mistakeLabels: [],
      );
    }

    final replyPort = ReceivePort();
    _sendPort.send(_WorkerRequest(samples, replyPort.sendPort));
    final text = await replyPort.first as String;
    replyPort.close();

    if (text.isEmpty) {
      return const TashkeelAuditResult(
        transcribedText: '',
        harakatMistakes: [],
        mistakeLabels: [],
      );
    }

    final hasDiacritics = RegExp(r'[\u064B-\u0652]').hasMatch(text);
    if (!hasDiacritics) {
      return TashkeelAuditResult(
        transcribedText: text,
        harakatMistakes: const [],
        mistakeLabels: const [],
      );
    }

    final spokenRawWords =
        text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final spokenNormWords = spokenRawWords
        .map((w) => WordMatcher.normalizeArabic(w))
        .toList();

    final mistakes = <WordRef>[];
    final labels = <String>[];

    int searchFrom = 0;
    for (int wIdx = 0; wIdx < ayah.words.length; wIdx++) {
      final refRaw = ayah.words[wIdx];
      final refNorm = WordMatcher.normalizeArabic(refRaw);
      if (refNorm.isEmpty) continue;

      int? matchedSpokenIdx;
      for (int sIdx = searchFrom;
          sIdx < math.min(spokenNormWords.length, searchFrom + 4);
          sIdx++) {
        if (_consonantSim(refNorm, spokenNormWords[sIdx]) >= 0.75) {
          matchedSpokenIdx = sIdx;
          break;
        }
      }

      if (matchedSpokenIdx != null) {
        searchFrom = matchedSpokenIdx + 1;
        final spokenHar = _extractCoreHarakat(spokenRawWords[matchedSpokenIdx]);
        final refHar = _extractCoreHarakat(refRaw);

        final isLastWord = wIdx == ayah.words.length - 1;
        if (_harakatMismatch(refHar, spokenHar, allowWaqf: isLastWord)) {
          mistakes.add(WordRef(
            surah: ayah.surah,
            ayah: ayah.ayah,
            word: wIdx + 1,
          ));
          labels.add('$refRaw (${ayah.ayah})');
        }
      }
    }

    return TashkeelAuditResult(
      transcribedText: text,
      harakatMistakes: mistakes,
      mistakeLabels: labels,
    );
  }

  static String _extractCoreHarakat(String word) {
    final sb = StringBuffer();
    for (int i = 0; i < word.length; i++) {
      final c = word.codeUnitAt(i);
      if (c == 0x064B) {
        sb.writeCharCode(0x064E);
      } else if (c == 0x064C) {
        sb.writeCharCode(0x064F);
      } else if (c == 0x064D) {
        sb.writeCharCode(0x0650);
      } else if (c == 0x064E || c == 0x064F || c == 0x0650 || c == 0x0651) {
        sb.writeCharCode(c);
      }
    }
    return sb.toString();
  }

  static bool _harakatMismatch(
    String refHar,
    String spokenHar, {
    required bool allowWaqf,
  }) {
    if (spokenHar.isEmpty || refHar.isEmpty) return false;
    final r = allowWaqf && refHar.length > 1
        ? refHar.substring(0, refHar.length - 1)
        : refHar;
    final s = allowWaqf && spokenHar.length > 1
        ? spokenHar.substring(0, spokenHar.length - 1)
        : spokenHar;
    if (r.isEmpty || s.isEmpty) return false;

    final minLen = math.min(r.length, s.length);
    int diffs = 0;
    for (int i = 0; i < minLen; i++) {
      if (r[i] != s[i]) diffs++;
    }
    diffs += (r.length - s.length).abs();
    return diffs >= 2 || (minLen >= 2 && diffs == 1 && r.length == s.length);
  }

  static double _consonantSim(String a, String b) {
    if (a == b) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;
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
    return 1.0 - (prev[n] / math.max(m, n));
  }

  void dispose() {
    _sendPort.send(null);
    _isolate.kill(priority: Isolate.beforeNextEvent);
  }
}
