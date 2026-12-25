import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

/// Feature highlight pillar displayed below the 3D hero artwork on the Partner auth screen.
class PartnerAuthPillar {
  final IconData icon;
  final String title;
  final String subtitle;

  const PartnerAuthPillar({
    required this.icon,
    required this.title,
    required this.subtitle,
  });
}

/// Gradient text helper for editorial serif/sans highlights matching Master App.
class PartnerGradientText extends StatelessWidget {
  final String text;
  final Gradient gradient;
  final TextStyle style;

  const PartnerGradientText(
    this.text, {
    super.key,
    required this.gradient,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => gradient.createShader(
        Rect.fromLTWH(0, 0, bounds.width, bounds.height),
      ),
      child: Text(text, style: style),
    );
  }
}

/// Dark frosted-glass input field decoration matching Master Company Login.
InputDecoration partnerAuthInputDecoration({
  required String hint,
  required IconData prefixIcon,
  Color accentColor = const Color(0xFFA855F7),
  Widget? suffixIcon,
}) {
  return InputDecoration(
    hintText: hint,
    hintStyle: GoogleFonts.plusJakartaSans(
      fontSize: 13.5,
      color: Colors.white.withValues(alpha: 0.48),
    ),
    prefixIcon: Icon(
      prefixIcon,
      size: 19,
      color: Color.lerp(const Color(0xFFB4A9E8), accentColor, 0.25),
    ),
    suffixIcon: suffixIcon,
    filled: true,
    fillColor: const Color(0xFF0A0F29).withValues(alpha: 0.72),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: BorderSide(color: accentColor, width: 1.5),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: const BorderSide(color: Color(0xFFEF4444)),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.5),
    ),
    errorStyle: GoogleFonts.plusJakartaSans(
      fontSize: 11.5,
      color: const Color(0xFFFCA5A5),
    ),
  );
}

