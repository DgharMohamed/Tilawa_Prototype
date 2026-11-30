import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';

/// A morphing frosted-glass ("Liquid Glass") bottom pill inspired by Nextayah.
///
/// In idle mode it shows Search, Options/Tune, and the primary Recite button.
/// While listening it morphs into a compact, voice-reactive pastel-glow pill
/// with a stop button and subtle live position status.
class LiquidGlassReciteBar extends StatefulWidget {
  final bool isListening;
  final bool isReady;
  final bool isDark;
  final bool isLocked;
  final double audioLevel;
  final Color backgroundColor;
  final Color textColor;
  final Color accentColor;
  final String statusLabel;
  final String? errorText;
  final String? debugText;
  final bool showHintButton;
  final bool isMemorizationMode;
  final bool hideWordsInMemorization;
  final VoidCallback? onToggleHideWords;
  final VoidCallback onToggleListening;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenOptions;
  final VoidCallback? onHintPressed;

  const LiquidGlassReciteBar({
    super.key,
    required this.isListening,
    required this.isReady,
    required this.isDark,
    required this.isLocked,
    required this.audioLevel,
    required this.backgroundColor,
    required this.textColor,
    required this.accentColor,
    required this.statusLabel,
    this.errorText,
    this.debugText,
    this.showHintButton = false,
    this.isMemorizationMode = false,
    this.hideWordsInMemorization = false,
    this.onToggleHideWords,
    required this.onToggleListening,
    required this.onOpenSearch,
    required this.onOpenOptions,
    this.onHintPressed,
  });

  @override
  State<LiquidGlassReciteBar> createState() => _LiquidGlassReciteBarState();
}

