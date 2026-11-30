import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'asr_evaluator.dart';
import 'reference_index.dart';

/// Optional word-level manual annotation for real-world error analysis.
class WordAnnotation {
  const WordAnnotation({
    required this.wordIndex,
    required this.wordText,
    required this.category,
    this.note,
  });

  final int wordIndex;
  final String wordText;

  /// One of: `clean`, `pause`, `repetition`, `self_correction`,
  /// `mispronunciation`, `skipped`.
  final String category;
  final String? note;

  Map<String, dynamic> toJson() => {
        'wordIndex': wordIndex,
        'wordText': wordText,
        'category': category,
        if (note != null && note!.isNotEmpty) 'note': note,
      };

  factory WordAnnotation.fromJson(Map<String, dynamic> json) {
    return WordAnnotation(
      wordIndex: json['wordIndex'] as int? ?? 0,
      wordText: (json['wordText'] ?? '').toString(),
      category: (json['category'] ?? 'clean').toString(),
      note: json['note']?.toString(),
    );
  }
}

/// Metadata for a single authorized local human recitation recording.
///
/// Kept strictly local by default; no network upload is ever performed.
class LocalRecordingEntry {
  const LocalRecordingEntry({
    required this.recordingId,
    required this.surah,
    required this.startAyah,
    required this.endAyah,
    required this.audioFilePath,
    required this.sampleRate,
    required this.durationSec,
    required this.referenceTranscript,
    this.deviceInfo = '',
    this.reciterProfile = 'ordinary_user',
    this.notes,
    this.wordAnnotations = const <WordAnnotation>[],
    this.createdAtIso = '',
  });

  final String recordingId;
  final int surah;
  final int startAyah;
  final int endAyah;
  final String audioFilePath;
  final int sampleRate;
  final double durationSec;
  final String referenceTranscript;
  final String deviceInfo;
  final String reciterProfile;
  final String? notes;
  final List<WordAnnotation> wordAnnotations;
  final String createdAtIso;

  LocalRecordingEntry copyWith({
    String? referenceTranscript,
    String? notes,
    List<WordAnnotation>? wordAnnotations,
    String? deviceInfo,
    String? reciterProfile,
  }) {
    return LocalRecordingEntry(
      recordingId: recordingId,
      surah: surah,
      startAyah: startAyah,
      endAyah: endAyah,
      audioFilePath: audioFilePath,
      sampleRate: sampleRate,
      durationSec: durationSec,
      referenceTranscript: referenceTranscript ?? this.referenceTranscript,
      deviceInfo: deviceInfo ?? this.deviceInfo,
      reciterProfile: reciterProfile ?? this.reciterProfile,
      notes: notes ?? this.notes,
      wordAnnotations: wordAnnotations ?? this.wordAnnotations,
      createdAtIso: createdAtIso,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': recordingId,
        'surah': surah,
        'startAyah': startAyah,
        'endAyah': endAyah,
        'audio_path': audioFilePath,
        'sampleRate': sampleRate,
        'duration': durationSec,
        'text': referenceTranscript,
        'deviceInfo': deviceInfo,
        'split': reciterProfile,
        if (notes != null && notes!.isNotEmpty) 'notes': notes,
        if (wordAnnotations.isNotEmpty)
          'wordAnnotations': wordAnnotations.map((a) => a.toJson()).toList(),
        if (createdAtIso.isNotEmpty) 'createdAtIso': createdAtIso,
      };

  factory LocalRecordingEntry.fromJson(Map<String, dynamic> json) {
    final rawAnnotations = json['wordAnnotations'] as List<dynamic>? ?? const [];
    return LocalRecordingEntry(
      recordingId: (json['id'] ?? '').toString(),
      surah: json['surah'] as int? ?? 1,
      startAyah: json['startAyah'] as int? ?? 1,
      endAyah: json['endAyah'] as int? ?? 1,
      audioFilePath: (json['audio_path'] ?? '').toString(),
      sampleRate: json['sampleRate'] as int? ?? 16000,
      durationSec: (json['duration'] as num?)?.toDouble() ?? 0.0,
      referenceTranscript: (json['text'] ?? '').toString(),
      deviceInfo: (json['deviceInfo'] ?? '').toString(),
      reciterProfile: (json['split'] ?? 'ordinary_user').toString(),
      notes: json['notes']?.toString(),
      wordAnnotations: rawAnnotations
          .whereType<Map<String, dynamic>>()
          .map(WordAnnotation.fromJson)
          .toList(growable: false),
      createdAtIso: (json['createdAtIso'] ?? '').toString(),
    );
  }

  AsrBenchmarkSample toBenchmarkSample({String? rootDir}) {
    final resolvedPath = (rootDir != null && !File(audioFilePath).isAbsolute)
        ? '$rootDir${Platform.pathSeparator}$audioFilePath'
        : audioFilePath;
    return AsrBenchmarkSample(
      id: recordingId,
      audioPath: resolvedPath,
      referenceText: referenceTranscript,
      split: reciterProfile,
      reciter: deviceInfo,
      surah: surah,
      ayah: startAyah,
      durationSec: durationSec,
    );
  }
}

/// Developer-oriented local dataset manager for authorized user recordings.
///
/// Stores WAV files and a `recordings.jsonl` manifest inside [rootDir].
/// Never uploads or transmits recordings off-device.
class RecordingDatasetManager {
  RecordingDatasetManager({required this.rootDir});

