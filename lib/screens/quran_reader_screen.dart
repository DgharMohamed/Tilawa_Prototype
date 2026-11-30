import 'dart:ui';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../engine/reference_index.dart';
import '../engine/tilawa_tracker.dart';
import '../engine/ummah_api_service.dart';
import '../providers/tilawa_provider.dart';
import '../widgets/liquid_glass_recite_bar.dart';
import '../widgets/liquid_glass_surah_ui.dart';
import '../widgets/mushaf_long_page_frame.dart';

class _MushafTheme {
  final String name;
  final Color backgroundColor;
  final Color surfaceColor;
  final Color textColor;
  final Color highlightColor;
  final Color secondaryColor;
  final Color activeWordColor;

  const _MushafTheme({
    required this.name,
    required this.backgroundColor,
    required this.surfaceColor,
    required this.textColor,
    required this.highlightColor,
    required this.secondaryColor,
    required this.activeWordColor,
  });

  bool get isDark => backgroundColor.computeLuminance() < 0.35;

  static const List<_MushafTheme> themes = [
    _MushafTheme(
      name: 'كريمي',
      backgroundColor: Color(0xFFFBF6EE),
      surfaceColor: Color(0xFFF3EAD9),
      textColor: Color(0xFF26221D),
      highlightColor: Color(0xFFFFE082),
      secondaryColor: Color(0xFFB8923A),
      activeWordColor: Color(0xFF0284C7), // Royal Azure Sky Blue
    ),
    _MushafTheme(
      name: 'ورق قديم',
      backgroundColor: Color(0xFFF2E8D0),
      surfaceColor: Color(0xFFE7D8B9),
      textColor: Color(0xFF4A342B),
      highlightColor: Color(0xFFE0C68B),
      secondaryColor: Color(0xFF8D6E63),
      activeWordColor: Color(0xFF0D9488), // Persian Emerald Teal
    ),
    _MushafTheme(
      name: 'ليلي',
      backgroundColor: Color(0xFF151719),
      surfaceColor: Color(0xFF1F2226),
      textColor: Color(0xFFE8E4DC),
      highlightColor: Color(0xFF4A3D1C),
      secondaryColor: Color(0xFFC9A84C),
      activeWordColor: Color(0xFF38BDF8), // Radiant Celestial Sky Cyan
    ),
    _MushafTheme(
      name: 'أسود',
      backgroundColor: Color(0xFF000000),
      surfaceColor: Color(0xFF121212),
      textColor: Color(0xFFF5F5F5),
      highlightColor: Color(0xFF3A3000),
      secondaryColor: Color(0xFFFFD54F),
      activeWordColor: Color(0xFFFFD54F), // Luminous Imperial Gold
    ),
  ];
}

class QuranReaderScreen extends ConsumerStatefulWidget {
  const QuranReaderScreen({super.key});

  @override
  ConsumerState<QuranReaderScreen> createState() => _QuranReaderScreenState();
}

