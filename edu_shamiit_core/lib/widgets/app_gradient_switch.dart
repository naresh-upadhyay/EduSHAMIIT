import 'package:flutter/material.dart';

/// A modern gradient toggle switch with a crisp floating white thumb and
/// distinct ON/OFF track visuals so toggles are immediately recognizable
/// across both light and dark surfaces.
class AppGradientSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final List<Color>? activeGradientColors;
  final Color? activeColor;
  final Color? activeThumbColor;
  final Color? activeTrackColor;
  final MaterialTapTargetSize? materialTapTargetSize;
  final Color? inactiveTrackColor;
  final double width;
  final double height;
  final bool showCheckIcon;
  final String? semanticsLabel;

  const AppGradientSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeGradientColors,
    this.activeColor,
    this.activeThumbColor,
    this.activeTrackColor,
    this.materialTapTargetSize,
    this.inactiveTrackColor,
    this.width = 50,
    this.height = 28,
    this.showCheckIcon = true,
    this.semanticsLabel,
  });

  List<Color> _resolveGradientColors(BuildContext context) {
    if (activeGradientColors != null && activeGradientColors!.length >= 2) {
      return activeGradientColors!;
    }
    final primary = activeColor ??
        activeTrackColor ??
        activeThumbColor ??
        Theme.of(context).colorScheme.primary;
    final hsl = HSLColor.fromColor(primary);
    final shiftedHue = (hsl.hue + 28) % 360;
    final endColor = hsl
        .withHue(shiftedHue)
        .withSaturation((hsl.saturation * 0.95).clamp(0.45, 1.0))
        .withLightness((hsl.lightness * 0.98).clamp(0.32, 0.62))
        .toColor();
    return [primary, endColor];
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isEnabled = onChanged != null;
    final gradColors = _resolveGradientColors(context);
    final offTrack = inactiveTrackColor ??
        (isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1));
    final offBorder =
        isDark ? const Color(0xFF475569) : const Color(0xFF94A3B8);
    final knobSize = height - 6;

    return Semantics(
      toggled: value,
      enabled: isEnabled,
      label: semanticsLabel,
      child: MouseRegion(
        cursor: isEnabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: isEnabled ? () => onChanged!(!value) : null,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 160),
            opacity: isEnabled ? 1.0 : 0.55,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              width: width,
              height: height,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(height / 2),
                gradient: value
                    ? LinearGradient(
                        colors: gradColors,
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      )
                    : null,
                color: value ? null : offTrack,
                border: Border.all(
                  color: value
                      ? gradColors.first.withValues(alpha: 0.25)
                      : offBorder,
                  width: 1.5,
                ),
                boxShadow: value
                    ? [
                        BoxShadow(
                          color: gradColors.first.withValues(alpha: 0.30),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : null,
              ),
              child: AnimatedAlign(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutBack,
                alignment:
                    value ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: knobSize,
                  height: knobSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: value
                        ? Colors.white
                        : (isDark ? const Color(0xFFF8FAFC) : Colors.white),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: value ? 0.22 : 0.14),
                        blurRadius: 4,
                        offset: const Offset(0, 1.5),
                      ),
                    ],
                  ),
                  child: value && showCheckIcon
                      ? Icon(
                          Icons.check_rounded,
                          size: (knobSize * 0.62).clamp(11.0, 16.0),
                          color: gradColors.first,
                        )
                      : (!value && showCheckIcon
                          ? Icon(
                              Icons.close_rounded,
                              size: (knobSize * 0.50).clamp(10.0, 13.0),
                              color: isDark
                                  ? const Color(0xFF475569)
                                  : const Color(0xFF94A3B8),
                            )
                          : null),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Drop-in gradient toggle list tile replacing SwitchListTile on feature/config views.
class AppGradientSwitchListTile extends StatelessWidget {
  final Widget? title;
  final Widget? subtitle;
  final Widget? secondary;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeColor;
  final Color? activeThumbColor;
  final Color? activeTrackColor;
  final List<Color>? activeGradientColors;
  final EdgeInsetsGeometry? contentPadding;
  final bool dense;

  const AppGradientSwitchListTile({
    super.key,
    this.title,
    this.subtitle,
    this.secondary,
    required this.value,
    required this.onChanged,
    this.activeColor,
    this.activeThumbColor,
    this.activeTrackColor,
    this.activeGradientColors,
    this.contentPadding,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: dense,
      contentPadding: contentPadding,
      leading: secondary,
      title: title,
      subtitle: subtitle,
      onTap: onChanged != null ? () => onChanged!(!value) : null,
      trailing: AppGradientSwitch(
        value: value,
        onChanged: onChanged,
        activeColor: activeColor ?? activeTrackColor ?? activeThumbColor,
        activeGradientColors: activeGradientColors,
      ),
    );
  }
}
