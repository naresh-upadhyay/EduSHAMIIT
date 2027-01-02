import 'dart:async';
import 'dart:math' as math;
import 'package:edu_shamiit_core/services/system_lookup_service.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../institute_website_shell.dart';
import 'cms_repository.dart';

/// Opens the public website preview in a new browser tab on Web (falling back to in-app route on native/tests).
Future<void> openWebsiteLivePreview(BuildContext context, [String slug = 'home']) async {
  final s = slug.trim();
  final path = (s == 'home' || s.isEmpty || s == '/')
      ? '/?preview=1'
      : (s.startsWith('/') ? '$s?preview=1' : '/$s?preview=1');
  if (kIsWeb) {
    try {
      final targetUri = Uri.base.resolve(path);
      final launched = await launchUrl(
        targetUri,
        webOnlyWindowName: '_blank',
      );
      if (launched) return;
    } catch (_) {}
  }
  if (context.mounted) {
    context.go(path);
  }
}

class CmsColors {
  static const Color navy = Color(0xFF0B3A82);
  static const Color primary = Color(0xFF1D63DC);
  static const Color bg = Color(0xFFF4F7FC);
  static const Color card = Color(0xFFFFFFFF);
  static const Color border = Color(0xFFDDE6F2);
  static const Color textDark = Color(0xFF0F172A);
  static const Color textMuted = Color(0xFF64748B);
  static const Color emerald = Color(0xFF10B981);
  static const Color purple = Color(0xFF7C3AED);
  static const Color amber = Color(0xFFF59E0B);
  static const Color rose = Color(0xFFEF4444);
}

/// Dynamic ERP Theme adapter so Website CMS honors the user's active
/// Light / Dark Mode and Institute Accent Color (`Theme.of(context)`).
class CmsTheme {
  final bool isDark;
  final Color primary;
  final Color bg;
  final Color card;
  final Color surfaceAlt;
  final Color border;
  final Color heading;
  final Color textDark;
  final Color textMuted;
  final Color inputFill;

  const CmsTheme({
    required this.isDark,
    required this.primary,
    required this.bg,
    required this.card,
    required this.surfaceAlt,
    required this.border,
    required this.heading,
    required this.textDark,
    required this.textMuted,
    required this.inputFill,
  });

  factory CmsTheme.of(BuildContext context) {
    final t = Theme.of(context);
    final isDark = t.brightness == Brightness.dark;
    final primary = t.colorScheme.primary;
    return CmsTheme(
      isDark: isDark,
      primary: primary,
      bg: isDark ? t.scaffoldBackgroundColor : const Color(0xFFF4F7FC),
      card: isDark ? t.cardColor : Colors.white,
      surfaceAlt: isDark ? const Color(0xFF162032) : const Color(0xFFF8FAFD),
      border: isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFFDDE6F2),
      heading: isDark ? Colors.white : const Color(0xFF0B3A82),
      textDark: t.colorScheme.onSurface,
      textMuted: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
      inputFill: isDark ? const Color(0xFF0F172A) : Colors.white,
    );
  }
}

/// Pill-style tab strip matching the EduSHAMIT CMS mockups (`ct.primary` active pill).
class CMSPillTabBar extends StatelessWidget {
  final List<(String label, IconData icon, String? badge)> tabs;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  const CMSPillTabBar({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (int i = 0; i < tabs.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            InkWell(
              onTap: () => onSelected(i),
              borderRadius: BorderRadius.circular(11),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
                decoration: BoxDecoration(
                  color: selectedIndex == i ? ct.primary : ct.card,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: selectedIndex == i ? ct.primary : ct.border,
                  ),
                  boxShadow: selectedIndex == i
                      ? [
                          BoxShadow(
                            color: ct.primary.withValues(alpha: 0.24),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : const [],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      tabs[i].$2,
                      size: 16,
                      color: selectedIndex == i ? Colors.white : ct.primary,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      tabs[i].$1,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: selectedIndex == i ? Colors.white : ct.textDark,
                      ),
                    ),
                    if (tabs[i].$3 != null && tabs[i].$3!.isNotEmpty) ...[
                      const SizedBox(width: 7),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: selectedIndex == i
                              ? Colors.white.withValues(alpha: 0.22)
                              : ct.surfaceAlt,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          tabs[i].$3!,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: selectedIndex == i ? Colors.white : ct.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 1. CMSPageHeader — Adapts dynamically to ERP Light/Dark & Brand Accent.
class CMSPageHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> actions;
  final List<(String label, String? route)> breadcrumbs;

  const CMSPageHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actions = const [],
    this.breadcrumbs = const [],
  });

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    final w = MediaQuery.of(context).size.width;
    final compact = w < 780;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (breadcrumbs.isNotEmpty) ...[
          CMSBreadcrumb(items: breadcrumbs),
          const SizedBox(height: 8),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: compact ? 40 : 46,
              height: compact ? 40 : 46,
              decoration: BoxDecoration(
                color: ct.primary.withValues(alpha: ct.isDark ? 0.18 : 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: ct.primary.withValues(alpha: 0.32)),
              ),
              child: Icon(icon, color: ct.primary, size: compact ? 21 : 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 18 : 22,
                      fontWeight: FontWeight.w800,
                      color: ct.heading,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: ct.textMuted),
                  ),
                ],
              ),
            ),
            if (!compact && actions.isNotEmpty) ...[
              const SizedBox(width: 12),
              Flexible(
                fit: FlexFit.loose,
                child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.end, children: actions),
              ),
            ],
          ],
        ),
        if (compact && actions.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: actions),
        ],
      ],
    );
  }
}