/// Full-width violet/accent -> cyan gradient CTA button matching Master App.
class PartnerAuthPrimaryButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool loading;
  final Color primaryAccent;
  final Color secondaryAccent;
  final VoidCallback? onPressed;

  const PartnerAuthPrimaryButton({
    super.key,
    required this.label,
    this.icon = Icons.arrow_forward_rounded,
    this.loading = false,
    this.primaryAccent = const Color(0xFF853BFF),
    this.secondaryAccent = const Color(0xFF19D5F2),
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final midColor = Color.lerp(primaryAccent, const Color(0xFF6366F1), 0.45)!;
    return MouseRegion(
      cursor: onPressed != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: GestureDetector(
        onTap: loading ? null : onPressed,
        child: Container(
          width: double.infinity,
          height: 48,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [primaryAccent, midColor, secondaryAccent],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
            ),
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: primaryAccent.withValues(alpha: 0.4),
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: loading
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Colors.white,
                  ),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 14.2,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(icon, size: 17, color: Colors.white),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Matching segmented toggle pill: "Password Login" | "Email OTP Login".
class PartnerAuthModeToggle extends StatelessWidget {
  final int activeIndex;
  final Color primaryAccent;
  final ValueChanged<int> onChanged;

  const PartnerAuthModeToggle({
    super.key,
    required this.activeIndex,
    this.primaryAccent = const Color(0xFF853BFF),
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0F28).withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SegmentBtn(
              icon: Icons.lock_outline_rounded,
              label: 'Password Login',
              active: activeIndex == 0,
              accent: primaryAccent,
              onTap: () => onChanged(0),
            ),
          ),
          Expanded(
            child: _SegmentBtn(
              icon: Icons.mail_outline_rounded,
              label: 'Email OTP Login',
              active: activeIndex == 1,
              accent: primaryAccent,
              onTap: () => onChanged(1),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final Color accent;
  final VoidCallback onTap;

  const _SegmentBtn({
    required this.icon,
    required this.label,
    required this.active,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
        decoration: BoxDecoration(
          gradient: active
              ? LinearGradient(
                  colors: [accent, const Color(0xFF6366F1)],
                )
              : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: active ? Colors.white : Colors.white70,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                  color: active ? Colors.white : Colors.white70,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Futuristic midnight-navy shell with wireframe hills, 3D artwork, and frosted
/// glass login card personalized dynamically for each White-Label Partner portal.
class PartnerAuthShell extends StatelessWidget {
  final String headerTitle;
  final String headerSubtitle;
  final String topActionLabel;
  final IconData topActionIcon;
  final VoidCallback onTopAction;
  final String? badgeLabel;
  final IconData? badgeIcon;
  final String heroLine1;
  final String heroHighlight;
  final String heroSubtitle;
  final List<PartnerAuthPillar> pillars;
  final String cardTitle;
  final String cardSubtitle;
  final String? partnerLogoUrl;
  final Color primaryAccent;
  final Color secondaryAccent;
  final Widget cardChild;

  const PartnerAuthShell({
    super.key,
    required this.headerTitle,
    required this.headerSubtitle,
    required this.topActionLabel,
    this.topActionIcon = Icons.support_agent_rounded,
    required this.onTopAction,
    this.badgeLabel,
    this.badgeIcon,
    required this.heroLine1,
    required this.heroHighlight,
    required this.heroSubtitle,
    required this.pillars,
    required this.cardTitle,
    required this.cardSubtitle,
    this.partnerLogoUrl,
    this.primaryAccent = const Color(0xFF853BFF),
    this.secondaryAccent = const Color(0xFF19D5F2),
    required this.cardChild,
  });

  @override
  Widget build(BuildContext context) {
    final sz = MediaQuery.sizeOf(context);
    final w = sz.width;
    final h = sz.height;
    final isWide = w >= 980;
    final isNarrow = w < 520;
    final isCompactH = h < 700;

    return Scaffold(
      backgroundColor: const Color(0xFF050816),
      body: SelectionArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xFF050716),
                    Color(0xFF0A0E29),
                    Color(0xFF080D22),
                  ],
                ),
              ),
            ),
            Positioned(
              left: -140,
              top: -80,
              child: _GlowBlob(
                size: 520,
                color: primaryAccent.withValues(alpha: 0.28),
              ),
            ),
            Positioned(
              right: -110,
              top: 80,
              child: _GlowBlob(
                size: 460,
                color: const Color(0xFF4F46E5).withValues(alpha: 0.22),
              ),
            ),
            Positioned(
              right: 80,
              bottom: -140,
              child: _GlowBlob(
                size: 420,
                color: secondaryAccent.withValues(alpha: 0.16),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _PartnerWireframePainter(
                    primaryAccent: primaryAccent,
                    secondaryAccent: secondaryAccent,
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: isWide ? 44 : 16,
                      vertical: isCompactH ? 8 : (isNarrow ? 12 : 18),
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1320),
                        child: Row(
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  _PartnerEmblemBadge(
                                    size: 36,
                                    logoUrl: partnerLogoUrl,
                                    primaryAccent: primaryAccent,
                                    secondaryAccent: secondaryAccent,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          headerTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: isNarrow ? 15.5 : 18.5,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                            height: 1.08,
                                          ),
                                        ),
                                        if (!isNarrow)
                                          Text(
                                            headerSubtitle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: GoogleFonts.plusJakartaSans(
                                              fontSize: 10.5,
                                              color: Colors.white.withValues(alpha: 0.68),
                                              height: 1.25,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              flex: 0,
                              child: OutlinedButton.icon(
                                onPressed: onTopAction,
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  backgroundColor: Colors.white.withValues(alpha: 0.05),
                                  side: BorderSide(
                                    color: Colors.white.withValues(alpha: 0.28),
                                  ),
                                  padding: EdgeInsets.symmetric(
                                    horizontal: isNarrow ? 10 : 18,
                                    vertical: 11,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                icon: Icon(topActionIcon, size: 15),
                                label: Text(
                                  topActionLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: isNarrow ? 11.8 : 12.8,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        isWide ? 44 : 16,
                        isWide ? 10 : 6,
                        isWide ? 44 : 16,
                        28,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1260),
                          child: isWide
                              ? Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      flex: 11,
                                      child: _buildHeroColumn(isWide, isNarrow),
                                    ),
                                    const SizedBox(width: 44),
                                    Expanded(
                                      flex: 10,
                                      child: _buildGlassCard(isNarrow, isCompactH),
                                    ),
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    _buildCompactMobileHeader(isNarrow, isCompactH),
                                    SizedBox(height: isCompactH ? 10 : 18),
                                    _buildGlassCard(isNarrow, isCompactH),
                                    const SizedBox(height: 24),
                                    _buildPillarsGrid(isNarrow),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroColumn(bool isWide, bool isNarrow) {
    final textGradient = LinearGradient(
      colors: [
        Color.lerp(const Color(0xFF9F67FF), primaryAccent, 0.35)!,
        const Color(0xFFC084FC),
        secondaryAccent,
      ],
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (badgeLabel != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: primaryAccent.withValues(alpha: 0.5)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (badgeIcon != null) ...[
                  Icon(badgeIcon, size: 15, color: secondaryAccent),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    badgeLabel!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12.2,
                      fontWeight: FontWeight.w600,
                      color: Colors.white.withValues(alpha: 0.92),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
        ],
        Text(
          heroLine1,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.fraunces(
            fontSize: heroLine1.length > 18 ? 40 : 48,
            fontWeight: FontWeight.w700,
            color: Colors.white,
            height: 1.06,
            letterSpacing: -0.8,
          ),
        ),
        PartnerGradientText(
          heroHighlight,
          gradient: textGradient,
          style: GoogleFonts.fraunces(
            fontSize: 48,
            fontWeight: FontWeight.w700,
            height: 1.08,
            letterSpacing: -0.8,
          ),
        ),
        const SizedBox(height: 14),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Text(
            heroSubtitle,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14.8,
              color: const Color(0xFFD6DEEC),
              height: 1.6,
            ),
          ),
        ),
        const SizedBox(height: 18),
        _build3DArtwork(height: 260),
        const SizedBox(height: 16),
        _buildPillarsGrid(isNarrow),
      ],
    );
  }

  Widget _build3DArtwork({required double height}) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: ShaderMask(
        shaderCallback: (rect) => const RadialGradient(
          center: Alignment.center,
          radius: 0.72,
          colors: [Colors.white, Colors.white, Colors.transparent],
          stops: [0.0, 0.72, 1.0],
        ).createShader(rect),
        blendMode: BlendMode.dstIn,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Image.asset(
            'assets/images/hero_login_3d.jpg',
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => CustomPaint(
              painter: _Partner3DVisualPainter(
                primaryAccent: primaryAccent,
                secondaryAccent: secondaryAccent,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCompactMobileHeader(bool isNarrow, bool isCompactH) {
    final textGradient = LinearGradient(
      colors: [
        Color.lerp(const Color(0xFF9F67FF), primaryAccent, 0.35)!,
        const Color(0xFFC084FC),
        secondaryAccent,
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (badgeLabel != null && !isCompactH) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: primaryAccent.withValues(alpha: 0.5)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (badgeIcon != null) ...[
                  Icon(badgeIcon, size: 13, color: secondaryAccent),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    badgeLabel!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11.2,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '$heroLine1 ',
              style: GoogleFonts.fraunces(
                fontSize: isCompactH ? 22 : (isNarrow ? 26 : 34),
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            PartnerGradientText(
              heroHighlight,
              gradient: textGradient,
              style: GoogleFonts.fraunces(
                fontSize: isCompactH ? 22 : (isNarrow ? 26 : 34),
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        if (!isCompactH) ...[
          const SizedBox(height: 8),
          Text(
            heroSubtitle,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13.4,
              color: const Color(0xFFCBD5E1),
              height: 1.5,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPillarsGrid(bool isNarrow) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final threeCols = constraints.maxWidth >= 460;
        if (!threeCols) {
          return Column(
            children: pillars
                .map(
                  (p) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        Icon(p.icon, size: 18, color: secondaryAccent),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                p.title,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                              Text(
                                p.subtitle,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11.5,
                                  color: Colors.white60,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: List.generate(pillars.length, (i) {
              final p = pillars[i];
              return Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    border: i < pillars.length - 1
                        ? Border(
                            right: BorderSide(
                              color: Colors.white.withValues(alpha: 0.14),
                            ),
                          )
                        : null,
                  ),
                  child: Column(
                    children: [
                      Icon(p.icon, size: 20, color: secondaryAccent),
                      const SizedBox(height: 6),
                      Text(
                        p.title,
                        textAlign: TextAlign.center,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        p.subtitle,
                        textAlign: TextAlign.center,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          color: Colors.white.withValues(alpha: 0.65),
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ),
        );
      },
    );
  }

  Widget _buildGlassCard(bool isNarrow, bool isCompactH) {
    return Container(
      padding: EdgeInsets.all(isNarrow ? 18 : (isCompactH ? 18 : 30)),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFF1A1E46).withValues(alpha: 0.88),
            const Color(0xFF0E1330).withValues(alpha: 0.94),
          ],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: primaryAccent.withValues(alpha: 0.48),
          width: 1.3,
        ),
        boxShadow: [
          BoxShadow(
            color: primaryAccent.withValues(alpha: 0.24),
            blurRadius: 48,
            spreadRadius: 2,
            offset: const Offset(0, 14),
          ),
          BoxShadow(
            color: secondaryAccent.withValues(alpha: 0.08),
            blurRadius: 36,
            offset: const Offset(12, 16),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: isCompactH ? 40 : 52,
            height: isCompactH ? 40 : 52,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFF11183A),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: primaryAccent.withValues(alpha: 0.55),
              ),
              boxShadow: [
                BoxShadow(
                  color: primaryAccent.withValues(alpha: 0.35),
                  blurRadius: 18,
                ),
              ],
            ),
            child: BrandLogoBadge(
              size: isCompactH ? 32 : 42,
              borderRadius: 11,
              fallbackIcon: Icons.hub_rounded,
            ),
          ),
          SizedBox(height: isCompactH ? 4 : 10),
          Text(
            cardTitle,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              fontSize: isCompactH ? 17 : 20,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              letterSpacing: 0.2,
            ),
          ),
          SizedBox(height: isCompactH ? 3 : 6),
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 1,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Colors.transparent,
                        primaryAccent.withValues(alpha: 0.6),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  cardSubtitle,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: isCompactH ? 12 : 13.2,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.88),
                  ),
                ),
              ),
              Expanded(
                child: Container(
                  height: 1,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        secondaryAccent.withValues(alpha: 0.6),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: isCompactH ? 10 : 20),
          cardChild,
        ],
      ),
    );
  }
}

class _PartnerEmblemBadge extends StatelessWidget {
  final double size;
  final String? logoUrl;
  final Color primaryAccent;
  final Color secondaryAccent;

  const _PartnerEmblemBadge({
    required this.size,
    this.logoUrl,
    required this.primaryAccent,
    required this.secondaryAccent,
  });

  @override
  Widget build(BuildContext context) {
    final hasCustomLogo = logoUrl != null && logoUrl!.trim().isNotEmpty;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [primaryAccent, secondaryAccent],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(10),
        boxShadow: [
          BoxShadow(
            color: primaryAccent.withValues(alpha: 0.35),
            blurRadius: 12,
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: hasCustomLogo
          ? Image.network(
              logoUrl!.trim(),
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const Icon(
                Icons.hub_rounded,
                size: 20,
                color: Colors.white,
              ),
            )
          : const Icon(
              Icons.hub_rounded,
              size: 20,
              color: Colors.white,
            ),
    );
  }
}

class _GlowBlob extends StatelessWidget {
  final double size;
  final Color color;

  const _GlowBlob({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color, color.withValues(alpha: 0.0)],
          ),
        ),
      ),
    );
  }
}

class _PartnerWireframePainter extends CustomPainter {
  final Color primaryAccent;
  final Color secondaryAccent;

  _PartnerWireframePainter({
    required this.primaryAccent,
    required this.secondaryAccent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final p1 = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = primaryAccent.withValues(alpha: 0.16);
    final p2 = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = secondaryAccent.withValues(alpha: 0.14);

    for (var i = 0; i < 9; i++) {
      final dy = size.height * (0.68 + i * 0.032);
      final path = Path()..moveTo(0, dy);
      for (var x = 0.0; x <= size.width; x += size.width / 16) {
        final wave = math.sin(x / size.width * math.pi * 2 + i * 0.35) * 32;
        path.lineTo(x, dy + wave);
      }
      canvas.drawPath(path, i.isEven ? p1 : p2);
    }
  }

  @override
  bool shouldRepaint(covariant _PartnerWireframePainter oldDelegate) =>
      oldDelegate.primaryAccent != primaryAccent ||
      oldDelegate.secondaryAccent != secondaryAccent;
}

class _Partner3DVisualPainter extends CustomPainter {
  final Color primaryAccent;
  final Color secondaryAccent;

  _Partner3DVisualPainter({
    required this.primaryAccent,
    required this.secondaryAccent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width * 0.48;
    final cy = size.height * 0.56;

    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, cy + 28), width: 280, height: 84),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..shader = LinearGradient(
          colors: [
            primaryAccent.withValues(alpha: 0.0),
            primaryAccent.withValues(alpha: 0.8),
            secondaryAccent.withValues(alpha: 0.8),
            secondaryAccent.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromLTWH(cx - 140, cy - 15, 280, 90)),
    );

    final base = Path()
      ..moveTo(cx, cy + 10)
      ..lineTo(cx + 108, cy + 44)
      ..lineTo(cx, cy + 78)
      ..lineTo(cx - 108, cy + 44)
      ..close();
    canvas.drawPath(
      base,
      Paint()
        ..shader = LinearGradient(
          colors: [const Color(0xFF4F46E5), primaryAccent, secondaryAccent],
        ).createShader(Rect.fromLTWH(cx - 110, cy + 10, 220, 70))
        ..style = PaintingStyle.fill,
    );

    final screen = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx, cy - 26), width: 132, height: 92),
      const Radius.circular(12),
    );
    canvas.drawRRect(
      screen,
      Paint()
        ..shader = LinearGradient(
          colors: [const Color(0xFF1E1B4B), primaryAccent, secondaryAccent],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(screen.outerRect),
    );
    canvas.drawRRect(
      screen,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..color = secondaryAccent.withValues(alpha: 0.7),
    );
  }

  @override
  bool shouldRepaint(covariant _Partner3DVisualPainter oldDelegate) =>
      oldDelegate.primaryAccent != primaryAccent ||
      oldDelegate.secondaryAccent != secondaryAccent;
}
