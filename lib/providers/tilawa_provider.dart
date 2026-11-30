import 'dart:async';
import 'dart:math' as math;
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../engine/device_profiler.dart';
import '../engine/reference_index.dart';
import '../engine/sherpa_quran_listener.dart';
import '../engine/streaming_word_committer.dart';
import '../engine/tilawa_tracker.dart';
import '../engine/ummah_api_service.dart';
import '../engine/vad_whisper_pipeline.dart';
import '../engine/wav_decoder.dart';
import '../engine/word_matcher.dart';

class SessionSummary {
  final int surah;
  final int correctCount;
  final int mistakeCount;
  final int selfCorrectedCount;
  final List<String> mistakeWords;

  const SessionSummary({
    required this.surah,
    required this.correctCount,
    required this.mistakeCount,
    this.selfCorrectedCount = 0,
    required this.mistakeWords,
  });

  int get totalAttempted => correctCount + mistakeCount;
  double get accuracy =>
      totalAttempted == 0 ? 0.0 : (correctCount / totalAttempted) * 100.0;
}

class TilawaUiState {
  final bool isInitializing;
  final bool isReady;
  final String? initError;
  final bool isListening;
  final TilawaMode mode;
  final int selectedSurah;
  final int? fromAyah;
  final int? toAyah;
  final bool hideWordsInMemorization;
  final Set<String> hintedWordKeys;
  final bool locked;
  final WordRef? currentWord;
  final Map<String, WordStatus> wordStatuses;
  final String recentPhonemes;
  final String? lastError;
  final int lastInferenceMs;
  final double audioLevel; // 0.0 .. 1.0
  final ReferenceIndex? index;
  final int themeIndex;
  final double fontSize;
  final bool immersiveMode;
  final int selectedReciterId;
  final bool isLoadingSample;
  final bool realtimeStreaming;
  final SessionSummary? lastSummary;

  const TilawaUiState({
    this.isInitializing = true,
    this.isReady = false,
    this.initError,
    this.isListening = false,
    this.mode = TilawaMode.free,
    this.selectedSurah = 1,
    this.fromAyah,
    this.toAyah,
    this.hideWordsInMemorization = false,
    this.hintedWordKeys = const {},
    this.locked = false,
    this.currentWord,
    this.wordStatuses = const {},
    this.recentPhonemes = '',
    this.lastError,
    this.lastInferenceMs = 0,
    this.audioLevel = 0.0,
    this.index,
    this.themeIndex = 0,
    this.fontSize = 26.0,
    this.immersiveMode = false,
    this.selectedReciterId = 1,
    this.isLoadingSample = false,
    this.realtimeStreaming = true,
    this.lastSummary,
  });

  TilawaUiState copyWith({
    bool? isInitializing,
    bool? isReady,
    String? initError,
    bool? isListening,
    TilawaMode? mode,
    int? selectedSurah,
    int? fromAyah,
    int? toAyah,
    bool clearAyahRange = false,
    bool? hideWordsInMemorization,
    Set<String>? hintedWordKeys,
    bool? locked,
    WordRef? currentWord,
    bool clearCurrentWord = false,
    Map<String, WordStatus>? wordStatuses,
    String? recentPhonemes,
    String? lastError,
    bool clearLastError = false,
    int? lastInferenceMs,
    double? audioLevel,
    ReferenceIndex? index,
    int? themeIndex,
    double? fontSize,
    bool? immersiveMode,
    int? selectedReciterId,
    bool? isLoadingSample,
    bool? realtimeStreaming,
    SessionSummary? lastSummary,
    bool clearSummary = false,
  }) {
    return TilawaUiState(
      isInitializing: isInitializing ?? this.isInitializing,
      isReady: isReady ?? this.isReady,
      initError: initError ?? this.initError,
      isListening: isListening ?? this.isListening,
      mode: mode ?? this.mode,
      selectedSurah: selectedSurah ?? this.selectedSurah,
      fromAyah: clearAyahRange ? null : (fromAyah ?? this.fromAyah),
      toAyah: clearAyahRange ? null : (toAyah ?? this.toAyah),
      hideWordsInMemorization:
          hideWordsInMemorization ?? this.hideWordsInMemorization,
      hintedWordKeys: hintedWordKeys ?? this.hintedWordKeys,
      locked: locked ?? this.locked,
      currentWord: clearCurrentWord ? null : (currentWord ?? this.currentWord),
      wordStatuses: wordStatuses ?? this.wordStatuses,
      recentPhonemes: recentPhonemes ?? this.recentPhonemes,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      lastInferenceMs: lastInferenceMs ?? this.lastInferenceMs,
      audioLevel: audioLevel ?? this.audioLevel,
      index: index ?? this.index,
      themeIndex: themeIndex ?? this.themeIndex,
      fontSize: fontSize ?? this.fontSize,
      immersiveMode: immersiveMode ?? this.immersiveMode,
      selectedReciterId: selectedReciterId ?? this.selectedReciterId,
      isLoadingSample: isLoadingSample ?? this.isLoadingSample,
      realtimeStreaming: realtimeStreaming ?? this.realtimeStreaming,
      lastSummary: clearSummary ? null : (lastSummary ?? this.lastSummary),
    );
  }
}

