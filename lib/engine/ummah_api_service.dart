import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';

class UmmahReciter {
  final int id;
  final int quranComId;
  final String? its3liSlug;
  final String name;
  final String nameArabic;
  final String style;

  const UmmahReciter({
    required this.id,
    required this.quranComId,
    this.its3liSlug,
    required this.name,
    required this.nameArabic,
    required this.style,
  });
}

class FullSurahVerseTiming {
  final int ayah;
  final int startMs;
  final int endMs;
  final List<WordSegment> segments;

  const FullSurahVerseTiming({
    required this.ayah,
    required this.startMs,
    required this.endMs,
    required this.segments,
  });
}

class FullSurahTimedAudio {
  final String audioUrl;
  final List<FullSurahVerseTiming> verses;

  const FullSurahTimedAudio({
    required this.audioUrl,
    required this.verses,
  });
}

class WordSegment {
  final int wordNumber; // 1-based word index in the ayah
  final int startMs;
  final int endMs;

  const WordSegment({
    required this.wordNumber,
    required this.startMs,
    required this.endMs,
  });
}

class TimedAyahAudio {
  final int ayah;
  final String audioUrl;
  final List<WordSegment> segments;

  const TimedAyahAudio({
    required this.ayah,
    required this.audioUrl,
    required this.segments,
  });
}

class UmmahApiService {
  static const _quranComBase = 'https://api.quran.com/api/v4';
  static const _decoderChannel = MethodChannel('tilawa/audio_decoder');

  /// Reciters with verified per-word timestamps (segments) + audio URLs.
  static const List<UmmahReciter> defaultReciters = [
    UmmahReciter(
      id: 1,
      quranComId: 7,
      name: 'Mishary Rashid Alafasy',
      nameArabic: 'مشاري راشد العفاسي',
      style: 'Murattal',
    ),
    UmmahReciter(
      id: 16,
      quranComId: 0,
      its3liSlug: 'muhammad-al-luhaidan',
      name: 'Muhammad Al-Luhaidan (MP3Quran)',
      nameArabic: 'محمد اللحيدان (MP3Quran)',
      style: 'Murattal',
    ),
    UmmahReciter(
      id: 3,
      quranComId: 2,
      name: 'Abdul Basit Abdul Samad',
      nameArabic: 'عبدالباسط عبدالصمد',
      style: 'Murattal',
    ),
    UmmahReciter(
      id: 14,
      quranComId: 6,
      name: 'Mahmoud Khalil Al-Husary',
      nameArabic: 'محمود خليل الحصري',
      style: 'Murattal',
    ),
    UmmahReciter(
      id: 15,
      quranComId: 9,
      name: 'Mohamed Siddiq Al-Minshawi',
      nameArabic: 'محمد صديق المنشاوي',
      style: 'Murattal',
    ),
    UmmahReciter(
      id: 2,
      quranComId: 3,
      name: 'Abdul Rahman Al-Sudais',
      nameArabic: 'عبدالرحمن السديس',
      style: 'Murattal',
    ),
    UmmahReciter(
      id: 8,
      quranComId: 4,
      name: 'Abu Bakr Al Shatri',
      nameArabic: 'أبوبكر الشاطري',
      style: 'Murattal',
    ),
    UmmahReciter(
      id: 7,
      quranComId: 5,
      name: 'Hani Ar-Rifai',
      nameArabic: 'هاني الرفاعي',
      style: 'Murattal',
    ),
    UmmahReciter(
      id: 10,
      quranComId: 10,
      name: 'Saud Al-Shuraim',
      nameArabic: 'سعود الشريم',
      style: 'Murattal',
    ),
  ];

