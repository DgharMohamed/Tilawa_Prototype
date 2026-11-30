import 'package:flutter/material.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import '../engine/reference_index.dart';

/// Floating iOS-27 style Liquid Glass top bar with blended Surah selector,
/// optional memorization range pill, and theme switcher.
class LiquidGlassTopBar extends StatelessWidget {
  final String surahName;
  final int ayahCount;
  final String modeLabel;
  final double progress;
  final bool isDark;
  final Color textColor;
  final Color accentColor;
  final Color surfaceColor;
  final bool showRangeButton;
  final String rangeLabel;
  final String themeTooltip;
  final VoidCallback? onSurahTap;
  final VoidCallback onRangeTap;
  final VoidCallback onThemeTap;

  const LiquidGlassTopBar({
    super.key,
    required this.surahName,
    required this.ayahCount,
    required this.modeLabel,
    required this.progress,
    required this.isDark,
    required this.textColor,
    required this.accentColor,
    required this.surfaceColor,
    required this.showRangeButton,
    required this.rangeLabel,
    required this.themeTooltip,
    required this.onSurahTap,
    required this.onRangeTap,
    required this.onThemeTap,
  });

  static String _toArabicDigits(int number) {
    const digits = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];
    return number
        .toString()
        .split('')
        .map((c) => digits[int.parse(c)])
        .join();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = isDark ? Brightness.dark : Brightness.light;
    final glassSettings = LiquidGlassSettings.ios27Regular(
      brightness: brightness,
      tintAmount: isDark ? 0.38 : 0.28,
    );
    final glassAppearance = LiquidGlassAppearance.ios27Regular(
      brightness: brightness,
      tint: accentColor.withValues(alpha: isDark ? 0.14 : 0.10),
    );