final tilawaProvider =
    StateNotifierProvider<TilawaController, TilawaUiState>((ref) {
  return TilawaController();
});

class TilawaController extends StateNotifier<TilawaUiState> {
  TilawaController() : super(const TilawaUiState()) {
    _init();
  }

  static const _kSurahKey = 'tilawa_selected_surah';
  static const _kThemeKey = 'tilawa_theme_index';
  static const _kFontSizeKey = 'tilawa_font_size';
  static const _kModeKey = 'tilawa_mode';

  VadWhisperPipeline? _pipeline;
  SherpaQuranListener? _realtimeListener;
  final StreamingWordCommitter _committer = StreamingWordCommitter(
    requiredAgreementFrames: 2,
    holdBackTailWords: 1,
  );
  List<String> _prevRealtimeWords = const <String>[];
  /// Counts consecutive Zipformer frames where cursor didn't advance despite
  /// having agreed words. Used to detect cursor stalling on repeated words
  /// (e.g. عليه appearing in many consecutive ayahs).
  int _stallFrames = 0;
  WordMatcher? _tracker;
  final PipelineProfiler _profiler = PipelineProfiler();
  StreamSubscription<VadSpeechEvent>? _pipelineSub;
  SharedPreferences? _prefs;
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _samplePlayer = AudioPlayer();
  StreamSubscription<Uint8List>? _audioSub;
  int _sampleRunId = 0;

  Future<void> _init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _prefs = prefs;
      final savedSurah = (prefs.getInt(_kSurahKey) ?? 1).clamp(1, 114);
      final savedTheme = (prefs.getInt(_kThemeKey) ?? 0).clamp(0, 3);
      final savedFontSize = (prefs.getDouble(_kFontSizeKey) ?? 26.0).clamp(18.0, 38.0);
      final savedMode = prefs.getString(_kModeKey) == 'memorization'
          ? TilawaMode.memorization
          : TilawaMode.free;

      final index = await ReferenceIndex.loadFromAsset('assets/ref-v2.json');
      await _profiler.markSessionStart();
      final initSw = Stopwatch()..start();
      final pipeline = await VadWhisperPipeline.create();
      initSw.stop();
      _profiler.recordModelInit(initSw.elapsedMicroseconds / 1000.0);
      final devInfo = await PipelineProfiler.collectDeviceInfo();
      debugPrint(
        '[Phase4Device] ${devInfo.deviceModel} | ${devInfo.osVersion} | '
        'RAM=${devInfo.totalRamBytes} | avail=${devInfo.availableRamBytes} | '
        'initMs=${initSw.elapsedMilliseconds} | isEmu=${devInfo.isEmulator}',
      );
      _pipeline = pipeline;
      try {
        _realtimeListener = await SherpaQuranListener.create();
      } catch (e) {
        debugPrint('[Tilawa] SherpaQuranListener create error: $e');
      }
      _tracker = WordMatcher(
        index: index,
        mode: savedMode,
        targetSurah: savedSurah,
      );
      _pipelineSub = pipeline.events.listen((event) {
        if (!state.isListening || _tracker == null) return;
        if (event.text.isNotEmpty) {
          final matchSw = Stopwatch()..start();
          final update = _tracker!.alignUtterance(event.text);
          matchSw.stop();
          final matchMs = matchSw.elapsedMicroseconds / 1000.0;
          final totalMs =
              event.vadMs.toDouble() + event.inferenceMs.toDouble() + matchMs;
          _profiler.recordFirstAsrResultLatency(totalMs);
          if (update.phase == TrackingPhase.matched) {
            _profiler.recordFirstStableWordLatency(totalMs);
          }
          _profiler.recordFinalUtteranceLatency(totalMs);
          _profiler.recordSample(PipelineTimingSample(
            vadDurationMs: event.vadMs.toDouble(),
            whisperDurationMs: event.inferenceMs.toDouble(),
            matchingDurationMs: matchMs,
            totalPipelineDurationMs: totalMs,
            droppedFrames: event.droppedSamples,
            bufferOverflows: event.bufferOverflows,
          ));
          debugPrint(
            '[VadWhisper ${event.inferenceMs}ms vad=${event.vadMs}ms '
            'match=${matchMs.toStringAsFixed(1)}ms ovf=${event.bufferOverflows}] '
            '"${event.text}" -> ${update.currentWord?.key}',
          );
          _applyUpdate(update, event.inferenceMs);
        }
      });