class _QuranReaderScreenState extends ConsumerState<QuranReaderScreen> {
  static const int _ayahsPerChunk = 8;

  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _ayahKeys = {};
  final Map<String, TapGestureRecognizer> _wordTapRecognizers = {};
  bool _showDebug = false;
  bool _showScrollToTop = false;
  int _activePointers = 0;
  double _baseFontSize = 26.0;
  bool _isPinching = false;
  double _lastCommittedFontSize = 26.0;
  int _lastScaleUpdateTimeMs = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final show = _scrollController.offset > 360;
    if (show != _showScrollToTop) {
      setState(() => _showScrollToTop = show);
    }
  }

  @override
  void dispose() {
    for (final r in _wordTapRecognizers.values) {
      r.dispose();
    }
    _wordTapRecognizers.clear();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToCurrentWord(WordRef word) {
    _scrollToAyah(word.ayah);
  }

  void _scrollToAyah(int ayahNumber) {
    final key = _ayahKeys[ayahNumber];
    final ctx = key?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 650),
        curve: const Cubic(0.22, 1.0, 0.36, 1.0), // Smooth iOS-like ease-out quint cushion
        alignment: 0.32,
      );
    }
  }

  void _scrollToTop() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 600),
        curve: const Cubic(0.22, 1.0, 0.36, 1.0),
      );
    }
  }

  static String _toArabicDigits(int number) {
    const digits = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];
    return number
        .toString()
        .split('')
        .map((c) => digits[int.parse(c)])
        .join();
  }

  /// Removes Unicode marks from ref-v2.json that render as dotted circles in KFGQPC UthmanicHafs.
  static String _cleanUthmanicForDisplay(String word) {
    return word.replaceAll(RegExp(r'[\u06DF\u06EC\u06ED\u06E2\u06E8]'), '');
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(tilawaProvider);
    final controller = ref.read(tilawaProvider.notifier);
    final theme = _MushafTheme.themes[ui.themeIndex % _MushafTheme.themes.length];

    ref.listen<TilawaUiState>(tilawaProvider, (prev, next) {
      if (prev?.selectedSurah != next.selectedSurah) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scrollController.hasClients) {
            _scrollController.jumpTo(0);
          }
        });
      }
      if (next.currentWord != null &&
          next.currentWord != prev?.currentWord) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scrollToCurrentWord(next.currentWord!);
        });
      }
      if (next.lastSummary != null && prev?.lastSummary == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _showSummarySheet(context, next.lastSummary!, controller, theme);
        });
      }
      if (next.lastError != null && next.lastError != prev?.lastError) {
        HapticFeedback.mediumImpact();
      }
    });

    final allAyahs = ui.index?.ayahsBySurah[ui.selectedSurah] ?? const [];
    final progress = _computeProgress(ui, allAyahs);
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final viewPadding = MediaQuery.paddingOf(context);
    final bottomPad = viewPadding.bottom;
    final topPad = viewPadding.top;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        backgroundColor: theme.backgroundColor,
        body: SafeArea(
          top: false,
          bottom: false,
          left: isLandscape,
          right: isLandscape,
          child: Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: _buildLongMushafBody(
                    ui,
                    allAyahs,
                    controller,
                    theme,
                    isLandscape,
                  ),
                ),
              ),
              if (!ui.immersiveMode)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: topPad + (isLandscape ? 66 : 78),
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            theme.backgroundColor,
                            theme.backgroundColor.withValues(alpha: 0.72),
                            theme.backgroundColor.withValues(alpha: 0.0),
                          ],
                          stops: const [0.0, 0.58, 1.0],
                        ),
                      ),
                    ),
                  ),
                ),
              if (!ui.immersiveMode)
                Positioned(
                  top: topPad + (isLandscape ? 4 : 6),
                  left: 14,
                  right: 14,
                  child: _buildCompactHeader(
                    context,
                    ui,
                    allAyahs.length,
                    progress,
                    controller,
                    theme,
                    isLandscape,
                  ),
                ),
              // Smooth bottom fade behind floating mic bar
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: (isLandscape ? 54 : 96) + bottomPad,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          theme.backgroundColor.withValues(alpha: 0.0),
                          theme.backgroundColor.withValues(alpha: 0.86),
                          theme.backgroundColor,
                        ],
                        stops: const [0.0, 0.5, 1.0],
                      ),
                    ),
                  ),
                ),
              ),
              if (ui.immersiveMode)
                Positioned(
                  top: topPad + 8,
                  left: 14,
                  child: Material(
                    color: theme.surfaceColor.withValues(alpha: 0.92),
                    shape: const CircleBorder(),
                    elevation: 3,
                    child: IconButton(
                      tooltip: 'إظهار الأدوات',
                      icon: Icon(
                        Icons.fullscreen_exit,
                        color: theme.secondaryColor,
                      ),
                      onPressed: controller.toggleImmersiveMode,
                    ),
                  ),
                ),
              if (_isPinching)
                Positioned(
                  top: topPad + 56,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: (theme.isDark ? Colors.black : Colors.white)
                                .withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: theme.secondaryColor.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Text(
                            'حجم الخط: ${_toArabicDigits(ui.fontSize.round())}',
                            style: TextStyle(
                              color: theme.textColor,
                              fontFamily: 'Amiri',
                              fontSize: 13.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (_showScrollToTop && !ui.immersiveMode)
                Positioned(
                  left: 16,
                  bottom: bottomPad + (isLandscape ? 16 : 82),
                  child: Material(
                    color: theme.surfaceColor.withValues(alpha: 0.9),
                    elevation: 4,
                    shape: CircleBorder(
                      side: BorderSide(
                        color: theme.secondaryColor.withValues(alpha: 0.35),
                      ),
                    ),
                    child: IconButton(
                      tooltip: 'العودة لأول السورة',
                      icon: Icon(
                        Icons.keyboard_arrow_up,
                        color: theme.secondaryColor,
                      ),
                      onPressed: _scrollToTop,
                    ),
                  ),
                ),
              Positioned(
                left: 16,
                right: 16,
                bottom: bottomPad + (isLandscape ? 8 : 12),
                child: Center(
                  child: _buildLiquidGlassBar(
                    context,
                    ui,
                    allAyahs.length,
                    controller,
                    theme,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCompactHeader(
    BuildContext context,
    TilawaUiState ui,
    int totalAyahs,
    double progress,
    TilawaController controller,
    _MushafTheme theme,
    bool isLandscape,
  ) {
    final surahName = surahNamesAr[ui.selectedSurah - 1];
    final modeLabel =
        ui.mode == TilawaMode.free ? 'تلاوة حرة' : 'تسميع وحفظ';
    final rangeLabel = (ui.fromAyah != null && ui.toAyah != null)
        ? '${_toArabicDigits(ui.fromAyah!)}-${_toArabicDigits(ui.toAyah!)}'
        : 'الكل';

    return LiquidGlassTopBar(
      surahName: surahName,
      ayahCount: totalAyahs,
      modeLabel: modeLabel,
      progress: progress,
      isDark: theme.isDark,
      textColor: theme.textColor,
      accentColor: theme.secondaryColor,
      surfaceColor: theme.surfaceColor,
      showRangeButton: ui.mode == TilawaMode.memorization && totalAyahs > 1,
      rangeLabel: rangeLabel,
      themeTooltip: 'المظهر (${theme.name})',
      onSurahTap: ui.index == null
          ? null
          : () => _showSurahPicker(
                context,
                ui.selectedSurah,
                ui.index!,
                controller,
                theme,
              ),
      onRangeTap: () => _showAyahRangeDialog(
        context,
        ui,
        totalAyahs,
        controller,
        theme,
      ),
      onThemeTap: controller.cycleTheme,
    );
  }

  double _computeProgress(TilawaUiState ui, List<ReferenceAyah> ayahs) {
    if (ayahs.isEmpty || ui.wordStatuses.isEmpty) return 0.0;
    final minAyah = ui.fromAyah ?? ayahs.first.ayah;
    final maxAyah = ui.toAyah ?? ayahs.last.ayah;
    int totalWords = 0;
    for (final a in ayahs) {
      if (a.ayah >= minAyah && a.ayah <= maxAyah) {
        totalWords += a.words.length;
      }
    }
    if (totalWords == 0) return 0.0;
    final completed = ui.wordStatuses.values
        .where((s) => s == WordStatus.correct || s == WordStatus.mistake)
        .length;
    return (completed / totalWords).clamp(0.0, 1.0);
  }

  Widget _buildLongMushafBody(
    TilawaUiState ui,
    List<ReferenceAyah> allAyahs,
    TilawaController controller,
    _MushafTheme theme,
    bool isLandscape,
  ) {
    if (ui.isInitializing) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: theme.secondaryColor),
            const SizedBox(height: 16),
            Text(
              'جاري تحميل نموذج Tilawa وفهرس القرآن...',
              style: TextStyle(
                color: theme.textColor,
                fontSize: 15,
                fontFamily: 'Amiri',
              ),
            ),
          ],
        ),
      );
    }

    if (ui.initError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'حدث خطأ أثناء تهيئة المحرك:\n${ui.initError}',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.redAccent, fontSize: 14),
          ),
        ),
      );
    }

    final ayahs = (ui.mode == TilawaMode.memorization &&
            ui.fromAyah != null &&
            ui.toAyah != null)
        ? allAyahs
            .where((a) => a.ayah >= ui.fromAyah! && a.ayah <= ui.toAyah!)
            .toList()
        : allAyahs;
    final surahName = surahNamesAr[ui.selectedSurah - 1];

    _ayahKeys.clear();

    // Seamless continuous Mushaf flow:
    // Do NOT fracture short or medium surahs into small chunks, which breaks
    // line-wrapping between consecutive verses (such as Ayah 8 & 9 in Al-Humazah).
    // All surahs up to 60 ayahs render as one single unified paragraph.
    final chunkSize = ayahs.length <= 60 ? ayahs.length : 35;
    final chunks = <List<ReferenceAyah>>[];
    for (int i = 0; i < ayahs.length; i += chunkSize) {
      final end = (i + chunkSize).clamp(0, ayahs.length);
      chunks.add(ayahs.sublist(i, end));
    }

    final mushafContent = MushafSideRails(
      color: theme.secondaryColor,
      child: Listener(
        onPointerDown: (_) => setState(() => _activePointers++),
        onPointerUp: (_) =>
            setState(() => _activePointers = (_activePointers - 1).clamp(0, 10)),
        onPointerCancel: (_) =>
            setState(() => _activePointers = (_activePointers - 1).clamp(0, 10)),
        child: GestureDetector(
          onScaleStart: (_) {
            if (_activePointers >= 2) {
              _baseFontSize = ui.fontSize;
              _lastCommittedFontSize = ui.fontSize;
              _lastScaleUpdateTimeMs = DateTime.now().millisecondsSinceEpoch;
              setState(() => _isPinching = true);
            }
          },
          onScaleUpdate: (details) {
            if (_activePointers >= 2 && _isPinching) {
              final targetSize =
                  (_baseFontSize * details.scale).clamp(18.0, 38.0);
              final now = DateTime.now().millisecondsSinceEpoch;
              // True text reflow: throttle to at most 1 update per 32ms (~30fps)
              // and require at least a 0.5pt difference so layout calculations
              // don't choke the UI thread while letters reflow cleanly.
              if ((targetSize - _lastCommittedFontSize).abs() >= 0.5 &&
                  (now - _lastScaleUpdateTimeMs) >= 32) {
                _lastCommittedFontSize = targetSize;
                _lastScaleUpdateTimeMs = now;
                controller.setFontSize(targetSize);
              }
            }
          },
          onScaleEnd: (_) {
            if (_isPinching) {
              setState(() => _isPinching = false);
            }
          },
          child: CustomScrollView(
            controller: _scrollController,
            physics: _activePointers >= 2
                ? const NeverScrollableScrollPhysics()
                : const BouncingScrollPhysics(
                    decelerationRate: ScrollDecelerationRate.normal,
                  ),
            slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(
                top: ui.immersiveMode
                    ? MediaQuery.paddingOf(context).top + 4
                    : MediaQuery.paddingOf(context).top +
                        (isLandscape ? 58 : 70),
              ),
              child: Column(
                children: [
                  MushafHorizontalCap(color: theme.secondaryColor, isTop: true),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 4, 22, 4),
                    child: _buildSurahHeader(
                      ui.selectedSurah,
                      surahName,
                      allAyahs.length,
                      theme,
                      isLandscape: isLandscape,
                    ),
                  ),
                  if (ui.selectedSurah != 1 &&
                      ui.selectedSurah != 9 &&
                      (ui.fromAyah == null || ui.fromAyah == 1))
                    _buildBismillah(theme, ui.fontSize, isLandscape: isLandscape),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) => _buildAyahChunkRichText(
                  chunks[index],
                  ui,
                  controller,
                  theme,
                ),
                childCount: chunks.length,
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(
                top: ayahs.length <= 8 ? 36 : 18,
                bottom: isLandscape ? 84 : 140,
              ),
              child: Column(
                children: [
                  Text(
                    '۞  صَدَقَ اللهُ العَظِيمُ  ۞',
                    style: TextStyle(
                      fontFamily: 'Amiri',
                      fontSize: 15,
                      color: theme.secondaryColor.withValues(alpha: 0.85),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildSurahNavigationRow(
                    ui.selectedSurah,
                    controller,
                    theme,
                  ),
                  const SizedBox(height: 10),
                  MushafHorizontalCap(
                    color: theme.secondaryColor,
                    isTop: false,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    ),
    );

    if (!isLandscape) return mushafContent;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740),
        child: mushafContent,
      ),
    );
  }

  Widget _buildSurahNavigationRow(
    int currentSurah,
    TilawaController controller,
    _MushafTheme theme,
  ) {
    final hasPrev = currentSurah > 1;
    final hasNext = currentSurah < 114;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22),
      child: Row(
        children: [
          if (hasPrev)
            Expanded(
              child: _SurahNavButton(
                label: 'السابقة: ${surahNamesAr[currentSurah - 2]}',
                icon: Icons.arrow_back_ios_new,
                isPrevious: true,
                theme: theme,
                onTap: () => controller.selectSurah(currentSurah - 1),
              ),
            )
          else
            const Spacer(),
          if (hasPrev && hasNext) const SizedBox(width: 10),
          if (hasNext)
            Expanded(
              child: _SurahNavButton(
                label: 'التالية: ${surahNamesAr[currentSurah]}',
                icon: Icons.arrow_forward_ios,
                isPrevious: false,
                theme: theme,
                onTap: () => controller.selectSurah(currentSurah + 1),
              ),
            )
          else
            const Spacer(),
        ],
      ),
    );
  }

  Widget _buildSurahHeader(
    int surahNumber,
    String surahName,
    int ayahCount,
    _MushafTheme theme, {
    bool isLandscape = false,
  }) {
    return Container(
      height: isLandscape ? 44 : 58,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            theme.secondaryColor.withValues(alpha: 0.08),
            theme.secondaryColor.withValues(alpha: 0.18),
            theme.secondaryColor.withValues(alpha: 0.08),
          ],
        ),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.secondaryColor.withValues(alpha: 0.45),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            isLandscape
                ? 'آياتها ${_toArabicDigits(ayahCount)}'
                : 'آياتها\n${_toArabicDigits(ayahCount)}',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: theme.textColor.withValues(alpha: 0.78),
              fontSize: 11.5,
              fontFamily: 'Amiri',
              height: 1.15,
            ),
          ),
          Flexible(
            child: Text(
              'سُورَةُ $surahName',
              style: TextStyle(
                fontFamily: 'Amiri',
                fontWeight: FontWeight.bold,
                fontSize: isLandscape ? 19 : 22,
                color: theme.textColor,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            isLandscape
                ? 'ترتيبها ${_toArabicDigits(surahNumber)}'
                : 'ترتيبها\n${_toArabicDigits(surahNumber)}',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: theme.textColor.withValues(alpha: 0.78),
              fontSize: 11.5,
              fontFamily: 'Amiri',
              height: 1.15,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBismillah(
    _MushafTheme theme,
    double fontSize, {
    bool isLandscape = false,
  }) {
    return Padding(
      padding: EdgeInsets.only(
        top: isLandscape ? 4 : 10,
        bottom: isLandscape ? 2 : 6,
      ),
      child: Center(
        child: Text(
          'بِسْمِ ٱللَّهِ ٱلرَّحْمَـٰنِ ٱلرَّحِيمِ',
          style: TextStyle(
            fontFamily: 'UthmanicHafs',
            fontSize: (fontSize * (isLandscape ? 0.86 : 0.94)).clamp(18.0, 32.0),
            color: theme.textColor,
          ),
        ),
      ),
    );
  }

  Widget _buildAyahChunkRichText(
    List<ReferenceAyah> chunkAyahs,
    TilawaUiState ui,
    TilawaController controller,
    _MushafTheme theme,
  ) {
    final spans = <InlineSpan>[];

    for (final ayah in chunkAyahs) {
      for (int w = 0; w < ayah.words.length; w++) {
        final wordRef = WordRef(
          surah: ayah.surah,
          ayah: ayah.ayah,
          word: w + 1,
        );
        final status = ui.wordStatuses[wordRef.key] ?? WordStatus.unread;
        final isHinted = ui.hintedWordKeys.contains(wordRef.key);
        final isHidden = ui.mode == TilawaMode.memorization &&
            ui.hideWordsInMemorization &&
            status == WordStatus.unread &&
            !isHinted;

        final isInkRevealActive = ui.mode == TilawaMode.free &&
            (ui.isListening || ui.wordStatuses.isNotEmpty);

        Color color = isInkRevealActive
            ? theme.textColor.withValues(alpha: 0.68)
            : theme.textColor;
        Color? bgColor;
        TextDecoration? decoration;
        Color? decorationColor;
        TextDecorationStyle? decorationStyle;
        double? decorationThickness;
        FontWeight fontWeight = FontWeight.normal;

        final isCurrent = status == WordStatus.current;
        final isMistake = status == WordStatus.mistake;

        Paint? backgroundPaint;
        if (isCurrent) {
          color = theme.activeWordColor;
          fontWeight = FontWeight.bold;
          backgroundPaint = null;
          decoration = TextDecoration.none;
        } else if (isMistake) {
          // Highlight forgotten / mispronounced word in vibrant red with soft tint & wavy underline
          color = const Color(0xFFEF4444);
          fontWeight = FontWeight.bold;
          backgroundPaint = Paint()
            ..color = const Color(0xFFEF4444).withValues(
              alpha: theme.isDark ? 0.26 : 0.16,
            );
          decoration = TextDecoration.underline;
          decorationColor = const Color(0xFFEF4444);
          decorationStyle = TextDecorationStyle.wavy;
          decorationThickness = 2.0;
        } else if (status == WordStatus.correct) {
          if (ui.mode == TilawaMode.free) {
            color = theme.textColor;
          } else {
            color = theme.isDark
                ? const Color(0xFFA5D6A7)
                : const Color(0xFF1B5E20);
          }
          backgroundPaint = null;
          decoration = TextDecoration.none;
        } else if (isHinted) {
          color = theme.secondaryColor;
          fontWeight = FontWeight.bold;
          backgroundPaint = null;
          decoration = TextDecoration.underline;
          decorationColor = theme.secondaryColor.withValues(alpha: 0.7);
          decorationThickness = 2.0;
        } else if (isHidden) {
          // Elegant baseline guide: draws a subtle horizontal line under hidden words
          // matching exact word bounds, keeping sacred Mushaf alignment and giving
          // structure to verse markers (just like Tarteel) without floating markers.
          color = Colors.transparent;
          backgroundPaint = null;
          decoration = TextDecoration.underline;
          decorationColor = theme.secondaryColor.withValues(
            alpha: theme.isDark ? 0.35 : 0.24,
          );
          decorationStyle = TextDecorationStyle.solid;
          decorationThickness = 2.0;
        }

        TapGestureRecognizer? tap;
        if (ui.mode == TilawaMode.memorization) {
          tap = _wordTapRecognizers.putIfAbsent(
            wordRef.key,
            () => TapGestureRecognizer()
              ..onTap = () => controller.startFromWord(wordRef),
          );
        }

        final wordText = _cleanUthmanicForDisplay(ayah.words[w]);

        if (isHidden) {
          spans.add(
            TextSpan(
              text: wordText,
              recognizer: tap,
              style: TextStyle(
                color: Colors.transparent,
                decoration: TextDecoration.underline,
                decorationColor: theme.secondaryColor.withValues(
                  alpha: theme.isDark ? 0.14 : 0.09,
                ),
                decorationStyle: TextDecorationStyle.solid,
                decorationThickness: 0.8,
                fontWeight: fontWeight,
              ),
            ),
          );
          spans.add(
            const TextSpan(
              text: ' ',
              style: TextStyle(
                color: Colors.transparent,
                decoration: TextDecoration.none,
              ),
            ),
          );
        } else {
          spans.add(
            TextSpan(
              text: '$wordText ',
              recognizer: tap,
              style: TextStyle(
                color: color,
                background: backgroundPaint,
                decoration: decoration,
                decorationColor: decorationColor,
                decorationStyle: decorationStyle,
                decorationThickness: decorationThickness ?? 2.0,
                fontWeight: fontWeight,
              ),
            ),
          );
        }
      }

      final ayahKey = GlobalKey();
      _ayahKeys[ayah.ayah] = ayahKey;

      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: KeyedSubtree(
            key: ayahKey,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Text(
                '\u06DD${_toArabicDigits(ayah.ayah)}',
                style: TextStyle(
                  fontFamily: 'Amiri',
                  fontSize: (ui.fontSize * 0.80).clamp(16.0, 28.0),
                  color: theme.secondaryColor,
                  height: 1.0,
                ),
              ),
            ),
          ),
        ),
      );
      spans.add(const TextSpan(text: ' '));
    }

    return RichText(
      textDirection: TextDirection.rtl,
      textAlign: TextAlign.justify,
      text: TextSpan(
        style: TextStyle(
          fontFamily: 'UthmanicHafs',
          fontSize: ui.fontSize,
          height: 2.0,
          color: theme.textColor,
        ),
        children: spans,
      ),
    );
  }

  Widget _buildLiquidGlassBar(
    BuildContext context,
    TilawaUiState ui,
    int totalAyahs,
    TilawaController controller,
    _MushafTheme theme,
  ) {
    final String posLabel;
    if (ui.isLoadingSample) {
      posLabel = 'جاري تحميل التلاوة...';
    } else if (ui.currentWord != null) {
      posLabel =
          'آية ${_toArabicDigits(ui.currentWord!.ayah)} • كلمة ${_toArabicDigits(ui.currentWord!.word)}';
    } else if (ui.isListening) {
      posLabel = ui.locked ? 'جاري الاستماع...' : 'جاري التحقق من الموضع...';
    } else {
      posLabel = 'تلاوة';
    }

    return LiquidGlassReciteBar(
      isListening: ui.isListening,
      isReady: ui.isReady,
      isDark: theme.isDark,
      isLocked: ui.locked,
      audioLevel: ui.audioLevel,
      backgroundColor: theme.backgroundColor,
      textColor: theme.textColor,
      accentColor: theme.secondaryColor,
      statusLabel: posLabel,
      errorText: ui.lastError,
      debugText: _showDebug
          ? 'ONNX: ${ui.lastInferenceMs}ms | ${ui.recentPhonemes.isEmpty ? "—" : ui.recentPhonemes}'
          : null,
      showHintButton: ui.mode == TilawaMode.memorization &&
          ui.hideWordsInMemorization &&
          ui.currentWord != null,
      isMemorizationMode: ui.mode == TilawaMode.memorization,
      hideWordsInMemorization: ui.hideWordsInMemorization,
      onToggleHideWords: controller.toggleHideWords,
      onToggleListening: controller.toggleListening,
      onOpenSearch: () {
        if (ui.index != null) {
          _showSurahPicker(
            context,
            ui.selectedSurah,
            ui.index!,
            controller,
            theme,
          );
        }
      },
      onOpenOptions: () => _showOptionsSheet(
        context,
        ui,
        totalAyahs,
        controller,
        theme,
      ),
      onHintPressed: controller.revealCurrentHint,
    );
  }

  void _showOptionsSheet(
    BuildContext context,
    TilawaUiState ui,
    int totalAyahs,
    TilawaController controller,
    _MushafTheme theme,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      useSafeArea: true,
      enableDrag: true,
      sheetAnimationStyle: AnimationStyle(
        duration: const Duration(milliseconds: 480),
        reverseDuration: const Duration(milliseconds: 360),
        curve: const Cubic(0.18, 0.9, 0.2, 1.0), // Smooth spring-like cushion
        reverseCurve: Curves.easeInCubic,
      ),
      builder: (sheetCtx) => Consumer(
        builder: (ctx, ref, _) {
          final currentUi = ref.watch(tilawaProvider);
          final currentTheme =
              _MushafTheme.themes[currentUi.themeIndex % _MushafTheme.themes.length];
          final sheetBg = currentTheme.isDark
              ? const Color(0xFF1B1D22).withValues(alpha: 0.88)
              : Colors.white.withValues(alpha: 0.88);
          final borderColor = currentTheme.isDark
              ? Colors.white.withValues(alpha: 0.12)
              : Colors.black.withValues(alpha: 0.08);

          return Directionality(
            textDirection: TextDirection.rtl,
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 25, sigmaY: 25),
                child: Container(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.85,
                  ),
                  decoration: BoxDecoration(
                    color: sheetBg,
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(28)),
                    border: Border(
                      top: BorderSide(color: borderColor, width: 1.2),
                      left: BorderSide(color: borderColor, width: 0.8),
                      right: BorderSide(color: borderColor, width: 0.8),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: currentTheme.isDark ? 0.45 : 0.12,
                        ),
                        blurRadius: 30,
                        offset: const Offset(0, -6),
                      ),
                    ],
                  ),
                  child: SafeArea(
                    top: false,
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Container(
                              width: 42,
                              height: 4.5,
                              margin: const EdgeInsets.only(bottom: 16),
                              decoration: BoxDecoration(
                                color: currentTheme.textColor
                                    .withValues(alpha: 0.22),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: currentTheme.secondaryColor
                                      .withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  Icons.menu_rounded,
                                  size: 20,
                                  color: currentTheme.secondaryColor,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                'خيارات القراءة والمحرك',
                                style: TextStyle(
                                  color: currentTheme.textColor,
                                  fontFamily: 'Amiri',
                                  fontSize: 19,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: currentTheme.surfaceColor
                                  .withValues(alpha: 0.70),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: borderColor,
                                width: 0.8,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: _ModeTab(
                                    label: 'تلاوة حرة',
                                    icon: Icons.auto_awesome,
                                    selected: currentUi.mode == TilawaMode.free,
                                    theme: currentTheme,
                                    onTap: () =>
                                        controller.setMode(TilawaMode.free),
                                  ),
                                ),
                                Expanded(
                                  child: _ModeTab(
                                    label: 'تسميع وحفظ',
                                    icon: Icons.school_outlined,
                                    selected:
                                        currentUi.mode == TilawaMode.memorization,
                                    theme: currentTheme,
                                    onTap: () => controller
                                        .setMode(TilawaMode.memorization),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          Container(
                            decoration: BoxDecoration(
                              color: currentTheme.surfaceColor
                                  .withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: borderColor,
                                width: 0.8,
                              ),
                            ),
                            child: SwitchListTile.adaptive(
                              dense: true,
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 14),
                              secondary: Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: currentTheme.secondaryColor
                                      .withValues(alpha: 0.15),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.bolt_rounded,
                                  size: 18,
                                  color: currentTheme.secondaryColor,
                                ),
                              ),
                              title: Text(
                                'الوضع الهجين: بث لحظي + تدقيق Whisper',
                                style: TextStyle(
                                  color: currentTheme.textColor,
                                  fontFamily: 'Amiri',
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              subtitle: Text(
                                'تتبع فوري كلمة بكلمة مع فحص التشكيل والأخطاء عند الوقفة',
                                style: TextStyle(
                                  color: currentTheme.textColor
                                      .withValues(alpha: 0.65),
                                  fontFamily: 'Amiri',
                                  fontSize: 12,
                                ),
                              ),
                              value: currentUi.realtimeStreaming,
                              activeColor: currentTheme.secondaryColor,
                              onChanged: (val) =>
                                  controller.setRealtimeStreaming(val),
                            ),
                          ),
                          const SizedBox(height: 8),
                          _buildGlassSettingTile(
                            theme: currentTheme,
                            borderColor: borderColor,
                            icon: Icons.format_size,
                            title:
                                'حجم الخط (${_toArabicDigits(currentUi.fontSize.round())})',
                            onTap: () {
                              Navigator.pop(sheetCtx);
                              _showFontSizeSheet(
                                context,
                                currentUi.fontSize,
                                controller,
                                currentTheme,
                              );
                            },
                          ),
                          if (currentUi.mode == TilawaMode.memorization &&
                              totalAyahs > 1) ...[
                            const SizedBox(height: 8),
                            _buildGlassSettingTile(
                              theme: currentTheme,
                              borderColor: borderColor,
                              icon: Icons.tune,
                              title: 'نطاق الآيات للتسميع',
                              onTap: () {
                                Navigator.pop(sheetCtx);
                                _showAyahRangeDialog(
                                  context,
                                  currentUi,
                                  totalAyahs,
                                  controller,
                                  currentTheme,
                                );
                              },
                            ),
                          ],
                          const SizedBox(height: 8),
                          _buildGlassSettingTile(
                            theme: currentTheme,
                            borderColor: borderColor,
                            icon: Icons.record_voice_over_rounded,
                            title: 'تجربة التلاوة الحية (UmmahAPI)',
                            subtitle: UmmahApiService.defaultReciters
                                .firstWhere(
                                  (r) => r.id == currentUi.selectedReciterId,
                                  orElse: () =>
                                      UmmahApiService.defaultReciters.first,
                                )
                                .nameArabic,
                            trailing: IconButton(
                              tooltip: 'تغيير القارئ',
                              icon: Icon(
                                Icons.swap_horiz_rounded,
                                color: currentTheme.secondaryColor,
                              ),
                              onPressed: () {
                                Navigator.pop(sheetCtx);
                                _showReciterPickerSheet(
                                  context,
                                  currentUi.selectedReciterId,
                                  controller,
                                  currentTheme,
                                );
                              },
                            ),
                            enabled: currentUi.isReady &&
                                !currentUi.isListening &&
                                !currentUi.isLoadingSample,
                            onTap: () {
                              Navigator.pop(sheetCtx);
                              controller.testReciterSample();
                            },
                          ),
                          const SizedBox(height: 8),
                          _buildGlassSettingTile(
                            theme: currentTheme,
                            borderColor: borderColor,
                            icon: Icons.audio_file_outlined,
                            title: 'تشغيل العينة المحلية (WAV)',
                            enabled: currentUi.isReady &&
                                !currentUi.isListening &&
                                !currentUi.isLoadingSample,
                            onTap: () {
                              Navigator.pop(sheetCtx);
                              controller.testBuiltInSample();
                            },
                          ),
                          const SizedBox(height: 8),
                          _buildGlassSettingTile(
                            theme: currentTheme,
                            borderColor: borderColor,
                            icon: _showDebug ? Icons.info : Icons.info_outline,
                            title: _showDebug
                                ? 'إخفاء تفاصيل المحرك (ONNX)'
                                : 'عرض تفاصيل المحرك (ONNX)',
                            onTap: () {
                              Navigator.pop(sheetCtx);
                              setState(() => _showDebug = !_showDebug);
                            },
                          ),
                          const SizedBox(height: 8),
                          _buildGlassSettingTile(
                            theme: currentTheme,
                            borderColor: borderColor,
                            icon: Icons.refresh_rounded,
                            title: 'إعادة ضبط الجلسة',
                            enabled: currentUi.isReady,
                            onTap: () {
                              Navigator.pop(sheetCtx);
                              controller.resetSession();
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildGlassSettingTile({
    required _MushafTheme theme,
    required Color borderColor,
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
    bool enabled = true,
    required VoidCallback onTap,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: theme.surfaceColor.withValues(alpha: 0.38),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: borderColor,
          width: 0.7,
        ),
      ),
      child: ListTile(
        dense: true,
        enabled: enabled,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        leading: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: theme.secondaryColor.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            icon,
            size: 18,
            color: enabled
                ? theme.secondaryColor
                : theme.textColor.withValues(alpha: 0.35),
          ),
        ),
        title: Text(
          title,
          style: TextStyle(
            color: enabled
                ? theme.textColor
                : theme.textColor.withValues(alpha: 0.35),
            fontFamily: 'Amiri',
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: subtitle != null
            ? Text(
                subtitle,
                style: TextStyle(
                  color: theme.textColor.withValues(alpha: 0.65),
                  fontFamily: 'Amiri',
                  fontSize: 12.5,
                ),
              )
            : null,
        trailing: trailing,
        onTap: enabled ? onTap : null,
      ),
    );
  }

  void _showReciterPickerSheet(
    BuildContext context,
    int selectedReciterId,
    TilawaController controller,
    _MushafTheme theme,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      useSafeArea: true,
      enableDrag: true,
      sheetAnimationStyle: AnimationStyle(
        duration: const Duration(milliseconds: 480),
        reverseDuration: const Duration(milliseconds: 360),
        curve: const Cubic(0.18, 0.9, 0.2, 1.0),
        reverseCurve: Curves.easeInCubic,
      ),
      builder: (sheetCtx) {
        final isDark = theme.isDark;
        final sheetBg = isDark
            ? const Color(0xFF1B1D22).withValues(alpha: 0.88)
            : Colors.white.withValues(alpha: 0.88);
        final borderColor = isDark
            ? Colors.white.withValues(alpha: 0.12)
            : Colors.black.withValues(alpha: 0.08);

        return Directionality(
          textDirection: TextDirection.rtl,
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 25, sigmaY: 25),
              child: Container(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.78,
                ),
                decoration: BoxDecoration(
                  color: sheetBg,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(28)),
                  border: Border(
                    top: BorderSide(color: borderColor, width: 1.2),
                    left: BorderSide(color: borderColor, width: 0.8),
                    right: BorderSide(color: borderColor, width: 0.8),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.45 : 0.12,
                      ),
                      blurRadius: 30,
                      offset: const Offset(0, -6),
                    ),
                  ],
                ),
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                        child: Column(
                          children: [
                            Center(
                              child: Container(
                                width: 42,
                                height: 4.5,
                                margin: const EdgeInsets.only(bottom: 16),
                                decoration: BoxDecoration(
                                  color: theme.textColor
                                      .withValues(alpha: 0.22),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                            ),
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(7),
                                  decoration: BoxDecoration(
                                    color: theme.secondaryColor
                                        .withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    Icons.record_voice_over_rounded,
                                    size: 20,
                                    color: theme.secondaryColor,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  'اختر القارئ للتجربة (UmmahAPI)',
                                  style: TextStyle(
                                    color: theme.textColor,
                                    fontFamily: 'Amiri',
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView.separated(
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                          itemCount: UmmahApiService.defaultReciters.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (ctx, i) {
                            final r = UmmahApiService.defaultReciters[i];
                            final isSelected = r.id == selectedReciterId;

                            final cardBg = isSelected
                                ? theme.secondaryColor.withValues(
                                    alpha: isDark ? 0.22 : 0.14,
                                  )
                                : theme.surfaceColor.withValues(
                                    alpha: isDark ? 0.35 : 0.45,
                                  );

                            final cardBorder = isSelected
                                ? theme.secondaryColor.withValues(
                                    alpha: isDark ? 0.65 : 0.55,
                                  )
                                : borderColor;

                            return Container(
                              decoration: BoxDecoration(
                                color: cardBg,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: cardBorder,
                                  width: isSelected ? 1.4 : 0.8,
                                ),
                                boxShadow: isSelected
                                    ? [
                                        BoxShadow(
                                          color: theme.secondaryColor
                                              .withValues(alpha: 0.15),
                                          blurRadius: 10,
                                          offset: const Offset(0, 3),
                                        ),
                                      ]
                                    : null,
                              ),
                              child: ListTile(
                                dense: true,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 4,
                                ),
                                leading: Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: isSelected
                                        ? theme.secondaryColor
                                        : theme.secondaryColor
                                            .withValues(alpha: 0.12),
                                  ),
                                  child: Icon(
                                    isSelected
                                        ? Icons.check_rounded
                                        : Icons.person_rounded,
                                    color: isSelected
                                        ? Colors.white
                                        : theme.secondaryColor,
                                    size: 20,
                                  ),
                                ),
                                title: Text(
                                  r.nameArabic,
                                  style: TextStyle(
                                    color: theme.textColor,
                                    fontFamily: 'Amiri',
                                    fontSize: 16.5,
                                    fontWeight: isSelected
                                        ? FontWeight.bold
                                        : FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  '${r.name} • ${r.style}',
                                  style: TextStyle(
                                    color: theme.textColor
                                        .withValues(alpha: 0.60),
                                    fontFamily: 'Amiri',
                                    fontSize: 12.5,
                                  ),
                                ),
                                trailing: isSelected
                                    ? Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: theme.secondaryColor
                                              .withValues(alpha: 0.20),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          'المحدد',
                                          style: TextStyle(
                                            color: theme.secondaryColor,
                                            fontFamily: 'Amiri',
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      )
                                    : null,
                                onTap: () {
                                  Navigator.pop(sheetCtx);
                                  controller.testReciterSample(
                                    reciterId: r.id,
                                  );
                                },
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _showFontSizeSheet(
    BuildContext context,
    double currentSize,
    TilawaController controller,
    _MushafTheme theme,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: theme.backgroundColor,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final size = ref.watch(tilawaProvider).fontSize;
          return Directionality(
            textDirection: TextDirection.rtl,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'حجم خط المصحف (${_toArabicDigits(size.round())})',
                    style: TextStyle(
                      color: theme.textColor,
                      fontFamily: 'Amiri',
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Slider(
                    value: size,
                    min: 18,
                    max: 38,
                    divisions: 20,
                    activeColor: theme.secondaryColor,
                    onChanged: (v) {
                      controller.setFontSize(v);
                      setSheetState(() {});
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showAyahRangeDialog(
    BuildContext context,
    TilawaUiState ui,
    int totalAyahs,
    TilawaController controller,
    _MushafTheme theme,
  ) {
    int start = ui.fromAyah ?? 1;
    int end = ui.toAyah ?? totalAyahs;

    showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setDlgState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: theme.backgroundColor,
            title: Text(
              'تحديد نطاق التسميع',
              style: TextStyle(
                color: theme.textColor,
                fontFamily: 'Amiri',
                fontWeight: FontWeight.bold,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'من آية ${_toArabicDigits(start)} إلى آية ${_toArabicDigits(end)}',
                  style: TextStyle(
                    color: theme.secondaryColor,
                    fontFamily: 'Amiri',
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                RangeSlider(
                  values: RangeValues(start.toDouble(), end.toDouble()),
                  min: 1,
                  max: totalAyahs.toDouble(),
                  divisions: totalAyahs > 1 ? totalAyahs - 1 : 1,
                  activeColor: theme.secondaryColor,
                  onChanged: (vals) {
                    setDlgState(() {
                      start = vals.start.round();
                      end = vals.end.round();
                    });
                  },
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('إلغاء', style: TextStyle(color: theme.textColor)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.secondaryColor,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  controller.setAyahRange(start, end);
                  Navigator.pop(ctx);
                },
                child: const Text('تطبيق'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showSummarySheet(
    BuildContext context,
    SessionSummary summary,
    TilawaController controller,
    _MushafTheme theme,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: theme.backgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'ملخص الجلسة — سورة ${surahNamesAr[summary.surah - 1]}',
                style: TextStyle(
                  color: theme.textColor,
                  fontFamily: 'Amiri',
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _StatBox(
                    label: 'الدقة',
                    value: '${summary.accuracy.toStringAsFixed(0)}%',
                    color: theme.secondaryColor,
                    theme: theme,
                  ),
                  _StatBox(
                    label: 'كلمات صحيحة',
                    value: _toArabicDigits(summary.correctCount),
                    color: Colors.green,
                    theme: theme,
                  ),
                  if (summary.selfCorrectedCount > 0)
                    _StatBox(
                      label: 'تصحيح ذاتي',
                      value: _toArabicDigits(summary.selfCorrectedCount),
                      color: Colors.amber,
                      theme: theme,
                    ),
                  _StatBox(
                    label: 'أخطاء',
                    value: _toArabicDigits(summary.mistakeCount),
                    color: Colors.redAccent,
                    theme: theme,
                  ),
                ],
              ),
              if (summary.mistakeWords.isNotEmpty) ...[
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    'الكلمات التي تحتاج مراجعة:',
                    style: TextStyle(
                      color: theme.textColor.withValues(alpha: 0.75),
                      fontSize: 13,
                      fontFamily: 'Amiri',
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: summary.mistakeWords
                      .map(
                        (w) => Chip(
                          label: Text(
                            w,
                            style: const TextStyle(
                              fontFamily: 'UthmanicHafs',
                              fontSize: 16,
                              color: Colors.redAccent,
                            ),
                          ),
                          backgroundColor: Colors.red.withValues(alpha: 0.10),
                        ),
                      )
                      .toList(),
                ),
              ],
            ],
          ),
        ),
      ),
    ).whenComplete(controller.dismissSummary);
  }

  void _showSurahPicker(
    BuildContext context,
    int currentSurah,
    ReferenceIndex index,
    TilawaController controller,
    _MushafTheme theme,
  ) {
    showLiquidGlassSurahPicker(
      context: context,
      currentSurah: currentSurah,
      index: index,
      surahNamesAr: surahNamesAr,
      isDark: theme.isDark,
      backgroundColor: theme.backgroundColor,
      surfaceColor: theme.surfaceColor,
      textColor: theme.textColor,
      accentColor: theme.secondaryColor,
      onSelectSurah: controller.selectSurah,
    );
  }
}

class _SurahNavButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool isPrevious;
  final _MushafTheme theme;
  final VoidCallback onTap;

  const _SurahNavButton({
    required this.label,
    required this.icon,
    required this.isPrevious,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: theme.surfaceColor,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: theme.secondaryColor.withValues(alpha: 0.32),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (isPrevious) ...[
              Icon(icon, size: 13, color: theme.secondaryColor),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: 'Amiri',
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                  color: theme.textColor,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (!isPrevious) ...[
              const SizedBox(width: 6),
              Icon(icon, size: 13, color: theme.secondaryColor),
            ],
          ],
        ),
      ),
    );
  }
}

class _HeaderIconBtn extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _HeaderIconBtn({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.all(6),
      constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
      icon: Icon(icon, size: 20, color: color),
      onPressed: onTap,
    );
  }
}

class _StatBox extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final _MushafTheme theme;

  const _StatBox({
    required this.label,
    required this.value,
    required this.color,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 20,
              fontWeight: FontWeight.bold,
              fontFamily: 'Amiri',
            ),
          ),
          Text(
            label,
            style: TextStyle(
              color: theme.textColor.withValues(alpha: 0.7),
              fontSize: 12,
              fontFamily: 'Amiri',
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeTab extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final _MushafTheme theme;
  final VoidCallback onTap;

  const _ModeTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? theme.secondaryColor.withValues(alpha: 0.22)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: selected
                  ? theme.secondaryColor
                  : theme.textColor.withValues(alpha: 0.55),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: selected
                    ? theme.secondaryColor
                    : theme.textColor.withValues(alpha: 0.65),
                fontSize: 13,
                fontFamily: 'Amiri',
                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
