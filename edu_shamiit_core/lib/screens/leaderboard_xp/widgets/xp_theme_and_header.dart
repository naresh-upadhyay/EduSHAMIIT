import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../../../constants/app_fonts.dart';
import '../../../constants/student_colors.dart';
import '../../../widgets/dropdowns/dropdowns.dart';
import '../models/leaderboard_xp_models.dart';
import '../services/leaderboard_xp_api_service.dart';

class XpPalette {
  static const Color bg = Color(0xFFF4F7FC);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color paleBlue = Color(0xFFF0F5FF);
  static const Color border = Color(0xFFE2E8F0);
  static const Color blueBorder = Color(0xFFDBEAFE);
  static const Color primary = Color(0xFF2563EB);
  static const Color indigo = Color(0xFF4F46E5);
  static const Color purple = Color(0xFF7C3AED);
  static const Color emerald = Color(0xFF10B981);
  static const Color amber = Color(0xFFF59E0B);
  static const Color rose = Color(0xFFEF4444);
  static const Color cyan = Color(0xFF06B6D4);
  static const Color textPrimary = Color(0xFF0F172A);
  static const Color textSecondary = Color(0xFF475569);
  static const Color textMuted = Color(0xFF94A3B8);

  static const LinearGradient activeTabGradient = LinearGradient(
    colors: [Color(0xFF2563EB), Color(0xFF1D4ED8)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient heroGradient = LinearGradient(
    colors: [Color(0xFF4F46E5), Color(0xFF7C3AED)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient primaryRankGradient = LinearGradient(
    colors: [Color(0xFF2563EB), Color(0xFF4F46E5)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const List<Color> chartColors = [
    Color(0xFF3B82F6),
    Color(0xFF8B5CF6),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFF06B6D4),
    Color(0xFFEC4899),
    Color(0xFF6366F1),
    Color(0xFF14B8A6),
  ];
}

/// Adaptive theme resolver that respects EduSHAMIIT Dark & Light themes while keeping
/// the signature Blue/Purple/Emerald visual language from the Performance & XP designs.
class XpThemeColors {
  final bool isDark;
  final Color bg;
  final Color surface;
  final Color paleSurface;
  final Color inputFill;
  final Color border;
  final Color blueBorder;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color primary;

  const XpThemeColors({
    required this.isDark,
    required this.bg,
    required this.surface,
    required this.paleSurface,
    required this.inputFill,
    required this.border,
    required this.blueBorder,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.primary,
  });

  factory XpThemeColors.of(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final p = theme.colorScheme.primary;
    if (isDark) {
      return XpThemeColors(
        isDark: true,
        bg: StudentColors.darkBackground,
        surface: StudentColors.darkSurface,
        paleSurface: const Color(0xFF263349),
        inputFill: const Color(0xFF0F172A),
        border: StudentColors.darkBorder,
        blueBorder: const Color(0xFF3B5278),
        textPrimary: StudentColors.darkText,
        textSecondary: const Color(0xFFCBD5E1),
        textMuted: StudentColors.darkText2,
        primary: p,
      );
    }
    return const XpThemeColors(
      isDark: false,
      bg: XpPalette.bg,
      surface: XpPalette.surface,
      paleSurface: XpPalette.paleBlue,
      inputFill: Color(0xFFF8FAFC),
      border: XpPalette.border,
      blueBorder: XpPalette.blueBorder,
      textPrimary: XpPalette.textPrimary,
      textSecondary: XpPalette.textSecondary,
      textMuted: XpPalette.textMuted,
      primary: XpPalette.primary,
    );
  }
}

String formatXpNumber(num? value) {
  final n = (value ?? 0).round();
  return n.toString().replaceAllMapped(
        RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
        (m) => '${m[1]},',
      );
}

class XpHeaderAndTabs extends StatelessWidget {
  final int activeTab;
  final String recipientSubTab;
  final XpFilterOptions options;
  final String financialYear;
  final bool canManage;
  final ValueChanged<int> onTabChanged;
  final ValueChanged<String> onRecipientChanged;
  final ValueChanged<String> onFinancialYearChanged;
  final ValueChanged<String> onExport;
  final VoidCallback onRefresh;
  final VoidCallback? onAwardXp;
  final VoidCallback? onOpenWallet;

  const XpHeaderAndTabs({
    super.key,
    required this.activeTab,
    required this.recipientSubTab,
    required this.options,
    required this.financialYear,
    required this.canManage,
    required this.onTabChanged,
    required this.onRecipientChanged,
    required this.onFinancialYearChanged,
    required this.onExport,
    required this.onRefresh,
    this.onAwardXp,
    this.onOpenWallet,
  });

  static const _tabs = [
    (Icons.dashboard_customize_rounded, 'Overview'),
    (Icons.emoji_events_rounded, 'Leaderboard'),
    (Icons.workspace_premium_rounded, 'Competitions'),
    (Icons.track_changes_rounded, 'Goals & OKRs'),
    (Icons.verified_rounded, 'Achievements'),
    (Icons.card_giftcard_rounded, 'Rewards'),
    (Icons.bar_chart_rounded, 'Analytics'),
    (Icons.settings_rounded, 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final financialYears = options.lookup('FINANCIAL_YEAR');
    final showAllPill = activeTab == 0 || activeTab >= 3;
    final showRecipientBar = activeTab <= 6;
    final width = MediaQuery.sizeOf(context).width;
    final isCompact = width < 920;
    final isMobile = width < 640;
    final hPad = isMobile ? 12.0 : 20.0;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 10),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.border)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: c.isDark ? 0.22 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: isCompact ? width - (hPad * 2) : width * 0.56),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: isMobile ? 38 : 42,
                      height: isMobile ? 38 : 42,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(colors: [Color(0xFFFEF3C7), Color(0xFFFDE68A)]),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFFCD34D)),
                      ),
                      child: Center(child: Text('🏆', style: TextStyle(fontSize: isMobile ? 18 : 20))),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Performance & XP System',
                                style: TextStyle(
                                  fontFamily: AppFonts.heading,
                                  fontSize: isMobile ? 15.5 : 18,
                                  fontWeight: FontWeight.w800,
                                  color: c.isDark ? const Color(0xFF93C5FD) : XpPalette.indigo,
                                ),
                              ),
                              if (!isMobile)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                                  decoration: BoxDecoration(
                                    gradient: XpPalette.heroGradient,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: const Text(
                                    'Students • Teachers • Staff',
                                    style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 1),
                          Text(
                            'Continuous growth, recognition & OKR platform',
                            style: TextStyle(fontSize: 11.5, color: c.textSecondary),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (onOpenWallet != null)
                    OutlinedButton.icon(
                      onPressed: onOpenWallet,
                      icon: const Icon(Icons.account_balance_wallet_outlined, size: 15),
                      label: Text(isMobile ? 'Wallet' : 'My Wallet', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: c.isDark ? const Color(0xFF93C5FD) : XpPalette.indigo,
                        side: BorderSide(color: c.blueBorder),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 12, vertical: 8),
                      ),
                    ),
                  if (canManage && onAwardXp != null)
                    Container(
                      decoration: BoxDecoration(
                        gradient: XpPalette.activeTabGradient,
                        borderRadius: BorderRadius.circular(10),
                        boxShadow: [
                          BoxShadow(color: XpPalette.primary.withValues(alpha: 0.25), blurRadius: 8, offset: const Offset(0, 3)),
                        ],
                      ),
                      child: ElevatedButton.icon(
                        onPressed: onAwardXp,
                        icon: const Icon(Icons.bolt_rounded, size: 15),
                        label: const Text('Award XP', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          shadowColor: Colors.transparent,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 14, vertical: 8),
                        ),
                      ),
                    ),
                  if (!isCompact)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        gradient: c.isDark
                            ? const LinearGradient(colors: [Color(0xFF1E293B), Color(0xFF28204A)])
                            : const LinearGradient(colors: [Color(0xFFEEF2FF), Color(0xFFF5F3FF)]),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: c.blueBorder),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('👑', style: TextStyle(fontSize: 16)),
                          const SizedBox(width: 7),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Grow • Perform • Lead',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: c.isDark ? const Color(0xFFA5B4FC) : XpPalette.indigo,
                                ),
                              ),
                              Text(
                                'Earn XP, achieve goals & get rewarded',
                                style: TextStyle(fontSize: 9.5, color: c.textSecondary),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),

          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: List.generate(_tabs.length, (i) {
                final (icon, label) = _tabs[i];
                final active = activeTab == i;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: InkWell(
                    onTap: () => onTabChanged(i),
                    borderRadius: BorderRadius.circular(11),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 13, vertical: 7),
                      decoration: BoxDecoration(
                        gradient: active ? XpPalette.activeTabGradient : null,
                        color: active ? null : c.paleSurface,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: active ? Colors.transparent : c.border),
                        boxShadow: active
                            ? [BoxShadow(color: XpPalette.primary.withValues(alpha: 0.28), blurRadius: 8, offset: const Offset(0, 3))]
                            : null,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 14, color: active ? Colors.white : c.textSecondary),
                          const SizedBox(width: 6),
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: active ? Colors.white : c.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),

          const SizedBox(height: 8),

          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (showRecipientBar)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showAllPill) _subPill(c, 'ALL', isMobile ? 'All' : 'All (Institution)', Icons.public_rounded),
                      _subPill(c, 'STUDENT', 'Students', Icons.school_rounded),
                      _subPill(c, 'STAFF_ALL', isMobile ? 'Staff' : 'Teachers & Staff', Icons.badge_rounded),
                      _subPill(c, 'INSTITUTION', 'Institutions', Icons.domain_rounded),
                    ],
                  ),
                )
              else
                Text(
                  'Administrator Policy, Automated Rules, Levels & Appeals Governance',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.textSecondary),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (financialYears.isNotEmpty)
                    Container(
                      height: 34,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: c.inputFill,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: c.border),
                      ),
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: financialYear == 'ALL'
                            ? 'ALL'
                            : (financialYears.any((f) => f.label == financialYear)
                                ? financialYear
                                : financialYears.first.label),
                        label: 'Financial Year',
                        borderless: true,
                        isExpanded: false,
                        compact: true,
                        pinAllOption: false,
                        dropdownWidth: 220,
                        dropdownColor: c.surface,
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: c.textPrimary),
                        items: [
                          DropdownMenuItem(
                            value: 'ALL',
                            child: Text('📅 All Financial Years', style: TextStyle(fontSize: 11.5, color: c.textPrimary)),
                          ),
                          ...financialYears.map((f) => DropdownMenuItem(
                                value: f.label,
                                child: Text('📅 ${f.label}', style: TextStyle(fontSize: 11.5, color: c.textPrimary)),
                              )),
                        ],
                        onChanged: (v) {
                          if (v != null) onFinancialYearChanged(v);
                        },
                      ),
                    ),
                  PopupMenuButton<String>(
                    onSelected: onExport,
                    color: c.surface,
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 'csv', child: Text('Export CSV (.csv)', style: TextStyle(color: c.textPrimary))),
                      PopupMenuItem(value: 'xlsx', child: Text('Export Excel (.xlsx)', style: TextStyle(color: c.textPrimary))),
                      PopupMenuItem(value: 'pdf', child: Text('Export PDF (.pdf)', style: TextStyle(color: c.textPrimary))),
                    ],
                    child: Container(
                      height: 34,
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                      decoration: BoxDecoration(
                        color: c.inputFill,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: c.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.download_rounded, size: 15, color: XpPalette.primary),
                          const SizedBox(width: 5),
                          Text('Export', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: c.textPrimary)),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 34,
                    height: 34,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      onPressed: onRefresh,
                      tooltip: 'Refresh Data',
                      icon: const Icon(Icons.refresh_rounded, size: 18, color: XpPalette.primary),
                      style: IconButton.styleFrom(
                        backgroundColor: c.paleSurface,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: c.blueBorder)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _subPill(XpThemeColors c, String code, String label, IconData icon) {
    final isSelected = recipientSubTab == code ||
        (code == 'STAFF_ALL' && (recipientSubTab == 'TEACHER' || recipientSubTab == 'NON_TEACHING_STAFF'));
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: () => onRecipientChanged(code),
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            gradient: isSelected ? XpPalette.activeTabGradient : null,
            color: isSelected ? null : c.paleSurface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: isSelected ? Colors.transparent : c.blueBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: isSelected ? Colors.white : c.textSecondary),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isSelected ? Colors.white : c.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Custom theme-proof pill toggle (replaces ChoiceChip which inherits dark black ink inside themed dashboards)
