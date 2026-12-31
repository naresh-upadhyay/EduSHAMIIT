import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_config.dart';
import '../services/api_service.dart';
import '../services/tenant_domain_service.dart';
import 'institute_section_renderer.dart';
import '../screens/live_chat/widgets/public_support_chat_widget.dart';
import '../widgets/public_support_shell.dart';
import 'institute_website_models.dart';
import 'institute_website_provider.dart';

/// Design tokens harmonized with all 65 Greenwood Public School UI mockups
/// while respecting dynamic DB theme colors.
class WebsiteColors {
  static const Color navyDark = Color(0xFF0A2458);
  static const Color utilityBlue = Color(0xFF0B3A82);
  static const Color primaryBlue = Color(0xFF1D63DC);
  static const Color softBlueBg = Color(0xFFEEF4FF);
  static const Color pageBg = Color(0xFFF4F7FC);
  static const Color border = Color(0xFFDDE6F2);
  static const Color textDark = Color(0xFF0F172A);
  static const Color textMuted = Color(0xFF526075);
  static const Color amber = Color(0xFFF59E0B);
  static const Color emerald = Color(0xFF10B981);
}

/// Renders dynamic Markdown/HTML-stripped rich text cleanly with bold (`**text**`),
/// italic (`*text*`), headings (`#`), bullets (`- `), and automatic `{keyword}` localization.
class WebsiteFormattedText extends ConsumerWidget {
  final String text;
  final InstituteWebsiteBundle? bundle;
  final TextStyle? baseStyle;
  final TextAlign textAlign;
  final int? maxLines;

  const WebsiteFormattedText({
    super.key,
    required this.text,
    this.bundle,
    this.baseStyle,
    this.textAlign = TextAlign.start,
    this.maxLines,
  });

  List<InlineSpan> _parseInlineSpans(String line, TextStyle style) {
    final spans = <InlineSpan>[];
    final rx = RegExp(r'\*\*(.+?)\*\*|\*(.+?)\*');
    var last = 0;
    for (final m in rx.allMatches(line)) {
      if (m.start > last) {
        spans.add(TextSpan(text: line.substring(last, m.start), style: style));
      }
      if (m.group(1) != null) {
        spans.add(TextSpan(text: m.group(1), style: style.copyWith(fontWeight: FontWeight.w800)));
      } else if (m.group(2) != null) {
        spans.add(TextSpan(text: m.group(2), style: style.copyWith(fontStyle: FontStyle.italic)));
      }
      last = m.end;
    }
    if (last < line.length) {
      spans.add(TextSpan(text: line.substring(last), style: style));
    }
    if (spans.isEmpty) spans.add(TextSpan(text: line, style: style));
    return spans;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final effBundle = bundle ?? ref.watch(instituteWebsiteProvider).valueOrNull;
    var clean = text.replaceAll(r'\n', '\n').replaceAll(RegExp(r'<[^>]*>'), '');
    if (effBundle != null) {
      clean = effBundle.localizeText(clean);
    }
    clean = clean.trim();
    if (clean.isEmpty) return const SizedBox.shrink();

    final effectiveStyle = baseStyle ??
        const TextStyle(fontSize: 14, color: WebsiteColors.textDark, height: 1.65);

    if (maxLines != null) {
      final flat = clean.replaceAll(RegExp(r'\*\*|\*|^#{1,4}\s+', multiLine: true), '');
      return Text(
        flat,
        style: effectiveStyle,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      );
    }

    final lines = clean.split('\n');
    final spans = <InlineSpan>[];
    for (int i = 0; i < lines.length; i++) {
      var ln = lines[i];
      TextStyle lineStyle = effectiveStyle;
      if (ln.startsWith('### ')) {
        ln = ln.substring(4);
        lineStyle = effectiveStyle.copyWith(fontSize: (effectiveStyle.fontSize ?? 14) + 2, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark);
      } else if (ln.startsWith('## ')) {
        ln = ln.substring(3);
        lineStyle = effectiveStyle.copyWith(fontSize: (effectiveStyle.fontSize ?? 14) + 3, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark);
      } else if (ln.startsWith('# ')) {
        ln = ln.substring(2);
        lineStyle = effectiveStyle.copyWith(fontSize: (effectiveStyle.fontSize ?? 14) + 5, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark);
      } else if (ln.startsWith('- ') || ln.startsWith('* ')) {
        ln = '•  ${ln.substring(2)}';
      }
      spans.addAll(_parseInlineSpans(ln, lineStyle));
      if (i < lines.length - 1) spans.add(const TextSpan(text: '\n'));
    }

    return Text.rich(
      TextSpan(children: spans, style: effectiveStyle),
      textAlign: textAlign,
    );
  }
}

Future<void> openWebsiteDocumentUrl(BuildContext context, String rawUrl) async {
  final resolved = resolveWebsiteMediaUrl(rawUrl, AppConfig.baseUrl);
  if (resolved.isEmpty) return;
  final uri = Uri.tryParse(resolved);
  if (uri == null) return;
  try {
    await launchUrl(uri, mode: LaunchMode.platformDefault);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Document link: $resolved')),
      );
    }
  }
}

/// Renders a dynamic DB image (`/api/v1/public/media-asset/...` or full URL)
/// with bundled asset fallback (`assets/images/public_ui/<filename>`).
class WebsiteMediaImage extends StatelessWidget {
  final String? url;
  final String? fallbackAsset;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final Color? placeholderBg;
  final IconData placeholderIcon;

  const WebsiteMediaImage({
    super.key,
    required this.url,
    this.fallbackAsset,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.placeholderBg,
    this.placeholderIcon = Icons.image_outlined,
  });

  @override
  Widget build(BuildContext context) {
    final assetName = extractWebsiteAssetFilename(url) ?? extractWebsiteAssetFilename(fallbackAsset);
    final resolvedUrl = resolveWebsiteMediaUrl(url, AppConfig.baseUrl);

    Widget assetFallback() {
      if (assetName != null && assetName.isNotEmpty) {
        return Image.asset(
          'assets/images/public_ui/$assetName',
          width: width,
          height: height,
          fit: fit,
          errorBuilder: (_, __, ___) => _emptyBox(),
        );
      }
      return _emptyBox();
    }

    Widget img;
    if (resolvedUrl.startsWith('http://') || resolvedUrl.startsWith('https://')) {
      img = Image.network(
        resolvedUrl,
        width: width,
        height: height,
        fit: fit,
        loadingBuilder: (_, child, progress) => progress == null ? child : assetFallback(),
        errorBuilder: (_, __, ___) => assetFallback(),
      );
    } else if (resolvedUrl.startsWith('assets/')) {
      img = Image.asset(
        resolvedUrl,
        width: width,
        height: height,
        fit: fit,
        errorBuilder: (_, __, ___) => assetFallback(),
      );
    } else {
      img = assetFallback();
    }

    if (borderRadius != null) {
      return ClipRRect(borderRadius: borderRadius!, child: img);
    }
    return img;
  }

  Widget _emptyBox() {
    return Container(
      width: width,
      height: height,
      color: placeholderBg ?? const Color(0xFFE8EEF8),
      alignment: Alignment.center,
      child: Icon(placeholderIcon, color: WebsiteColors.primaryBlue.withValues(alpha: 0.45), size: 32),
    );
  }
}

class WebsiteSectionHeading extends StatelessWidget {
  final String? eyebrow;
  final String title;
  final String? subtitle;
  final TextAlign textAlign;
  final Color? accentColor;
  final Widget? trailing;

  const WebsiteSectionHeading({
    super.key,
    this.eyebrow,
    required this.title,
    this.subtitle,
    this.textAlign = TextAlign.start,
    this.accentColor,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final accent = accentColor ?? WebsiteColors.primaryBlue;
    final align = textAlign == TextAlign.center ? CrossAxisAlignment.center : CrossAxisAlignment.start;

    final col = Column(
      crossAxisAlignment: align,
      children: [
        if (eyebrow != null && eyebrow!.trim().isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xFFE5EFFD),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              eyebrow!,
              style: TextStyle(
                color: accent,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        Text(
          title,
          textAlign: textAlign,
          style: const TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w900,
            color: WebsiteColors.navyDark,
            height: 1.18,
            letterSpacing: -0.4,
          ),
        ),
        if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            subtitle!,
            textAlign: textAlign,
            style: const TextStyle(
              fontSize: 14.5,
              color: WebsiteColors.textMuted,
              height: 1.55,
            ),
          ),
        ],
      ],
    );

    if (trailing == null) return col;
    final screenW = MediaQuery.sizeOf(context).width;
    if (screenW < 680) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [col, const SizedBox(height: 14), trailing!],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(child: col),
        const SizedBox(width: 24),
        trailing!,
      ],
    );
  }
}

class InstituteWebsiteShell extends ConsumerStatefulWidget {
  final String currentPath;
  final Widget child;
  final InstituteWebsiteBundle? overrideBundle;

  const InstituteWebsiteShell({
    super.key,
    required this.currentPath,
    required this.child,
    this.overrideBundle,
  });

  @override
  ConsumerState<InstituteWebsiteShell> createState() => _InstituteWebsiteShellState();
}