/// 2. CMSBreadcrumb — Clickable breadcrumb navigation strip.
class CMSBreadcrumb extends StatelessWidget {
  final List<(String label, String? route)> items;
  const CMSBreadcrumb({super.key, required this.items});

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (int i = 0; i < items.length; i++) ...[
          if (i > 0) Icon(Icons.chevron_right_rounded, size: 15, color: ct.textMuted),
          if (items[i].$2 != null)
            InkWell(
              onTap: () => context.go(items[i].$2!),
              child: Text(
                items[i].$1,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ct.primary),
              ),
            )
          else
            Text(
              items[i].$1,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark),
            ),
        ],
      ],
    );
  }
}

/// 3. CMSStatCard — Theme-aware tinted metric card matching the CMS mockups.
class CMSStatCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color accent;
  final Color tint;
  final String? badge;
  final VoidCallback? onTap;

  const CMSStatCard({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.accent = CmsColors.primary,
    this.tint = const Color(0xFFEEF4FF),
    this.badge,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: ct.isDark
                ? [ct.card, accent.withValues(alpha: 0.14)]
                : [Colors.white, tint.withValues(alpha: 0.72)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: accent.withValues(alpha: ct.isDark ? 0.35 : 0.22)),
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: ct.isDark ? 0.18 : 0.04), blurRadius: 8, offset: const Offset(0, 2)),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: ct.isDark ? accent.withValues(alpha: 0.20) : tint,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, color: accent, size: 20),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: ct.textMuted, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Flexible(
                        child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: ct.textDark)),
                      ),
                      if (badge != null && badge!.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(color: accent.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(6)),
                          child: Text(badge!, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: accent)),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 4. CMSSectionCard — Theme-aware rounded enterprise container card.
class CMSSectionCard extends StatelessWidget {
  final String? title;
  final String? subtitle;
  final IconData? icon;
  final Widget? trailing;
  final Widget child;
  final EdgeInsetsGeometry padding;

  const CMSSectionCard({
    super.key,
    this.title,
    this.subtitle,
    this.icon,
    this.trailing,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: ct.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ct.border),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: ct.isDark ? 0.16 : 0.04), blurRadius: 10, offset: const Offset(0, 3)),
        ],
      ),
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title != null && title!.isNotEmpty) ...[
            Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: ct.primary),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title!, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: ct.heading)),
                      if (subtitle != null && subtitle!.isNotEmpty)
                        Text(subtitle!, style: TextStyle(fontSize: 11.5, color: ct.textMuted)),
                    ],
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
            Divider(height: 20, color: ct.border),
          ],
          child,
        ],
      ),
    );
  }
}

/// 5. CMSStatusBadge — Semantic status pill across all tables & editors.
class CMSStatusBadge extends StatelessWidget {
  final String status;
  const CMSStatusBadge({super.key, required this.status});

  @override
  Widget build(BuildContext context) {
    final s = status.trim().toLowerCase();
    Color bg;
    Color fg;
    switch (s) {
      case 'published':
      case 'active':
      case 'resolved':
      case 'verified':
      case 'optimized':
      case 'connected':
        bg = const Color(0xFFDCFCE7);
        fg = const Color(0xFF166534);
        break;
      case 'in_review':
      case 'in_progress':
      case 'pending':
      case 'waiting_response':
      case 'needs_review':
        bg = const Color(0xFFFEF3C7);
        fg = const Color(0xFFB45309);
        break;
      case 'scheduled':
      case 'approved':
        bg = const Color(0xFFF3E8FF);
        fg = const Color(0xFF6B21A8);
        break;
      case 'new':
      case 'open':
      case 'assigned':
      case 'homepage':
        bg = const Color(0xFFDBEAFE);
        fg = const Color(0xFF1D4ED8);
        break;
      case 'rejected':
      case 'error':
      case 'broken':
        bg = const Color(0xFFFEE2E2);
        fg = const Color(0xFFB91C1C);
        break;
      default:
        bg = const Color(0xFFF1F5F9);
        fg = const Color(0xFF475569);
    }
    final label = s.replaceAll('_', ' ').split(' ').map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}').join(' ');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(label, maxLines: 1, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: fg)),
    );
  }
}