  final String rootDir;

  String get manifestPath => '$rootDir${Platform.pathSeparator}recordings.jsonl';

  Future<void> ensureInitialized() async {
    final dir = Directory(rootDir);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final manifest = File(manifestPath);
    if (!await manifest.exists()) {
      await manifest.create(recursive: true);
    }
  }

  /// Writes mono PCM16 audio to a local WAV file and registers its metadata.
  Future<LocalRecordingEntry> savePcm16Recording({
    required String recordingId,
    required int surah,
    required int startAyah,
    required int endAyah,
    required Uint8List pcm16Bytes,
    required String referenceTranscript,
    int sampleRate = 16000,
    String deviceInfo = '',
    String reciterProfile = 'ordinary_user',
    String? notes,
    List<WordAnnotation> wordAnnotations = const <WordAnnotation>[],
  }) async {
    await ensureInitialized();

    final fileName = '$recordingId.wav';
    final wavPath = '$rootDir${Platform.pathSeparator}$fileName';
    final wavBytes = encodePcm16ToWav(pcm16Bytes, sampleRate: sampleRate);
    await File(wavPath).writeAsBytes(wavBytes, flush: true);

    final numSamples = pcm16Bytes.lengthInBytes ~/ 2;
    final durationSec = sampleRate > 0 ? numSamples / sampleRate : 0.0;

    final entry = LocalRecordingEntry(
      recordingId: recordingId,
      surah: surah,
      startAyah: startAyah,
      endAyah: endAyah,
      audioFilePath: fileName,
      sampleRate: sampleRate,
      durationSec: durationSec,
      referenceTranscript: referenceTranscript,
      deviceInfo: deviceInfo,
      reciterProfile: reciterProfile,
      notes: notes,
      wordAnnotations: wordAnnotations,
      createdAtIso: DateTime.now().toUtc().toIso8601String(),
    );

    final entries = await loadAll();
    final updated = <LocalRecordingEntry>[
      ...entries.where((e) => e.recordingId != recordingId),
      entry,
    ];
    await _writeManifest(updated);
    return entry;
  }

  /// Updates manual transcript or word-level annotations for an existing entry.
  Future<LocalRecordingEntry?> updateAnnotations({
    required String recordingId,
    String? referenceTranscript,
    String? notes,
    List<WordAnnotation>? wordAnnotations,
  }) async {
    final entries = await loadAll();
    LocalRecordingEntry? target;
    final updated = <LocalRecordingEntry>[];

    for (final e in entries) {
      if (e.recordingId == recordingId) {
        target = e.copyWith(
          referenceTranscript: referenceTranscript,
          notes: notes,
          wordAnnotations: wordAnnotations,
        );
        updated.add(target);
      } else {
        updated.add(e);
      }
    }

    if (target != null) {
      await _writeManifest(updated);
    }
    return target;
  }