class XpPillToggle extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  const XpPillToggle({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          gradient: selected ? XpPalette.activeTabGradient : null,
          color: selected ? null : c.paleSurface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: selected ? Colors.transparent : c.blueBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: selected ? Colors.white : c.textSecondary),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: selected ? Colors.white : c.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class XpSearchField extends StatefulWidget {
  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onSubmitted;
  final ValueChanged<String>? onChanged;
  final double width;
  final Duration debounceDuration;

  const XpSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onSubmitted,
    this.onChanged,
    this.width = 230,
    this.debounceDuration = const Duration(milliseconds: 350),
  });

  @override
  State<XpSearchField> createState() => _XpSearchFieldState();
}

class _XpSearchFieldState extends State<XpSearchField> {
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant XpSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
    }
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.controller.removeListener(_onTextChanged);
    super.dispose();
  }

  void _handleChanged(String val) {
    _debounce?.cancel();
    _debounce = Timer(widget.debounceDuration, () {
      if (mounted) {
        (widget.onChanged ?? widget.onSubmitted)(val.trim());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    return SizedBox(
      width: widget.width,
      height: 36,
      child: TextField(
        controller: widget.controller,
        style: TextStyle(fontSize: 12, color: c.textPrimary, fontWeight: FontWeight.w600),
        decoration: InputDecoration(
          hintText: widget.hintText,
          hintStyle: TextStyle(fontSize: 12, color: c.textMuted),
          filled: true,
          fillColor: c.inputFill,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          prefixIcon: Icon(Icons.search_rounded, size: 17, color: c.textMuted),
          suffixIcon: widget.controller.text.isNotEmpty
              ? IconButton(
                  tooltip: 'Clear search',
                  icon: Icon(Icons.close_rounded, size: 15, color: c.textMuted),
                  onPressed: () {
                    _debounce?.cancel();
                    widget.controller.clear();
                    widget.onSubmitted('');
                  },
                )
              : null,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: c.border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: c.border)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: XpPalette.primary, width: 1.4)),
        ),
        onChanged: _handleChanged,
        onSubmitted: (v) {
          _debounce?.cancel();
          widget.onSubmitted(v.trim());
        },
      ),
    );
  }
}

class XpFilterDropdown<T> extends StatelessWidget {
  final String label;
  final T? value;
  final List<DropdownMenuItem<T?>> items;
  final ValueChanged<T?> onChanged;
  final IconData? icon;