/// 6. CMSSearchField — Debounced search box.
class CMSSearchField extends StatefulWidget {
  final String hint;
  final String initialValue;
  final TextEditingController? controller;
  final ValueChanged<String> onChanged;
  final double? width;

  const CMSSearchField({
    super.key,
    this.hint = 'Search...',
    this.initialValue = '',
    this.controller,
    required this.onChanged,
    this.width,
  });

  @override
  State<CMSSearchField> createState() => _CMSSearchFieldState();
}

class _CMSSearchFieldState extends State<CMSSearchField> {
  late final TextEditingController _ctrl;
  late final bool _ownsController;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _ctrl = widget.controller ?? TextEditingController(text: widget.initialValue);
  }

  @override
  void didUpdateWidget(covariant CMSSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller == null &&
        widget.initialValue != oldWidget.initialValue &&
        widget.initialValue != _ctrl.text) {
      _ctrl.text = widget.initialValue;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    if (_ownsController) {
      _ctrl.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    final field = SizedBox(
      height: 38,
      child: TextField(
        controller: _ctrl,
        onChanged: (val) {
          setState(() {});
          _debounce?.cancel();
          _debounce = Timer(const Duration(milliseconds: 260), () => widget.onChanged(val));
        },
        style: TextStyle(fontSize: 13, color: ct.textDark),
        decoration: InputDecoration(
          hintText: widget.hint,
          hintStyle: TextStyle(fontSize: 12.5, color: ct.textMuted),
          prefixIcon: Icon(Icons.search_rounded, size: 17, color: ct.textMuted),
          suffixIcon: _ctrl.text.isNotEmpty
              ? IconButton(
                  icon: Icon(Icons.close_rounded, size: 15, color: ct.textMuted),
                  onPressed: () {
                    _ctrl.clear();
                    widget.onChanged('');
                    setState(() {});
                  },
                )
              : null,
          filled: true,
          fillColor: ct.inputFill,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: ct.border)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: ct.primary, width: 1.4)),
        ),
      ),
    );
    if (widget.width != null) return SizedBox(width: widget.width, child: field);
    return field;
  }
}

/// 7. CMSLookupDropdown — Searchable dropdown backed 100% by `lookup_keys` / `lookup_values`.
class CMSLookupDropdown extends StatefulWidget {
  final String lookupKey;
  final String? value;
  final ValueChanged<String?> onChanged;
  final String? label;
  final String? hint;
  final bool includeAllOption;
  final String allLabel;
  final double? width;
  final List<SystemLookupOption> extraFallbackOptions;

  const CMSLookupDropdown({
    super.key,
    required this.lookupKey,
    required this.value,
    required this.onChanged,
    this.label,
    this.hint,
    this.includeAllOption = false,
    this.allLabel = 'All',
    this.width,
    this.extraFallbackOptions = const [],
  });

  @override
  State<CMSLookupDropdown> createState() => _CMSLookupDropdownState();
}

class _CMSLookupDropdownState extends State<CMSLookupDropdown> {
  List<SystemLookupOption> _options = const [];

  @override
  void initState() {
    super.initState();
    _syncOptions();
    SystemLookupService.instance.ensureLoaded(platformMode: false).then((_) {
      if (mounted) _syncOptions();
    });
  }

  @override
  void didUpdateWidget(CMSLookupDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lookupKey != widget.lookupKey || oldWidget.includeAllOption != widget.includeAllOption) {
      _syncOptions();
    }
  }

  void _syncOptions() {
    var list = SystemLookupService.instance.cachedOptions(
      widget.lookupKey,
      fallback: widget.extraFallbackOptions,
      platformMode: false,
    );
    if (list.isEmpty && widget.extraFallbackOptions.isNotEmpty) {
      list = widget.extraFallbackOptions;
    }
    final merged = widget.includeAllOption
        ? [SystemLookupOption(code: 'all', label: widget.allLabel), ...list]
        : list;
    setState(() => _options = merged);
  }

  @override
  Widget build(BuildContext context) {
    final normalizedVal = widget.value != null &&
            _options.any((o) => o.code.toLowerCase() == widget.value!.toLowerCase())
        ? _options.firstWhere((o) => o.code.toLowerCase() == widget.value!.toLowerCase()).code
        : (widget.includeAllOption && _options.isNotEmpty ? _options.first.code : null);

    return AppSearchableDropdown<String>(
      value: normalizedVal,
      items: _options.map((e) => e.code).toList(),
      itemLabel: (code) {
        final found = _options.where((o) => o.code == code);
        return found.isNotEmpty ? found.first.label : code;
      },
      itemSubtitle: (code) {
        final found = _options.where((o) => o.code == code);
        if (found.isEmpty || found.first.description.isEmpty) return null;
        return found.first.description;
      },
      onChanged: widget.onChanged,
      label: widget.label,
      hint: widget.hint ?? widget.allLabel,
      width: widget.width,
      dropdownWidth: (widget.width ?? 220) < 250 ? 270 : widget.width,
      compact: true,
      pinAllOption: widget.includeAllOption,
    );
  }
}