  Future<List<LocalRecordingEntry>> loadAll() async {
    final file = File(manifestPath);
    if (!await file.exists()) return const <LocalRecordingEntry>[];
    final lines = await file.readAsLines();
    final result = <LocalRecordingEntry>[];
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final map = jsonDecode(trimmed) as Map<String, dynamic>;
      result.add(LocalRecordingEntry.fromJson(map));
    }
    return result;
  }

  Future<List<AsrBenchmarkSample>> loadAsBenchmarkSamples() async {
    final entries = await loadAll();
    return entries
        .map((e) => e.toBenchmarkSample(rootDir: rootDir))
        .toList(growable: false);
  }

  Future<void> _writeManifest(List<LocalRecordingEntry> entries) async {
    final content = entries.map((e) => jsonEncode(e.toJson())).join('\n');
    await File(manifestPath).writeAsString(
      content.isEmpty ? '' : '$content\n',
      flush: true,
    );
  }

  /// Encodes raw 16-bit mono PCM bytes into a standard RIFF/WAVE container.
  static Uint8List encodePcm16ToWav(
    Uint8List pcm16Bytes, {
    int sampleRate = 16000,
    int channels = 1,
  }) {
    final dataSize = pcm16Bytes.lengthInBytes;
    final header = ByteData(44);
    void writeAscii(int offset, String text) {
      for (var i = 0; i < text.length; i++) {
        header.setUint8(offset + i, text.codeUnitAt(i));
      }
    }

    final byteRate = sampleRate * channels * 2;
    final blockAlign = channels * 2;

    writeAscii(0, 'RIFF');
    header.setUint32(4, 36 + dataSize, Endian.little);
    writeAscii(8, 'WAVE');
    writeAscii(12, 'fmt ');
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little); // PCM
    header.setUint16(22, channels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, blockAlign, Endian.little);
    header.setUint16(34, 16, Endian.little);
    writeAscii(36, 'data');
    header.setUint32(40, dataSize, Endian.little);

    final out = Uint8List(44 + dataSize);
    out.setRange(0, 44, header.buffer.asUint8List());
    out.setRange(44, 44 + dataSize, pcm16Bytes);
    return out;
  }
}

/// Type of integrity failure detected in a local recording dataset.
enum DatasetIssueType {
  duplicateRecordingId,
  missingAudioFile,
  invalidWavHeader,
  incorrectSampleRate,
  emptyTranscript,
  invalidQuranReference,
}

/// Single integrity issue found for a [LocalRecordingEntry].
class DatasetIntegrityIssue {
  const DatasetIntegrityIssue({
    required this.recordingId,
    required this.type,
    required this.message,
  });

  final String recordingId;
  final DatasetIssueType type;
  final String message;
}

/// Aggregated integrity validation report for a local recording dataset.
class DatasetIntegrityReport {
  const DatasetIntegrityReport({
    required this.totalEntries,
    required this.validEntries,
    required this.issues,
  });

  final int totalEntries;
  final int validEntries;
  final List<DatasetIntegrityIssue> issues;

  bool get isValid => issues.isEmpty;
}

/// Validates local recording datasets before evaluation.
class DatasetIntegrityValidator {
  const DatasetIntegrityValidator._();

