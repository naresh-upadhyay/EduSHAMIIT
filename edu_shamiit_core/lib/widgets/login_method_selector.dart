import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Shared SHAMIIT brand logo square badge rendered from bundled assets,
/// falling back cleanly when tested or missing an asset bundle.
class BrandLogoBadge extends StatelessWidget {
  final double size;
  final double borderRadius;
  final IconData fallbackIcon;
  final Color? fallbackGradientEnd;

  const BrandLogoBadge({
    super.key,
    this.size = 42,
    this.borderRadius = 12,
    this.fallbackIcon = Icons.public_rounded,
    this.fallbackGradientEnd,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final endColor =
        fallbackGradientEnd ?? Color.lerp(primary, const Color(0xFF059669), 0.45) ?? primary;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        'assets/images/shamiit_logo.png',
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [primary, endColor]),
            borderRadius: BorderRadius.circular(borderRadius),
          ),
          child: Icon(
            fallbackIcon,
            color: Colors.white,
            size: size * 0.5,
          ),
        ),
      ),
    );
  }
}

/// Password vs Email OTP segmented switcher matching the School/Institute Admin portal.
class LoginMethodSelector extends StatelessWidget {
  final int activeTab;
  final ValueChanged<int> onChanged;

  const LoginMethodSelector({
    super.key,
    required this.activeTab,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    Widget buildTab({
      required int index,
      required IconData icon,
      required String label,
    }) {
      final selected = activeTab == index;
      return Expanded(
        child: InkWell(
          onTap: () => onChanged(index),
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: selected
                  ? primary.withValues(alpha: isDark ? 0.2 : 0.1)
                  : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC)),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected
                    ? primary
                    : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                width: selected ? 1.5 : 1,
              ),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: selected
                        ? primary
                        : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    label,
                    style: GoogleFonts.dmSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: selected
                          ? primary
                          : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        buildTab(
          index: 0,
          icon: Icons.lock_outline_rounded,
          label: 'Password Login',
        ),
        const SizedBox(width: 12),
        buildTab(
          index: 1,
          icon: Icons.mark_email_read_outlined,
          label: 'Email OTP Login',
        ),
      ],
    );
  }
}