/// 8. CMSCampusDropdown — Searchable Campus selector from live `/campuses`.
class CMSCampusDropdown extends StatelessWidget {
  final List<Map<String, dynamic>> campuses;
  final String? value;
  final ValueChanged<String?> onChanged;
  final bool includeAll;
  final String allLabel;
  final double? width;
  final String? label;

  const CMSCampusDropdown({
    super.key,
    required this.campuses,
    required this.value,
    required this.onChanged,
    this.includeAll = true,
    this.allLabel = 'All Campuses',
    this.width,
    this.label,
  });

  @override
  Widget build(BuildContext context) {
    final ids = <String>[if (includeAll) 'all', ...campuses.map((c) => (c['id'] ?? '').toString()).where((id) => id.isNotEmpty)];
    final norm = value != null && ids.contains(value) ? value : (includeAll ? 'all' : null);

    return AppSearchableDropdown<String>(
      value: norm,
      items: ids,
      itemLabel: (id) {
        if (id == 'all') return allLabel;
        final c = campuses.where((x) => (x['id'] ?? '').toString() == id);
        return c.isNotEmpty ? (c.first['name'] ?? id).toString() : id;
      },
      onChanged: onChanged,
      label: label,
      hint: allLabel,
      width: width,
      dropdownWidth: 260,
      compact: true,
      pinAllOption: includeAll,
    );
  }
}

/// 9. CMSPageDropdown — Searchable Internal Page Link selector from live `website_pages`.
class CMSPageDropdown extends StatelessWidget {
  final List<Map<String, dynamic>> pages;
  final String? valueSlugOrRoute;
  final ValueChanged<String?> onChanged;
  final String? label;
  final double? width;

  const CMSPageDropdown({
    super.key,
    required this.pages,
    required this.valueSlugOrRoute,
    required this.onChanged,
    this.label,
    this.width,
  });

  @override
  Widget build(BuildContext context) {
    final routes = <String>{
      '/',
      '/about',
      '/academics',
      '/admissions',
      '/admissions/apply',
      '/admissions/track',
      '/campus-life',
      '/facilities',
      '/news-events',
      '/careers',
      '/contact',
    };
    for (final p in pages) {
      final s = (p['slug'] ?? '').toString().trim();
      if (s.isNotEmpty) {
        routes.add(s == 'home' ? '/' : (s.startsWith('/') ? s : '/$s'));
      }
    }
    final list = routes.toList();
    final norm = valueSlugOrRoute != null && list.contains(valueSlugOrRoute) ? valueSlugOrRoute : null;

    return AppSearchableDropdown<String>(
      value: norm,
      items: list,
      itemLabel: (route) {
        if (route == '/') return 'Home (/)';
        final match = pages.where((p) {
          final s = (p['slug'] ?? '').toString();
          return '/$s' == route || s == route;
        });
        if (match.isNotEmpty) return '${match.first['title']} ($route)';
        return route;
      },
      onChanged: onChanged,
      label: label,
      hint: 'Select page',
      width: width,
      dropdownWidth: 290,
      compact: true,
    );
  }
}

/// 10. CMSFilterBar — Responsive toolbar wrapping search + filter dropdowns + action buttons.
class CMSFilterBar extends StatelessWidget {
  final List<Widget> children;
  final List<Widget> trailing;

  const CMSFilterBar({
    super.key,
    required this.children,
    this.trailing = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: children),
        if (trailing.isNotEmpty)
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: trailing),
      ],
    );
  }
}

/// 11. CMSActionMenu — Consistent popup menu for table & card actions.
class CMSActionMenu extends StatelessWidget {
  final List<(String value, String label, IconData icon, Color? color)> actions;
  final ValueChanged<String> onSelected;

  const CMSActionMenu({super.key, required this.actions, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    return PopupMenuButton<String>(
      icon: Icon(Icons.more_vert_rounded, size: 19, color: ct.textMuted),
      onSelected: onSelected,
      color: ct.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      itemBuilder: (_) => actions
          .map((a) => PopupMenuItem<String>(
                value: a.$1,
                child: Row(
                  children: [
                    Icon(a.$3, size: 17, color: a.$4 ?? ct.textDark),
                    const SizedBox(width: 10),
                    Text(a.$2, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: a.$4 ?? ct.textDark)),
                  ],
                ),
              ))
          .toList(),
    );
  }
}

/// 12. CMSRightDetailPanel — Slide/side inspection panel matching Pages & Media screens.
class CMSRightDetailPanel extends StatelessWidget {
  final String title;
  final VoidCallback? onClose;
  final Widget child;