class _InstituteWebsiteShellState extends ConsumerState<InstituteWebsiteShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final ScrollController _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _trackPageView(widget.currentPath);
    });
  }

  @override
  void didUpdateWidget(covariant InstituteWebsiteShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentPath != widget.currentPath) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(0);
      }
      _trackPageView(widget.currentPath);
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _trackPageView(String path) async {
    if (widget.overrideBundle != null) return;
    try {
      await ApiService().post('/v1/public/analytics/event', {
        'event_type': 'page_view',
        'page_path': path,
        'device_type': MediaQuery.maybeOf(context)?.size.width != null && MediaQuery.of(context).size.width < 768
            ? 'mobile'
            : 'desktop',
        'campus_id': ref.read(instituteCampusIdProvider),
      });
    } catch (_) {}
  }

  Uri? _safeRouterUri(BuildContext context) {
    try {
      return GoRouterState.of(context).uri;
    } catch (_) {
      return null;
    }
  }

  void _navigate(String routePath) {
    if (routePath.startsWith('http://') || routePath.startsWith('https://')) {
      openWebsiteDocumentUrl(context, routePath);
      return;
    }
    var normalized = routePath.startsWith('/') ? routePath : '/$routePath';
    if (normalized == '/') {
      final routerUri = _safeRouterUri(context);
      final inPreview = routerUri?.queryParameters['preview'] == '1' ||
          Uri.base.queryParameters['preview'] == '1' ||
          (widget.currentPath.isNotEmpty && widget.currentPath != '/');
      if (inPreview) {
        normalized = '/?preview=1';
      }
    }
    context.go(normalized);
  }

  @override
  Widget build(BuildContext context) {
    final asyncBundle = widget.overrideBundle != null ? null : ref.watch(instituteWebsiteProvider);
    final bundle = widget.overrideBundle ??
        asyncBundle?.valueOrNull ??
        InstituteWebsiteBundle(
          institute: const InstituteInfo(id: '', name: '', code: ''),
          theme: const InstituteThemeConfig(),
          navigation: InstituteWebsiteBundle.fallbackStructuralNav,
        );

    final primary = bundle.theme.primary;
    final primaryDark = bundle.theme.primaryDark;
    final navTree = bundle.navigation.isNotEmpty ? bundle.navigation : InstituteWebsiteBundle.fallbackStructuralNav;

    return Title(
      color: primary,
      title: bundle.effectiveTabTitle,
      child: Theme(
        data: ThemeData(
          useMaterial3: true,
          brightness: Brightness.light,
          colorScheme: ColorScheme.light(
            primary: primary,
            secondary: bundle.theme.secondary,
            surface: Colors.white,
          ),
          scaffoldBackgroundColor: WebsiteColors.pageBg,
          cardColor: Colors.white,
          dividerColor: WebsiteColors.border,
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: const Color(0xFFF8FAFC),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
            hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13, fontWeight: FontWeight.w400),
            labelStyle: const TextStyle(color: WebsiteColors.textMuted, fontSize: 13, fontWeight: FontWeight.w600),
            floatingLabelStyle: TextStyle(color: primary, fontSize: 12.5, fontWeight: FontWeight.w700),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFD8E2EE)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFD8E2EE)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: primary, width: 1.5),
            ),
          ),
          elevatedButtonTheme: ElevatedButtonThemeData(
            style: ElevatedButton.styleFrom(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              elevation: 0,
            ),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              side: const BorderSide(color: Color(0xFFCBD5E1)),
              foregroundColor: WebsiteColors.navyDark,
            ),
          ),
          chipTheme: ChipThemeData(
            backgroundColor: Colors.white,
            selectedColor: primary,
            secondarySelectedColor: primary,
            disabledColor: const Color(0xFFF1F5F9),
            labelStyle: const TextStyle(color: WebsiteColors.navyDark, fontWeight: FontWeight.w600, fontSize: 13),
            secondaryLabelStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
            side: const BorderSide(color: WebsiteColors.border),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          ),
        ),
        child: Scaffold(
          key: _scaffoldKey,
          backgroundColor: WebsiteColors.pageBg,
      drawer: _MobileWebsiteDrawer(
        bundle: bundle,
        navItems: navTree,
        currentPath: widget.currentPath,
        onNavigate: (r) {
          Navigator.of(context).pop();
          _navigate(r);
        },
      ),
      body: Stack(
        children: [
          Column(
            children: [
              _TopUtilityBar(bundle: bundle, primaryDark: primaryDark, onNavigate: _navigate),
              _StickyMainNavBar(
                bundle: bundle,
                navItems: navTree,
                currentPath: widget.currentPath,
                primary: primary,
                primaryDark: primaryDark,
                onNavigate: _navigate,
                onOpenDrawer: () => _scaffoldKey.currentState?.openDrawer(),
              ),
              Expanded(
                child: SingleChildScrollView(
                  controller: _scrollCtrl,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      widget.child,
                      _WebsiteFooter(bundle: bundle, primary: primary, primaryDark: primaryDark, onNavigate: _navigate),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (widget.overrideBundle != null || !PublicSupportShell.isPresentIn(context))
            Positioned(
              right: 20,
              bottom: 20 + MediaQuery.viewInsetsOf(context).bottom,
              child: Material(
                type: MaterialType.transparency,
                child: PublicSupportChatWidget(
                  currentPath: widget.currentPath,
                  previewMode: widget.overrideBundle != null,
                ),
              ),
            ),
        ],
      ),
    ),
      ),
    );
  }
}

class WebsiteLabeledField extends StatelessWidget {
  final String label;
  final bool required;
  final Widget child;
  const WebsiteLabeledField({
    super.key,
    required this.label,
    this.required = false,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 5),
          child: Text.rich(
            TextSpan(
              text: label,
              style: const TextStyle(
                fontSize: 12.2,
                fontWeight: FontWeight.w700,
                color: WebsiteColors.navyDark,
              ),
              children: required
                  ? const [TextSpan(text: ' *', style: TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.w800))]
                  : const [],
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// Safe 2-column responsive form pair using MediaQuery instead of LayoutBuilder
/// so EditableText/TextField never calls markNeedsLayout inside flushLayout.
class WebsiteFormPair extends StatelessWidget {
  final Widget left;
  final Widget right;
  final double breakpoint;
  final double spacing;

  const WebsiteFormPair({
    super.key,
    required this.left,
    required this.right,
    this.breakpoint = 740,
    this.spacing = 11,
  });

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    if (w >= breakpoint) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: left),
          SizedBox(width: spacing),
          Expanded(child: right),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [left, SizedBox(height: spacing), right],
    );
  }
}

/// Safe 3-column responsive form row using MediaQuery instead of LayoutBuilder.
class WebsiteFormTriple extends StatelessWidget {
  final Widget first;
  final Widget second;
  final Widget third;
  final double breakpoint;
  final double spacing;

  const WebsiteFormTriple({
    super.key,
    required this.first,
    required this.second,
    required this.third,
    this.breakpoint = 860,
    this.spacing = 10,
  });

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    if (w >= breakpoint) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: first),
          SizedBox(width: spacing),
          Expanded(child: second),
          SizedBox(width: spacing),
          Expanded(child: third),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [first, SizedBox(height: spacing), second, SizedBox(height: spacing), third],
    );
  }
}

class _TopUtilityBar extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final Color primaryDark;
  final void Function(String) onNavigate;

  const _TopUtilityBar({required this.bundle, required this.primaryDark, required this.onNavigate});

  @override
  Widget build(BuildContext context) {
    if (!bundle.theme.utilityBarEnabled) {
      return const SizedBox.shrink();
    }
    final info = bundle.institute;
    final links = bundle.theme.portalLoginLinks;
    final utilityCustom = bundle.menuLinks('utility');
    final w = MediaQuery.of(context).size.width;
    final isCompact = w < 860;

    return Container(
      width: double.infinity,
      color: primaryDark,
      padding: EdgeInsets.symmetric(horizontal: w > 1320 ? 40 : 18, vertical: 7),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (info.address.isNotEmpty)
                      _UtilityInfoChip(icon: Icons.location_on_rounded, text: info.address),
                    if (info.phone.isNotEmpty && !isCompact)
                      _UtilityInfoChip(icon: Icons.phone_rounded, text: info.phone),
                    if (info.email.isNotEmpty && !isCompact)
                      _UtilityInfoChip(icon: Icons.mail_outline_rounded, text: info.email),
                  ],
                ),
              ),
              if (!isCompact)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (utilityCustom.isNotEmpty) ...[
                      for (int i = 0; i < utilityCustom.take(4).length; i++) ...[
                        if (i > 0) _divider(),
                        _UtilityLink(
                          label: utilityCustom[i].$1,
                          onTap: () => onNavigate(utilityCustom[i].$2),
                        ),
                      ],
                    ] else
                      _UtilityLink(
                        label: 'Login',
                        onTap: () => onNavigate(
                          (links['login'] ?? links['portal_login'] ?? links['staff_login'] ?? '/login').toString(),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _divider() => const Padding(
        padding: EdgeInsets.symmetric(horizontal: 10),
        child: Text('|', style: TextStyle(color: Colors.white38, fontSize: 12)),
      );
}

class _UtilityInfoChip extends StatelessWidget {
  final IconData icon;
  final String text;
  const _UtilityInfoChip({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: Colors.white70),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w500),
          ),
        ),
      ],
    );
  }
}