  const XpFilterDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final validValues = items.map((e) => e.value).toSet();
    final effective = validValues.contains(value) ? value : null;
    String? nullLabel;
    for (final item in items) {
      if (item.value == null && item.child is Text) {
        nullLabel = (item.child as Text).data;
        break;
      }
    }

    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: c.inputFill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 15, color: XpPalette.primary),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: AppSearchableDropdown<T?>.fromMenuItems(
              value: effective,
              label: label,
              hint: nullLabel ?? label,
              borderless: true,
              isExpanded: false,
              compact: true,
              pinAllOption: true,
              dropdownWidth: 260,
              dropdownColor: c.surface,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary),
              items: items,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class XpSectionCard extends StatelessWidget {
  final String? title;
  final IconData? titleIcon;
  final Widget? trailing;
  final Widget child;
  final EdgeInsetsGeometry padding;

  const XpSectionCard({
    super.key,
    this.title,
    this.titleIcon,
    this.trailing,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: c.isDark ? Colors.black.withValues(alpha: 0.25) : const Color(0xFF1E3A8A).withValues(alpha: 0.05),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: c.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title != null || trailing != null) ...[
                Row(
                  children: [
                    if (titleIcon != null) ...[
                      Icon(titleIcon, size: 18, color: XpPalette.primary),
                      const SizedBox(width: 8),
                    ],
                    if (title != null)
                      Expanded(
                        child: Text(
                          title!,
                          style: TextStyle(
                            fontFamily: AppFonts.heading,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: c.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    if (trailing != null) trailing!,
                  ],
                ),
                const SizedBox(height: 12),
              ],
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class XpResponsiveKpiGrid extends StatelessWidget {
  final List<Widget> children;
  final int desktopCols;
  final int tabletCols;
  final int mobileCols;
  final double cardHeight;

  const XpResponsiveKpiGrid({
    super.key,
    required this.children,
    this.desktopCols = 5,
    this.tabletCols = 3,
    this.mobileCols = 2,
    this.cardHeight = 82,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = w >= 1150 ? desktopCols : (w >= 680 ? tabletCols : mobileCols);
        return GridView.builder(
          itemCount: children.length,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            mainAxisExtent: cardHeight,
          ),
          itemBuilder: (_, idx) => children[idx],
        );
      },
    );
  }
}

class XpKpiCard extends StatelessWidget {
  final String label;
  final String value;
  final String? subText;
  final IconData icon;
  final Color accentColor;
  final VoidCallback? onTap;

  const XpKpiCard({
    super.key,
    required this.label,
    required this.value,
    this.subText,
    required this.icon,
    required this.accentColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.border),
          boxShadow: [
            BoxShadow(
              color: accentColor.withValues(alpha: c.isDark ? 0.12 : 0.05),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: accentColor, size: 19),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    value,
                    style: TextStyle(
                      fontFamily: AppFonts.heading,
                      fontSize: 16.5,
                      fontWeight: FontWeight.w900,
                      color: c.textPrimary,
                      height: 1.1,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: c.textSecondary, height: 1.15),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (subText != null && subText!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subText!,
                      style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: accentColor, height: 1.1),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class XpRankSpotlightCard extends StatelessWidget {
  final String badge;
  final String name;
  final String meta;
  final String xpText;
  final IconData icon;
  final VoidCallback? onTap;

  const XpRankSpotlightCard({
    super.key,
    required this.badge,
    required this.name,
    required this.meta,
    required this.xpText,
    this.icon = Icons.emoji_events_rounded,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          gradient: XpPalette.primaryRankGradient,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(color: XpPalette.primary.withValues(alpha: 0.28), blurRadius: 10, offset: const Offset(0, 3)),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, color: Colors.white, size: 19),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(badge, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 9.5, fontWeight: FontWeight.w700, height: 1.1)),
                  const SizedBox(height: 1),
                  Text(name, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800, height: 1.15), maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 1),
                  Text('$meta • $xpText', style: const TextStyle(color: Colors.amberAccent, fontSize: 10.5, fontWeight: FontWeight.w800, height: 1.1), maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class XpFeaturedHeroCard extends StatelessWidget {
  final String badge;
  final String title;
  final String subtitle;
  final String meta;
  final String ctaLabel;
  final String emoji;
  final VoidCallback onPressed;

  const XpFeaturedHeroCard({
    super.key,
    required this.badge,
    required this.title,
    required this.subtitle,
    required this.meta,
    required this.ctaLabel,
    required this.emoji,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: XpPalette.heroGradient,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: XpPalette.indigo.withValues(alpha: 0.28),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(badge, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(width: 8),
              Text(emoji, style: const TextStyle(fontSize: 26)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            title,
            style: const TextStyle(
              fontFamily: AppFonts.heading,
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.9)),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          Text(meta, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.amberAccent)),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 36,
            child: ElevatedButton(
              onPressed: onPressed,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: XpPalette.indigo,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: Text(ctaLabel, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      ),
    );
  }
}

class XpDonutChart extends StatelessWidget {
  final String centerValue;
  final String centerLabel;
  final List<({String label, double value, Color color})> slices;

  const XpDonutChart({
    super.key,
    required this.centerValue,
    required this.centerLabel,
    required this.slices,
  });

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final validSlices = slices.where((s) => s.value > 0).toList();
    if (validSlices.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Center(child: Text('No distribution data available', style: TextStyle(fontSize: 12, color: c.textMuted))),
      );
    }

    final total = validSlices.fold<double>(0, (acc, s) => acc + s.value);

    return Row(
      children: [
        SizedBox(
          width: 124,
          height: 124,
          child: Stack(
            alignment: Alignment.center,
            children: [
              PieChart(
                PieChartData(
                  centerSpaceRadius: 38,
                  sectionsSpace: 2,
                  sections: validSlices
                      .map((s) => PieChartSectionData(value: s.value, color: s.color, radius: 17, showTitle: false))
                      .toList(),
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(centerValue, style: TextStyle(fontFamily: AppFonts.heading, fontSize: 15, fontWeight: FontWeight.w900, color: c.textPrimary)),
                  Text(centerLabel, style: TextStyle(fontSize: 10, color: c.textSecondary)),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: validSlices.take(6).map((s) {
              final pct = total > 0 ? ((s.value / total) * 100).round() : 0;
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Container(width: 9, height: 9, decoration: BoxDecoration(color: s.color, shape: BoxShape.circle)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(s.label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.textPrimary), overflow: TextOverflow.ellipsis),
                    ),
                    Text('$pct%', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: c.textSecondary)),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }
}

class XpTrendAreaChart extends StatelessWidget {
  final List<({String label, double value})> points;
  final Color color;

  const XpTrendAreaChart({
    super.key,
    required this.points,
    this.color = XpPalette.purple,
  });

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    if (points.isEmpty) {
      return SizedBox(
        height: 140,
        child: Center(child: Text('No trend records yet for this period', style: TextStyle(fontSize: 12, color: c.textMuted))),
      );
    }

    final spots = List.generate(points.length, (i) => FlSpot(i.toDouble(), points[i].value));
    final maxY = points.map((p) => p.value).fold<double>(10, (a, b) => a > b ? a : b) * 1.15;

    return SizedBox(
      height: 150,
      child: LineChart(
        LineChartData(
          minY: 0,
          maxY: maxY <= 0 ? 10 : maxY,
          gridData: FlGridData(
            show: true,
            drawVerticalLine: false,
            getDrawingHorizontalLine: (_) => FlLine(color: c.border, strokeWidth: 1),
          ),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 40,
                getTitlesWidget: (v, _) => Text(
                  v >= 1000 ? '${(v / 1000).toStringAsFixed(1)}k' : v.round().toString(),
                  style: TextStyle(fontSize: 10, color: c.textMuted),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                interval: 1,
                getTitlesWidget: (v, _) {
                  final idx = v.round();
                  if (idx < 0 || idx >= points.length) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(points[idx].label, style: TextStyle(fontSize: 10, color: c.textSecondary)),
                  );
                },
              ),
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              isCurved: true,
              color: color,
              barWidth: 3,
              dotData: const FlDotData(show: true),
              belowBarData: BarAreaData(
                show: true,
                gradient: LinearGradient(
                  colors: [color.withValues(alpha: 0.25), color.withValues(alpha: 0.02)],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class XpRadarInsightsChart extends StatelessWidget {
  final List<({String label, double primary, double benchmark})> metrics;

  const XpRadarInsightsChart({super.key, required this.metrics});

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    if (metrics.length < 3) {
      return const SizedBox.shrink();
    }
    return Column(
      children: [
        SizedBox(
          height: 185,
          child: RadarChart(
            RadarChartData(
              radarShape: RadarShape.polygon,
              tickCount: 3,
              ticksTextStyle: const TextStyle(color: Colors.transparent, fontSize: 8),
              gridBorderData: BorderSide(color: c.border, width: 1),
              tickBorderData: BorderSide(color: c.border.withValues(alpha: 0.6), width: 1),
              radarBorderData: BorderSide(color: c.border, width: 1.2),
              titlePositionPercentageOffset: 0.16,
              titleTextStyle: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: c.textSecondary),
              getTitle: (idx, _) => RadarChartTitle(text: metrics[idx % metrics.length].label),
              dataSets: [
                RadarDataSet(
                  fillColor: XpPalette.primary.withValues(alpha: 0.22),
                  borderColor: XpPalette.primary,
                  borderWidth: 2,
                  entryRadius: 3,
                  dataEntries: metrics.map((m) => RadarEntry(value: m.primary.clamp(0, 100))).toList(),
                ),
                RadarDataSet(
                  fillColor: XpPalette.purple.withValues(alpha: 0.14),
                  borderColor: XpPalette.purple,
                  borderWidth: 1.5,
                  entryRadius: 2,
                  dataEntries: metrics.map((m) => RadarEntry(value: m.benchmark.clamp(0, 100))).toList(),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.circle, size: 9, color: XpPalette.primary),
                const SizedBox(width: 5),
                Text('Top / Active', style: TextStyle(fontSize: 10, color: c.textSecondary, fontWeight: FontWeight.w600)),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.circle, size: 9, color: XpPalette.purple),
                const SizedBox(width: 5),
                Text('Institution Avg.', style: TextStyle(fontSize: 10, color: c.textSecondary, fontWeight: FontWeight.w600)),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

class XpLevelPill extends StatelessWidget {
  final String levelName;
  final String? badgeIcon;
  final String? badgeColor;
  const XpLevelPill({
    super.key,
    required this.levelName,
    this.badgeIcon,
    this.badgeColor,
  });

  static Color? _parseHexColor(String? raw) {
    final hex = (raw ?? '').trim().replaceFirst('#', '');
    if (hex.length == 6) {
      final v = int.tryParse('FF$hex', radix: 16);
      if (v != null) return Color(v);
    } else if (hex.length == 8) {
      final v = int.tryParse(hex, radix: 16);
      if (v != null) return Color(v);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final l = levelName.toLowerCase();
    Color c = _parseHexColor(badgeColor) ?? XpPalette.textSecondary;
    String icon = '⭐';
    if (l.contains('diamond')) {
      c = _parseHexColor(badgeColor) ?? XpPalette.cyan;
      icon = '💎';
    } else if (l.contains('platinum') || l.contains('master')) {
      c = _parseHexColor(badgeColor) ?? const Color(0xFFA855F7);
      icon = '👑';
    } else if (l.contains('gold') || l.contains('premier')) {
      c = _parseHexColor(badgeColor) ?? XpPalette.amber;
      icon = '🥇';
    } else if (l.contains('silver') || l.contains('progressive')) {
      c = _parseHexColor(badgeColor) ?? const Color(0xFF60A5FA);
      icon = '🥈';
    } else if (l.contains('bronze') || l.contains('emerging')) {
      c = _parseHexColor(badgeColor) ?? const Color(0xFFD97706);
      icon = '🥉';
    }
    final customIcon = xpSafeEmoji(badgeIcon, '');
    if (customIcon.isNotEmpty) icon = customIcon;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.withValues(alpha: 0.4)),
      ),
      child: Text('$icon $levelName', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: c)),
    );
  }
}

class XpStatusPill extends StatelessWidget {
  final String status;
  const XpStatusPill({super.key, required this.status});

  @override
  Widget build(BuildContext context) {
    final s = status.toUpperCase();
    Color c = XpPalette.primary;
    if (s.contains('COMPLET') || s.contains('ON_TRACK') || s.contains('APPROVED') || s.contains('DELIVERED') || s == 'ACTIVE' || s == 'UNLOCKED') {
      c = XpPalette.emerald;
    } else if (s.contains('RISK') || s.contains('OVERDUE') || s.contains('REJECT') || s.contains('REVOKED') || s.contains('CANCEL')) {
      c = XpPalette.rose;
    } else if (s.contains('PENDING') || s.contains('PROGRESS') || s.contains('REVIEW') || s.contains('SCHEDULED')) {
      c = XpPalette.amber;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.withValues(alpha: 0.35)),
      ),
      child: Text(
        status.replaceAll('_', ' '),
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: c),
      ),
    );
  }
}

class XpProgressBar extends StatelessWidget {
  final double pct;
  final Color color;
  final double height;
  const XpProgressBar({super.key, required this.pct, this.color = XpPalette.emerald, this.height = 8});

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final norm = (pct / 100.0).clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: Container(
        height: height,
        color: c.isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        child: Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: norm,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [color, color.withValues(alpha: 0.78)]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Guards against double-encoded UTF-8 / Latin-1 mojibake characters in DB emoji fields.
String xpSafeEmoji(String? raw, [String fallback = '🏆']) {
  final s = (raw ?? '').trim();
  if (s.isEmpty) return fallback;
  if (RegExp(r'[\u0080-\u009F\uFFFD]|ðŸ|âœ|âš|â­|Ã').hasMatch(s)) {
    return fallback;
  }
  return s;
}

/// Consistent theme-adaptive input decoration for all Leaderboard & XP forms and modals.
InputDecoration xpInputDecoration(
  XpThemeColors c,
  String label, {
  String? hint,
  IconData? prefixIcon,
}) {
  return InputDecoration(
    labelText: label,
    hintText: hint,
    labelStyle: TextStyle(fontSize: 12.5, color: c.textSecondary, fontWeight: FontWeight.w600),
    hintStyle: TextStyle(fontSize: 12, color: c.textMuted),
    prefixIcon: prefixIcon != null ? Icon(prefixIcon, size: 18, color: c.primary) : null,
    filled: true,
    fillColor: c.inputFill,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c.border)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c.border)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: XpPalette.primary, width: 1.5)),
    errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: XpPalette.rose)),
  );
}

/// Premium enterprise modal shell with responsive sizing, gradient hero header,
/// theme-aware body, inline alerts, and wrapping CTA footer bar.
class XpPremiumDialog extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final LinearGradient headerGradient;
  final List<Widget>? headerActions;
  final Widget? topStrip;
  final Widget body;
  final List<Widget> actions;
  final double maxWidth;
  final double? maxHeight;
  final bool scrollableBody;

  const XpPremiumDialog({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.headerGradient = XpPalette.heroGradient,
    this.headerActions,
    this.topStrip,
    required this.body,
    required this.actions,
    this.maxWidth = 560,
    this.maxHeight,
    this.scrollableBody = true,
  });

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final mq = MediaQuery.sizeOf(context);
    final w = math.min(maxWidth, mq.width * 0.94);
    final hMax = maxHeight ?? mq.height * 0.90;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.symmetric(horizontal: mq.width < 600 ? 10 : 24, vertical: 16),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: w, maxHeight: hMax),
        child: Container(
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: c.blueBorder),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: c.isDark ? 0.55 : 0.18),
                blurRadius: 32,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Gradient Hero Header
                Container(
                  padding: const EdgeInsets.fromLTRB(18, 15, 14, 15),
                  decoration: BoxDecoration(gradient: headerGradient),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
                        ),
                        child: Icon(icon, color: Colors.white, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: AppFonts.heading,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            if (subtitle != null && subtitle!.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                subtitle!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.88)),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (headerActions != null) ...headerActions!,
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: () => Navigator.of(context).pop(),
                        borderRadius: BorderRadius.circular(18),
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.16),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.close_rounded, color: Colors.white, size: 18),
                        ),
                      ),
                    ],
                  ),
                ),
                if (topStrip != null) topStrip!,
                Flexible(
                  fit: FlexFit.loose,
                  child: scrollableBody
                      ? SingleChildScrollView(
                          padding: EdgeInsets.all(mq.width < 520 ? 14 : 20),
                          child: body,
                        )
                      : body,
                ),
                if (actions.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                    decoration: BoxDecoration(
                      color: c.paleSurface.withValues(alpha: c.isDark ? 0.55 : 0.7),
                      border: Border(top: BorderSide(color: c.border)),
                    ),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: actions,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Premium confirmation dialog supporting danger/approve palettes and optional required reason input.
Future<String?> showXpConfirmReasonDialog(
  BuildContext context, {
  required String title,
  required String message,
  String? subtitle,
  String confirmLabel = 'Confirm',
  IconData icon = Icons.warning_amber_rounded,
  bool isDanger = true,
  bool requireReason = false,
  String reasonLabel = 'Reason *',
  String reasonHint = 'Provide clear reason for audit log...',
  int minReasonLen = 3,
}) async {
  return showDialog<String>(
    context: context,
    builder: (ctx) => _XpConfirmReasonModal(
      title: title,
      message: message,
      subtitle: subtitle,
      confirmLabel: confirmLabel,
      icon: icon,
      isDanger: isDanger,
      requireReason: requireReason,
      reasonLabel: reasonLabel,
      reasonHint: reasonHint,
      minReasonLen: minReasonLen,
    ),
  );
}

class _XpConfirmReasonModal extends StatefulWidget {
  final String title;
  final String message;
  final String? subtitle;
  final String confirmLabel;
  final IconData icon;
  final bool isDanger;
  final bool requireReason;
  final String reasonLabel;
  final String reasonHint;
  final int minReasonLen;

  const _XpConfirmReasonModal({
    required this.title,
    required this.message,
    this.subtitle,
    required this.confirmLabel,
    required this.icon,
    required this.isDanger,
    required this.requireReason,
    required this.reasonLabel,
    required this.reasonHint,
    required this.minReasonLen,
  });

  @override
  State<_XpConfirmReasonModal> createState() => _XpConfirmReasonModalState();
}

class _XpConfirmReasonModalState extends State<_XpConfirmReasonModal> {
  final _reasonCtrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final accent = widget.isDanger ? XpPalette.rose : XpPalette.primary;
    final grad = widget.isDanger
        ? const LinearGradient(colors: [Color(0xFFDC2626), Color(0xFFB91C1C)])
        : XpPalette.primaryRankGradient;

    return XpPremiumDialog(
      icon: widget.icon,
      title: widget.title,
      subtitle: widget.subtitle,
      headerGradient: grad,
      maxWidth: 460,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: c.isDark ? 0.14 : 0.07),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: accent.withValues(alpha: 0.3)),
            ),
            child: Text(
              widget.message,
              style: TextStyle(fontSize: 13, height: 1.45, color: c.textPrimary, fontWeight: FontWeight.w500),
            ),
          ),
          if (widget.requireReason) ...[
            const SizedBox(height: 14),
            TextField(
              controller: _reasonCtrl,
              maxLines: 3,
              style: TextStyle(fontSize: 13, color: c.textPrimary),
              decoration: xpInputDecoration(c, widget.reasonLabel, hint: widget.reasonHint),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(fontSize: 12, color: XpPalette.rose, fontWeight: FontWeight.w700)),
          ],
        ],
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton.icon(
          onPressed: () {
            final reason = _reasonCtrl.text.trim();
            if (widget.requireReason && reason.length < widget.minReasonLen) {
              setState(() => _error = 'Please enter at least ${widget.minReasonLen} characters.');
              return;
            }
            Navigator.pop(context, widget.requireReason ? reason : 'confirmed');
          },
          icon: Icon(widget.isDanger ? Icons.check_rounded : Icons.verified_rounded, size: 17),
          label: Text(widget.confirmLabel),
          style: ElevatedButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ],
    );
  }
}