  const CMSRightDetailPanel({super.key, required this.title, this.onClose, required this.child});

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: ct.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ct.border),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: ct.isDark ? 0.2 : 0.05), blurRadius: 12, offset: const Offset(0, 3))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
            decoration: BoxDecoration(
              color: ct.surfaceAlt,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
              border: Border(bottom: BorderSide(color: ct.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: ct.heading)),
                ),
                if (onClose != null)
                  IconButton(
                    icon: Icon(Icons.close_rounded, size: 18, color: ct.textMuted),
                    onPressed: onClose,
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ),
          Padding(padding: const EdgeInsets.all(14), child: child),
        ],
      ),
    );
  }
}

/// 13. CMSConfirmationDialog — Consistent confirmation dialog before destructive actions.
Future<bool> showCMSConfirmationDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  Color confirmColor = CmsColors.rose,
}) async {
  final ct = CmsTheme.of(context);
  final res = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: ct.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading, fontSize: 17)),
      content: Text(message, style: TextStyle(fontSize: 13.5, color: ct.textDark, height: 1.45)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: ElevatedButton.styleFrom(backgroundColor: confirmColor, foregroundColor: Colors.white),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return res == true;
}

/// 14. CMSFormField — Standardized form field with clean enterprise border & helper text.
class CMSFormField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final String? hint;
  final int maxLines;
  final bool required;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboardType;

  const CMSFormField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.maxLines = 1,
    this.required = false,
    this.onChanged,
    this.keyboardType,
  });

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        RichText(
          text: TextSpan(
            text: label,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark),
            children: required ? const [TextSpan(text: ' *', style: TextStyle(color: CmsColors.rose))] : const [],
          ),
        ),
        const SizedBox(height: 5),
        TextFormField(
          controller: controller,
          maxLines: maxLines,
          keyboardType: keyboardType,
          onChanged: onChanged,
          style: TextStyle(fontSize: 13, color: ct.textDark),
          validator: required ? (v) => (v == null || v.trim().isEmpty) ? '$label is required' : null : null,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(fontSize: 12.5, color: ct.textMuted),
            filled: true,
            fillColor: ct.inputFill,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: ct.border)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: ct.primary, width: 1.4)),
            errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: const BorderSide(color: CmsColors.rose)),
          ),
        ),
      ],
    );
  }
}

/// 15. CMSMediaPicker & CMSImageUploader — Opens Media Library modal or direct file upload.
Future<String?> showCMSMediaPickerDialog(BuildContext context, WidgetRef ref, {String initialGroup = 'image'}) async {
  return showDialog<String>(
    context: context,
    builder: (ctx) => _MediaPickerModal(ref: ref, initialGroup: initialGroup),
  );
}

class _MediaPickerModal extends StatefulWidget {
  final WidgetRef ref;
  final String initialGroup;
  const _MediaPickerModal({required this.ref, required this.initialGroup});

  @override
  State<_MediaPickerModal> createState() => _MediaPickerModalState();
}