  static Future<DatasetIntegrityReport> validate(
    RecordingDatasetManager manager, {
    int expectedSampleRate = 16000,
    ReferenceIndex? referenceIndex,
  }) async {
    final entries = await manager.loadAll();
    final issues = <DatasetIntegrityIssue>[];
    final seenIds = <String>{};
    var validCount = 0;

    for (final entry in entries) {
      var entryValid = true;

      if (entry.recordingId.trim().isEmpty || !seenIds.add(entry.recordingId)) {
        entryValid = false;
        issues.add(DatasetIntegrityIssue(
          recordingId: entry.recordingId,
          type: DatasetIssueType.duplicateRecordingId,
          message: 'Duplicate or empty recordingId: "${entry.recordingId}"',
        ));
      }

      if (entry.referenceTranscript.trim().isEmpty) {
        entryValid = false;
        issues.add(DatasetIntegrityIssue(
          recordingId: entry.recordingId,
          type: DatasetIssueType.emptyTranscript,
          message: 'Reference transcript is empty',
        ));
      }

      if (!_isValidQuranReference(entry, referenceIndex)) {
        entryValid = false;
        issues.add(DatasetIntegrityIssue(
          recordingId: entry.recordingId,
          type: DatasetIssueType.invalidQuranReference,
          message:
              'Invalid Quran reference: surah ${entry.surah}, ayahs ${entry.startAyah}..${entry.endAyah}',
        ));
      }

      final resolvedPath = File(entry.audioFilePath).isAbsolute
          ? entry.audioFilePath
          : '${manager.rootDir}${Platform.pathSeparator}${entry.audioFilePath}';
      final audioFile = File(resolvedPath);

      if (!await audioFile.exists()) {
        entryValid = false;
        issues.add(DatasetIntegrityIssue(
          recordingId: entry.recordingId,
          type: DatasetIssueType.missingAudioFile,
          message: 'Missing audio file: $resolvedPath',
        ));
      } else {
        final bytes = await audioFile.readAsBytes();
        final wavCheck = _inspectWavHeader(bytes);
        if (!wavCheck.valid) {
          entryValid = false;
          issues.add(DatasetIntegrityIssue(
            recordingId: entry.recordingId,
            type: DatasetIssueType.invalidWavHeader,
            message: wavCheck.error ?? 'Invalid WAV header',
          ));
        } else if (wavCheck.sampleRate != expectedSampleRate ||
            entry.sampleRate != expectedSampleRate) {
          entryValid = false;
          issues.add(DatasetIntegrityIssue(
            recordingId: entry.recordingId,
            type: DatasetIssueType.incorrectSampleRate,
            message:
                'Expected $expectedSampleRate Hz, found WAV=${wavCheck.sampleRate} Hz, metadata=${entry.sampleRate} Hz',
          ));
        }
      }

      if (entryValid) validCount++;
    }

    return DatasetIntegrityReport(
      totalEntries: entries.length,
      validEntries: validCount,
      issues: issues,
    );
  }

  static bool _isValidQuranReference(
    LocalRecordingEntry entry,
    ReferenceIndex? index,
  ) {
    if (entry.surah < 1 || entry.surah > 114) return false;
    if (entry.startAyah < 1 || entry.endAyah < entry.startAyah) return false;
    if (index != null) {
      final ayahs = index.ayahsBySurah[entry.surah];
      if (ayahs == null || ayahs.isEmpty) return false;
      final ayahNums = ayahs.map((a) => a.ayah).toSet();
      if (!ayahNums.contains(entry.startAyah) ||
          !ayahNums.contains(entry.endAyah)) {
        return false;
      }
    }
    return true;
  }

  static ({bool valid, int sampleRate, String? error}) _inspectWavHeader(
    Uint8List bytes,
  ) {
    if (bytes.lengthInBytes < 44) {
      return (valid: false, sampleRate: 0, error: 'WAV file smaller than 44 bytes');
    }
    String ascii(int offset, int len) =>
        String.fromCharCodes(bytes.sublist(offset, offset + len));

    if (ascii(0, 4) != 'RIFF' || ascii(8, 4) != 'WAVE') {
      return (valid: false, sampleRate: 0, error: 'Missing RIFF/WAVE header');
    }

    final bd = ByteData.sublistView(bytes);
    final audioFormat = bd.getUint16(20, Endian.little);
    final channels = bd.getUint16(22, Endian.little);
    final sampleRate = bd.getUint32(24, Endian.little);
    final bitsPerSample = bd.getUint16(34, Endian.little);

    if (audioFormat != 1 || channels != 1 || bitsPerSample != 16) {
      return (
        valid: false,
        sampleRate: sampleRate,
        error:
            'Unsupported WAV format (format=$audioFormat, ch=$channels, bits=$bitsPerSample)',
      );
    }
    return (valid: true, sampleRate: sampleRate, error: null);
  }
}