      state = state.copyWith(
        isInitializing: false,
        isReady: true,
        index: index,
        selectedSurah: savedSurah,
        themeIndex: savedTheme,
        fontSize: savedFontSize,
        mode: savedMode,
      );
    } catch (e) {
      state = state.copyWith(
        isInitializing: false,
        isReady: false,
        initError: e.toString(),
      );
    }
  }

  void selectSurah(int surahNumber) {
    if (surahNumber < 1 || surahNumber > 114) return;
    _prefs?.setInt(_kSurahKey, surahNumber);
    _tracker?.reset(newMode: state.mode, surah: surahNumber);
    state = state.copyWith(
      selectedSurah: surahNumber,
      clearAyahRange: true,
      hintedWordKeys: const {},
      locked: state.mode == TilawaMode.memorization,
      clearCurrentWord: true,
      wordStatuses: const {},
      recentPhonemes: '',
      clearLastError: true,
      clearSummary: true,
    );
    if (state.isListening) {
      _pipeline?.reset();
    }
  }

  void setAyahRange(int from, int to) {
    final start = math.min(from, to);
    final end = math.max(from, to);
    _tracker?.reset(
      newMode: state.mode,
      surah: state.selectedSurah,
      startAyah: start,
      endAyah: end,
    );
    state = state.copyWith(
      fromAyah: start,
      toAyah: end,
      hintedWordKeys: const {},
      locked: state.mode == TilawaMode.memorization,
      clearCurrentWord: true,
      wordStatuses: const {},
      recentPhonemes: '',
      clearLastError: true,
    );
  }

  void startFromWord(WordRef ref) {
    if (state.mode != TilawaMode.memorization) return;
    _tracker?.reset(
      newMode: TilawaMode.memorization,
      surah: ref.surah,
      startAyah: state.fromAyah,
      endAyah: state.toAyah,
      startWord: ref,
    );
    state = state.copyWith(
      locked: true,
      currentWord: ref,
      wordStatuses: {ref.key: WordStatus.current},
      hintedWordKeys: const {},
      clearLastError: true,
    );
    if (state.isListening) {
      _pipeline?.reset();
    }
  }

  void revealCurrentHint() {
    final cur = state.currentWord;
    if (cur == null) return;
    final next = Set<String>.from(state.hintedWordKeys)..add(cur.key);
    state = state.copyWith(hintedWordKeys: next);
  }

  void setMode(TilawaMode mode) {
    _prefs?.setString(
      _kModeKey,
      mode == TilawaMode.memorization ? 'memorization' : 'free',
    );
    _tracker?.reset(
      newMode: mode,
      surah: state.selectedSurah,
      startAyah: state.fromAyah,
      endAyah: state.toAyah,
    );
    state = state.copyWith(
      mode: mode,
      hintedWordKeys: const {},
      locked: mode == TilawaMode.memorization,
      clearCurrentWord: true,
      wordStatuses: const {},
      recentPhonemes: '',
      clearLastError: true,
      clearSummary: true,
    );
    if (state.isListening) {
      _pipeline?.reset();
    }
  }

  void toggleHideWords() {
    state = state.copyWith(
      hideWordsInMemorization: !state.hideWordsInMemorization,
    );
  }

  void cycleTheme() {
    final next = (state.themeIndex + 1) % 4;
    _prefs?.setInt(_kThemeKey, next);
    state = state.copyWith(themeIndex: next);
  }

  void setFontSize(double size) {
    final clamped = size.clamp(18.0, 38.0);
    _prefs?.setDouble(_kFontSizeKey, clamped);
    state = state.copyWith(fontSize: clamped);
  }

  void toggleImmersiveMode() {
    state = state.copyWith(immersiveMode: !state.immersiveMode);
  }

  Future<void> setRealtimeStreaming(bool enabled) async {
    if (enabled && _realtimeListener == null) {
      _realtimeListener = await SherpaQuranListener.create();
    }
    _realtimeListener?.reset();
    _committer.resetUtterance();
    _prevRealtimeWords = const <String>[];
    _stallFrames = 0;
    state = state.copyWith(realtimeStreaming: enabled);
  }

  void dismissSummary() {
    _tracker?.reset(
      newMode: state.mode,
      surah: state.selectedSurah,
      startAyah: state.fromAyah,
      endAyah: state.toAyah,
    );
    state = state.copyWith(
      clearSummary: true,
      wordStatuses: const {},
      clearCurrentWord: true,
      hintedWordKeys: const {},
    );
  }

  bool _isSessionCompleted() {
    if (state.index == null || state.wordStatuses.isEmpty) return false;
    final ayahs = state.index!.ayahsBySurah[state.selectedSurah];
    if (ayahs == null || ayahs.isEmpty) return false;
    final maxAyah = state.toAyah ?? ayahs.last.ayah;
    final lastAyah = ayahs.lastWhere(
      (a) => a.ayah <= maxAyah,
      orElse: () => ayahs.last,
    );
    final lastWordKey =
        '${state.selectedSurah}:${lastAyah.ayah}:${lastAyah.words.length}';
    if (state.wordStatuses.containsKey(lastWordKey)) {
      return true;
    }
    final cur = state.currentWord;
    if (cur != null &&
        cur.ayah >= maxAyah &&
        cur.word >= lastAyah.words.length) {
      return true;
    }
    return false;
  }

  Future<void> resetSession() async {
    await stopListening(showSummary: false);
    _pipeline?.reset();
    _tracker?.reset(
      newMode: state.mode,
      surah: state.selectedSurah,
      startAyah: state.fromAyah,
      endAyah: state.toAyah,
    );
    state = state.copyWith(
      locked: state.mode == TilawaMode.memorization,
      clearCurrentWord: true,
      wordStatuses: const {},
      hintedWordKeys: const {},
      recentPhonemes: '',
      clearLastError: true,
      lastInferenceMs: 0,
      audioLevel: 0.0,
      clearSummary: true,
    );
  }

  void setSelectedReciter(int reciterId) {
    state = state.copyWith(selectedReciterId: reciterId);
  }

  /// Fetches ayah-by-ayah audio URLs + exact word-by-word millisecond timestamps
  /// (`segments`) from Quran.com v4 API, plays the audio with `AudioPlayer`, and
  /// syncs the UI highlight directly to `onPositionChanged` (100% accurate, 0% AI CPU).
  Future<void> testReciterSample({int? reciterId}) async {
    if (!state.isReady || state.index == null) return;
    final targetReciterId = reciterId ?? state.selectedReciterId;
    final runId = ++_sampleRunId;

    await stopListening(showSummary: false);
    _sampleRunId = runId;

    state = state.copyWith(
      selectedReciterId: targetReciterId,
      isLoadingSample: true,
      clearLastError: true,
      wordStatuses: const {},
      hintedWordKeys: const {},
      clearCurrentWord: true,
      clearSummary: true,
    );

    try {
      final reciter = UmmahApiService.defaultReciters.firstWhere(
        (r) => r.id == targetReciterId,
        orElse: () => UmmahApiService.defaultReciters.first,
      );

      final timed = reciter.its3liSlug != null
          ? await UmmahApiService.fetchIts3liSurahAudio(
              surah: state.selectedSurah,
              slug: reciter.its3liSlug!,
            )
          : await UmmahApiService.fetchQuranComChapterAudio(
              surah: state.selectedSurah,
              reciterId: targetReciterId,
            );
      if (runId != _sampleRunId) return;

      await _playFullSurahTimed(
        timed: timed,
        cacheKey: reciter.its3liSlug ?? 'qcom_${reciter.quranComId}',
        runId: runId,
      );
    } catch (e) {
      if (runId == _sampleRunId) {
        await _samplePlayer.stop();
        state = state.copyWith(
          isLoadingSample: false,
          isListening: false,
          audioLevel: 0.0,
          lastError: 'تعذر تشغيل تلاوة القارئ: $e',
        );
      }
    } finally {
      try {
        await WakelockPlus.disable();
      } catch (_) {}
    }
  }

  Future<void> _playFullSurahTimed({
    required FullSurahTimedAudio timed,
    required String cacheKey,
    required int runId,
  }) async {
    if (runId != _sampleRunId) return;
    if (timed.audioUrl.isEmpty || timed.verses.isEmpty) {
      state = state.copyWith(
        isLoadingSample: false,
        lastError: 'لا تتوفر ملفات صوتية لهذا القارئ في هذه السورة',
      );
      return;
    }

    final minAyah = state.fromAyah ?? 1;
    final maxAyah = state.toAyah ?? timed.verses.last.ayah;
    final selectedVerses = timed.verses
        .where((v) => v.ayah >= minAyah && v.ayah <= maxAyah)
        .toList();
    if (selectedVerses.isEmpty) {
      state = state.copyWith(
        isLoadingSample: false,
        lastError: 'نطاق الآيات المحدد فارغ',
      );
      return;
    }

    final file = await UmmahApiService.downloadToTempFile(
      timed.audioUrl,
      '${cacheKey}_${state.selectedSurah}.mp3',
    );
    if (runId != _sampleRunId) return;

    try {
      await WakelockPlus.enable();
    } catch (_) {}

    state = state.copyWith(
      isLoadingSample: false,
      isListening: true,
      locked: true,
      audioLevel: 0.35,
    );

    final statuses = <String, WordStatus>{};
    final surahAyahs =
        state.index!.ayahsBySurah[state.selectedSurah] ?? const [];
    final startOffsetMs = selectedVerses.first.startMs;
    final endOffsetMs = selectedVerses.last.endMs;
    final completer = Completer<void>();
    String lastKey = '';

    void syncAtMs(int ms) {
      if (ms > endOffsetMs && state.toAyah != null) {
        if (!completer.isCompleted) completer.complete();
        return;
      }
      FullSurahVerseTiming? activeVerse;
      for (final v in selectedVerses) {
        if (ms >= v.startMs && ms <= v.endMs) {
          activeVerse = v;
          break;
        }
        if (ms > v.endMs) activeVerse = v;
      }
      if (activeVerse == null) return;

      final wordCount = surahAyahs
              .where((a) => a.ayah == activeVerse!.ayah)
              .firstOrNull
              ?.words
              .length ??
          0;
      int? activeWord;
      for (final seg in activeVerse.segments) {
        if (ms >= seg.startMs && ms <= seg.endMs) {
          activeWord = seg.wordNumber;
          break;
        }
        if (ms > seg.endMs) activeWord = seg.wordNumber;
      }
      if (activeWord == null || activeWord < 1 || activeWord > wordCount) {
        return;
      }
      final key = '${state.selectedSurah}:${activeVerse.ayah}:$activeWord';
      if (key == lastKey) return;
      lastKey = key;

      for (final v in selectedVerses) {
        if (v.ayah < activeVerse.ayah) {
          final wc = surahAyahs
                  .where((a) => a.ayah == v.ayah)
                  .firstOrNull
                  ?.words
                  .length ??
              0;
          for (int w = 1; w <= wc; w++) {
            statuses['${state.selectedSurah}:${v.ayah}:$w'] =
                WordStatus.correct;
          }
        }
      }
      for (int w = 1; w < activeWord; w++) {
        statuses['${state.selectedSurah}:${activeVerse.ayah}:$w'] =
            WordStatus.correct;
      }
      final curRef = WordRef(
        surah: state.selectedSurah,
        ayah: activeVerse.ayah,
        word: activeWord,
      );
      statuses[curRef.key] = WordStatus.current;
      state = state.copyWith(
        currentWord: curRef,
        wordStatuses: Map<String, WordStatus>.from(statuses),
        recentPhonemes: 'توقيت مباشر (${(ms / 1000).toStringAsFixed(1)}s)',
      );
    }

    final posSub = _samplePlayer.onPositionChanged.listen((pos) {
      if (runId == _sampleRunId && state.isListening) {
        syncAtMs(pos.inMilliseconds);
      }
    });
    final doneSub = _samplePlayer.onPlayerComplete.listen((_) {
      if (!completer.isCompleted) completer.complete();
    });

    await _samplePlayer.stop();
    await _samplePlayer.play(
      DeviceFileSource(file.path),
      position: Duration(milliseconds: startOffsetMs),
    );

    final pollTimer = Timer.periodic(const Duration(milliseconds: 35), (_) async {
      if (runId != _sampleRunId || !state.isListening) {
        if (!completer.isCompleted) completer.complete();
        return;
      }
      final pos = await _samplePlayer.getCurrentPosition();
      if (pos != null) syncAtMs(pos.inMilliseconds);
    });

    await completer.future;
    pollTimer.cancel();
    await posSub.cancel();
    await doneSub.cancel();

    if (runId == _sampleRunId && state.isListening) {
      await _samplePlayer.stop();
      state = state.copyWith(
        isListening: false,
        audioLevel: 0.0,
        lastSummary: state.wordStatuses.isNotEmpty ? _buildSummary() : null,
      );
    }
  }

  Future<void> testBuiltInSample() async {
    try {
      final data = await rootBundle.load('assets/test_sample.wav');
      await _runWavBytes(data.buffer.asUint8List());
    } catch (e) {
      state = state.copyWith(lastError: 'تعذر تشغيل العينة: $e');
    }
  }

  Future<void> _runWavBytes(Uint8List bytes) async {
    if (!state.isReady || _pipeline == null || _tracker == null) return;
    final runId = ++_sampleRunId;
    await stopListening(showSummary: false);
    _sampleRunId = runId;

    _pipeline!.reset();
    _tracker!.reset(
      newMode: state.mode,
      surah: state.selectedSurah,
      startAyah: state.fromAyah,
      endAyah: state.toAyah,
    );

    final samples = decodeWavTo16kMono(bytes);
    state = state.copyWith(
      isListening: true,
      clearLastError: true,
      wordStatuses: const {},
      hintedWordKeys: const {},
      clearCurrentWord: true,
      clearSummary: true,
      audioLevel: 0.0,
    );

    try {
      await _samplePlayer.stop();
      await _samplePlayer.play(AssetSource('test_sample.wav'));
    } catch (_) {}

    await _feedSamplesSynced(samples, runId);

    if (runId == _sampleRunId && state.isListening) {
      _pipeline!.flush();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await _samplePlayer.stop();
      state = state.copyWith(
        isListening: false,
        audioLevel: 0.0,
        lastSummary: state.wordStatuses.isNotEmpty ? _buildSummary() : null,
      );
    }
  }

  Future<void> _feedSamplesSynced(Float32List samples, int runId) async {
    const chunkSize = 4000; // 250 ms at 16 kHz
    const chunkMs = 250;
    final sw = Stopwatch()..start();

    for (int i = 0; i < samples.length; i += chunkSize) {
      if (runId != _sampleRunId || !state.isListening) break;
      final end = math.min(i + chunkSize, samples.length);
      final chunk = Float32List.sublistView(samples, i, end);

      double sumSq = 0;
      for (int j = 0; j < chunk.length; j++) {
        sumSq += chunk[j] * chunk[j];
      }
      final rms = chunk.isEmpty ? 0.0 : math.sqrt(sumSq / chunk.length);
      state = state.copyWith(audioLevel: (rms * 4.5).clamp(0.0, 1.0));

      _pipeline?.pushSamples(chunk);

      final expectedElapsedMs = ((i + chunk.length) * 1000) ~/ 16000;
      final remainingMs = expectedElapsedMs - sw.elapsedMilliseconds;
      if (remainingMs > 0) {
        await Future<void>.delayed(
          Duration(milliseconds: remainingMs.clamp(1, chunkMs * 2)),
        );
      }
    }
  }

  Future<void> toggleListening() async {
    if (state.isListening) {
      await stopListening(showSummary: true);
    } else {
      await startListening();
    }
  }

  Future<void> startListening() async {
    debugPrint('[Tilawa] startListening() isReady=${state.isReady}');
    if (!state.isReady || _pipeline == null || _tracker == null) return;

    if (state.isListening) {
      await stopListening(showSummary: false);
    }

    try {
      final perm = await Permission.microphone.request();
      if (!perm.isGranted) {
        state = state.copyWith(lastError: 'يرجى منح صلاحية الميكروفون');
        return;
      }

      _pipeline!.reset();
      if (_realtimeListener != null) {
        _realtimeListener!.reset();
        _committer.resetUtterance();
        _prevRealtimeWords = const <String>[];
        _stallFrames = 0;
      }

      // If the user already finished the recitation (completed the Surah/range)
      // or starting fresh, clean reset all coloring and restart from word 1!
      final isCompleted = _isSessionCompleted();
      final resumeWord = state.currentWord;
      if (isCompleted || resumeWord == null || state.wordStatuses.isEmpty) {
        _tracker!.reset(
          newMode: state.mode,
          surah: state.selectedSurah,
          startAyah: state.fromAyah,
          endAyah: state.toAyah,
        );
        state = state.copyWith(
          wordStatuses: const {},
          clearCurrentWord: true,
          hintedWordKeys: const {},
          clearLastError: true,
          clearSummary: true,
        );
      } else {
        // Paused midway: resume from currentWord while keeping progress intact
        _tracker!.reset(
          newMode: state.mode,
          surah: state.selectedSurah,
          startAyah: state.fromAyah,
          endAyah: state.toAyah,
          startWord: resumeWord,
        );
      }

      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          echoCancel: false,
          noiseSuppress: false,
          autoGain: true,
        ),
      );

      try {
        await WakelockPlus.enable();
      } catch (_) {}

      state = state.copyWith(
        isListening: true,
        clearLastError: true,
        clearSummary: true,
        audioLevel: 0.0,
      );

      _audioSub = stream.listen(
        (Uint8List bytes) {
          final (samples, rms) = _pcm16ToFloat32AndRms(bytes);
          state = state.copyWith(audioLevel: rms);
          // Always feed Silero VAD + Whisper for authoritative verification;
          // in Hybrid mode also stream to Zipformer for live word-by-word cursor.
          _pipeline?.pushSamples(samples);
          if (state.realtimeStreaming && _realtimeListener != null) {
            unawaited(_handleRealtimeSamples(samples));
          }
        },
        onError: (e) {
          debugPrint('[Tilawa] audio stream error: $e');
          state = state.copyWith(
            isListening: false,
            lastError: 'خطأ في الميكروفون: $e',
          );
        },
      );
    } catch (e) {
      debugPrint('[Tilawa] startListening failed: $e');
      state = state.copyWith(
        isListening: false,
        lastError: 'تعذر بدء الميكروفون: $e',
      );
    }
  }

  Future<void> stopListening({bool showSummary = true}) async {
    _sampleRunId++;
    await _samplePlayer.stop();
    await _audioSub?.cancel();
    _audioSub = null;
    if (await _recorder.isRecording()) {
      await _recorder.stop();
    }
    try {
      await WakelockPlus.disable();
    } catch (_) {}
    if (_realtimeListener != null) {
      _realtimeListener!.reset();
      _committer.resetUtterance();
      _prevRealtimeWords = const <String>[];
      _stallFrames = 0;
    }
    if (_pipeline != null && state.isListening) {
      await _pipeline!.flushAndWait();
    }

    final cleanedStatuses = Map<String, WordStatus>.from(state.wordStatuses);
    for (final entry in cleanedStatuses.entries.toList()) {
      if (entry.value == WordStatus.current) {
        cleanedStatuses[entry.key] = WordStatus.correct;
      }
    }

    SessionSummary? summary;
    if (showSummary && cleanedStatuses.isNotEmpty) {
      summary = _buildSummary();
    }

    state = state.copyWith(
      isListening: false,
      audioLevel: 0.0,
      wordStatuses: cleanedStatuses,
      lastSummary: summary,
    );
  }

  Future<void> _handleRealtimeSamples(Float32List samples) async {
    final listener = _realtimeListener;
    if (listener == null || !state.isListening || _tracker == null) return;
    final sw = Stopwatch()..start();
    final partial = await listener.pushSamples(samples);
    sw.stop();
    if (partial == null || partial.isEmpty || !state.isListening) return;

    final currWords = WordMatcher.normalizeArabic(partial)
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList(growable: false);
    if (currWords.isEmpty) return;

    // Predictive Next-Word Feed:
    // Pass real-time spoken tokens directly to the tracker's bounded forward window.
    // The tight lookahead (math.min(3, ...)) and strict anti-leap guard prevent jumps,
    // while eliminating the artificial 2-frame delay for instant phoneme triggering.
    final prevCursorKey = state.currentWord?.key;
    var update = _tracker!.alignUtterance(currWords.join(' '), tentative: true);

    // If full rolling window didn't advance, test the trailing 1-2 words
    // (the words currently being spoken at the reciter's lips):
    if (update.currentWord?.key == prevCursorKey && currWords.length > 1) {
      final tailStart = math.max(0, currWords.length - 2);
      final tailUpdate = _tracker!.alignUtterance(
        currWords.sublist(tailStart).join(' '),
        tentative: true,
      );
      if (tailUpdate.currentWord?.key != prevCursorKey) {
        update = tailUpdate;
      }
    }

    // Stall recovery: if cursor hasn't advanced for 3+ frames despite having
    // agreed words, we're likely stuck on a repeated word (e.g. عليه in
    // consecutive ayahs). Push a larger forward window (last agreed word +
    // next 5 ref words) to escape the ambiguity.
    if (update.currentWord?.key == prevCursorKey) {
      _stallFrames++;
      if (_stallFrames >= 3 && currWords.isNotEmpty) {
        // Build a window focused on the most recent spoken word.
        final forwardProbe = currWords.last;
        final forwardUpdate = _tracker!.alignUtterance(
          forwardProbe,
          tentative: true,
        );
        if (forwardUpdate.currentWord?.key != prevCursorKey) {
          update = forwardUpdate;
          _stallFrames = 0;
          debugPrint('[ZipformerRealtime] stall-recovery escaped cursor');
        }
      }
    } else {
      _stallFrames = 0;
    }

    debugPrint(
      '[ZipformerRealtime ${sw.elapsedMilliseconds}ms] "$partial" '
      'currWords=$currWords -> ${update.currentWord?.key}',
    );
    _applyUpdate(update, sw.elapsedMilliseconds);
  }

  SessionSummary? _buildSummary() {
    int correct = 0;
    int mistakes = 0;
    final mistakeWords = <String>[];
    final index = state.index;

    for (final entry in state.wordStatuses.entries) {
      if (entry.value == WordStatus.correct) {
        correct++;
      } else if (entry.value == WordStatus.mistake) {
        mistakes++;
        if (index != null) {
          final parts = entry.key.split(':');
          if (parts.length == 3) {
            final s = int.tryParse(parts[0]);
            final a = int.tryParse(parts[1]);
            final w = int.tryParse(parts[2]);
            if (s != null && a != null && w != null) {
              final ayahs = index.ayahsBySurah[s];
              if (ayahs != null && a >= 1 && a <= ayahs.length) {
                final ayahObj = ayahs.firstWhere(
                  (x) => x.ayah == a,
                  orElse: () => ayahs.first,
                );
                if (w >= 1 && w <= ayahObj.words.length) {
                  mistakeWords.add('${ayahObj.words[w - 1]} ($a)');
                }
              }
            }
          }
        }
      }
    }

    if (correct + mistakes == 0) return null;
    return SessionSummary(
      surah: state.selectedSurah,
      correctCount: correct,
      mistakeCount: mistakes,
      selfCorrectedCount: _tracker?.selfCorrectionCount ?? 0,
      mistakeWords: mistakeWords,
    );
  }

  void _applyUpdate(TrackingUpdate update, int latencyMs) {
    int nextSurah = state.selectedSurah;
    if (state.mode == TilawaMode.free &&
        update.locked &&
        update.currentWord != null &&
        update.currentWord!.surah != state.selectedSurah) {
      nextSurah = update.currentWord!.surah;
    }

    state = state.copyWith(
      selectedSurah: nextSurah,
      locked: update.locked,
      currentWord: update.currentWord,
      wordStatuses: update.wordStatuses,
      recentPhonemes: update.recentPhonemes,
      lastError: update.lastError,
      clearLastError: update.lastError == null,
      lastInferenceMs: latencyMs > 0 ? latencyMs : state.lastInferenceMs,
    );
  }

  static (Float32List, double) _pcm16ToFloat32AndRms(Uint8List bytes) {
    final count = bytes.lengthInBytes ~/ 2;
    if (count == 0) return (Float32List(0), 0.0);
    final bd = ByteData.sublistView(bytes);
    final out = Float32List(count);
    double sumSq = 0;
    for (int i = 0; i < count; i++) {
      final v = bd.getInt16(i * 2, Endian.little) / 32768.0;
      out[i] = v;
      sumSq += v * v;
    }
    final rms = math.sqrt(sumSq / count);
    final normalized = (rms * 4.5).clamp(0.0, 1.0);
    return (out, normalized);
  }

  @override
  void dispose() {
    _sampleRunId++;
    _samplePlayer.dispose();
    _pipelineSub?.cancel();
    _audioSub?.cancel();
    _recorder.dispose();
    _pipeline?.dispose();
    try {
      WakelockPlus.disable();
    } catch (_) {}
    super.dispose();
  }
}