class _MediaPickerModalState extends State<_MediaPickerModal> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _uploading = false;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final repo = widget.ref.read(websiteCmsRepositoryProvider);
      final data = await repo.listMedia(mediaGroup: widget.initialGroup, search: _search);
      if (mounted) setState(() => _items = (data['items'] as List? ?? []).cast<Map<String, dynamic>>());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _uploadNew() async {
    final res = await FilePicker.platform.pickFiles(withData: true);
    if (res == null || res.files.isEmpty || res.files.first.bytes == null) return;
    setState(() => _uploading = true);
    try {
      final repo = widget.ref.read(websiteCmsRepositoryProvider);
      final f = res.files.first;
      final row = await repo.uploadMediaBytes(f.bytes!, f.name);
      final url = (row['public_url'] ?? '').toString();
      if (url.isNotEmpty && mounted) Navigator.pop(context, url);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    return Dialog(
      backgroundColor: ct.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780, maxHeight: 580),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              decoration: BoxDecoration(
                color: ct.surfaceAlt,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                border: Border(bottom: BorderSide(color: ct.border)),
              ),
              child: Row(
                children: [
                  Icon(Icons.photo_library_outlined, color: ct.primary),
                  const SizedBox(width: 10),
                  Expanded(child: Text('Choose from Media Library', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: ct.heading))),
                  ElevatedButton.icon(
                    onPressed: _uploading ? null : _uploadNew,
                    icon: const Icon(Icons.cloud_upload_outlined, size: 17),
                    label: Text(_uploading ? 'Uploading...' : 'Upload New'),
                    style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                  ),
                  const SizedBox(width: 6),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: CMSSearchField(
                hint: 'Search media files by name or alt text...',
                onChanged: (q) {
                  _search = q;
                  _load();
                },
              ),
            ),
            Expanded(
              child: _loading
                  ? const CMSLoadingState()
                  : _items.isEmpty
                      ? const CMSEmptyState(icon: Icons.photo_library_outlined, title: 'No media assets found', message: 'Upload an image or PDF above to use across your website.')
                      : GridView.builder(
                          padding: const EdgeInsets.all(14),
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 170,
                            childAspectRatio: 0.9,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                          ),
                          itemCount: _items.length,
                          itemBuilder: (_, idx) {
                            final m = _items[idx];
                            final url = (m['public_url'] ?? '').toString();
                            return InkWell(
                              onTap: () => Navigator.pop(context, url),
                              borderRadius: BorderRadius.circular(11),
                              child: Container(
                                decoration: BoxDecoration(color: ct.surfaceAlt, borderRadius: BorderRadius.circular(11), border: Border.all(color: ct.border)),
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(child: WebsiteMediaImage(url: url, fit: BoxFit.cover)),
                                    Padding(
                                      padding: const EdgeInsets.all(7),
                                      child: Text((m['file_name'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: ct.heading)),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Inline Image preview + Library picker + Direct Upload control.
class CMSImageUploader extends ConsumerWidget {
  final String label;
  final TextEditingController controller;
  final VoidCallback? onChanged;

  const CMSImageUploader({
    super.key,
    required this.label,
    required this.controller,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ct = CmsTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark)),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: ct.border), color: ct.surfaceAlt),
          child: Row(
            children: [
              WebsiteMediaImage(url: controller.text, width: 64, height: 48, borderRadius: BorderRadius.circular(8)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      controller.text.isEmpty ? 'No image selected' : controller.text.split('/').last,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.heading),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () async {
                            final picked = await showCMSMediaPickerDialog(context, ref);
                            if (picked != null) {
                              controller.text = picked;
                              onChanged?.call();
                            }
                          },
                          icon: const Icon(Icons.photo_library_outlined, size: 14),
                          label: const Text('Select Image', style: TextStyle(fontSize: 11.5)),
                          style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                        ),
                        if (controller.text.isNotEmpty)
                          IconButton(
                            onPressed: () {
                              controller.clear();
                              onChanged?.call();
                            },
                            icon: const Icon(Icons.delete_outline, size: 16, color: CmsColors.rose),
                            tooltip: 'Remove',
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Reusable self-managed inline image picker for dynamic list items and cards.
class CMSInlineImageField extends StatefulWidget {
  final String label;
  final String initialValue;
  final ValueChanged<String> onChanged;

  const CMSInlineImageField({
    super.key,
    required this.label,
    required this.initialValue,
    required this.onChanged,
  });

  @override
  State<CMSInlineImageField> createState() => _CMSInlineImageFieldState();
}

class _CMSInlineImageFieldState extends State<CMSInlineImageField> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialValue);
  }

  @override
  void didUpdateWidget(covariant CMSInlineImageField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialValue != oldWidget.initialValue && widget.initialValue != _ctrl.text) {
      _ctrl.text = widget.initialValue;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CMSImageUploader(
      label: widget.label,
      controller: _ctrl,
      onChanged: () {
        if (mounted) setState(() {});
        widget.onChanged(_ctrl.text.trim());
      },
    );
  }
}

/// Real Document (PDF / DOCX / XLSX / CSV / TXT) uploader + Media Library picker.
class CMSDocumentUploader extends ConsumerStatefulWidget {
  final String label;
  final TextEditingController controller;
  final VoidCallback? onChanged;

  const CMSDocumentUploader({
    super.key,
    required this.label,
    required this.controller,
    this.onChanged,
  });

  @override
  ConsumerState<CMSDocumentUploader> createState() => _CMSDocumentUploaderState();
}

class _CMSDocumentUploaderState extends ConsumerState<CMSDocumentUploader> {
  bool _uploading = false;

  Future<void> _uploadLocalDoc() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'csv', 'txt'],
      withData: true,
    );
    if (res == null || res.files.isEmpty || res.files.first.bytes == null) return;
    setState(() => _uploading = true);
    try {
      final f = res.files.first;
      final row = await ref.read(websiteCmsRepositoryProvider).uploadMediaBytes(f.bytes!, f.name);
      final url = (row['public_url'] ?? '').toString();
      if (url.isNotEmpty) {
        widget.controller.text = url;
        widget.onChanged?.call();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Uploaded "${f.name}" successfully.')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Document upload failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    final urlText = widget.controller.text.trim();
    final fileName = urlText.isEmpty ? 'No document attached' : urlText.split('/').last.split('?').first;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark)),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: ct.border),
            color: ct.surfaceAlt,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withValues(alpha: ct.isDark ? 0.20 : 0.10),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.picture_as_pdf_rounded, color: Color(0xFFEF4444), size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.heading),
                        ),
                        if (urlText.isNotEmpty)
                          Text(
                            urlText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: ct.textMuted),
                          ),
                      ],
                    ),
                  ),
                  if (urlText.isNotEmpty)
                    IconButton(
                      onPressed: () {
                        widget.controller.clear();
                        if (mounted) setState(() {});
                        widget.onChanged?.call();
                      },
                      icon: const Icon(Icons.delete_outline, size: 17, color: CmsColors.rose),
                      tooltip: 'Remove document',
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ElevatedButton.icon(
                    onPressed: _uploading ? null : _uploadLocalDoc,
                    icon: const Icon(Icons.upload_file_rounded, size: 15),
                    label: Text(_uploading ? 'Uploading...' : 'Upload from Computer', style: const TextStyle(fontSize: 11.5)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ct.primary,
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showCMSMediaPickerDialog(context, ref, initialGroup: 'document');
                      if (picked != null && picked.isNotEmpty) {
                        widget.controller.text = picked;
                        if (mounted) setState(() {});
                        widget.onChanged?.call();
                      }
                    },
                    icon: const Icon(Icons.folder_open_rounded, size: 15),
                    label: const Text('Choose from Media Library', style: TextStyle(fontSize: 11.5)),
                    style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Self-managed inline document picker/uploader for list items and downloads.
class CMSInlineDocumentField extends StatefulWidget {
  final String label;
  final String initialValue;
  final ValueChanged<String> onChanged;

  const CMSInlineDocumentField({
    super.key,
    required this.label,
    required this.initialValue,
    required this.onChanged,
  });

  @override
  State<CMSInlineDocumentField> createState() => _CMSInlineDocumentFieldState();
}

class _CMSInlineDocumentFieldState extends State<CMSInlineDocumentField> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialValue);
  }

  @override
  void didUpdateWidget(covariant CMSInlineDocumentField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialValue != oldWidget.initialValue && widget.initialValue != _ctrl.text) {
      _ctrl.text = widget.initialValue;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CMSDocumentUploader(
      label: widget.label,
      controller: _ctrl,
      onChanged: () {
        if (mounted) setState(() {});
        widget.onChanged(_ctrl.text.trim());
      },
    );
  }
}

