import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/providers/public_website_config.dart';

/// Shared helpers and branded navigation bar for all public-facing portals
/// (Home, Contact, FAQ, Help Center, User Guides, Privacy Policy, Terms, Get Started, Careers).
class PublicBrandHelper {
  static IconData resolveIcon(String? iconName, {IconData fallback = Icons.auto_awesome_outlined}) {
    switch ((iconName ?? '').trim().toLowerCase()) {
      case 'verified_user':
      case 'security':
        return Icons.verified_user_outlined;
      case 'thumb_up':
      case 'easy':
        return Icons.thumb_up_alt_outlined;
      case 'support_agent':
      case 'support':
        return Icons.support_agent_outlined;
      case 'people':
      case 'students':
        return Icons.people_outline;
      case 'how_to_reg':
      case 'attendance':
        return Icons.how_to_reg_outlined;
      case 'assignment':
      case 'exams':
        return Icons.assignment_outlined;
      case 'receipt_long':
      case 'fees':
      case 'payment':
      case 'credit_card':
        return Icons.receipt_long_outlined;
      case 'directions_bus':
      case 'transport':
        return Icons.directions_bus_outlined;
      case 'local_library':
      case 'library':
        return Icons.local_library_outlined;
      case 'rocket_launch':
        return Icons.rocket_launch_outlined;
      case 'menu_book':
        return Icons.menu_book_outlined;
      case 'lock':
        return Icons.lock_outline;
      case 'school':
        return Icons.school_outlined;
      case 'apartment':
        return Icons.apartment_outlined;
      case 'groups':
        return Icons.groups_outlined;
      case 'analytics':
      default:
        return fallback;
    }
  }

  static Color primaryColor(PublicWebsiteConfig? cfg) {
    if (cfg != null) return cfg.primaryColorValue;
    return PublicWebsiteConfig.parseColor(AppConfig.primaryAccentHex, const Color(0xFF4F46E5));
  }

  static Color secondaryColor(PublicWebsiteConfig? cfg) {
    if (cfg != null) return cfg.secondaryColorValue;
    return const Color(0xFF6366F1);
  }

  static String brandName(PublicWebsiteConfig? cfg, String? systemName) {
    if (systemName != null && systemName.trim().isNotEmpty) return systemName.trim();
    if (cfg != null && cfg.brandName.trim().isNotEmpty) return cfg.brandName.trim();
    return 'EduSHAMIIT';
  }

  static String? brandLogo(PublicWebsiteConfig? cfg, String? systemLogo) {
    if (systemLogo != null && systemLogo.trim().isNotEmpty) return systemLogo.trim();
    if (cfg?.logoUrl != null && cfg!.logoUrl!.trim().isNotEmpty) return cfg.logoUrl!.trim();
    return null;
  }

  static String resolveText(PublicWebsiteConfig? cfg, String raw, String? systemName) {
    final name = brandName(cfg, systemName);
    if (cfg != null) return cfg.resolvePlaceholders(raw, nameOverride: name);
    final email = AppConfig.contactEmail.trim().isNotEmpty ? AppConfig.contactEmail.trim() : 'support@shamiit.com';
    return raw.replaceAll(r'$name', name).replaceAll(r'$email', email);
  }