class _UtilityLink extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _UtilityLink({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Text(
        label,
        style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _StickyMainNavBar extends ConsumerWidget {
  final InstituteWebsiteBundle bundle;
  final List<WebsiteNavItem> navItems;
  final String currentPath;
  final Color primary;
  final Color primaryDark;
  final void Function(String) onNavigate;
  final VoidCallback onOpenDrawer;

  const _StickyMainNavBar({
    required this.bundle,
    required this.navItems,
    required this.currentPath,
    required this.primary,
    required this.primaryDark,
    required this.onNavigate,
    required this.onOpenDrawer,
  });

  bool _isActive(WebsiteNavItem item) {
    final p = currentPath.toLowerCase().trim();
    final r = item.routePath.toLowerCase().trim();
    if (r == '/' || r.isEmpty) {
      return item.label.toLowerCase() == 'home' && (p == '/' || p.isEmpty);
    }
    return p == r || p.startsWith('$r/');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final w = MediaQuery.of(context).size.width;
    final isMobile = w < 1060;
    final isHome = currentPath == '/' || currentPath.isEmpty;
    final ctaRoute = bundle.theme.headerCtaRoute;
    final showTagline = bundle.theme.websiteOptions['show_tagline'] != false;
    final showApplyBtn = bundle.theme.websiteOptions['show_apply_btn'] != false;
    final navBg = parseWebsiteHexColor(
      (bundle.theme.headerLayout['background_color'] ?? '#FFFFFF').toString(),
      Colors.white,
    );
    final visibleNav = navItems
        .where((n) => n.routePath != ctaRoute && n.label.toLowerCase() != 'apply now')
        .toList();

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: navBg,
        border: const Border(bottom: BorderSide(color: WebsiteColors.border)),
        boxShadow: [
          BoxShadow(
            color: primaryDark.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: EdgeInsets.symmetric(horizontal: w > 1320 ? 40 : (w < 480 ? 12 : 18), vertical: 10),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: Row(
            children: [
              // Brand Crest + Name + Tagline (flexible on compact viewports so mobile header never overflows)
              Flexible(
                flex: isMobile ? 1 : 0,
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: isMobile ? null : 1.0,
                  child: InkWell(
                    onTap: () => onNavigate('/'),
                    borderRadius: BorderRadius.circular(10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        WebsiteMediaImage(
                          url: bundle.displayLogoUrl,
                          fallbackAsset: 'brand_crest_logo.png',
                          width: w < 480 ? 34 : (isMobile ? 38 : 44),
                          height: w < 480 ? 34 : (isMobile ? 38 : 44),
                          fit: BoxFit.contain,
                          borderRadius: BorderRadius.circular(10),
                          placeholderIcon: Icons.shield_rounded,
                        ),
                        SizedBox(width: w < 480 ? 7 : 10),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                bundle.displayBrandName.isNotEmpty ? bundle.displayBrandName : 'Institute Portal',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: w < 480 ? 13.5 : (isMobile ? 14.5 : 16.5),
                                  fontWeight: FontWeight.w900,
                                  color: primaryDark,
                                  letterSpacing: -0.3,
                                ),
                              ),
                              if (showTagline && bundle.displayTagline.isNotEmpty)
                                Text(
                                  bundle.displayTagline,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: WebsiteColors.textMuted,
                                    fontWeight: FontWeight.w500,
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
              if (!isMobile) ...[
                const SizedBox(width: 14),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: visibleNav.map((item) {
                    final active = _isActive(item);
                    final usePill = active && !isHome;
                    final useUnderline = active && isHome;

                    final labelWidget = Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: usePill ? 12 : 9,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: usePill ? primary : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        border: useUnderline
                            ? Border(bottom: BorderSide(color: primary, width: 2.5))
                            : null,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            item.label,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                              color: usePill
                                  ? Colors.white
                                  : (active ? primary : WebsiteColors.textDark),
                            ),
                          ),
                          if (item.children.isNotEmpty) ...[
                            const SizedBox(width: 2),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 16,
                              color: usePill ? Colors.white : WebsiteColors.textMuted,
                            ),
                          ],
                        ],
                      ),
                    );

                    if (item.children.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: InkWell(
                          onTap: () => onNavigate(item.routePath),
                          borderRadius: BorderRadius.circular(8),
                          child: labelWidget,
                        ),
                      );
                    }

                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: PopupMenuButton<String>(
                        tooltip: item.label,
                        offset: const Offset(0, 42),
                        elevation: 8,
                        color: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: const BorderSide(color: WebsiteColors.border),
                        ),
                        onSelected: onNavigate,
                        itemBuilder: (_) => item.children.map((child) {
                          final isSelected = currentPath.toLowerCase() == child.routePath.toLowerCase();
                          return PopupMenuItem<String>(
                            value: child.routePath,
                            height: 40,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              decoration: BoxDecoration(
                                color: isSelected ? const Color(0xFFEAF2FF) : Colors.transparent,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    resolveWebsiteIcon(child.iconName),
                                    size: 17,
                                    color: isSelected ? primary : primaryDark,
                                  ),
                                  const SizedBox(width: 10),
                                  Text(
                                    child.label,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                      color: isSelected ? primary : WebsiteColors.textDark,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                        child: labelWidget,
                      ),
                    );
                  }).toList(),
                      ),
                    ),
                  ),
                ),
                if (showApplyBtn) ...[
                  const SizedBox(width: 12),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [primary, primaryDark]),
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: [
                        BoxShadow(
                          color: primary.withValues(alpha: 0.25),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: ElevatedButton(
                      onPressed: () => onNavigate(ctaRoute),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        shadowColor: Colors.transparent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
                        shape: const StadiumBorder(),
                      ),
                      child: Text(
                        bundle.theme.headerCtaLabel,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ] else ...[
                if (showApplyBtn) ...[
                  const SizedBox(width: 6),
                  ElevatedButton(
                    onPressed: () => onNavigate(ctaRoute),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: primary,
                      foregroundColor: Colors.white,
                      padding: EdgeInsets.symmetric(horizontal: w < 480 ? 10 : 12, vertical: 9),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: const StadiumBorder(),
                    ),
                    child: Text(bundle.theme.headerCtaLabel, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
                ],
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.menu_rounded, color: primaryDark),
                  onPressed: onOpenDrawer,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileWebsiteDrawer extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final List<WebsiteNavItem> navItems;
  final String currentPath;
  final void Function(String) onNavigate;

  const _MobileWebsiteDrawer({
    required this.bundle,
    required this.navItems,
    required this.currentPath,
    required this.onNavigate,
  });

  @override
  Widget build(BuildContext context) {
    final primaryDark = bundle.theme.primaryDark;
    final links = bundle.theme.portalLoginLinks;

    return Drawer(
      child: Column(
        children: [
          Container(
            width: double.infinity,
            color: primaryDark,
            padding: const EdgeInsets.fromLTRB(20, 44, 20, 20),
            child: Row(
              children: [
                WebsiteMediaImage(
                  url: bundle.displayLogoUrl,
                  fallbackAsset: 'brand_crest_logo.png',
                  width: 40,
                  height: 40,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(bundle.displayBrandName, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16)),
                      Text(bundle.displayTagline, style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                for (final item in navItems)
                  if (item.children.isEmpty)
                    ListTile(
                      selected: currentPath == item.routePath,
                      title: Text(item.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                      onTap: () => onNavigate(item.routePath),
                    )
                  else
                    ExpansionTile(
                      initiallyExpanded: currentPath.startsWith(item.routePath),
                      title: Text(item.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                      children: item.children
                          .map(
                            (c) => ListTile(
                              dense: true,
                              leading: Icon(resolveWebsiteIcon(c.iconName), size: 18, color: primaryDark),
                              title: Text(c.label),
                              selected: currentPath == c.routePath,
                              onTap: () => onNavigate(c.routePath),
                            ),
                          )
                          .toList(),
                    ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.login_rounded),
                  title: const Text('Login'),
                  onTap: () => onNavigate(
                    (links['login'] ?? links['portal_login'] ?? links['staff_login'] ?? '/login').toString(),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Propagates exact main column width down the public portal tree without
/// triggering LayoutBuilder rebuilds inside flushLayout or async Image streams.
class WebsiteAvailableWidth extends InheritedWidget {
  final double width;
  const WebsiteAvailableWidth({super.key, required this.width, required super.child});

  static double of(BuildContext context) {
    final w = context.dependOnInheritedWidgetOfExactType<WebsiteAvailableWidth>()?.width;
    if (w != null && w > 0) return w;
    final screenW = MediaQuery.sizeOf(context).width;
    return math.min(screenW - 36.0, 1280.0).clamp(240.0, 1280.0);
  }

  @override
  bool updateShouldNotify(WebsiteAvailableWidth oldWidget) => oldWidget.width != width;
}

class WebsiteResponsiveGrid extends StatelessWidget {
  final int itemCount;
  final int desktopCols;
  final int tabletCols;
  final int mobileCols;
  final double desktopBreakpoint;
  final double tabletBreakpoint;
  final double spacing;
  final double runSpacing;
  final Widget Function(BuildContext context, int index) itemBuilder;

  const WebsiteResponsiveGrid({
    super.key,
    required this.itemCount,
    this.desktopCols = 3,
    this.tabletCols = 2,
    this.mobileCols = 1,
    this.desktopBreakpoint = 700,
    this.tabletBreakpoint = 460,
    this.spacing = 12,
    this.runSpacing = 12,
    required this.itemBuilder,
  });

  @override
  Widget build(BuildContext context) {
    if (itemCount <= 0) return const SizedBox.shrink();
    final maxW = WebsiteAvailableWidth.of(context);
    final cols = maxW >= desktopBreakpoint
        ? desktopCols
        : (maxW >= tabletBreakpoint ? tabletCols : mobileCols);
    final safeCols = cols.clamp(1, itemCount);
    if (safeCols == 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < itemCount; i++) ...[
            if (i > 0) SizedBox(height: runSpacing),
            itemBuilder(context, i),
          ],
        ],
      );
    }
    final rows = (itemCount / safeCols).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int r = 0; r < rows; r++) ...[
          if (r > 0) SizedBox(height: runSpacing),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (int col = 0; col < safeCols; col++) ...[
                if (col > 0) SizedBox(width: spacing),
                if (r * safeCols + col < itemCount)
                  Expanded(child: itemBuilder(context, r * safeCols + col))
                else
                  const Expanded(child: SizedBox.shrink()),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

class WebsiteBreadcrumbItem {
  final String label;
  final String? routePath;
  const WebsiteBreadcrumbItem(this.label, [this.routePath]);
}

class InstituteSubpageFrame extends ConsumerWidget {
  final String slug;
  final String fallbackTitle;
  final String? fallbackSubtitle;
  final String? fallbackHeroImage;
  final IconData? fallbackHeroIcon;
  final List<WebsiteBreadcrumbItem> breadcrumbs;
  final String? sidebarGroupLabel;
  final List<WebsiteNavItem>? sidebarLinks;
  final bool showLeftSidebar;
  final bool showRightRail;
  final Widget child;
  final Map<String, Widget Function(WebsitePageSection section)>? sectionBuilders;
  final Widget? customRightRailTop;
  final Widget? fullWidthBottom;

  const InstituteSubpageFrame({
    super.key,
    required this.slug,
    required this.fallbackTitle,
    this.fallbackSubtitle,
    this.fallbackHeroImage,
    this.fallbackHeroIcon,
    required this.breadcrumbs,
    this.sidebarGroupLabel,
    this.sidebarLinks,
    this.showLeftSidebar = true,
    this.showRightRail = true,
    required this.child,
    this.sectionBuilders,
    this.customRightRailTop,
    this.fullWidthBottom,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bundle = ref.watch(instituteWebsiteProvider).valueOrNull ??
        InstituteWebsiteBundle(
          institute: const InstituteInfo(id: '', name: '', code: ''),
          theme: const InstituteThemeConfig(),
          navigation: InstituteWebsiteBundle.fallbackStructuralNav,
        );
    final livePage = ref.watch(institutePageDetailProvider(slug)).valueOrNull;
    final meta = livePage ?? bundle.pageMetaFor(slug);

    final rawTitle = (meta?.title.isNotEmpty == true) ? meta!.title : fallbackTitle;
    final rawSubtitle = (meta?.subtitle.isNotEmpty == true) ? meta!.subtitle : (fallbackSubtitle ?? '');
    final title = bundle.localizeText(rawTitle);
    final subtitle = bundle.localizeText(rawSubtitle);
    final heroImage = (meta?.heroImageUrl.isNotEmpty == true)
        ? meta!.heroImageUrl
        : (fallbackHeroImage ?? bundle.theme.subpageBannerImageUrl);
    final heroIcon = fallbackHeroIcon;

    List<WebsiteNavItem> resolvedSidebar = sidebarLinks ?? const [];
    if (resolvedSidebar.isEmpty && showLeftSidebar) {
      final cleanSlug = slug.startsWith('/') ? slug : '/$slug';
      for (final top in bundle.navigation) {
        if (cleanSlug == top.routePath || cleanSlug.startsWith('${top.routePath}/')) {
          if (top.children.isNotEmpty) {
            resolvedSidebar = top.children;
            break;
          }
        }
      }
      if (resolvedSidebar.isEmpty) {
        for (final top in InstituteWebsiteBundle.fallbackStructuralNav) {
          if (cleanSlug == top.routePath || cleanSlug.startsWith('${top.routePath}/')) {
            if (top.children.isNotEmpty) {
              resolvedSidebar = top.children;
              break;
            }
          }
        }
      }
    }

    final railCards = meta?.rightRailConfig['cards'] is List
        ? (meta!.rightRailConfig['cards'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const <Map<String, dynamic>>[];

    final w = MediaQuery.of(context).size.width;
    final isWide = w >= 1060;
    final isTablet = w >= 780 && w < 1060;

    final visibleSections = (meta?.sections ?? const <WebsitePageSection>[]).where((s) => s.isVisible).toList();
    const builtInPrimarySubpageTypes = <String>{
      'curriculum_framework',
      'about_overview',
      'admission_overview',
      'campus_life_explorer',
      'facilities_explorer',
      'news_events_explorer',
      'contact_map_section',
    };
    final extraSubpageSections = visibleSections
        .where((s) => !builtInPrimarySubpageTypes.contains(s.sectionType))
        .toList();
    Widget resolvedBody = child;
    if (meta != null && meta.sections.isNotEmpty && visibleSections.isEmpty) {
      resolvedBody = const SizedBox.shrink();
    } else if (visibleSections.isNotEmpty) {
      if (sectionBuilders != null) {
        resolvedBody = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (int si = 0; si < visibleSections.length; si++) ...[
              Builder(builder: (bCtx) {
                final sec = visibleSections[si];
                final sw = MediaQuery.of(bCtx).size.width;
                if (sec.styleConfig['hide_mobile'] == true && sw < 720) return const SizedBox.shrink();
                if (sec.styleConfig['hide_desktop'] == true && sw >= 720) return const SizedBox.shrink();
                if (sectionBuilders!.containsKey(sec.sectionType)) {
                  return sectionBuilders![sec.sectionType]!(sec);
                }
                return InstituteSectionRenderer(bundle: bundle, sections: [sec]);
              }),
              if (si < visibleSections.length - 1) const SizedBox(height: 16),
            ],
          ],
        );
      } else if (extraSubpageSections.isNotEmpty) {
        resolvedBody = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            child,
            const SizedBox(height: 16),
            InstituteSectionRenderer(bundle: bundle, sections: extraSubpageSections),
          ],
        );
      } else if (visibleSections.length > 1) {
        resolvedBody = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            child,
            const SizedBox(height: 16),
            InstituteSectionRenderer(bundle: bundle, sections: visibleSections.skip(1).toList()),
          ],
        );
      }
    }

    final outerPad = w > 1320 ? 80.0 : 36.0;
    final containerW = math.min(w - outerPad, 1280.0).clamp(240.0, 1280.0);
    final hasLeft = isWide && showLeftSidebar && resolvedSidebar.isNotEmpty;
    final hasRight = showRightRail && (railCards.isNotEmpty || customRightRailTop != null);
    final bodyAvailW = isWide
        ? (containerW - (hasLeft ? 252.0 : 0.0) - (hasRight ? 322.0 : 0.0)).clamp(240.0, 1280.0)
        : (isTablet ? (containerW - (hasRight ? 298.0 : 0.0)).clamp(240.0, 1060.0) : containerW);

    resolvedBody = WebsiteAvailableWidth(width: bodyAvailW, child: resolvedBody);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SubpageCurvedHeroBanner(
          title: title,
          subtitle: subtitle,
          eyebrow: bundle.localizeText(meta?.eyebrow ?? ''),
          heroImageUrl: heroImage,
          heroIcon: heroIcon,
          primaryDark: bundle.theme.primaryDark,
          primary: bundle.theme.primary,
        ),
        _BreadcrumbStrip(breadcrumbs: breadcrumbs),
        Padding(
          padding: EdgeInsets.fromLTRB(w > 1320 ? 40 : 18, 24, w > 1320 ? 40 : 18, 64),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1280),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isWide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (showLeftSidebar && resolvedSidebar.isNotEmpty) ...[
                          SizedBox(
                            width: 230,
                            child: _SubpageLeftSidebarCard(
                              items: resolvedSidebar,
                              currentSlug: slug,
                              primary: bundle.theme.primary,
                            ),
                          ),
                          const SizedBox(width: 22),
                        ],
                        Expanded(child: resolvedBody),
                        if (showRightRail && (railCards.isNotEmpty || customRightRailTop != null)) ...[
                          const SizedBox(width: 22),
                          SizedBox(
                            width: 300,
                            child: Column(
                              children: [
                                if (customRightRailTop != null) ...[
                                  customRightRailTop!,
                                  const SizedBox(height: 16),
                                ],
                                if (railCards.isNotEmpty)
                                  WebsiteDynamicRightRail(cards: railCards, bundle: bundle),
                              ],
                            ),
                          ),
                        ],
                      ],
                    )
                  else if (isTablet)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (showLeftSidebar && resolvedSidebar.isNotEmpty) ...[
                          _HorizontalSubnavPills(items: resolvedSidebar, currentSlug: slug, primary: bundle.theme.primary),
                          const SizedBox(height: 18),
                        ],
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: resolvedBody),
                            if (showRightRail && (railCards.isNotEmpty || customRightRailTop != null)) ...[
                              const SizedBox(width: 18),
                              SizedBox(
                                width: 280,
                                child: Column(
                                  children: [
                                    if (customRightRailTop != null) ...[
                                      customRightRailTop!,
                                      const SizedBox(height: 16),
                                    ],
                                    if (railCards.isNotEmpty)
                                      WebsiteDynamicRightRail(cards: railCards, bundle: bundle),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    )
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (showLeftSidebar && resolvedSidebar.isNotEmpty) ...[
                          _HorizontalSubnavPills(items: resolvedSidebar, currentSlug: slug, primary: bundle.theme.primary),
                          const SizedBox(height: 16),
                        ],
                        resolvedBody,
                        if (showRightRail && (railCards.isNotEmpty || customRightRailTop != null)) ...[
                          const SizedBox(height: 22),
                          if (customRightRailTop != null) ...[
                            customRightRailTop!,
                            const SizedBox(height: 16),
                          ],
                          if (railCards.isNotEmpty) WebsiteDynamicRightRail(cards: railCards, bundle: bundle),
                        ],
                      ],
                    ),
                  if (fullWidthBottom != null) ...[
                    const SizedBox(height: 24),
                    fullWidthBottom!,
                  ],
                ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SubpageCurvedHeroBanner extends StatelessWidget {
  final String title;
  final String subtitle;
  final String eyebrow;
  final String heroImageUrl;
  final IconData? heroIcon;
  final Color primaryDark;
  final Color primary;

  const _SubpageCurvedHeroBanner({
    required this.title,
    required this.subtitle,
    required this.eyebrow,
    required this.heroImageUrl,
    this.heroIcon,
    required this.primaryDark,
    required this.primary,
  });

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: w < 700 ? 168 : 184),
      child: SizedBox(
        width: double.infinity,
        child: Stack(
          alignment: Alignment.centerLeft,
          children: [
            Positioned.fill(
              child: Align(
                alignment: Alignment.centerRight,
                child: FractionallySizedBox(
                  widthFactor: w < 700 ? 1.0 : 0.60,
                  heightFactor: 1.0,
                  child: WebsiteMediaImage(
                    url: heroImageUrl,
                    fallbackAsset: 'subpage_hero_campus.png',
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: CustomPaint(
                painter: _SubpageHeroWavePainter(primaryDark: primaryDark, primary: primary),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(w > 1320 ? 40 : 20, 20, w < 760 ? 36 : (w > 1320 ? 40 : 20), 20),
              child: Center(
                heightFactor: 1.0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1280),
                  child: Row(
                    children: [
                      if (heroIcon != null) ...[
                        Container(
                          width: 54,
                          height: 54,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.white30),
                          ),
                          child: Icon(heroIcon, color: Colors.white, size: 28),
                        ),
                        const SizedBox(width: 16),
                      ],
                      Expanded(
                        flex: 5,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: w < 520 ? 20 : (w < 760 ? 24 : 31),
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                                height: 1.12,
                                letterSpacing: -0.4,
                              ),
                            ),
                            if (subtitle.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                subtitle,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: w < 760 ? 12.2 : 13.5, color: Colors.white, height: 1.35),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (w >= 760) const Spacer(flex: 5),
                    ],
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

class _SubpageHeroWavePainter extends CustomPainter {
  final Color primaryDark;
  final Color primary;
  const _SubpageHeroWavePainter({required this.primaryDark, required this.primary});

  @override
  void paint(Canvas canvas, Size size) {
    final isMobile = size.width < 760;
    final isTablet = size.width >= 760 && size.width < 1100;
    final topA = isMobile ? 1.00 : (isTablet ? 0.72 : 0.65);
    final midA = isMobile ? 0.99 : (isTablet ? 0.66 : 0.59);
    final botA = isMobile ? 0.97 : (isTablet ? 0.61 : 0.53);

    final topB = isMobile ? 1.00 : (isTablet ? 0.69 : 0.62);
    final midB = isMobile ? 0.98 : (isTablet ? 0.63 : 0.56);
    final botB = isMobile ? 0.95 : (isTablet ? 0.58 : 0.50);

    final topC = isMobile ? 1.00 : (isTablet ? 0.67 : 0.60);
    final midC = isMobile ? 0.96 : (isTablet ? 0.61 : 0.54);
    final botC = isMobile ? 0.93 : (isTablet ? 0.56 : 0.48);

    final softSwoosh = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * topA, 0)
      ..quadraticBezierTo(size.width * midA, size.height * 0.52, size.width * botA, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(softSwoosh, Paint()..color = const Color(0xFFDBEAFE).withValues(alpha: 0.72));

    final whiteEdge = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * topB, 0)
      ..quadraticBezierTo(size.width * midB, size.height * 0.52, size.width * botB, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(whiteEdge, Paint()..color = Colors.white);

    final blueWave = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * topC, 0)
      ..quadraticBezierTo(size.width * midC, size.height * 0.52, size.width * botC, size.height)
      ..lineTo(0, size.height)
      ..close();
    final paint = Paint()
      ..shader = LinearGradient(
        colors: [primaryDark.withValues(alpha: isMobile ? 0.98 : 1.0), primary.withValues(alpha: isMobile ? 0.95 : 1.0)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ).createShader(Rect.fromLTWH(0, 0, size.width * topC, size.height));
    canvas.drawPath(blueWave, paint);
  }

  @override
  bool shouldRepaint(covariant _SubpageHeroWavePainter old) =>
      old.primaryDark != primaryDark || old.primary != primary;
}

class _BreadcrumbStrip extends StatelessWidget {
  final List<WebsiteBreadcrumbItem> breadcrumbs;
  const _BreadcrumbStrip({required this.breadcrumbs});

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: w > 1320 ? 40 : 18, vertical: 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: WebsiteColors.border)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.start,
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (int i = 0; i < breadcrumbs.length; i++) ...[
                  if (i > 0) const Icon(Icons.chevron_right_rounded, size: 15, color: WebsiteColors.textMuted),
                  if (breadcrumbs[i].routePath != null && i < breadcrumbs.length - 1)
                    InkWell(
                      onTap: () {
                        var dest = breadcrumbs[i].routePath!;
                        if (dest == '/') {
                          Uri? routerUri;
                          try {
                            routerUri = GoRouterState.of(context).uri;
                          } catch (_) {}
                          final inPreview = routerUri?.queryParameters['preview'] == '1' ||
                              Uri.base.queryParameters['preview'] == '1' ||
                              breadcrumbs.length > 1;
                          if (inPreview) dest = '/?preview=1';
                        }
                        context.go(dest);
                      },
                      child: Text(
                        breadcrumbs[i].label,
                        style: const TextStyle(fontSize: 12.5, color: WebsiteColors.primaryBlue, fontWeight: FontWeight.w600),
                      ),
                    )
                  else
                    Text(
                      breadcrumbs[i].label,
                      style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted, fontWeight: FontWeight.w600),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SubpageLeftSidebarCard extends StatelessWidget {
  final List<WebsiteNavItem> items;
  final String currentSlug;
  final Color primary;

  const _SubpageLeftSidebarCard({
    required this.items,
    required this.currentSlug,
    required this.primary,
  });

  @override
  Widget build(BuildContext context) {
    final cleanCurrent = (currentSlug.startsWith('/') ? currentSlug : '/$currentSlug').toLowerCase();
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: WebsiteColors.border),
        boxShadow: [
          BoxShadow(
            color: WebsiteColors.navyDark.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < items.length; i++) ...[
            Builder(
              builder: (_) {
                final item = items[i];
                final active = cleanCurrent == item.routePath.toLowerCase();
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: InkWell(
                    onTap: () => context.go(item.routePath),
                    borderRadius: BorderRadius.circular(9),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                      decoration: BoxDecoration(
                        gradient: active
                            ? LinearGradient(colors: [primary, const Color(0xFF2563EB)])
                            : null,
                        color: active ? null : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            resolveWebsiteIcon(item.iconName),
                            size: 17,
                            color: active ? Colors.white : primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item.label,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                                color: active ? Colors.white : WebsiteColors.navyDark,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            if (i < items.length - 1) const Divider(height: 2, color: Color(0xFFF1F5F9)),
          ],
        ],
      ),
    );
  }
}

class _HorizontalSubnavPills extends StatelessWidget {
  final List<WebsiteNavItem> items;
  final String currentSlug;
  final Color primary;

  const _HorizontalSubnavPills({required this.items, required this.currentSlug, required this.primary});

  @override
  Widget build(BuildContext context) {
    final cleanCurrent = (currentSlug.startsWith('/') ? currentSlug : '/$currentSlug').toLowerCase();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: items.map((item) {
          final active = cleanCurrent == item.routePath.toLowerCase();
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: InkWell(
              onTap: () => context.go(item.routePath),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: active ? primary : Colors.white,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: active ? primary : WebsiteColors.border),
                ),
                child: Text(
                  item.label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: active ? Colors.white : WebsiteColors.textDark,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class WebsiteDynamicRightRail extends StatelessWidget {
  final List<Map<String, dynamic>> cards;
  final InstituteWebsiteBundle bundle;

  const WebsiteDynamicRightRail({
    super.key,
    required this.cards,
    required this.bundle,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < cards.length; i++) ...[
          _buildCard(context, cards[i]),
          if (i < cards.length - 1) const SizedBox(height: 16),
        ],
      ],
    );
  }

  String _shortRailDate(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return 'TBD';
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(s);
    if (m != null) {
      const months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
      final mon = int.tryParse(m.group(2) ?? '1') ?? 1;
      return '${months[(mon - 1).clamp(0, 11)]}\n${m.group(3)}';
    }
    return s;
  }

  Widget _railShell({required Widget child, Color? bgColor, EdgeInsetsGeometry padding = const EdgeInsets.all(16)}) {
    return Container(
      decoration: BoxDecoration(
        color: bgColor ?? Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: WebsiteColors.border),
        boxShadow: [
          BoxShadow(
            color: WebsiteColors.navyDark.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      padding: padding,
      child: child,
    );
  }

  Widget _railHeader(IconData icon, String title, Color primary, Color primaryDark, {Widget? trailing}) {
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(color: const Color(0xFFE7F0FE), borderRadius: BorderRadius.circular(8)),
          child: Icon(icon, size: 17, color: primary),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: primaryDark)),
        ),
        if (trailing != null) trailing,
      ],
    );
  }

  Widget _buildCard(BuildContext context, Map<String, dynamic> rawCard) {
    final c = (InstituteWebsiteBundle.localizeDynamicJson(rawCard, bundle.localizationContext) as Map?)?.cast<String, dynamic>() ?? rawCard;
    final type = (c['type'] ?? '').toString().toLowerCase();
    final title = bundle.localizeText((c['title'] ?? '').toString());
    final primary = bundle.theme.primary;
    final primaryDark = bundle.theme.primaryDark;

    switch (type) {
      case 'principal_preview':
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.person_rounded, title.isNotEmpty ? title : "Principal's Message", primary, primaryDark),
              const SizedBox(height: 12),
              Row(
                children: [
                  WebsiteMediaImage(
                    url: (c['image_url'] ?? '/api/v1/public/media-asset/principal_ritu_sharma.png').toString(),
                    fallbackAsset: 'principal_ritu_sharma.png',
                    width: 68,
                    height: 68,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text((c['name'] ?? '').toString(), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                        const SizedBox(height: 2),
                        Text((c['role'] ?? 'Principal').toString(), style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
                      ],
                    ),
                  ),
                ],
              ),
              if ((c['quote'] ?? '').toString().isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  '“${c['quote']}”',
                  style: const TextStyle(fontSize: 12.8, fontStyle: FontStyle.italic, color: WebsiteColors.textDark, height: 1.5),
                ),
              ],
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => context.go((c['cta_route'] ?? '/about/principal-message').toString()),
                icon: Icon(Icons.arrow_forward_rounded, size: 15, color: primary),
                label: Text((c['cta_label'] ?? 'Read Full Message').toString(), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: primary)),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: WebsiteColors.border),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                ),
              ),
            ],
          ),
        );

      case 'campus_media':
        final thumbs = (c['thumbs'] as List? ?? c['thumbnails'] as List? ?? c['images'] as List? ?? const []).map((e) => e.toString()).toList();
        final heroImg = (c['main_image'] ?? c['hero_image'] ?? c['image_url'] ?? '').toString();
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(
                Icons.apartment_rounded,
                title.isNotEmpty ? title : 'Our Campus',
                primary,
                primaryDark,
                trailing: (c['cta_label'] ?? '').toString().isNotEmpty
                    ? InkWell(
                        onTap: () => context.go((c['cta_route'] ?? '/campus-life/gallery').toString()),
                        child: Text(c['cta_label'].toString(), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: primary)),
                      )
                    : null,
              ),
              const SizedBox(height: 12),
              if (heroImg.isNotEmpty) ...[
                Stack(
                  alignment: Alignment.center,
                  children: [
                    WebsiteMediaImage(
                      url: heroImg,
                      height: 135,
                      width: double.infinity,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.9), shape: BoxShape.circle),
                      child: Icon(Icons.play_arrow_rounded, color: primary, size: 24),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
              if (thumbs.isNotEmpty)
                GridView.count(
                  crossAxisCount: math.min(thumbs.length, 3),
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                  childAspectRatio: 1.35,
                  children: thumbs.map((t) => WebsiteMediaImage(url: t, borderRadius: BorderRadius.circular(8))).toList(),
                ),
            ],
          ),
        );

      case 'quote_box':
        return _railShell(
          bgColor: const Color(0xFFEFF5FF),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.format_quote_rounded, size: 28, color: primary),
              const SizedBox(height: 4),
              Text(
                '“${(c['quote'] ?? '').toString()}”',
                style: TextStyle(fontSize: 13.8, fontStyle: FontStyle.italic, fontWeight: FontWeight.w600, color: primaryDark, height: 1.55),
              ),
              if ((c['author'] ?? '').toString().isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('— ${c['author']}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: WebsiteColors.textDark)),
              ],
            ],
          ),
        );

      case 'checklist':
      case 'numbered_steps':
        final items = (c['items'] as List? ?? const []).map((e) => e.toString()).toList();
        final numbered = type == 'numbered_steps';
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(numbered ? Icons.format_list_numbered_rounded : Icons.verified_user_rounded, title, primary, primaryDark),
              const SizedBox(height: 12),
              for (int i = 0; i < items.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (numbered)
                        Container(
                          width: 20,
                          height: 20,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: primary, shape: BoxShape.circle),
                          child: Text('${i + 1}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white)),
                        )
                      else
                        const Icon(Icons.check_circle_rounded, size: 17, color: WebsiteColors.emerald),
                      const SizedBox(width: 8),
                      Expanded(child: Text(items[i], style: const TextStyle(fontSize: 13, color: WebsiteColors.textDark, height: 1.4))),
                    ],
                  ),
                ),
              if ((c['cta_label'] ?? '').toString().isNotEmpty) ...[
                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => context.go((c['cta_route'] ?? '/admissions/apply').toString()),
                    style: ElevatedButton.styleFrom(backgroundColor: primary, foregroundColor: Colors.white),
                    child: Text(c['cta_label'].toString()),
                  ),
                ),
              ],
            ],
          ),
        );

      case 'downloads_box':
        final items = (c['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.folder_copy_rounded, title, primary, primaryDark),
              const SizedBox(height: 12),
              for (final d in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: InkWell(
                    onTap: () => openWebsiteDocumentUrl(context, (d['file_url'] ?? d['url'] ?? '').toString()),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: WebsiteColors.border),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                            decoration: BoxDecoration(color: const Color(0xFFFEE2E2), borderRadius: BorderRadius.circular(5)),
                            child: const Text('PDF', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFFDC2626))),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text((d['label'] ?? d['title'] ?? '').toString(), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: WebsiteColors.textDark)),
                          ),
                          Icon(Icons.download_rounded, size: 17, color: primary),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );

      case 'past_reports_box':
        final items = (c['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.history_edu_rounded, title.isNotEmpty ? title : 'Highlights', WebsiteColors.amber, primaryDark),
              const SizedBox(height: 12),
              for (final item in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: InkWell(
                    onTap: () => context.go('/campus-life/events'),
                    borderRadius: BorderRadius.circular(10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if ((item['image'] ?? item['image_url'] ?? '').toString().isNotEmpty) ...[
                          WebsiteMediaImage(
                            url: (item['image'] ?? item['image_url']).toString(),
                            width: 72,
                            height: 54,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text((item['title'] ?? '').toString(), style: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                              if ((item['desc'] ?? item['description'] ?? '').toString().isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text((item['desc'] ?? item['description']).toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.2, color: WebsiteColors.textMuted, height: 1.35)),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );

      case 'stats_list':
        final items = (c['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.bar_chart_rounded, title, primary, primaryDark),
              const SizedBox(height: 12),
              for (final s in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 11),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(color: const Color(0xFFE7F0FE), borderRadius: BorderRadius.circular(10)),
                        child: Icon(resolveWebsiteIcon(s['icon']?.toString(), fallback: Icons.star_rounded), size: 19, color: primary),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text((s['value'] ?? '').toString(), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: primaryDark)),
                            Text((s['label'] ?? '').toString(), style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );

      case 'note_box':
      case 'help_box':
        final isHelp = type == 'help_box';
        final bullets = (c['items'] as List? ?? const []).map((e) => e.toString()).toList();
        final bodyText = (c['body'] ?? c['subtitle'] ?? '').toString();
        final phoneVal = (c['phone'] ?? bundle.institute.admissionsPhone).toString();
        final emailVal = (c['email'] ?? bundle.institute.admissionsEmail).toString();
        return _railShell(
          bgColor: isHelp ? const Color(0xFFEEF4FF) : const Color(0xFFFFFBEB),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(isHelp ? Icons.support_agent_rounded : Icons.info_rounded, title, isHelp ? primary : WebsiteColors.amber, primaryDark),
              if (bodyText.isNotEmpty) ...[
                const SizedBox(height: 9),
                Text(bodyText, style: const TextStyle(fontSize: 12.8, color: WebsiteColors.textDark, height: 1.5)),
              ],
              if (bullets.isNotEmpty) ...[
                const SizedBox(height: 9),
                for (final b in bullets)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Icon(Icons.circle, size: 6, color: isHelp ? primary : WebsiteColors.amber),
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(b, style: const TextStyle(fontSize: 12.3, color: WebsiteColors.textDark, height: 1.4))),
                      ],
                    ),
                  ),
              ],
              if (isHelp && phoneVal.isNotEmpty) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.call_rounded, size: 16, color: primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(phoneVal, style: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                          const Text('(Mon – Sat, 9:00 AM – 5:00 PM)', style: TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
              if (isHelp && emailVal.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(Icons.mail_outline_rounded, size: 16, color: primary),
                    const SizedBox(width: 8),
                    Expanded(child: Text(emailVal, style: const TextStyle(fontSize: 12.3, fontWeight: FontWeight.w600, color: WebsiteColors.navyDark))),
                  ],
                ),
              ],
              if (c['show_buttons'] == true) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ElevatedButton(
                      onPressed: () => context.go('/admissions/contact'),
                      style: ElevatedButton.styleFrom(backgroundColor: primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
                      child: const Text('Contact Admissions', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                    OutlinedButton(
                      onPressed: () => context.go('/admissions/apply'),
                      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
                      child: const Text('Apply Online', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
              ] else if ((c['cta_label'] ?? '').toString().isNotEmpty) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => context.go((c['cta_route'] ?? '/contact').toString()),
                    style: ElevatedButton.styleFrom(backgroundColor: primary, foregroundColor: Colors.white),
                    child: Text(c['cta_label'].toString()),
                  ),
                ),
              ],
            ],
          ),
        );

      case 'streams_box':
        final streams = (c['streams'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.menu_book_rounded, title.isNotEmpty ? title : 'Subject Offerings', primary, primaryDark),
              if ((c['subtitle'] ?? '').toString().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(c['subtitle'].toString(), style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
              ],
              const SizedBox(height: 10),
              for (final s in streams)
                Container(
                  margin: const EdgeInsets.only(bottom: 9),
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: parseWebsiteHexColor(s['tint']?.toString(), WebsiteColors.softBlueBg),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: parseWebsiteHexColor(s['color']?.toString(), primary).withValues(alpha: 0.2)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(9)),
                        child: Icon(resolveWebsiteIcon(s['icon']?.toString()), size: 18, color: parseWebsiteHexColor(s['color']?.toString(), primary)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text((s['name'] ?? '').toString(), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            const SizedBox(height: 2),
                            Text((s['subjects'] ?? '').toString(), style: const TextStyle(fontSize: 11.8, color: WebsiteColors.textMuted, height: 1.35)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );

      case 'links_box':
        final items = (c['items'] as List? ?? const []);
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.link_rounded, title, primary, primaryDark),
              const SizedBox(height: 10),
              for (final raw in items)
                Builder(
                  builder: (_) {
                    final label = raw is Map ? (raw['label'] ?? raw['name'] ?? '').toString() : raw.toString();
                    final route = raw is Map ? (raw['route'] ?? '').toString() : '';
                    final icName = raw is Map ? raw['icon']?.toString() : null;
                    return InkWell(
                      onTap: route.isNotEmpty ? () => context.go(route) : null,
                      borderRadius: BorderRadius.circular(9),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 7),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: WebsiteColors.pageBg,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: WebsiteColors.border),
                        ),
                        child: Row(
                          children: [
                            Icon(resolveWebsiteIcon(icName, fallback: Icons.arrow_right_rounded), size: 17, color: primary),
                            const SizedBox(width: 8),
                            Expanded(child: Text(label, style: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600, color: WebsiteColors.textDark))),
                            const Icon(Icons.chevron_right_rounded, size: 16, color: WebsiteColors.textMuted),
                          ],
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        );

      case 'donut_chart':
        final slices = (c['items'] as List? ?? c['slices'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        final centerLabel = (c['center_label'] ?? 'Overall\nEvaluation').toString();
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.pie_chart_rounded, title.isNotEmpty ? title : 'Assessment Components', primary, primaryDark),
              const SizedBox(height: 14),
              if (slices.isNotEmpty)
                SizedBox(
                  height: 165,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      PieChart(
                        PieChartData(
                          sectionsSpace: 2,
                          centerSpaceRadius: 42,
                          sections: [
                            for (int i = 0; i < slices.length; i++)
                              PieChartSectionData(
                                color: parseWebsiteHexColor(slices[i]['color']?.toString(), primary),
                                value: double.tryParse('${slices[i]['pct'] ?? slices[i]['value'] ?? 25}') ?? 25,
                                title: '${slices[i]['pct'] ?? slices[i]['value']}%',
                                radius: 34,
                                titleStyle: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white),
                              ),
                          ],
                        ),
                      ),
                      Text(centerLabel, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              for (final s in slices)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(color: parseWebsiteHexColor(s['color']?.toString(), primary), shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text((s['label'] ?? '').toString(), style: const TextStyle(fontSize: 12.2, color: WebsiteColors.textDark))),
                    ],
                  ),
                ),
            ],
          ),
        );

      case 'subject_matrix':
        final rows = (c['rows'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        Widget cell(dynamic val) {
          if (val == true) {
            return const Icon(Icons.check_circle_rounded, size: 15, color: WebsiteColors.emerald);
          }
          if (val == false || val == null) {
            return const Text('–', style: TextStyle(fontSize: 12, color: WebsiteColors.textMuted));
          }
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(5)),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(val.toString(), softWrap: false, maxLines: 1, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
            ),
          );
        }
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.table_chart_rounded, title.isNotEmpty ? title : 'Grade-wise Subjects', primary, primaryDark),
              const SizedBox(height: 10),
              const Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(flex: 4, child: Text('Subject', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: WebsiteColors.textMuted))),
                    Expanded(flex: 2, child: Center(child: Text('I–V', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800)))),
                    Expanded(flex: 2, child: Center(child: Text('VI–VIII', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800)))),
                    Expanded(flex: 2, child: Center(child: Text('IX–X', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800)))),
                    Expanded(flex: 3, child: Center(child: Text('XI–XII', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800)))),
                  ],
                ),
              ),
              const Divider(height: 4, color: WebsiteColors.border),
              for (final r in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Expanded(flex: 4, child: Text((r['subject'] ?? '').toString(), style: const TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600, color: WebsiteColors.textDark))),
                      Expanded(flex: 2, child: Center(child: cell(r['primary']))),
                      Expanded(flex: 2, child: Center(child: cell(r['middle']))),
                      Expanded(flex: 2, child: Center(child: cell(r['secondary']))),
                      Expanded(flex: 3, child: Center(child: cell(r['senior']))),
                    ],
                  ),
                ),
            ],
          ),
        );

      case 'dual_cta_buttons':
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => context.go('/admissions/apply'),
                icon: const Icon(Icons.send_rounded, size: 16),
                label: const Text('Apply Now'),
                style: ElevatedButton.styleFrom(backgroundColor: primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)),
              ),
            ),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => context.go('/admissions/contact'),
                icon: const Icon(Icons.call_rounded, size: 16),
                label: const Text('Contact Admissions'),
                style: OutlinedButton.styleFrom(backgroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 13)),
              ),
            ),
          ],
        );

      case 'apply_cta':
        return _railShell(
          bgColor: const Color(0xFFF8FAFF),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.edit_document, title.isNotEmpty ? title : 'Apply for Admission', primary, primaryDark),
              if ((c['subtitle'] ?? c['body'] ?? '').toString().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text((c['subtitle'] ?? c['body']).toString(), style: const TextStyle(fontSize: 12.8, color: WebsiteColors.textMuted, height: 1.45)),
              ],
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => context.go((c['primary_route'] ?? c['cta_route'] ?? '/admissions/apply').toString()),
                  icon: const Icon(Icons.send_rounded, size: 16),
                  label: Text((c['primary_label'] ?? c['cta_label'] ?? 'Apply Now').toString(), style: const TextStyle(fontWeight: FontWeight.w800)),
                  style: ElevatedButton.styleFrom(backgroundColor: primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 13)),
                ),
              ),
            ],
          ),
        );

      case 'important_dates':
      case 'upcoming_events':
        final list = (c['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        final isEv = type == 'upcoming_events';
        final fallbackList = list.isNotEmpty
            ? list
            : bundle.feedList(isEv ? 'events' : 'important_dates');
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(
                Icons.calendar_month_rounded,
                title.isNotEmpty ? title : (isEv ? 'Upcoming Events' : 'Important Dates'),
                primary,
                primaryDark,
                trailing: isEv
                    ? InkWell(
                        onTap: () => context.go('/campus-life/events'),
                        child: Text('View All →', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: primary)),
                      )
                    : null,
              ),
              const SizedBox(height: 12),
              for (final item in fallbackList.take(4))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Container(
                        width: 58,
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                        decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(8)),
                        child: Text(
                          _shortRailDate((item['date_label'] ?? item['event_date'] ?? (item['metadata'] is Map ? item['metadata']['date_label'] : null) ?? item['subtitle'] ?? 'TBD').toString()),
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: primary, height: 1.2),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text((item['title'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: WebsiteColors.textDark)),
                            if ((item['subtitle'] ?? item['time_label'] ?? item['location'] ?? '').toString().isNotEmpty)
                              Text((item['subtitle'] ?? item['time_label'] ?? item['location']).toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );

      case 'age_ref_box':
        final items = (c['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.cake_outlined, title.isNotEmpty ? title : 'Age Reference', primary, primaryDark),
              const SizedBox(height: 10),
              WebsiteResponsiveGrid(
                itemCount: items.length,
                desktopCols: 3,
                tabletCols: 3,
                mobileCols: 3,
                desktopBreakpoint: 220,
                tabletBreakpoint: 180,
                spacing: 6,
                runSpacing: 6,
                itemBuilder: (_, idx) {
                  final r = items[idx];
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                    decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(9)),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text((r['class'] ?? '').toString(), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: primary)),
                        const SizedBox(height: 2),
                        Text((r['age'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        );

      case 'payment_schedule_box':
        final rows = (c['rows'] as List? ?? c['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.payments_outlined, title.isNotEmpty ? title : 'Payment Schedule', primary, primaryDark),
              const SizedBox(height: 10),
              const Padding(
                padding: EdgeInsets.only(bottom: 5),
                child: Row(
                  children: [
                    SizedBox(width: 44, child: Text('Qtr', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: WebsiteColors.textMuted))),
                    Expanded(child: Text('Period', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: WebsiteColors.textMuted))),
                    Text('Due Date', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: WebsiteColors.textMuted)),
                  ],
                ),
              ),
              const Divider(height: 4, color: WebsiteColors.border),
              for (final r in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      SizedBox(width: 44, child: Text((r['quarter'] ?? r['label'] ?? '').toString(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: primary))),
                      Expanded(child: Text((r['period'] ?? '').toString(), style: const TextStyle(fontSize: 12, color: WebsiteColors.textDark))),
                      Text((r['due'] ?? r['date'] ?? '').toString(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: WebsiteColors.textDark)),
                    ],
                  ),
                ),
            ],
          ),
        );

      case 'mini_calendar':
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(
                Icons.calendar_today_rounded,
                title.isNotEmpty ? title : 'Calendar View',
                primary,
                primaryDark,
                trailing: (c['month'] ?? '').toString().isNotEmpty
                    ? Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(7)),
                        child: Text(c['month'].toString(), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: primary)),
                      )
                    : null,
              ),
              const SizedBox(height: 10),
              GridView.count(
                crossAxisCount: 7,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  for (final h in const ['S', 'M', 'T', 'W', 'T', 'F', 'S'])
                    Center(child: Text(h, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: WebsiteColors.textMuted))),
                  for (int d = 1; d <= 31; d++)
                    Center(
                      child: Container(
                        width: 24,
                        height: 24,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: d == 10 ? const Color(0xFF7C3AED) : (d == 15 ? primary : (d == 25 ? const Color(0xFFBAE6FD) : (d == 28 ? WebsiteColors.emerald : Colors.transparent))),
                          shape: BoxShape.circle,
                        ),
                        child: Text('$d', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: (d == 10 || d == 15 || d == 28) ? Colors.white : WebsiteColors.navyDark)),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );

      case 'legend_box':
        final legend = (c['items'] as List? ?? c['legend'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.event_note_rounded, title.isNotEmpty ? title : 'Calendar Legend', primary, primaryDark),
              const SizedBox(height: 10),
              for (final l in legend)
                Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Row(
                    children: [
                      Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(color: parseWebsiteHexColor(l['color']?.toString(), primary), borderRadius: BorderRadius.circular(4)),
                      ),
                      const SizedBox(width: 9),
                      Expanded(child: Text((l['label'] ?? '').toString(), style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textDark))),
                    ],
                  ),
                ),
            ],
          ),
        );

      case 'mini_grid':
        final items = (c['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.domain_rounded, title.isNotEmpty ? title : 'Facilities at a Glance', primary, primaryDark),
              const SizedBox(height: 10),
              WebsiteResponsiveGrid(
                itemCount: items.length,
                desktopCols: 3,
                tabletCols: 3,
                mobileCols: 2,
                desktopBreakpoint: 220,
                tabletBreakpoint: 180,
                spacing: 7,
                runSpacing: 7,
                itemBuilder: (_, idx) {
                  final it = items[idx];
                  final route = (it['route'] ?? '/facilities').toString();
                  return InkWell(
                    onTap: () => context.go(route),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
                      decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: WebsiteColors.border)),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(resolveWebsiteIcon(it['icon']?.toString()), size: 19, color: primary),
                          const SizedBox(height: 4),
                          Text((it['label'] ?? '').toString(), textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        );

      case 'image_grid_box':
      case 'glance_grid':
        final items = (c['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.grid_view_rounded, title.isNotEmpty ? title : 'At a Glance', primary, primaryDark),
              const SizedBox(height: 12),
              WebsiteResponsiveGrid(
                itemCount: items.length,
                desktopCols: 2,
                tabletCols: 2,
                mobileCols: 2,
                desktopBreakpoint: 220,
                tabletBreakpoint: 180,
                spacing: 8,
                runSpacing: 8,
                itemBuilder: (_, idx) {
                  final it = items[idx];
                  final img = (it['image'] ?? it['image_url'] ?? '').toString();
                  if (img.isNotEmpty) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        WebsiteMediaImage(url: img, height: 64, width: double.infinity, borderRadius: BorderRadius.circular(8)),
                        const SizedBox(height: 4),
                        Text((it['label'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
                      ],
                    );
                  }
                  final bg = parseWebsiteHexColor(it['tint']?.toString(), WebsiteColors.softBlueBg);
                  final fg = parseWebsiteHexColor(it['color']?.toString(), primary);
                  return Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10), border: Border.all(color: fg.withValues(alpha: 0.18))),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if ((it['icon'] ?? '').toString().isNotEmpty) ...[
                          Icon(resolveWebsiteIcon(it['icon']?.toString()), size: 17, color: fg),
                          const SizedBox(height: 3),
                        ],
                        Text((it['value'] ?? '').toString(), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: fg)),
                        Text((it['label'] ?? '').toString(), textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: WebsiteColors.textMuted)),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        );

      case 'student_voices':
        final rawItems = (c['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        final voices = rawItems.isNotEmpty ? rawItems : bundle.feedList('testimonials');
        return _StudentVoicesRailCard(
          title: title.isNotEmpty ? title : 'Student Voices',
          items: voices,
          primary: primary,
          primaryDark: primaryDark,
        );

      case 'popular_questions':
        final qs = (c['items'] as List? ?? const []);
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.help_outline_rounded, title.isNotEmpty ? title : 'Popular Questions', primary, primaryDark),
              const SizedBox(height: 10),
              for (final q in qs)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: InkWell(
                    onTap: () => context.go('/admissions/faqs'),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.help_outline_rounded, size: 16, color: primary),
                        const SizedBox(width: 7),
                        Expanded(child: Text(q is Map ? (q['question'] ?? '').toString() : q.toString(), style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textDark, height: 1.35))),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );

      case 'video_card':
        final imgUrl = (c['image_url'] ?? c['thumb'] ?? '').toString();
        final sub = (c['caption'] ?? c['subtitle'] ?? '').toString();
        final heading = (c['heading'] ?? title).toString();
        return _railShell(
          child: InkWell(
            onTap: () => context.go((c['cta_route'] ?? '/campus-life/gallery').toString()),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title.isNotEmpty && title != heading) ...[
                  _railHeader(Icons.videocam_rounded, title, primary, primaryDark),
                  const SizedBox(height: 10),
                ],
                Stack(
                  alignment: Alignment.center,
                  children: [
                    WebsiteMediaImage(url: imgUrl, height: 145, width: double.infinity, borderRadius: BorderRadius.circular(10)),
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.92), shape: BoxShape.circle),
                      child: Icon(Icons.play_arrow_rounded, color: primary, size: 28),
                    ),
                    if ((c['duration'] ?? '').toString().isNotEmpty)
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(5)),
                          child: Text(c['duration'].toString(), style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(heading, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: primaryDark)),
                if (sub.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(sub, style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted, height: 1.4)),
                ],
                if ((c['cta_label'] ?? '').toString().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: () => context.go((c['cta_route'] ?? '/campus-life/gallery').toString()),
                      child: Text(c['cta_label'].toString(), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );

      case 'achievements_box':
        final rawItems = (c['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        final list = rawItems.isNotEmpty ? rawItems : bundle.feedList('achievements');
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _railHeader(Icons.emoji_events_rounded, title.isNotEmpty ? title : 'Recent Highlights', WebsiteColors.amber, primaryDark),
              const SizedBox(height: 10),
              for (final a in list.take(3))
                Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.emoji_events_rounded, size: 18, color: WebsiteColors.amber),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text((a['title'] ?? '').toString(), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: WebsiteColors.textDark)),
                            if ((a['subtitle'] ?? a['summary'] ?? '').toString().isNotEmpty)
                              Text((a['subtitle'] ?? a['summary']).toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );

      default:
        if (title.isEmpty) return const SizedBox.shrink();
        return _railShell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: primaryDark)),
              if ((c['body'] ?? c['subtitle'] ?? '').toString().isNotEmpty) ...[
                const SizedBox(height: 8),
                WebsiteFormattedText(
                  text: (c['body'] ?? c['subtitle']).toString(),
                  bundle: bundle,
                  baseStyle: const TextStyle(fontSize: 13, color: WebsiteColors.textMuted, height: 1.5),
                ),
              ],
            ],
          ),
        );
    }
  }
}