/// 16. CMSRichTextEditor — Formatted content toolbar + editor.
class CMSRichTextEditor extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final int minLines;

  const CMSRichTextEditor({super.key, required this.label, required this.controller, this.minLines = 5});

  void _wrapSelection(String prefix, String suffix) {
    final text = controller.text;
    final sel = controller.selection;
    if (!sel.isValid || sel.start == sel.end) {
      controller.text = '$text$prefix text$suffix';
      return;
    }
    final selected = text.substring(sel.start, sel.end);
    controller.text = text.replaceRange(sel.start, sel.end, '$prefix$selected$suffix');
  }

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark)),
        const SizedBox(height: 5),
        Container(
          decoration: BoxDecoration(color: ct.inputFill, borderRadius: BorderRadius.circular(10), border: Border.all(color: ct.border)),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: ct.surfaceAlt,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
                  border: Border(bottom: BorderSide(color: ct.border)),
                ),
                child: Wrap(
                  spacing: 2,
                  children: [
                    IconButton(onPressed: () => _wrapSelection('**', '**'), icon: const Icon(Icons.format_bold, size: 17), tooltip: 'Bold', visualDensity: VisualDensity.compact),
                    IconButton(onPressed: () => _wrapSelection('_', '_'), icon: const Icon(Icons.format_italic, size: 17), tooltip: 'Italic', visualDensity: VisualDensity.compact),
                    IconButton(onPressed: () => _wrapSelection('\n## ', ''), icon: const Icon(Icons.title, size: 17), tooltip: 'Heading', visualDensity: VisualDensity.compact),
                    IconButton(onPressed: () => _wrapSelection('\n- ', ''), icon: const Icon(Icons.format_list_bulleted, size: 17), tooltip: 'Bullet List', visualDensity: VisualDensity.compact),
                    IconButton(onPressed: () => _wrapSelection('[', '](https://)'), icon: const Icon(Icons.link, size: 17), tooltip: 'Insert Link', visualDensity: VisualDensity.compact),
                  ],
                ),
              ),
              TextField(
                controller: controller,
                minLines: minLines,
                maxLines: minLines + 5,
                style: TextStyle(fontSize: 13, height: 1.45, color: ct.textDark),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.all(12),
                  hintText: 'Write formatted content...',
                  hintStyle: TextStyle(color: ct.textMuted),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 17. CMSDataTable — Enterprise paginated theme-aware data table.
class CMSDataTable extends StatelessWidget {
  final List<String> columns;
  final List<List<Widget>> rows;
  final int totalCount;
  final int page;
  final int pageSize;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<int>? onPageSizeChanged;

  const CMSDataTable({
    super.key,
    required this.columns,
    required this.rows,
    required this.totalCount,
    required this.page,
    required this.pageSize,
    required this.onPageChanged,
    this.onPageSizeChanged,
  });

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    final totalPages = (totalCount / pageSize).ceil().clamp(1, 999);
    final startIdx = totalCount == 0 ? 0 : (page - 1) * pageSize + 1;
    final endIdx = (page * pageSize).clamp(0, totalCount);

    return Container(
      decoration: BoxDecoration(color: ct.card, borderRadius: BorderRadius.circular(14), border: Border.all(color: ct.border)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (_, c) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: math.max(c.maxWidth, 740)),
                child: DataTable(
                  headingRowColor: WidgetStateProperty.all(ct.surfaceAlt),
                  dataRowMinHeight: 54,
                  dataRowMaxHeight: 68,
                  columnSpacing: 16,
                  horizontalMargin: 16,
                  columns: columns
                      .map((col) => DataColumn(
                            label: Text(col, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: ct.heading)),
                          ))
                      .toList(),
                  rows: rows
                      .map((cells) => DataRow(cells: cells.map((w) => DataCell(w)).toList()))
                      .toList(),
                ),
              ),
            ),
          ),
          Divider(height: 1, color: ct.border),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                Text('Showing $startIdx – $endIdx of $totalCount items', style: TextStyle(fontSize: 12, color: ct.textMuted)),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      onPressed: page > 1 ? () => onPageChanged(page - 1) : null,
                      icon: const Icon(Icons.chevron_left_rounded),
                      visualDensity: VisualDensity.compact,
                    ),
                    Text('Page $page / $totalPages', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.textDark)),
                    IconButton(
                      onPressed: page < totalPages ? () => onPageChanged(page + 1) : null,
                      icon: const Icon(Icons.chevron_right_rounded),
                      visualDensity: VisualDensity.compact,
                    ),
                    if (onPageSizeChanged != null) ...[
                      const SizedBox(width: 8),
                      AppSearchableDropdown<int>(
                        value: pageSize,
                        items: const [10, 20, 50],
                        itemLabel: (n) => '$n / page',
                        onChanged: (v) {
                          if (v != null) onPageSizeChanged!(v);
                        },
                        width: 112,
                        dropdownWidth: 140,
                        compact: true,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 18. CMSResponsivePreview — Live Desktop / Tablet / Mobile preview switcher frame.
class CMSResponsivePreview extends StatelessWidget {
  final String mode; // desktop, tablet, mobile
  final ValueChanged<String>? onModeChanged;
  final Widget child;

  const CMSResponsivePreview({super.key, required this.mode, this.onModeChanged, required this.child});

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    final double targetWidth = mode == 'mobile' ? 390 : (mode == 'tablet' ? 768 : 1120);
    return Column(
      children: [
        if (onModeChanged != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'desktop', icon: Icon(Icons.desktop_windows_rounded, size: 16), label: Text('Desktop')),
                ButtonSegment(value: 'tablet', icon: Icon(Icons.tablet_mac_rounded, size: 16), label: Text('Tablet')),
                ButtonSegment(value: 'mobile', icon: Icon(Icons.phone_iphone_rounded, size: 16), label: Text('Mobile')),
              ],
              selected: {mode},
              onSelectionChanged: (s) => onModeChanged!(s.first),
            ),
          ),
        Expanded(
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              width: targetWidth,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: ct.border, width: 1.5),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: ct.isDark ? 0.28 : 0.08), blurRadius: 16, offset: const Offset(0, 4))],
              ),
              clipBehavior: Clip.antiAlias,
              child: Theme(
                data: ThemeData(
                  useMaterial3: true,
                  brightness: Brightness.light,
                  colorScheme: ColorScheme.light(primary: ct.primary, surface: Colors.white),
                  scaffoldBackgroundColor: Colors.white,
                  cardColor: Colors.white,
                ),
                child: DefaultTextStyle.merge(
                  style: const TextStyle(color: Color(0xFF0F172A)),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 19. CMSLoadingState / CMSEmptyState / CMSErrorState
class CMSLoadingState extends StatelessWidget {
  final String label;
  const CMSLoadingState({super.key, this.label = 'Loading website CMS data...'});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: CmsColors.primary),
            const SizedBox(height: 14),
            Text(label, style: const TextStyle(fontSize: 13, color: CmsColors.textMuted)),
          ],
        ),
      ),
    );
  }
}

class CMSEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  const CMSEmptyState({super.key, required this.icon, required this.title, required this.message, this.action});

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: ct.primary.withValues(alpha: 0.14), shape: BoxShape.circle),
              child: Icon(icon, size: 32, color: ct.primary),
            ),
            const SizedBox(height: 14),
            Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: ct.heading)),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Text(message, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: ct.textMuted, height: 1.45)),
            ),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

class CMSErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const CMSErrorState({super.key, required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    return CMSEmptyState(
      icon: Icons.error_outline_rounded,
      title: 'Could not load CMS data',
      message: message,
      action: ElevatedButton.icon(
        onPressed: onRetry,
        icon: const Icon(Icons.refresh_rounded, size: 17),
        label: const Text('Retry'),
        style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
      ),
    );
  }
}