/// Result returned when local image/document evidence is uploaded via [XpEvidenceUploadField].
class XpUploadedEvidence {
  final String fileUrl;
  final String? documentId;
  final String fileName;
  final Uint8List? previewBytes;

  const XpUploadedEvidence({
    required this.fileUrl,
    this.documentId,
    required this.fileName,
    this.previewBytes,
  });
}

/// Interactive cross-platform image & document upload box with live image preview,
/// stream fallback, spinner, and inline error state.
class XpEvidenceUploadField extends StatefulWidget {
  final String label;
  final bool requiredField;
  final String? initialUrl;
  final ValueChanged<XpUploadedEvidence?> onChanged;

  const XpEvidenceUploadField({
    super.key,
    this.label = 'Evidence / Proof Attachment',
    this.requiredField = false,
    this.initialUrl,
    required this.onChanged,
  });

  @override
  State<XpEvidenceUploadField> createState() => _XpEvidenceUploadFieldState();
}

class _XpEvidenceUploadFieldState extends State<XpEvidenceUploadField> {
  final _api = LeaderboardXpApiService.instance;
  bool _uploading = false;
  String? _error;
  String? _fileName;
  String? _fileUrl;
  Uint8List? _previewBytes;
  int? _sizeBytes;

  @override
  void initState() {
    super.initState();
    _fileUrl = widget.initialUrl;
  }