class _StudentVoicesRailCard extends StatefulWidget {
  final String title;
  final List<Map<String, dynamic>> items;
  final Color primary;
  final Color primaryDark;

  const _StudentVoicesRailCard({
    required this.title,
    required this.items,
    required this.primary,
    required this.primaryDark,
  });

  @override
  State<_StudentVoicesRailCard> createState() => _StudentVoicesRailCardState();
}

class _StudentVoicesRailCardState extends State<_StudentVoicesRailCard> {
  int _idx = 0;

  @override
  Widget build(BuildContext context) {
    final list = widget.items;
    if (list.isEmpty) return const SizedBox.shrink();
    final cur = list[_idx % list.length];
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: WebsiteColors.border),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(widget.title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: widget.primaryDark)),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.chevron_left_rounded, size: 18),
                onPressed: () => setState(() => _idx = (_idx - 1 + list.length) % list.length),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.chevron_right_rounded, size: 18),
                onPressed: () => setState(() => _idx = (_idx + 1) % list.length),
              ),
            ],
          ),
          const SizedBox(height: 10),
          WebsiteFormattedText(
            text: '“${(cur['quote'] ?? cur['summary'] ?? cur['body_md'] ?? '').toString()}”',
            baseStyle: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: WebsiteColors.textDark, height: 1.5),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              WebsiteMediaImage(
                url: (cur['avatar_url'] ?? cur['image_url'] ?? '/api/v1/public/media-asset/student_ananya_avatar.png').toString(),
                fallbackAsset: 'student_ananya_avatar.png',
                width: 40,
                height: 40,
                borderRadius: BorderRadius.circular(999),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text((cur['author_name'] ?? cur['name'] ?? cur['title'] ?? '').toString(), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                    if ((cur['author_role'] ?? cur['subtitle'] ?? cur['grade'] ?? '').toString().isNotEmpty)
                      Text((cur['author_role'] ?? cur['subtitle'] ?? cur['grade']).toString(), style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _WebsiteFooter extends StatefulWidget {
  final InstituteWebsiteBundle bundle;
  final Color primary;
  final Color primaryDark;
  final void Function(String) onNavigate;

  const _WebsiteFooter({
    required this.bundle,
    required this.primary,
    required this.primaryDark,
    required this.onNavigate,
  });

  @override
  State<_WebsiteFooter> createState() => _WebsiteFooterState();
}

class _WebsiteFooterState extends State<_WebsiteFooter> {
  final _emailCtrl = TextEditingController();
  bool _submitting = false;
  String? _statusMsg;

  @override
  void dispose() {
    _emailCtrl.dispose();
    super.dispose();
  }

  Future<void> _subscribe() async {
    final email = _emailCtrl.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _statusMsg = 'Please enter a valid email address');
      return;
    }
    setState(() {
      _submitting = true;
      _statusMsg = null;
    });
    try {
      final host = TenantDomainService.instance.activeHost;
      await ApiService().post(
        '/v1/public/newsletter${host.isNotEmpty ? '?host=$host' : ''}',
        {'email': email},
      );
      if (mounted) {
        _emailCtrl.clear();
        setState(() => _statusMsg = 'Subscribed! Thank you for joining our updates.');
      }
    } catch (_) {
      if (mounted) setState(() => _statusMsg = 'Could not subscribe right now. Please try again.');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    final info = widget.bundle.institute;
    final footerCfg = widget.bundle.theme.footerLayout;
    final footerBg = parseWebsiteHexColor((footerCfg['background_color'] ?? '').toString(), widget.primaryDark);
    final customCopyright = (footerCfg['copyright'] ?? '').toString().trim();

    final quickLinks = widget.bundle.menuLinks(
      'footer_quick',
      fallback: const [
        ('About Us', '/about'),
        ("Principal's Message", '/about/principal-message'),
        ('Leadership', '/about/leadership'),
        ('Our Journey', '/about/journey'),
        ('Accreditations', '/about/accreditations'),
        ('Policies', '/about/policies'),
      ],
    );
    final exploreLinks = widget.bundle.menuLinks(
      'footer_academics',
      fallback: widget.bundle.menuLinks(
        'footer_admissions',
        fallback: const [
          ('Academics', '/academics'),
          ('Admissions', '/admissions'),
          ('Fee Structure', '/admissions/fees'),
          ('Track Application', '/admissions/track'),
          ('Campus Life', '/campus-life'),
          ('Facilities', '/facilities'),
        ],
      ),
    );

    return Container(
      color: footerBg,
      padding: EdgeInsets.fromLTRB(w > 1320 ? 40 : 20, 48, w > 1320 ? 40 : 20, w < 1380 ? 76 : 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: Column(
            children: [
              Builder(
                builder: (_) {
                  final wide = w >= 900;
                  final aboutCol = _footerBrandCol(info, footerCfg);
                  final quickCol = _footerLinksCol('About School', quickLinks);
                  final acadCol = _footerLinksCol('Explore More', exploreLinks);
                  final newsletterCol = _footerContactNewsletterCol(info);

                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 3, child: aboutCol),
                        const SizedBox(width: 28),
                        Expanded(flex: 2, child: quickCol),
                        const SizedBox(width: 28),
                        Expanded(flex: 2, child: acadCol),
                        const SizedBox(width: 28),
                        Expanded(flex: 3, child: newsletterCol),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      aboutCol,
                      const SizedBox(height: 24),
                      Wrap(spacing: 32, runSpacing: 20, children: [quickCol, acadCol]),
                      const SizedBox(height: 24),
                      newsletterCol,
                    ],
                  );
                },
              ),
              const SizedBox(height: 36),
              const Divider(color: Colors.white24, height: 1),
              const SizedBox(height: 18),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 16,
                runSpacing: 10,
                children: [
                  Text(
                    customCopyright.isNotEmpty
                        ? customCopyright
                        : '© ${DateTime.now().year} ${widget.bundle.displayBrandName.isNotEmpty ? widget.bundle.displayBrandName : 'Institute'}. All rights reserved.',
                    style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                  ),
                  Wrap(
                    spacing: 18,
                    children: [
                      _bottomLink('Careers', '/careers'),
                      _bottomLink('News & Events', '/news-events'),
                      _bottomLink('Policies', '/about/policies'),
                      _bottomLink('Contact Us', '/contact'),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _footerBrandCol(InstituteInfo info, Map<String, dynamic> footerCfg) {
    final footerDesc = (footerCfg['description'] ?? '').toString().trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
              child: WebsiteMediaImage(
                url: widget.bundle.displayLogoUrl,
                fallbackAsset: 'brand_crest_logo.png',
                width: 36,
                height: 36,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.bundle.displayBrandName.isNotEmpty ? widget.bundle.displayBrandName : 'Institute Portal',
                    style: const TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w800),
                  ),
                  Text(widget.bundle.displayTagline, style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
                ],
              ),
            ),
          ],
        ),
        if (footerDesc.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(footerDesc, style: const TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.55)),
        ],
        const SizedBox(height: 14),
        if (info.address.isNotEmpty)
          Text(info.address, style: const TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.55)),
        if (info.phone.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('Tel: ${info.phone}', style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
        ],
        if (info.email.isNotEmpty)
          Text('Email: ${info.email}', style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
      ],
    );
  }

  Widget _footerLinksCol(String heading, List<(String, String)> links) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(heading, style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w800)),
        const SizedBox(height: 14),
        for (final pair in links)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InkWell(
              onTap: () => widget.onNavigate(pair.$2),
              child: Text(pair.$1, style: const TextStyle(color: Colors.white70, fontSize: 13)),
            ),
          ),
      ],
    );
  }

  Widget _footerContactNewsletterCol(InstituteInfo info) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Stay Updated', style: TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        const Text(
          'Subscribe for admissions alerts, academic calendar notices, and campus news.',
          style: TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.5),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _emailCtrl,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Enter your email',
                  hintStyle: const TextStyle(color: Colors.white54, fontSize: 12.5),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.1),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide.none),
                ),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              onPressed: _submitting ? null : _subscribe,
              style: ElevatedButton.styleFrom(
                backgroundColor: widget.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
              ),
              child: _submitting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Join', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        if (_statusMsg != null) ...[
          const SizedBox(height: 8),
          Text(_statusMsg!, style: const TextStyle(color: Color(0xFF93C5FD), fontSize: 12)),
        ],
      ],
    );
  }

  Widget _bottomLink(String label, String route) {
    return InkWell(
      onTap: () => widget.onNavigate(route),
      child: Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
    );
  }
}