  /// Renders a remote/uploaded image URL when present, smoothly falling back to
  /// a bundled asset path, and then to a themed vector fallback container.
  static Widget buildIllustration({
    String? networkUrl,
    required String assetPath,
    required double? width,
    required double fallbackHeight,
    required IconData fallbackIcon,
    required Color accentColor,
    String? fallbackLabel,
  }) {
    final cleanedNet = (networkUrl ?? '').trim();
    Widget assetFallback() {
      return Image.asset(
        assetPath,
        width: width,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => Container(
          width: width,
          height: fallbackHeight,
          decoration: BoxDecoration(
            color: accentColor.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(fallbackIcon, size: 64, color: accentColor),
              if (fallbackLabel != null && fallbackLabel.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  fallbackLabel,
                  style: GoogleFonts.outfit(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF0F172A),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (cleanedNet.isNotEmpty) {
      return Image.network(
        AppConfig.resolveUrl(cleanedNet),
        width: width,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => assetFallback(),
      );
    }
    return assetFallback();
  }
}

class PublicBrandNavbar extends StatelessWidget {
  final String systemName;
  final String? systemLogo;
  final PublicWebsiteConfig? websiteConfig;
  final bool showDesktopLinks;
  final bool isSticky;
  final bool isDark;
  final bool showBackButton;
  final String currentPath;
  final void Function(String section)? onScrollToSection;

  const PublicBrandNavbar({
    super.key,
    required this.systemName,
    this.systemLogo,
    this.websiteConfig,
    required this.showDesktopLinks,
    this.isSticky = false,
    this.isDark = false,
    this.showBackButton = false,
    this.currentPath = '/',
    this.onScrollToSection,
  });

  @override
  Widget build(BuildContext context) {
    final primary = PublicBrandHelper.primaryColor(websiteConfig);
    final secondary = PublicBrandHelper.secondaryColor(websiteConfig);
    final name = PublicBrandHelper.brandName(websiteConfig, systemName);
    final tagline = websiteConfig?.brandTagline.trim().isNotEmpty == true
        ? websiteConfig!.brandTagline.trim()
        : 'Smart Management. Better Education.';
    final logoUrl = PublicBrandHelper.brandLogo(websiteConfig, systemLogo);

    final showCareers = websiteConfig?.isSectionVisible('careers_nav') ?? true;
    final showContact = websiteConfig?.isSectionVisible('contact_nav') ?? true;
    final showGetStarted = websiteConfig?.isSectionVisible('get_started_btn') ?? true;
    final showFeatures = websiteConfig?.isSectionVisible('trusted') ?? true;
    final showModules = websiteConfig?.isSectionVisible('modules') ?? true;
    final showBenefits = websiteConfig?.isSectionVisible('benefits') ?? true;
    final showTestimonials = websiteConfig?.isSectionVisible('testimonials') ?? true;
    final canGoBack = showBackButton && context.canPop();

    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF0B1120)
            : (isSticky ? Colors.white.withValues(alpha: 0.96) : Colors.white),
        boxShadow: isSticky
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
        border: Border(
          bottom: BorderSide(
            color: (isDark ? Colors.white12 : const Color(0xFFE2E8F0))
                .withValues(alpha: isSticky ? 0.0 : 1.0),
          ),
        ),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: showDesktopLinks ? 28 : 16,
        vertical: 12,
      ),
      child: SafeArea(
        child: Row(
          children: [
            if (canGoBack) ...[
              IconButton(
                tooltip: 'Back',
                onPressed: () => context.pop(),
                icon: Icon(
                  Icons.arrow_back_rounded,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                  size: 20,
                ),
              ),
              const SizedBox(width: 4),
            ],
            SizedBox(
              width: showDesktopLinks ? 250 : null,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: showDesktopLinks ? 250 : 260),
                child: InkWell(
                  onTap: () {
                    if (currentPath == '/' && onScrollToSection != null) {
                      onScrollToSection!('Home');
                    } else {
                      context.go('/');
                    }
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (logoUrl != null && logoUrl.isNotEmpty)
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: secondary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Image.network(
                            AppConfig.resolveUrl(logoUrl),
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => Icon(
                              Icons.school_outlined,
                              color: primary,
                              size: 20,
                            ),
                          ),
                        )
                      else
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: secondary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            Icons.school_outlined,
                            color: primary,
                            size: 20,
                          ),
                        ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.outfit(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: isDark ? Colors.white : const Color(0xFF0F172A),
                              ),
                            ),
                            Text(
                              tagline,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.outfit(
                                fontSize: 9,
                                color: isDark ? Colors.white60 : const Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (showDesktopLinks) ...[
              const SizedBox(width: 24),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _navLink(
                          context,
                          'Home',
                          active: currentPath == '/',
                          primary: primary,
                          isDark: isDark,
                          onTap: () {
                            if (currentPath == '/' && onScrollToSection != null) {
                              onScrollToSection!('Home');
                            } else {
                              context.go('/');
                            }
                          },
                        ),
                        if (showFeatures)
                          _navLink(
                            context,
                            'Features',
                            primary: primary,
                            isDark: isDark,
                            onTap: () {
                              if (currentPath == '/' && onScrollToSection != null) {
                                onScrollToSection!('Features');
                              } else {
                                context.go('/#features');
                              }
                            },
                          ),
                        if (showModules)
                          _navLink(
                            context,
                            'Modules',
                            active: currentPath == '/modules',
                            primary: primary,
                            isDark: isDark,
                            onTap: () => context.go('/modules'),
                          ),
                        if (showBenefits)
                          _navLink(
                            context,
                            'Benefits',
                            primary: primary,
                            isDark: isDark,
                            onTap: () {
                              if (currentPath == '/' && onScrollToSection != null) {
                                onScrollToSection!('Benefits');
                              } else {
                                context.go('/#benefits');
                              }
                            },
                          ),
                        if (showTestimonials)
                          _navLink(
                            context,
                            'Stories',
                            primary: primary,
                            isDark: isDark,
                            onTap: () {
                              if (currentPath == '/' && onScrollToSection != null) {
                                onScrollToSection!('Pricing');
                              } else {
                                context.go('/#pricing');
                              }
                            },
                          ),
                        if (websiteConfig?.isSectionVisible('help_center') ?? true)
                          _navLink(
                            context,
                            'Help Center',
                            active: currentPath == '/help-center',
                            primary: primary,
                            isDark: isDark,
                            onTap: () => context.go('/help-center'),
                          ),
                        if (showCareers)
                          _navLink(
                            context,
                            'Careers',
                            active: currentPath.startsWith('/careers'),
                            primary: primary,
                            isDark: isDark,
                            onTap: () => context.go('/careers'),
                          ),
                        if (showContact)
                          _navLink(
                            context,
                            'Contact Us',
                            active: currentPath == '/contact',
                            primary: primary,
                            isDark: isDark,
                            onTap: () => context.go('/contact'),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              OutlinedButton(
                onPressed: () => context.go('/login'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: isDark ? Colors.white : const Color(0xFF0F172A),
                  side: BorderSide(color: isDark ? Colors.white24 : const Color(0xFFCBD5E1)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
                child: Text('Login', style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.bold)),
              ),
              if (showGetStarted) ...[
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: () => context.go('/get-started'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primary,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  ),
                  child: Text('Get Started', style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.bold)),
                ),
              ],
            ] else ...[
              const Spacer(),
              Builder(
                builder: (ctx) => IconButton(
                  icon: Icon(Icons.menu, color: isDark ? Colors.white : const Color(0xFF0F172A)),
                  onPressed: () => Scaffold.of(ctx).openDrawer(),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _navLink(
    BuildContext context,
    String label, {
    required VoidCallback onTap,
    required Color primary,
    bool active = false,
    bool isDark = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: active
              ? primary
              : (isDark ? Colors.white70 : const Color(0xFF475569)),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text(
          label,
          style: GoogleFonts.dmSans(
            fontSize: 13,
            fontWeight: active ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