  bool _isImageName(String? name) {
    final lower = (name ?? _fileUrl ?? '').toLowerCase();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif');
  }

  Future<void> _pickAndUpload({required bool imagesOnly}) async {
    setState(() => _error = null);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: imagesOnly ? FileType.image : FileType.any,
        allowMultiple: false,
        withData: true,
        withReadStream: true,
      );
      if (result == null || result.files.isEmpty) return;

      final f = result.files.first;
      Uint8List? bytes = f.bytes;
      if (bytes == null && f.readStream != null) {
        final chunks = <int>[];
        await for (final chunk in f.readStream!) {
          chunks.addAll(chunk);
        }
        if (chunks.isNotEmpty) bytes = Uint8List.fromList(chunks);
      }

      if (bytes == null || bytes.isEmpty) {
        setState(() => _error = 'Could not read selected file bytes. Please try another file.');
        return;
      }

      setState(() {
        _uploading = true;
        _fileName = f.name;
        _sizeBytes = bytes!.length;
        _previewBytes = _isImageName(f.name) ? bytes : null;
      });

      final res = await _api.uploadEvidenceBytes(bytes, f.name);
      final url = res['file_url']?.toString();
      if (url == null || url.isEmpty) {
        throw Exception('Upload response did not include file URL.');
      }
      final docId = res['document_id']?.toString();
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _fileUrl = url;
        _error = null;
      });
      widget.onChanged(XpUploadedEvidence(
        fileUrl: url,
        documentId: docId,
        fileName: f.name,
        previewBytes: _previewBytes,
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _clear() {
    setState(() {
      _fileUrl = null;
      _fileName = null;
      _previewBytes = null;
      _sizeBytes = null;
      _error = null;
    });
    widget.onChanged(null);
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final hasFile = _fileUrl != null && _fileUrl!.isNotEmpty;
    final sizeLabel = _sizeBytes != null
        ? (_sizeBytes! > 1024 * 1024
            ? '${(_sizeBytes! / (1024 * 1024)).toStringAsFixed(1)} MB'
            : '${(_sizeBytes! / 1024).ceil()} KB')
        : null;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.inputFill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _error != null
              ? XpPalette.rose
              : (hasFile ? XpPalette.emerald.withValues(alpha: 0.65) : c.blueBorder),
          width: hasFile ? 1.4 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                hasFile ? Icons.verified_rounded : Icons.cloud_upload_outlined,
                size: 18,
                color: hasFile ? XpPalette.emerald : c.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.requiredField ? '${widget.label} *' : widget.label,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.textPrimary),
                ),
              ),
              if (hasFile && !_uploading)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: XpPalette.emerald.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text('Uploaded ✓', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: XpPalette.emerald)),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (_uploading) ...[
            const LinearProgressIndicator(minHeight: 5),
            const SizedBox(height: 8),
            Text(
              'Uploading ${_fileName ?? 'file'}...',
              style: TextStyle(fontSize: 11.5, color: c.textSecondary, fontWeight: FontWeight.w600),
            ),
          ] else if (hasFile) ...[
            Row(
              children: [
                if (_previewBytes != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(_previewBytes!, width: 58, height: 58, fit: BoxFit.cover),
                  )
                else if (_isImageName(_fileName ?? _fileUrl))
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.network(
                      _api.resolveMediaUrl(_fileUrl),
                      width: 58,
                      height: 58,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => _fileIconBox(c),
                    ),
                  )
                else
                  _fileIconBox(c),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _fileName ?? _fileUrl!.split('/').last,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.textPrimary),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        sizeLabel != null ? 'Captured • $sizeLabel' : 'Attached successfully',
                        style: TextStyle(fontSize: 11, color: c.textSecondary),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Replace file',
                  icon: Icon(Icons.swap_horiz_rounded, size: 19, color: c.primary),
                  onPressed: () => _pickAndUpload(imagesOnly: false),
                ),
                IconButton(
                  tooltip: 'Remove attachment',
                  icon: const Icon(Icons.delete_outline_rounded, size: 19, color: XpPalette.rose),
                  onPressed: _clear,
                ),
              ],
            ),
          ] else ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _pickAndUpload(imagesOnly: true),
                  icon: const Icon(Icons.add_photo_alternate_rounded, size: 17, color: XpPalette.primary),
                  label: Text('Upload Photo / Image', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary)),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: c.paleSurface,
                    side: BorderSide(color: c.blueBorder),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => _pickAndUpload(imagesOnly: false),
                  icon: const Icon(Icons.attach_file_rounded, size: 17, color: XpPalette.purple),
                  label: Text('Upload Document / PDF', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary)),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: c.surface,
                    side: BorderSide(color: c.border),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Supports PNG, JPG, WEBP, PDF, DOCX, XLSX up to 15 MB',
              style: TextStyle(fontSize: 10.5, color: c.textMuted),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: XpPalette.rose.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: XpPalette.rose.withValues(alpha: 0.4)),
              ),
              child: Text(
                _error!,
                style: const TextStyle(fontSize: 11.5, color: XpPalette.rose, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _fileIconBox(XpThemeColors c) => Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: c.paleSurface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.blueBorder),
        ),
        child: const Icon(Icons.insert_drive_file_rounded, color: XpPalette.primary, size: 24),
      );
}