  /// Fetches full-surah audio URL + word-by-word timings from
  /// `its3li/quran-word-timings` (MP3Quran.net recordings, CC0 public domain).
  static Future<FullSurahTimedAudio> fetchIts3liSurahAudio({
    required int surah,
    required String slug,
  }) async {
    final padded = surah.toString().padLeft(3, '0');
    final url =
        'https://raw.githubusercontent.com/its3li/quran-word-timings/main/data/$slug/quran-com/$padded.json';
    final json = await _getJson(url);
    final audioUrl = json['audio_url'] as String? ?? '';
    final rawVerses = (json['verse_timings'] as List<dynamic>?) ?? const [];

    final verses = <FullSurahVerseTiming>[];
    for (final v in rawVerses) {
      final map = v as Map<String, dynamic>;
      final key = map['verse_key'] as String? ?? '';
      final parts = key.split(':');
      final ayah = parts.length == 2 ? int.tryParse(parts[1]) : null;
      if (ayah == null) continue;

      final fromMs = (map['timestamp_from'] as num?)?.toInt() ?? 0;
      final toMs = (map['timestamp_to'] as num?)?.toInt() ?? 0;
      final rawSegs = (map['segments'] as List<dynamic>?) ?? const [];
      final segments = <WordSegment>[];
      for (final seg in rawSegs) {
        if (seg is List && seg.length >= 3) {
          final wordNum = (seg[0] as num).toInt();
          final startMs = (seg[1] as num).toInt();
          final endMs = (seg[2] as num).toInt();
          if (wordNum >= 1 && endMs > startMs) {
            segments.add(WordSegment(
              wordNumber: wordNum,
              startMs: startMs,
              endMs: endMs,
            ));
          }
        }
      }
      verses.add(FullSurahVerseTiming(
        ayah: ayah,
        startMs: fromMs,
        endMs: toMs,
        segments: segments,
      ));
    }
    return FullSurahTimedAudio(audioUrl: audioUrl, verses: verses);
  }

  /// Fetches full-surah audio URL (BunnyCDN via `download.quranicaudio.com`)
  /// + exact word-by-word millisecond `segments` from Quran.com v4
  /// `/chapter_recitations/{id}/{surah}?segments=true`.
  static Future<FullSurahTimedAudio> fetchQuranComChapterAudio({
    required int surah,
    required int reciterId,
  }) async {
    final reciter = defaultReciters.firstWhere(
      (r) => r.id == reciterId,
      orElse: () => defaultReciters.first,
    );
    final url =
        '$_quranComBase/chapter_recitations/${reciter.quranComId}/$surah?segments=true';
    final json = await _getJson(url);
    final audioFile = json['audio_file'] as Map<String, dynamic>? ?? const {};
    final audioUrl = audioFile['audio_url'] as String? ?? '';
    final rawVerses = (audioFile['timestamps'] as List<dynamic>?) ?? const [];

    final verses = <FullSurahVerseTiming>[];
    for (final v in rawVerses) {
      final map = v as Map<String, dynamic>;
      final key = map['verse_key'] as String? ?? '';
      final parts = key.split(':');
      final ayah = parts.length == 2 ? int.tryParse(parts[1]) : null;
      if (ayah == null) continue;

      final fromMs = (map['timestamp_from'] as num?)?.toInt() ?? 0;
      final toMs = (map['timestamp_to'] as num?)?.toInt() ?? 0;
      final rawSegs = (map['segments'] as List<dynamic>?) ?? const [];
      final segments = <WordSegment>[];
      for (final seg in rawSegs) {
        if (seg is List && seg.length >= 3) {
          final wordNum = (seg[0] as num).toInt();
          final startMs = (seg[1] as num).toInt();
          final endMs = (seg[2] as num).toInt();
          if (wordNum >= 1 && endMs > startMs) {
            segments.add(WordSegment(
              wordNumber: wordNum,
              startMs: startMs,
              endMs: endMs,
            ));
          }
        }
      }
      verses.add(FullSurahVerseTiming(
        ayah: ayah,
        startMs: fromMs,
        endMs: toMs,
        segments: segments,
      ));
    }
    return FullSurahTimedAudio(audioUrl: audioUrl, verses: verses);
  }

  static Future<File> downloadToTempFile(String url, String fileName) async {
    final file = File('${Directory.systemTemp.path}/$fileName');
    if (await file.exists() && await file.length() > 1024) {
      return file;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(url));
      }
      final sink = file.openWrite();
      await res.pipe(sink);
      return file;
    } finally {
      client.close(force: true);
    }
  }

  /// Decodes any Android-supported audio file (MP3/AAC/WAV) to 16 kHz mono float samples.
  static Future<Float32List> decodeFileTo16kMono(String path) async {
    final bytes = await _decoderChannel.invokeMethod<Uint8List>(
      'decodeTo16kMono',
      {'path': path},
    );
    if (bytes == null || bytes.isEmpty) {
      throw StateError('Empty decoded PCM from $path');
    }
    final bd = ByteData.sublistView(bytes);
    final count = bytes.lengthInBytes ~/ 2;
    final out = Float32List(count);
    for (int i = 0; i < count; i++) {
      out[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }

  static Future<Map<String, dynamic>> _getJson(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(url));
      }
      return jsonDecode(body) as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }
}
