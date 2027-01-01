import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/providers/public_website_config.dart';
import 'package:edu_shamiit_core/services/tenant_domain_service.dart';
import 'package:edu_shamiit_core/widgets/public_brand_widgets.dart';
import 'package:edu_shamiit_core/widgets/public_drawer.dart';
import 'package:edu_shamiit_core/widgets/public_footer.dart';

class SharedModulesScreen extends StatefulWidget {
  final String? systemName;
  final String? systemLogo;
  final PublicWebsiteConfig? websiteConfig;
  final String? initialCategory;
  final String? initialModuleSlug;

  const SharedModulesScreen({
    super.key,
    this.systemName,
    this.systemLogo,
    this.websiteConfig,
    this.initialCategory,
    this.initialModuleSlug,
  });

  @override
  State<SharedModulesScreen> createState() => _SharedModulesScreenState();
}

class _SharedModulesScreenState extends State<SharedModulesScreen> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();

  bool _isNavbarSticky = false;
  bool _isLoading = true;
  String _searchQuery = '';
  String _selectedCategory = 'All Modules';

  List<Map<String, dynamic>> _modules = const [];
  Map<String, dynamic> _modulesConfig = const {};
  String _brandNameOverride = '';

  static const List<Map<String, dynamic>> _fallbackCoreModules = [
    {
      'id': 'student-management',
      'name': 'Student & Admissions Suite',
      'description':
          'Manage digital admissions, student profiles, guardian links, roll promotions, and transfer certificates in one workspace.',
      'icon': 'people',
      'category': 'Student',
      'type': 'Core',
      'version': 'v2.4',
      'featured': true,
      'screens': [
        'Digital Admissions Pipeline',
        'Student 360 Directory',
        'Guardian & Sibling Linking',
        'ID Cards & Bonafide Certificates',
        'Class & Section Promotions',
      ],
    },
    {
      'id': 'attendance-timetable',
      'name': 'Attendance & Timetable',
      'description':
          'Automate daily roll-call, biometric/QR punches, period-wise schedules, substitute teacher routing, and instant parent alerts.',
      'icon': 'how_to_reg',
      'category': 'Academic',
      'type': 'Core',
      'version': 'v2.2',
      'featured': true,
      'screens': [
        'One-Tap Daily Attendance',
        'Period-Wise Timetable Builder',
        'Teacher Substitution Planner',
        'Absentee SMS & Push Alerts',
      ],
    },
    {
      'id': 'examinations-results',
      'name': 'Online Exams & Results',
      'description':
          'Create question banks, schedule proctored assessments, auto-evaluate objective papers, and publish branded report cards.',
      'icon': 'assignment',
      'category': 'Academic',
      'type': 'Core',
      'version': 'v2.5',
      'featured': true,
      'screens': [
        'Exam & Gradebook Designer',
        'AI-Ready Question Bank',
        'Proctored Online Assessments',
        'Marksheet & Transcript Builder',
      ],
    },
    {
      'id': 'fee-finance',
      'name': 'Fee & Finance Suite',
      'description':
          'Automate recurring fee structures, scholarships, fine rules, UPI/card payment gateways, GST receipts, and ledger reconciliation.',
      'icon': 'receipt_long',
      'category': 'Finance',
      'type': 'Core',
      'version': 'v2.6',
      'featured': true,
      'screens': [
        'Installment & Slab Engine',
        'Online Payment Gateway',
        'Defaulter Follow-up Workflows',
        'Expense & Petty Cash Ledgers',
      ],
    },
    {
      'id': 'transport-fleet',
      'name': 'Transport & Fleet Tracking',
      'description':
          'Manage vehicle rosters, route stops, driver shifts, fuel logs, live GPS telemetry, and instant bus arrival alerts for parents.',
      'icon': 'directions_bus',
      'category': 'Campus',
      'type': 'Core',
      'version': 'v2.1',
      'featured': false,
      'screens': [
        'Route & Stop Optimization',
        'Live Vehicle Telemetry',
        'Transport Fee Sync',
        'Driver & Attendant Compliance',
      ],
    },
    {
      'id': 'library-lms',
      'name': 'Library & Digital LMS',
      'description':
          'Combine barcode book cataloging and circulation fines with HD live classes, recorded lectures, and digital assignments.',
      'icon': 'local_library',
      'category': 'Academic',
      'type': 'Core',
      'version': 'v2.3',
      'featured': false,
      'screens': [
        'ISBN Catalog & Circulation',
        'HD Virtual Classrooms',
        'Course Modules & Quizzes',
        'Overdue & Fine Reminders',
      ],
    },
    {
      'id': 'hr-payroll',
      'name': 'HR, Staff & Payroll',
      'description':
          'Manage faculty onboarding, leave policies, attendance sync, statutory deductions, payslips, and performance appraisals.',
      'icon': 'groups',
      'category': 'Administration',
      'type': 'Core',
      'version': 'v2.2',
      'featured': false,
      'screens': [
        'Staff Directory & Contracts',
        'Leave Approval Workflows',
        'Automated Payroll Run',
        'Recruitment & Career Portal',
      ],
    },
    {
      'id': 'website-cms-enquiries',
      'name': 'Website CMS & Enquiries',
      'description':
          'Customize every public portal page, SEO tags, announcements, achievements, contact enquiry tickets, and AI live support chat.',
      'icon': 'rocket_launch',
      'category': 'Communication',
      'type': 'Suite',
      'version': 'v3.0',
      'featured': true,
      'screens': [
        'Visual Section Page Builder',
        'Custom Branding & Theme Studio',
        'SLA Enquiry & Ticketing Desk',
        'AI Support & Live Agent Chat',
      ],
    },
  ];

  @override
  void initState() {
    super.initState();
    if (widget.initialCategory != null && widget.initialCategory!.trim().isNotEmpty) {
      _selectedCategory = widget.initialCategory!.trim();
    }
    _scrollController.addListener(_onScroll);
    _loadModulesCatalog();
  }

  @override
  void didUpdateWidget(covariant SharedModulesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.websiteConfig != oldWidget.websiteConfig ||
        widget.systemName != oldWidget.systemName) {
      _rebuildFromConfig();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onScroll() {
    final offset = _scrollController.offset;
    if (offset > 40 && !_isNavbarSticky) {
      setState(() => _isNavbarSticky = true);
    } else if (offset <= 40 && _isNavbarSticky) {
      setState(() => _isNavbarSticky = false);
    }
  }

  void _rebuildFromConfig() {
    if (_modules.isEmpty) {
      setState(() {
        _modules = _mergeModules(const [], widget.websiteConfig?.modules ?? const {});
        _modulesConfig = widget.websiteConfig?.modules ?? const {};
      });
    }
  }

  Future<void> _loadModulesCatalog() async {
    try {
      final tds = TenantDomainService.instance;
      final params = <String, String>{};
      if (tds.activeHost.isNotEmpty) params['host'] = tds.activeHost;
      if (tds.isPartnerDomain && (tds.partnerId?.isNotEmpty ?? false)) {
        params['partner_id'] = tds.partnerId!;
      } else if (tds.instituteId?.isNotEmpty ?? false) {
        params['institute_id'] = tds.instituteId!;
      }

      final uri = Uri.parse('${AppConfig.apiBaseUrl}/public/modules')
          .replace(queryParameters: params);
      final resp = await http
          .get(uri, headers: tds.tenantHeaders)
          .timeout(const Duration(seconds: 10));

      if (resp.statusCode == 200) {
        final decoded = json.decode(resp.body);
        if (decoded is Map<String, dynamic> && decoded['success'] == true) {
          final payload = decoded['data'] is Map
              ? Map<String, dynamic>.from(decoded['data'] as Map)
              : decoded;
          final dbRaw = (payload['db_modules'] as List? ??
                  decoded['db_modules'] as List? ??
                  [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          final apiModsCfg = payload['modules_config'] is Map
              ? Map<String, dynamic>.from(payload['modules_config'] as Map)
              : (decoded['modules_config'] is Map
                  ? Map<String, dynamic>.from(decoded['modules_config'] as Map)
                  : (widget.websiteConfig?.modules ?? const <String, dynamic>{}));
          final merged = _mergeModules(dbRaw, apiModsCfg);

          if (!mounted) return;
          setState(() {
            _modules = merged;
            _modulesConfig = apiModsCfg;
            _brandNameOverride =
                (payload['brand_name'] ?? decoded['brand_name'])
                        ?.toString()
                        .trim() ??
                    '';
            _isLoading = false;
          });

          if (widget.initialModuleSlug != null &&
              widget.initialModuleSlug!.trim().isNotEmpty) {
            _openInitialModule(widget.initialModuleSlug!.trim());
          }
          return;
        }
      }
    } catch (_) {}

    if (!mounted) return;
    final cmsMods = widget.websiteConfig?.modules ?? const <String, dynamic>{};
    setState(() {
      _modules = _mergeModules(const [], cmsMods);
      _modulesConfig = cmsMods;
      _isLoading = false;
    });
  }

  void _openInitialModule(String slug) {
    final target = slug.toLowerCase();
    for (final m in _modules) {
      final id = (m['id'] ?? '').toString().toLowerCase();
      final nameSlug =
          (m['name'] ?? '').toString().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
      if (id == target || nameSlug == target) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _showModuleDetailDialog(m);
        });
        break;
      }
    }
  }

  List<Map<String, dynamic>> _mergeModules(
    List<Map<String, dynamic>> dbModules,
    Map<String, dynamic> modulesCfg,
  ) {
    final merged = <Map<String, dynamic>>[];
    final seenNames = <String>{};

    // Include CMS featured module cards first (respecting partner CMS customizations)
    final cmsItems = (modulesCfg['items'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    for (final item in cmsItems) {
      final rawTitle = (item['title'] ?? item['name'] ?? '').toString().trim();
      if (rawTitle.isEmpty) continue;
      final norm = rawTitle.toLowerCase();
      seenNames.add(norm);
      merged.add({
        'id': item['id']?.toString() ??
            norm.replaceAll(RegExp(r'[^a-z0-9]+'), '-'),
        'name': rawTitle,
        'description': (item['description'] ?? '').toString().trim(),
        'icon': (item['icon'] ?? 'widgets').toString().trim(),
        'category': (item['category'] ?? _inferCategory(rawTitle)).toString(),
        'type': (item['type'] ?? 'Featured').toString(),
        'version': (item['version'] ?? 'Suite').toString(),
        'featured': true,
        'screens': item['screens'] is List ? item['screens'] : const [],
      });
    }

    // Add live database modules from public.modules
    for (final m in dbModules) {
      final rawName = (m['name'] ?? '').toString().trim();
      if (rawName.isEmpty) continue;
      final norm = rawName.toLowerCase();
      if (seenNames.contains(norm)) {
        final idx = merged.indexWhere(
            (e) => (e['name'] ?? '').toString().trim().toLowerCase() == norm);
        if (idx != -1 && m['screens'] is List && (m['screens'] as List).isNotEmpty) {
          merged[idx] = {
            ...merged[idx],
            'screens': m['screens'],
            'version': m['version'] ?? merged[idx]['version'],
            'category': (m['category']?.toString().trim().isNotEmpty == true)
                ? m['category']
                : merged[idx]['category'],
          };
        }
        continue;
      }
      seenNames.add(norm);
      merged.add({
        'id': m['id']?.toString() ??
            norm.replaceAll(RegExp(r'[^a-z0-9]+'), '-'),
        'name': rawName,
        'description': (m['description'] ?? '').toString().trim(),
        'icon': (m['icon'] ?? 'extension').toString().trim(),
        'category': (m['category']?.toString().trim().isNotEmpty == true)
            ? m['category'].toString().trim()
            : _inferCategory(rawName),
        'type': (m['type'] ?? 'Core').toString(),
        'version': (m['version'] ?? 'v1.0').toString(),
        'featured': false,
        'screens': m['screens'] is List ? m['screens'] : const [],
      });
    }

    if (merged.isEmpty) {
      return _fallbackCoreModules
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return merged;
  }

  String _inferCategory(String title) {
    final low = title.toLowerCase();
    if (low.contains('student') || low.contains('admission')) return 'Student';
    if (low.contains('fee') || low.contains('finance') || low.contains('payroll') || low.contains('billing')) {
      return 'Finance';
    }
    if (low.contains('attend') || low.contains('exam') || low.contains('lms') || low.contains('library') || low.contains('academ') || low.contains('result')) {
      return 'Academic';
    }
    if (low.contains('transport') || low.contains('hostel') || low.contains('campus')) {
      return 'Campus';
    }
    if (low.contains('chat') || low.contains('cms') || low.contains('website') || low.contains('comm') || low.contains('notice')) {
      return 'Communication';
    }
    return 'Administration';
  }

  List<String> get _categories {
    final seen = <String>{'All Modules'};
    final list = <String>['All Modules'];
    for (final m in _modules) {
      final cat = (m['category'] ?? 'Core').toString().trim();
      if (cat.isNotEmpty && seen.add(cat)) {
        list.add(cat);
      }
    }
    return list;
  }

  List<Map<String, dynamic>> get _filteredModules {
    final q = _searchQuery.trim().toLowerCase();
    return _modules.where((m) {
      final cat = (m['category'] ?? 'Core').toString().trim();
      if (_selectedCategory != 'All Modules' &&
          cat.toLowerCase() != _selectedCategory.toLowerCase()) {
        return false;
      }
      if (q.isEmpty) return true;
      final name = (m['name'] ?? '').toString().toLowerCase();
      final desc = (m['description'] ?? '').toString().toLowerCase();
      final screens = (m['screens'] as List? ?? [])
          .map((s) => s is Map ? (s['name'] ?? s['title'] ?? '').toString() : s.toString())
          .join(' ')
          .toLowerCase();
      return name.contains(q) ||
          desc.contains(q) ||
          cat.toLowerCase().contains(q) ||
          screens.contains(q);
    }).toList();
  }

  Color _categoryColor(String category, Color primary, Color secondary) {
    switch (category.toLowerCase()) {
      case 'student':
        return primary;
      case 'academic':
      case 'academics':
        return const Color(0xFF0EA5E9);
      case 'finance':
        return const Color(0xFF10B981);
      case 'campus':
        return const Color(0xFFF59E0B);
      case 'communication':
        return const Color(0xFFEC4899);
      case 'administration':
        return secondary;
      default:
        return primary;
    }
  }

  List<String> _extractScreenLabels(Map<String, dynamic> module) {
    final raw = module['screens'];
    if (raw is! List) return const [];
    final labels = <String>[];
    for (final s in raw) {
      if (s is Map) {
        final label = (s['title'] ?? s['name'] ?? s['label'] ?? '').toString().trim();
        if (label.isNotEmpty) labels.add(label);
      } else {
        final label = s.toString().trim();
        if (label.isNotEmpty) labels.add(label);
      }
    }
    return labels;
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final showDesktopLinks = width >= 1150;
    final wc = widget.websiteConfig;
    final effectiveSystemName = (widget.systemName?.trim().isNotEmpty == true)
        ? widget.systemName
        : (_brandNameOverride.isNotEmpty ? _brandNameOverride : null);
    final brandName = PublicBrandHelper.brandName(wc, effectiveSystemName);
    final logoUrl = PublicBrandHelper.brandLogo(wc, widget.systemLogo);
    final primary = PublicBrandHelper.primaryColor(wc);
    final secondary = PublicBrandHelper.secondaryColor(wc);

    final filtered = _filteredModules;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(70),
        child: PublicBrandNavbar(
          systemName: brandName,
          systemLogo: logoUrl,
          websiteConfig: wc,
          showDesktopLinks: showDesktopLinks,
          isSticky: _isNavbarSticky,
          currentPath: '/modules',
        ),
      ),
      drawer: showDesktopLinks
          ? null
          : PublicDrawer(
              systemName: brandName,
              systemLogo: logoUrl,
              websiteConfig: wc,
            ),
      body: SingleChildScrollView(
        controller: _scrollController,
        child: Column(
          children: [
            _buildHeroBanner(
              context,
              width: width,
              brandName: brandName,
              primary: primary,
              secondary: secondary,
              wc: wc,
            ),
            _buildFilterAndSearchBar(
              width: width,
              primary: primary,
              filteredCount: filtered.length,
            ),
            if (_isLoading)
              _buildLoadingGrid(width)
            else if (filtered.isEmpty)
              _buildEmptyState(primary)
            else ...[
              _buildModulesGrid(
                width: width,
                modules: filtered,
                primary: primary,
                secondary: secondary,
                wc: wc,
                brandName: brandName,
              ),
            ],
            _buildBottomCtaSection(
              context,
              width: width,
              brandName: brandName,
              primary: primary,
              secondary: secondary,
            ),
            PublicFooter(
              showWideFooter: width >= 960,
              name: brandName,
              websiteConfig: wc,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroBanner(
    BuildContext context, {
    required double width,
    required String brandName,
    required Color primary,
    required Color secondary,
    required PublicWebsiteConfig? wc,
  }) {
    final isDesktop = width >= 960;
    final rawTitle = (_modulesConfig['title']?.toString().trim().isNotEmpty == true)
        ? _modulesConfig['title'].toString().trim()
        : 'Everything Your Institution Needs in One Unified Suite';
    final rawSubtitle =
        (_modulesConfig['subtitle']?.toString().trim().isNotEmpty == true)
            ? _modulesConfig['subtitle'].toString().trim()
            : r'Discover every integrated module powered by $name — engineered for admissions, academics, finance, communication, and analytics.';

    final heroTitle = PublicBrandHelper.resolveText(wc, rawTitle, brandName);
    final heroSubtitle = PublicBrandHelper.resolveText(wc, rawSubtitle, brandName);

    final totalScreens = _modules.fold<int>(
      0,
      (sum, m) => sum + _extractScreenLabels(m).length,
    );

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFF0B1026),
            const Color(0xFF131A3A),
            primary.withValues(alpha: 0.85),
          ],
        ),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 64 : 20,
        vertical: isDesktop ? 68 : 44,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.auto_awesome, color: Color(0xFFA5B4FC), size: 15),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'MODULAR PLATFORM ARCHITECTURE · ${brandName.toUpperCase()}',
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color: const Color(0xFFE0E7FF),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 840),
                child: Text(
                  heroTitle,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.outfit(
                    fontSize: isDesktop ? 42 : 28,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    height: 1.15,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 700),
                child: Text(
                  heroSubtitle,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.dmSans(
                    fontSize: isDesktop ? 16 : 14,
                    color: Colors.white.withValues(alpha: 0.84),
                    height: 1.6,
                  ),
                ),
              ),
              const SizedBox(height: 28),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  ElevatedButton.icon(
                    onPressed: () => context.go('/get-started'),
                    icon: const Icon(Icons.rocket_launch_outlined, size: 18),
                    label: Text(
                      'Get Started Free',
                      style: GoogleFonts.dmSans(fontWeight: FontWeight.bold),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF0F172A),
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => context.go('/contact'),
                    icon: const Icon(Icons.calendar_today_outlined, size: 17),
                    label: Text(
                      'Request Live Demo',
                      style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 36),
              Wrap(
                spacing: 16,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  _heroMetricPill(Icons.widgets_outlined, '${_modules.length}+ Modules'),
                  _heroMetricPill(Icons.category_outlined, '${(_categories.length - 1).clamp(1, 50)} Functional Suites'),
                  if (totalScreens > 0)
                    _heroMetricPill(Icons.web_outlined, '$totalScreens+ Workspaces'),
                  _heroMetricPill(Icons.shield_outlined, 'Role-Based Access Control'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heroMetricPill(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: const Color(0xFF93C5FD), size: 16),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.dmSans(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterAndSearchBar({
    required double width,
    required Color primary,
    required int filteredCount,
  }) {
    final isDesktop = width >= 960;
    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 64 : 20,
        vertical: 20,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 16,
                runSpacing: 14,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  SizedBox(
                    width: isDesktop ? 420 : width - 40,
                    child: TextField(
                      controller: _searchController,
                      onChanged: (val) => setState(() => _searchQuery = val),
                      decoration: InputDecoration(
                        hintText: 'Search modules, workflows, capabilities...',
                        hintStyle: GoogleFonts.dmSans(fontSize: 13, color: const Color(0xFF94A3B8)),
                        prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF64748B), size: 20),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                              )
                            : null,
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: primary, width: 1.5),
                        ),
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Showing $filteredCount of ${_modules.length} modules',
                        style: GoogleFonts.dmSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF475569),
                        ),
                      ),
                      if (_selectedCategory != 'All Modules' || _searchQuery.isNotEmpty)
                        TextButton.icon(
                          onPressed: () {
                            _searchController.clear();
                            setState(() {
                              _searchQuery = '';
                              _selectedCategory = 'All Modules';
                            });
                          },
                          icon: const Icon(Icons.refresh, size: 16),
                          label: const Text('Reset'),
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _categories.map((cat) {
                    final selected = cat.toLowerCase() == _selectedCategory.toLowerCase();
                    final count = cat == 'All Modules'
                        ? _modules.length
                        : _modules
                            .where((m) => (m['category'] ?? '').toString().trim().toLowerCase() == cat.toLowerCase())
                            .length;
                    return Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: InkWell(
                        onTap: () => setState(() => _selectedCategory = cat),
                        borderRadius: BorderRadius.circular(999),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: selected ? primary : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: selected ? primary : const Color(0xFFE2E8F0),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                cat,
                                style: GoogleFonts.dmSans(
                                  fontSize: 13,
                                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                                  color: selected ? Colors.white : const Color(0xFF334155),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: selected
                                      ? Colors.white.withValues(alpha: 0.2)
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '$count',
                                  style: GoogleFonts.dmSans(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: selected ? Colors.white : const Color(0xFF475569),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLoadingGrid(double width) {
    final isDesktop = width >= 960;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: isDesktop ? 64 : 20, vertical: 48),
      child: Center(
        child: Column(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              'Loading platform modules...',
              style: GoogleFonts.dmSans(fontSize: 14, color: const Color(0xFF64748B)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(Color primary) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 64),
      child: Center(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.search_off_rounded, size: 38, color: primary),
            ),
            const SizedBox(height: 16),
            Text(
              'No modules match your search',
              style: GoogleFonts.outfit(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: const Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Try clearing your keyword filter or switching back to All Modules.',
              style: GoogleFonts.dmSans(fontSize: 14, color: const Color(0xFF64748B)),
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: () {
                _searchController.clear();
                setState(() {
                  _searchQuery = '';
                  _selectedCategory = 'All Modules';
                });
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('View All Modules'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModulesGrid({
    required double width,
    required List<Map<String, dynamic>> modules,
    required Color primary,
    required Color secondary,
    required PublicWebsiteConfig? wc,
    required String brandName,
  }) {
    final horizontalPad = width >= 1100 ? 64.0 : 20.0;
    const spacing = 22.0;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPad, vertical: 40),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final availWidth = constraints.maxWidth;
              final cols = availWidth >= 960 ? 3 : (availWidth >= 600 ? 2 : 1);
              final cardWidth = cols == 1
                  ? availWidth
                  : (availWidth - spacing * (cols - 1)) / cols;

              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: modules.map((m) {
                  return SizedBox(
                    width: cardWidth,
                    child: _buildModuleCard(
                      m,
                      primary: primary,
                      secondary: secondary,
                      wc: wc,
                      brandName: brandName,
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildModuleCard(
    Map<String, dynamic> module, {
    required Color primary,
    required Color secondary,
    required PublicWebsiteConfig? wc,
    required String brandName,
  }) {
    final cat = (module['category'] ?? 'Core').toString().trim();
    final accent = _categoryColor(cat, primary, secondary);
    final isFeatured = module['featured'] == true;
    final name = PublicBrandHelper.resolveText(
      wc,
      (module['name'] ?? 'Module').toString(),
      brandName,
    );
    final desc = PublicBrandHelper.resolveText(
      wc,
      (module['description'] ?? '').toString(),
      brandName,
    );
    final icon = PublicBrandHelper.resolveIcon(
      module['icon']?.toString(),
      fallback: Icons.widgets_outlined,
    );
    final screens = _extractScreenLabels(module);
    final version = (module['version'] ?? 'Core').toString();

    return InkWell(
      onTap: () => _showModuleDetailDialog(module),
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isFeatured
                ? accent.withValues(alpha: 0.35)
                : const Color(0xFFE2E8F0),
            width: isFeatured ? 1.4 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.03),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: accent, size: 22),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          cat,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: accent,
                          ),
                        ),
                      ),
                      if (isFeatured)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'Flagship',
                            style: GoogleFonts.dmSans(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFFB45309),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              name,
              style: GoogleFonts.outfit(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: const Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              desc.isNotEmpty
                  ? desc
                  : 'Complete end-to-end management workflows integrated with role permissions and analytics.',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.dmSans(
                fontSize: 13,
                color: const Color(0xFF475569),
                height: 1.5,
              ),
            ),
            if (screens.isNotEmpty) ...[
              const SizedBox(height: 16),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ...screens.take(3).map(
                        (s) => Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Text(
                            s,
                            style: GoogleFonts.dmSans(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: const Color(0xFF334155),
                            ),
                          ),
                        ),
                      ),
                  if (screens.length > 3)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: primary.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '+${screens.length - 3} more',
                        style: GoogleFonts.dmSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: primary,
                        ),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 18),
            const Divider(height: 1, color: Color(0xFFF1F5F9)),
            const SizedBox(height: 14),
            Row(
              children: [
                Flexible(
                  child: Text(
                    version,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF94A3B8),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          'Explore capabilities',
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.arrow_forward_rounded, size: 15, color: primary),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showModuleDetailDialog(Map<String, dynamic> module) {
    final wc = widget.websiteConfig;
    final effectiveSystemName = (widget.systemName?.trim().isNotEmpty == true)
        ? widget.systemName
        : (_brandNameOverride.isNotEmpty ? _brandNameOverride : null);
    final brandName = PublicBrandHelper.brandName(wc, effectiveSystemName);
    final primary = PublicBrandHelper.primaryColor(wc);
    final secondary = PublicBrandHelper.secondaryColor(wc);
    final cat = (module['category'] ?? 'Core').toString().trim();
    final accent = _categoryColor(cat, primary, secondary);
    final name = PublicBrandHelper.resolveText(
      wc,
      (module['name'] ?? 'Module').toString(),
      brandName,
    );
    final desc = PublicBrandHelper.resolveText(
      wc,
      (module['description'] ?? '').toString(),
      brandName,
    );
    final screens = _extractScreenLabels(module);
    final icon = PublicBrandHelper.resolveIcon(
      module['icon']?.toString(),
      fallback: Icons.widgets_outlined,
    );

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(icon, color: accent, size: 26),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '$cat · ${module['type'] ?? 'Core'}',
                              style: GoogleFonts.dmSans(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: accent,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            name,
                            style: GoogleFonts.outfit(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: const Color(0xFF0F172A),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  desc.isNotEmpty
                      ? desc
                      : 'Complete integrated module built directly into $brandName with full multi-campus isolation and role-based permissions.',
                  style: GoogleFonts.dmSans(
                    fontSize: 14,
                    color: const Color(0xFF475569),
                    height: 1.6,
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  screens.isNotEmpty
                      ? 'Included Screens & Capabilities (${screens.length})'
                      : 'Key Platform Capabilities',
                  style: GoogleFonts.outfit(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 12),
                if (screens.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: screens
                        .map(
                          (s) => Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.check_circle, size: 15, color: accent),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    s,
                                    style: GoogleFonts.dmSans(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: const Color(0xFF1E293B),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                        .toList(),
                  )
                else
                  Column(
                    children: [
                      _defaultCapabilityRow(accent, 'Multi-campus & academic session isolation'),
                      _defaultCapabilityRow(accent, 'Granular RBAC & audit logging'),
                      _defaultCapabilityRow(accent, 'CSV/PDF export & real-time dashboards'),
                      _defaultCapabilityRow(accent, 'Automated notifications & mobile responsiveness'),
                    ],
                  ),
                const SizedBox(height: 26),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.end,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        context.go('/user-guides');
                      },
                      icon: const Icon(Icons.menu_book_outlined, size: 16),
                      label: const Text('Read User Guides'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        context.go('/contact');
                      },
                      icon: const Icon(Icons.support_agent_outlined, size: 16),
                      label: const Text('Request Demo'),
                    ),
                    ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        context.go('/get-started');
                      },
                      icon: const Icon(Icons.rocket_launch_outlined, size: 16),
                      label: Text('Activate in $brandName'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primary,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _defaultCapabilityRow(Color accent, String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(Icons.check_circle_outline, size: 16, color: accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.dmSans(fontSize: 13, color: const Color(0xFF334155)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomCtaSection(
    BuildContext context, {
    required double width,
    required String brandName,
    required Color primary,
    required Color secondary,
  }) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: width >= 960 ? 64 : 20,
        vertical: 48,
      ),
      color: Colors.white,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 760;
              return Container(
                padding: EdgeInsets.all(wide ? 44 : 28),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [primary, secondary],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: primary.withValues(alpha: 0.22),
                      blurRadius: 24,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: wide
                    ? Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Ready to unlock all modules on $brandName?',
                                  style: GoogleFonts.outfit(
                                    fontSize: 28,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Activate your workspace or talk to our solutions team for a tailored module rollout.',
                                  style: GoogleFonts.dmSans(
                                    fontSize: 14,
                                    color: Colors.white.withValues(alpha: 0.88),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 24),
                          _ctaActions(context, primary),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Ready to unlock all modules on $brandName?',
                            style: GoogleFonts.outfit(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Activate your workspace or talk to our solutions team for a tailored module rollout.',
                            style: GoogleFonts.dmSans(
                              fontSize: 13,
                              color: Colors.white.withValues(alpha: 0.88),
                            ),
                          ),
                          const SizedBox(height: 20),
                          _ctaActions(context, primary),
                        ],
                      ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _ctaActions(BuildContext context, Color primary) {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        ElevatedButton(
          onPressed: () => context.go('/get-started'),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: primary,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: Text(
            'Get Started',
            style: GoogleFonts.dmSans(fontWeight: FontWeight.bold),
          ),
        ),
        OutlinedButton(
          onPressed: () => context.go('/contact'),
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            side: BorderSide(color: Colors.white.withValues(alpha: 0.5)),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: Text(
            'Contact Us',
            style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