/// Clear all active filters/search in a single tap without resetting view structure.
class XpClearFiltersButton extends StatelessWidget {
  final bool hasActiveFilters;
  final VoidCallback onPressed;

  const XpClearFiltersButton({
    super.key,
    required this.hasActiveFilters,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    return OutlinedButton.icon(
      onPressed: hasActiveFilters ? onPressed : null,
      icon: Icon(
        Icons.filter_alt_off_rounded,
        size: 15,
        color: hasActiveFilters ? XpPalette.rose : c.textMuted,
      ),
      label: Text(
        'Clear Filters',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: hasActiveFilters ? XpPalette.rose : c.textMuted,
        ),
      ),
      style: OutlinedButton.styleFrom(
        backgroundColor: hasActiveFilters ? XpPalette.rose.withValues(alpha: c.isDark ? 0.14 : 0.06) : c.inputFill,
        side: BorderSide(color: hasActiveFilters ? XpPalette.rose.withValues(alpha: 0.45) : c.border),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        minimumSize: const Size(0, 36),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}

/// Clickable DB-sorted column header matching EduSHAMIIT attendance/admin grids.
class XpSortableHeader extends StatelessWidget {
  final String label;
  final String sortKey;
  final String activeSortBy;
  final String sortOrder;
  final VoidCallback onTap;

  const XpSortableHeader({
    super.key,
    required this.label,
    required this.sortKey,
    required this.activeSortBy,
    required this.sortOrder,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final isCurrent = activeSortBy.toLowerCase() == sortKey.toLowerCase();
    final isAsc = sortOrder.toUpperCase() == 'ASC';
    final accent = c.isDark ? const Color(0xFF93C5FD) : XpPalette.indigo;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 12,
                color: isCurrent ? accent : c.textSecondary,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              isCurrent
                  ? (isAsc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded)
                  : Icons.unfold_more_rounded,
              size: 14,
              color: isCurrent ? accent : c.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}

/// Reusable enterprise grid footer with Records Per Page selector (10, 20, 50, 100),
/// DB sort controls (optional for card grids), total counter, and page jump buttons.
class XpGridPaginationBar extends StatelessWidget {
  final int page;
  final int pageSize;
  final int currentItemCount;
  final int totalRecords;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<int> onPageSizeChanged;
  final bool isLoading;
  final List<int> pageSizes;

  const XpGridPaginationBar({
    super.key,
    required this.page,
    required this.pageSize,
    required this.currentItemCount,
    required this.totalRecords,
    required this.onPageChanged,
    required this.onPageSizeChanged,
    this.isLoading = false,
    this.pageSizes = const [10, 20, 50, 100],
  });

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final totalPages = totalRecords <= 0 ? 1 : ((totalRecords + pageSize - 1) ~/ pageSize);
    final startItem = currentItemCount == 0 ? 0 : ((page - 1) * pageSize + 1);
    final endItem = currentItemCount == 0 ? 0 : ((page - 1) * pageSize + currentItemCount);
    final effectiveSize = pageSizes.contains(pageSize) ? pageSize : pageSizes.first;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.border),
      ),
      child: Wrap(
        spacing: 14,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            'Showing $startItem to $endItem of $totalRecords records',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textSecondary),
          ),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Records per page:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.textSecondary)),
                  SizedBox(
                    width: 82,
                    height: 34,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: c.inputFill,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: c.border),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: AppSearchableDropdown<int>.fromMenuItems(
                          value: effectiveSize,
                          isDense: true,
                          isExpanded: true,
                          dropdownColor: c.surface,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: c.textPrimary),
                          items: pageSizes
                              .map((sz) => DropdownMenuItem<int>(value: sz, child: Text('$sz', style: TextStyle(color: c.textPrimary))))
                              .toList(),
                          onChanged: isLoading
                              ? null
                              : (v) {
                                  if (v != null && v != pageSize) onPageSizeChanged(v);
                                },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 30,
                    height: 30,
                    child: IconButton(
                      tooltip: 'First Page',
                      icon: const Icon(Icons.first_page_rounded, size: 18),
                      onPressed: (page > 1 && !isLoading) ? () => onPageChanged(1) : null,
                      padding: EdgeInsets.zero,
                    ),
                  ),
                  SizedBox(
                    width: 30,
                    height: 30,
                    child: IconButton(
                      tooltip: 'Previous Page',
                      icon: const Icon(Icons.chevron_left_rounded, size: 20),
                      onPressed: (page > 1 && !isLoading) ? () => onPageChanged(page - 1) : null,
                      padding: EdgeInsets.zero,
                    ),
                  ),
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      gradient: XpPalette.activeTabGradient,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Page $page / $totalPages',
                      style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w800),
                    ),
                  ),
                  SizedBox(
                    width: 30,
                    height: 30,
                    child: IconButton(
                      tooltip: 'Next Page',
                      icon: const Icon(Icons.chevron_right_rounded, size: 20),
                      onPressed: (page < totalPages && !isLoading) ? () => onPageChanged(page + 1) : null,
                      padding: EdgeInsets.zero,
                    ),
                  ),
                  SizedBox(
                    width: 30,
                    height: 30,
                    child: IconButton(
                      tooltip: 'Last Page',
                      icon: const Icon(Icons.last_page_rounded, size: 18),
                      onPressed: (page < totalPages && !isLoading) ? () => onPageChanged(totalPages) : null,
                      padding: EdgeInsets.zero,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Curated enterprise icon entry with category & search keywords.
class XpIconEntry {
  final String emoji;
  final String label;
  final String category;

  const XpIconEntry(this.emoji, this.label, this.category);
}

const List<XpIconEntry> kXpIconLibrary = [
  // Awards & Trophies
  XpIconEntry('🏆', 'Trophy Champion', 'Awards'),
  XpIconEntry('🥇', 'Gold Medal First', 'Awards'),
  XpIconEntry('🥈', 'Silver Medal Second', 'Awards'),
  XpIconEntry('🥉', 'Bronze Medal Third', 'Awards'),
  XpIconEntry('🏅', 'Achievement Medal', 'Awards'),
  XpIconEntry('🎖️', 'Military Honor Badge', 'Awards'),
  XpIconEntry('🎗️', 'Awareness Ribbon', 'Awards'),
  XpIconEntry('👑', 'Crown King Legend', 'Awards'),
  XpIconEntry('💎', 'Diamond Gem Tier', 'Awards'),
  XpIconEntry('⭐', 'Star Merit', 'Awards'),
  XpIconEntry('🌟', 'Glowing Star', 'Awards'),
  XpIconEntry('✨', 'Sparkle Excellence', 'Awards'),
  XpIconEntry('💫', 'Dizzy Star', 'Awards'),
  XpIconEntry('⚡', 'Lightning XP Bolt', 'Awards'),
  XpIconEntry('🔥', 'Fire Streak', 'Awards'),
  XpIconEntry('🎯', 'Target Bullseye Goal', 'Awards'),
  XpIconEntry('🚀', 'Rocket Launch', 'Awards'),
  XpIconEntry('🛡️', 'Shield Guardian', 'Awards'),

  // Academic & STEM
  XpIconEntry('🎓', 'Graduation Cap Scholar', 'Academic'),
  XpIconEntry('📚', 'Books Library Study', 'Academic'),
  XpIconEntry('📖', 'Open Book Reading', 'Academic'),
  XpIconEntry('✏️', 'Pencil Writing', 'Academic'),
  XpIconEntry('📝', 'Exam Memo Notes', 'Academic'),
  XpIconEntry('📐', 'Geometry Triangle Math', 'Academic'),
  XpIconEntry('📏', 'Ruler Measurement', 'Academic'),
  XpIconEntry('🔬', 'Microscope Science Lab', 'Academic'),
  XpIconEntry('🧬', 'DNA Biology Genetics', 'Academic'),
  XpIconEntry('🧪', 'Chemistry Flask Test Tube', 'Academic'),
  XpIconEntry('🔭', 'Telescope Astronomy Physics', 'Academic'),
  XpIconEntry('🧮', 'Abacus Calculation Math', 'Academic'),
  XpIconEntry('📊', 'Bar Chart Analytics Data', 'Academic'),
  XpIconEntry('📈', 'Growth Trend Graph', 'Academic'),
  XpIconEntry('🧠', 'Brain Smart Quiz Thinking', 'Academic'),
  XpIconEntry('💡', 'Lightbulb Idea Innovation', 'Academic'),
  XpIconEntry('🔍', 'Search Research Discovery', 'Academic'),
  XpIconEntry('📌', 'Pin Notice Focus', 'Academic'),
  XpIconEntry('👩‍🏫', 'Teacher Mentor Classroom', 'Academic'),

  // Tech & Digital
  XpIconEntry('💻', 'Laptop Coding Computer', 'Tech'),
  XpIconEntry('🖥️', 'Desktop Workstation', 'Tech'),
  XpIconEntry('📱', 'Mobile Digital App', 'Tech'),
  XpIconEntry('⌨️', 'Keyboard Programming', 'Tech'),
  XpIconEntry('🤖', 'Robot AI Robotics', 'Tech'),
  XpIconEntry('🛰️', 'Satellite Space Tech', 'Tech'),
  XpIconEntry('🌐', 'Globe Web Internet', 'Tech'),
  XpIconEntry('⚙️', 'Gear Operations Engineering', 'Tech'),
  XpIconEntry('🔧', 'Wrench Maintenance Tools', 'Tech'),
  XpIconEntry('🛠️', 'Hammer Build Workshop', 'Tech'),
  XpIconEntry('🔒', 'Security Lock Trust', 'Tech'),
  XpIconEntry('📡', 'Signal Broadcast Communications', 'Tech'),

  // Arts & Media
  XpIconEntry('🎨', 'Palette Painting Art', 'Arts'),
  XpIconEntry('🖌️', 'Paintbrush Drawing Design', 'Arts'),
  XpIconEntry('🎭', 'Theater Drama Culture', 'Arts'),
  XpIconEntry('🎬', 'Film Cinema Video', 'Arts'),
  XpIconEntry('📸', 'Camera Photography', 'Arts'),
  XpIconEntry('🎵', 'Music Note Song', 'Arts'),
  XpIconEntry('🎸', 'Guitar Band Performance', 'Arts'),
  XpIconEntry('🎹', 'Piano Classical Music', 'Arts'),
  XpIconEntry('🎤', 'Microphone Debate Speech', 'Arts'),
  XpIconEntry('🎧', 'Headphones Audio Focus', 'Arts'),
  XpIconEntry('✍️', 'Creative Writing Essay', 'Arts'),
  XpIconEntry('🧩', 'Puzzle Logic Problem', 'Arts'),
  XpIconEntry('♟️', 'Chess Strategy Mind', 'Arts'),

  // Sports & Wellness
  XpIconEntry('⚽', 'Soccer Football Sports', 'Sports'),
  XpIconEntry('🏀', 'Basketball Team Sports', 'Sports'),
  XpIconEntry('🏏', 'Cricket Bat Match', 'Sports'),
  XpIconEntry('🎾', 'Tennis Racket Athletics', 'Sports'),
  XpIconEntry('🏐', 'Volleyball Court', 'Sports'),
  XpIconEntry('🏓', 'Table Tennis Ping Pong', 'Sports'),
  XpIconEntry('🏸', 'Badminton Shuttle', 'Sports'),
  XpIconEntry('🏊', 'Swimming Pool Aquatics', 'Sports'),
  XpIconEntry('🚴', 'Cycling Endurance', 'Sports'),
  XpIconEntry('🏃', 'Track Running Sprint', 'Sports'),
  XpIconEntry('🧘', 'Yoga Mindfulness Wellness', 'Sports'),
  XpIconEntry('❤️', 'Heart Health Kindness', 'Sports'),
  XpIconEntry('💪', 'Strength Fitness Effort', 'Sports'),
  XpIconEntry('🩺', 'Health Medical Care', 'Sports'),

  // Nature & Campus
  XpIconEntry('🌱', 'Seedling Green Eco', 'Campus'),
  XpIconEntry('🌿', 'Leaf Sustainability Herb', 'Campus'),
  XpIconEntry('🌳', 'Tree Environment Campus', 'Campus'),
  XpIconEntry('🌍', 'Earth Planet Climate', 'Campus'),
  XpIconEntry('♻️', 'Recycle Zero Waste', 'Campus'),
  XpIconEntry('☀️', 'Sun Solar Energy Bright', 'Campus'),
  XpIconEntry('💧', 'Water Conservation', 'Campus'),
  XpIconEntry('🌈', 'Rainbow Diversity Harmony', 'Campus'),
  XpIconEntry('🏫', 'School Building Campus', 'Campus'),
  XpIconEntry('🏛️', 'Institution Academy Hall', 'Campus'),
  XpIconEntry('🧭', 'Compass Leadership Direction', 'Campus'),
  XpIconEntry('📅', 'Calendar Attendance Punctual', 'Campus'),
  XpIconEntry('🤝', 'Handshake Teamwork Community', 'Campus'),
  XpIconEntry('👏', 'Applause Appreciation', 'Campus'),
  XpIconEntry('🙌', 'Celebration Victory Cheer', 'Campus'),
  XpIconEntry('🦸', 'Hero Role Model', 'Campus'),

  // Rewards & Gifts
  XpIconEntry('🎁', 'Gift Box Reward', 'Rewards'),
  XpIconEntry('🎀', 'Ribbon Present Bonus', 'Rewards'),
  XpIconEntry('🎟️', 'Event Ticket VIP Pass', 'Rewards'),
  XpIconEntry('🎫', 'Cinema Fair Coupon', 'Rewards'),
  XpIconEntry('🎒', 'Backpack Merchandise Kit', 'Rewards'),
  XpIconEntry('☕', 'Coffee Lounge Cafe Voucher', 'Rewards'),
  XpIconEntry('🍕', 'Pizza Party Treat', 'Rewards'),
  XpIconEntry('🍦', 'Ice Cream Treat', 'Rewards'),
  XpIconEntry('🛍️', 'Shopping Store Merchandise', 'Rewards'),
  XpIconEntry('📦', 'Delivery Parcel Box', 'Rewards'),
  XpIconEntry('📜', 'Scroll Certificate Honor', 'Rewards'),
  XpIconEntry('💼', 'Briefcase Executive Award', 'Rewards'),
];

/// Interactive rich icon selector button opening the searchable categorized icon library modal.
class XpIconPickerField extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;
  final String label;

  const XpIconPickerField({
    super.key,
    required this.value,
    required this.onChanged,
    this.label = 'Icon',
  });

  Future<void> _openLibrary(BuildContext context) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => XpIconLibraryModal(initialIcon: xpSafeEmoji(value, '🏅')),
    );
    if (chosen != null && chosen.trim().isNotEmpty) {
      onChanged(chosen.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final safe = xpSafeEmoji(value, '🏅');
    return InkWell(
      onTap: () => _openLibrary(context),
      borderRadius: BorderRadius.circular(12),
      child: InputDecorator(
        decoration: xpInputDecoration(c, label).copyWith(
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(safe, style: const TextStyle(fontSize: 22)),
            const SizedBox(width: 4),
            Icon(Icons.arrow_drop_down_rounded, size: 18, color: c.textSecondary),
          ],
        ),
      ),
    );
  }
}