class _LiquidGlassReciteBarState extends State<LiquidGlassReciteBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerController;

  @override
  void initState() {
    super.initState();
    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..repeat();
  }

  @override
  void dispose() {
    _shimmerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pillMaxWidth = widget.isListening ? 256.0 : 324.0;
    final glassBase = widget.isDark
        ? const Color(0xFF22252A).withValues(alpha: 0.72)
        : Colors.white.withValues(alpha: 0.72);
    final borderColor = widget.isDark
        ? Colors.white.withValues(alpha: widget.isListening ? 0.22 : 0.14)
        : Colors.black.withValues(alpha: widget.isListening ? 0.10 : 0.08);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.errorText != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: _GlassChip(
              isDark: widget.isDark,
              child: Text(
                widget.errorText!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        if (widget.debugText != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: _GlassChip(
              isDark: widget.isDark,
              child: Text(
                widget.debugText!,
                style: TextStyle(
                  color: widget.textColor.withValues(alpha: 0.7),
                  fontSize: 11,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 340),
          curve: Curves.easeOutCubic,
          constraints: BoxConstraints(maxWidth: pillMaxWidth, minHeight: 54),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: widget.isDark ? 0.36 : 0.10,
                ),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
              if (widget.isListening)
                BoxShadow(
                  color: const Color(0xFFD8B4FE).withValues(
                    alpha: (0.20 + widget.audioLevel * 0.28).clamp(0.15, 0.48),
                  ),
                  blurRadius: 22 + widget.audioLevel * 14,
                  spreadRadius: 1,
                ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(30),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
              child: AnimatedBuilder(
                animation: _shimmerController,
                builder: (context, child) {
                  final t = _shimmerController.value * 2 * math.pi;
                  final levelBoost =
                      (0.16 + widget.audioLevel * 0.24).clamp(0.16, 0.40);

                  return Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: widget.isListening ? 10 : 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: glassBase,
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(color: borderColor, width: 1.0),
                      gradient: widget.isListening
                          ? LinearGradient(
                              begin: Alignment(
                                math.cos(t) * 0.85,
                                math.sin(t) * 0.5,
                              ),
                              end: Alignment(
                                -math.cos(t) * 0.85,
                                -math.sin(t) * 0.5,
                              ),
                              colors: [
                                const Color(0xFFFBCFE8)
                                    .withValues(alpha: levelBoost),
                                const Color(0xFFDDD6FE)
                                    .withValues(alpha: levelBoost * 0.85),
                                const Color(0xFFBAE6FD)
                                    .withValues(alpha: levelBoost * 0.75),
                              ],
                            )
                          : LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.white.withValues(
                                  alpha: widget.isDark ? 0.08 : 0.55,
                                ),
                                Colors.white.withValues(
                                  alpha: widget.isDark ? 0.02 : 0.20,
                                ),
                              ],
                            ),
                    ),
                    child: child,
                  );
                },
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 240),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  child: widget.isListening
                      ? _buildListeningContent()
                      : _buildIdleContent(),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildIdleContent() {
    final iconColor = widget.textColor.withValues(alpha: 0.78);
    return Row(
      key: const ValueKey('idle_pill'),
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _PillIconButton(
          tooltip: 'بحث واختيار السورة',
          icon: Icons.search_rounded,
          color: iconColor,
          onTap: widget.onOpenSearch,
        ),
        _PillIconButton(
          tooltip: 'خيارات القراءة والمحرك',
          icon: Icons.menu_rounded,
          color: iconColor,
          onTap: widget.onOpenOptions,
        ),
        if (widget.isMemorizationMode && widget.onToggleHideWords != null)
          _PillIconButton(
            tooltip: widget.hideWordsInMemorization
                ? 'إظهار الكلمات'
                : 'إخفاء الكلمات',
            icon: widget.hideWordsInMemorization
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            color: widget.accentColor,
            onTap: widget.onToggleHideWords!,
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Material(
              color: widget.isReady
                  ? (widget.isDark
                      ? widget.accentColor.withValues(alpha: 0.22)
                      : widget.textColor.withValues(alpha: 0.06))
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(22),
              child: InkWell(
                borderRadius: BorderRadius.circular(22),
                onTap: widget.isReady ? widget.onToggleListening : null,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.mic_rounded,
                        size: 19,
                        color: widget.isReady
                            ? widget.textColor
                            : widget.textColor.withValues(alpha: 0.35),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'تلاوة',
                        style: TextStyle(
                          color: widget.isReady
                              ? widget.textColor
                              : widget.textColor.withValues(alpha: 0.35),
                          fontFamily: 'Amiri',
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          height: 1.1,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildListeningContent() {
    return Row(
      key: const ValueKey('listening_pill'),
      children: [
        GestureDetector(
          onTap: widget.onToggleListening,
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.textColor.withValues(alpha: 0.10),
            ),
            child: Center(
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: widget.textColor,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 8.0 + widget.audioLevel * 5.0,
                height: 8.0 + widget.audioLevel * 5.0,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.isLocked
                      ? const Color(0xFF16A34A)
                      : widget.accentColor,
                  boxShadow: [
                    BoxShadow(
                      color: (widget.isLocked
                              ? const Color(0xFF16A34A)
                              : widget.accentColor)
                          .withValues(
                        alpha: (0.35 + widget.audioLevel * 0.55).clamp(0.2, 0.95),
                      ),
                      blurRadius: 5 + widget.audioLevel * 9,
                      spreadRadius: widget.audioLevel * 3.5,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.statusLabel,
                  style: TextStyle(
                    color: widget.textColor,
                    fontFamily: 'Amiri',
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        if (widget.isMemorizationMode)
          _PillIconButton(
            tooltip: 'كشف الكلمة التالية كـتلميح',
            icon: Icons.visibility_outlined,
            color: widget.accentColor,
            onTap: () {
              if (widget.onHintPressed != null) {
                widget.onHintPressed!();
              } else if (widget.onToggleHideWords != null) {
                widget.onToggleHideWords!();
              }
            },
          ),
      ],
    );
  }
}

class _PillIconButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _PillIconButton({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(9),
          child: Icon(icon, size: 20, color: color),
        ),
      ),
    );
  }
}

class _GlassChip extends StatelessWidget {
  final bool isDark;
  final Widget child;

  const _GlassChip({required this.isDark, required this.child});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: (isDark ? Colors.black : Colors.white)
                .withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(14),
          ),
          child: child,
        ),
      ),
    );
  }
}