    return LiquidGlassLayer(
      settings: glassSettings,
      defaultAppearance: glassAppearance,
      child: LiquidGlassBlendGroup(
        blend: 18,
        child: Row(
          children: [
            // Main Surah selector capsule
            Expanded(
              child: LiquidStretch(
                stretch: 0.16,
                child: GlassGlow(
                  glowColor: accentColor.withValues(alpha: 0.25),
                  child: LiquidGlass.grouped(
                    shape: const LiquidRoundedSuperellipse(borderRadius: 24),
                    shadows: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.34 : 0.10,
                        ),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(24),
                        onTap: onSurahTap,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 14, 8),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 28,
                                    height: 28,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: accentColor.withValues(
                                        alpha: isDark ? 0.22 : 0.15,
                                      ),
                                      border: Border.all(
                                        color: accentColor.withValues(
                                          alpha: 0.45,
                                        ),
                                        width: 1,
                                      ),
                                    ),
                                    child: Icon(
                                      Icons.menu_book_rounded,
                                      size: 14,
                                      color: accentColor,
                                    ),
                                  ),
                                  const SizedBox(width: 9),
                                  Flexible(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Flexible(
                                              child: Text(
                                                'سورة $surahName',
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: textColor,
                                                  fontSize: 16.5,
                                                  fontFamily: 'Amiri',
                                                  fontWeight: FontWeight.bold,
                                                  height: 1.1,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 3),
                                            Icon(
                                              Icons
                                                  .keyboard_arrow_down_rounded,
                                              size: 18,
                                              color: accentColor,
                                            ),
                                          ],
                                        ),
                                        Text(
                                          '${_toArabicDigits(ayahCount)} آية · $modeLabel',
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: textColor.withValues(
                                              alpha: 0.62,
                                            ),
                                            fontSize: 11,
                                            fontFamily: 'Amiri',
                                            height: 1.15,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              if (progress > 0) ...[
                                const SizedBox(height: 5),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: progress,
                                    minHeight: 2.2,
                                    backgroundColor: textColor.withValues(
                                      alpha: 0.10,
                                    ),
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      accentColor,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (showRangeButton) ...[
              const SizedBox(width: 8),
              LiquidStretch(
                stretch: 0.22,
                child: GlassGlow(
                  glowColor: accentColor.withValues(alpha: 0.25),
                  child: LiquidGlass.grouped(
                    shape: const LiquidRoundedSuperellipse(borderRadius: 22),
                    shadows: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.32 : 0.08,
                        ),
                        blurRadius: 16,
                        offset: const Offset(0, 5),
                      ),
                    ],
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(22),
                        onTap: onRangeTap,
                        child: Container(
                          height: 46,
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                          alignment: Alignment.center,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.tune_rounded,
                                size: 14,
                                color: accentColor,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                rangeLabel,
                                style: TextStyle(
                                  color: textColor,
                                  fontSize: 12.5,
                                  fontFamily: 'Amiri',
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(width: 8),
            // Theme switcher glass orb
            LiquidStretch(
              stretch: 0.25,
              child: GlassGlow(
                glowColor: accentColor.withValues(alpha: 0.25),
                child: LiquidGlass.grouped(
                  shape: const LiquidOval(),
                  shadows: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.32 : 0.08,
                      ),
                      blurRadius: 16,
                      offset: const Offset(0, 5),
                    ),
                  ],
                  child: Tooltip(
                    message: themeTooltip,
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: onThemeTap,
                        child: SizedBox(
                          width: 46,
                          height: 46,
                          child: Icon(
                            Icons.palette_outlined,
                            size: 20,
                            color: textColor.withValues(alpha: 0.85),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows a translucent, frosted Liquid Glass Surah Picker sheet with
/// Arabic-normalized instant search and refined Surah cards.
Future<void> showLiquidGlassSurahPicker({
  required BuildContext context,
  required int currentSurah,
  required ReferenceIndex index,
  required List<String> surahNamesAr,
  required bool isDark,
  required Color backgroundColor,
  required Color surfaceColor,
  required Color textColor,
  required Color accentColor,
  required ValueChanged<int> onSelectSurah,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: Colors.black.withValues(alpha: isDark ? 0.56 : 0.32),
    useSafeArea: true,
    sheetAnimationStyle: AnimationStyle(
      duration: const Duration(milliseconds: 440),
      reverseDuration: const Duration(milliseconds: 300),
      curve: const Cubic(0.18, 0.9, 0.2, 1.0),
      reverseCurve: Curves.easeInCubic,
    ),
    builder: (ctx) => _LiquidGlassSurahPickerSheet(
      currentSurah: currentSurah,
      index: index,
      surahNamesAr: surahNamesAr,
      isDark: isDark,
      backgroundColor: backgroundColor,
      surfaceColor: surfaceColor,
      textColor: textColor,
      accentColor: accentColor,
      onSelectSurah: (surahNum) {
        onSelectSurah(surahNum);
        Navigator.pop(ctx);
      },
    ),
  );
}

class _LiquidGlassSurahPickerSheet extends StatefulWidget {
  final int currentSurah;
  final ReferenceIndex index;
  final List<String> surahNamesAr;
  final bool isDark;
  final Color backgroundColor;
  final Color surfaceColor;
  final Color textColor;
  final Color accentColor;
  final ValueChanged<int> onSelectSurah;

  const _LiquidGlassSurahPickerSheet({
    required this.currentSurah,
    required this.index,
    required this.surahNamesAr,
    required this.isDark,
    required this.backgroundColor,
    required this.surfaceColor,
    required this.textColor,
    required this.accentColor,
    required this.onSelectSurah,
  });

  @override
  State<_LiquidGlassSurahPickerSheet> createState() =>
      _LiquidGlassSurahPickerSheetState();
}

class _SurahSearchEntry {
  final int num;
  final String name;
  final String normName;
  final String arabicNum;
  final String ayahCountLabel;

  const _SurahSearchEntry({
    required this.num,
    required this.name,
    required this.normName,
    required this.arabicNum,
    required this.ayahCountLabel,
  });
}

class _LiquidGlassSurahPickerSheetState
    extends State<_LiquidGlassSurahPickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  late final List<_SurahSearchEntry> _allEntries;
  late List<_SurahSearchEntry> _filtered;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _allEntries = List<_SurahSearchEntry>.generate(114, (i) {
      final num = i + 1;
      final name = widget.surahNamesAr[i];
      final count = widget.index.ayahsBySurah[num]?.length ?? 0;
      return _SurahSearchEntry(
        num: num,
        name: name,
        normName: _normalizeSearch(name),
        arabicNum: _toArabicDigits(num),
        ayahCountLabel: '${_toArabicDigits(count)} آية',
      );
    }, growable: false);
    _filtered = _allEntries;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    final norm = _normalizeSearch(value);
    setState(() {
      _query = value;
      if (norm.isEmpty) {
        _filtered = _allEntries;
      } else {
        _filtered = _allEntries.where((e) {
          return e.normName.contains(norm) ||
              e.num.toString() == norm ||
              e.arabicNum == norm;
        }).toList(growable: false);
      }
    });
  }

  static String _toArabicDigits(int number) {
    const digits = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];
    return number
        .toString()
        .split('')
        .map((c) => digits[int.parse(c)])
        .join();
  }

  static String _normalizeSearch(String input) {
    return input
        .replaceAll(RegExp(r'[\u064B-\u065F\u0670]'), '')
        .replaceAll(RegExp(r'[أإآٱ]'), 'ا')
        .replaceAll('ة', 'ه')
        .replaceAll('ى', 'ي')
        .trim();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.84,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(30),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: widget.isDark
                    ? [
                        Color.alphaBlend(
                          Colors.white.withValues(alpha: 0.08),
                          widget.backgroundColor,
                        ).withValues(alpha: 0.96),
                        widget.backgroundColor.withValues(alpha: 0.98),
                      ]
                    : [
                        Color.alphaBlend(
                          Colors.white.withValues(alpha: 0.55),
                          widget.backgroundColor,
                        ).withValues(alpha: 0.96),
                        widget.surfaceColor.withValues(alpha: 0.98),
                      ],
              ),
              border: Border.all(
                color: widget.isDark
                    ? Colors.white.withValues(alpha: 0.16)
                    : widget.accentColor.withValues(alpha: 0.30),
                width: 1.1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: widget.isDark ? 0.52 : 0.18,
                  ),
                  blurRadius: 28,
                  offset: const Offset(0, -6),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(30),
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  // Drag handle
                  Container(
                    width: 42,
                    height: 4.5,
                    decoration: BoxDecoration(
                      color: widget.textColor.withValues(alpha: 0.24),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  // Header row
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 6),
                    child: Row(
                      children: [
                        Icon(
                          Icons.auto_stories_rounded,
                          size: 20,
                          color: widget.accentColor,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'فهرس السور',
                          style: TextStyle(
                            color: widget.textColor,
                            fontFamily: 'Amiri',
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: widget.accentColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: widget.accentColor.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Text(
                            '${_toArabicDigits(filtered.length)} سورة',
                            style: TextStyle(
                              color: widget.accentColor,
                              fontFamily: 'Amiri',
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Liquid-glass search field
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                    child: Container(
                      decoration: BoxDecoration(
                        color: widget.isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : Colors.black.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: widget.accentColor.withValues(alpha: 0.25),
                        ),
                      ),
                      child: TextField(
                        controller: _searchController,
                        style: TextStyle(
                          color: widget.textColor,
                          fontFamily: 'Amiri',
                          fontSize: 16,
                        ),
                        decoration: InputDecoration(
                          hintText: 'ابحث باسم السورة أو رقمها...',
                          hintStyle: TextStyle(
                            color: widget.textColor.withValues(alpha: 0.45),
                            fontFamily: 'Amiri',
                            fontSize: 15,
                          ),
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            color: widget.accentColor,
                          ),
                          suffixIcon: _query.isNotEmpty
                              ? IconButton(
                                  icon: Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: widget.textColor.withValues(
                                      alpha: 0.55,
                                    ),
                                  ),
                                  onPressed: () {
                                    _searchController.clear();
                                    _onQueryChanged('');
                                  },
                                )
                              : null,
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                        ),
                        onChanged: _onQueryChanged,
                      ),
                    ),
                  ),
                      // Surah list
                      Expanded(
                        child: ListView.builder(
                          padding: const EdgeInsets.fromLTRB(14, 2, 14, 24),
                          itemCount: filtered.length,
                          itemExtent: 68,
                      itemBuilder: (c, idx) {
                        final entry = filtered[idx];
                        final num = entry.num;
                        final selected = num == widget.currentSurah;

                        return Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(18),
                              onTap: () => widget.onSelectSurah(num),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(18),
                                color: selected
                                    ? widget.accentColor.withValues(
                                        alpha: widget.isDark ? 0.20 : 0.14,
                                      )
                                    : (widget.isDark
                                          ? Colors.white.withValues(alpha: 0.04)
                                          : Colors.black.withValues(
                                              alpha: 0.03,
                                            )),
                                border: Border.all(
                                  color: selected
                                      ? widget.accentColor.withValues(
                                          alpha: 0.65,
                                        )
                                      : widget.textColor.withValues(
                                          alpha: 0.06,
                                        ),
                                  width: selected ? 1.2 : 0.8,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: selected
                                          ? widget.accentColor
                                          : widget.accentColor.withValues(
                                              alpha: 0.14,
                                            ),
                                    ),
                                    child: Text(
                                      entry.arabicNum,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontFamily: 'Amiri',
                                        fontWeight: FontWeight.bold,
                                        color: selected
                                            ? (widget.isDark
                                                  ? Colors.black
                                                  : Colors.white)
                                            : widget.accentColor,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          'سورة ${entry.name}',
                                          style: TextStyle(
                                            fontFamily: 'Amiri',
                                            fontSize: 17.5,
                                            height: 1.15,
                                            color: selected
                                                ? widget.accentColor
                                                : widget.textColor,
                                            fontWeight: selected
                                                ? FontWeight.bold
                                                : FontWeight.w600,
                                          ),
                                        ),
                                        Text(
                                          entry.ayahCountLabel,
                                          style: TextStyle(
                                            fontFamily: 'Amiri',
                                            fontSize: 11.5,
                                            height: 1.15,
                                            color: widget.textColor.withValues(
                                              alpha: 0.58,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (selected)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: widget.accentColor.withValues(
                                          alpha: 0.18,
                                        ),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        'الحالية',
                                        style: TextStyle(
                                          fontFamily: 'Amiri',
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.bold,
                                          color: widget.accentColor,
                                        ),
                                      ),
                                    )
                                  else
                                    Icon(
                                      Icons.arrow_forward_ios_rounded,
                                      size: 13,
                                      color: widget.textColor.withValues(
                                        alpha: 0.32,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        );
                      },
                    ),
                  ),
                  Builder(
                    builder: (ctx) => SizedBox(
                      height: MediaQuery.viewInsetsOf(ctx).bottom,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