class XpIconLibraryModal extends StatefulWidget {
  final String initialIcon;

  const XpIconLibraryModal({super.key, required this.initialIcon});

  @override
  State<XpIconLibraryModal> createState() => _XpIconLibraryModalState();
}

class _XpIconLibraryModalState extends State<XpIconLibraryModal> {
  final _searchCtrl = TextEditingController();
  final _customCtrl = TextEditingController();
  String _selectedCat = 'All';

  static const _categories = ['All', 'Awards', 'Academic', 'Tech', 'Arts', 'Sports', 'Campus', 'Rewards'];

  @override
  void dispose() {
    _searchCtrl.dispose();
    _customCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = kXpIconLibrary.where((entry) {
      if (_selectedCat != 'All' && entry.category != _selectedCat) return false;
      if (q.isNotEmpty && !entry.label.toLowerCase().contains(q) && !entry.category.toLowerCase().contains(q) && entry.emoji != q) {
        return false;
      }
      return true;
    }).toList();

    return XpPremiumDialog(
      icon: Icons.emoji_emotions_rounded,
      title: 'Choose Icon Library (${kXpIconLibrary.length}+ Icons)',
      subtitle: 'Search by topic or browse categories — tap any icon to select',
      maxWidth: 640,
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      scrollableBody: false,
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _searchCtrl,
              style: TextStyle(color: c.textPrimary, fontSize: 13),
              decoration: xpInputDecoration(c, 'Search icons (e.g. trophy, science, book, code, sports, gift...)', prefixIcon: Icons.search_rounded),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: _categories.map((cat) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: XpPillToggle(
                      label: cat,
                      selected: _selectedCat == cat,
                      onTap: () => setState(() => _selectedCat = cat),
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 290,
              child: filtered.isEmpty
                  ? Center(child: Text('No icons match "$q"', style: TextStyle(color: c.textMuted)))
                  : GridView.builder(
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 74,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        childAspectRatio: 0.92,
                      ),
                      itemCount: filtered.length,
                      itemBuilder: (_, idx) {
                        final entry = filtered[idx];
                        final selected = entry.emoji == widget.initialIcon;
                        return InkWell(
                          onTap: () => Navigator.pop(context, entry.emoji),
                          borderRadius: BorderRadius.circular(12),
                          child: Tooltip(
                            message: entry.label,
                            child: Container(
                              decoration: BoxDecoration(
                                color: selected ? XpPalette.primary.withValues(alpha: 0.16) : c.paleSurface,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: selected ? XpPalette.primary : c.blueBorder,
                                  width: selected ? 1.8 : 1.0,
                                ),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(entry.emoji, style: const TextStyle(fontSize: 24)),
                                  const SizedBox(height: 2),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 4),
                                    child: Text(
                                      entry.label.split(' ').first,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: c.textSecondary),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _customCtrl,
                    style: TextStyle(color: c.textPrimary),
                    decoration: xpInputDecoration(c, 'Or paste custom symbol/emoji'),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: () {
                    if (_customCtrl.text.trim().isNotEmpty) {
                      Navigator.pop(context, _customCtrl.text.trim());
                    }
                  },
                  style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                  child: const Text('Use Custom'),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      ],
    );
  }
}
