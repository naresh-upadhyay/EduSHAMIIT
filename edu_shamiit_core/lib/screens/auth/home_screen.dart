import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/providers/public_website_config.dart';
import 'package:edu_shamiit_core/widgets/public_brand_widgets.dart';
import 'package:edu_shamiit_core/widgets/public_footer.dart';
import 'package:edu_shamiit_core/widgets/public_drawer.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:go_router/go_router.dart';

class SharedHomeScreen extends StatefulWidget {
  final String? systemName;
  final String? systemLogo;
  final PublicWebsiteConfig? websiteConfig;
  final String? initialSection;

  const SharedHomeScreen({
    super.key,
    this.systemName,
    this.systemLogo,
    this.websiteConfig,
    this.initialSection,
  });

  @override
  State<SharedHomeScreen> createState() => _SharedHomeScreenState();
}

class _SharedHomeScreenState extends State<SharedHomeScreen> {
  final ScrollController _scrollController = ScrollController();
  bool _isNavbarSticky = false;

  final GlobalKey _homeKey = GlobalKey();
  final GlobalKey _featuresKey = GlobalKey();
  final GlobalKey _modulesKey = GlobalKey();
  final GlobalKey _benefitsKey = GlobalKey();
  final GlobalKey _pricingKey = GlobalKey();
  final GlobalKey _aboutKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(() {
      if (_scrollController.offset > 50) {
        if (!_isNavbarSticky) setState(() => _isNavbarSticky = true);
      } else {
        if (_isNavbarSticky) setState(() => _isNavbarSticky = false);
      }
    });
    final targetSection = widget.initialSection;
    if (targetSection != null && targetSection.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleSectionKey(targetSection);
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToSection(GlobalKey key) {
    final context = key.currentContext;
    if (context != null) {
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 600),
        curve: Curves.easeInOut,
      );
    }
  }

  void _handleSectionKey(String section) {
    if (section == 'Home') {
      _scrollToSection(_homeKey);
    } else if (section == 'Features') {
      _scrollToSection(_featuresKey);
    } else if (section == 'Modules') {
      _scrollToSection(_modulesKey);
    } else if (section == 'Benefits') {
      _scrollToSection(_benefitsKey);
    } else if (section == 'Pricing') {
      _scrollToSection(_pricingKey);
    } else if (section == 'About Us') {
      _scrollToSection(_aboutKey);
    } else if (section == 'Careers') {
      context.go('/careers');
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 900;
    final showDesktopNavbar = screenWidth >= 1150;
    final cfg = widget.websiteConfig;
    final name = PublicBrandHelper.brandName(cfg, widget.systemName);
    final primary = PublicBrandHelper.primaryColor(cfg);
    final secondary = PublicBrandHelper.secondaryColor(cfg);

    bool vis(String key) => cfg?.isSectionVisible(key) ?? true;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(70),
        child: PublicBrandNavbar(
          systemName: name,
          systemLogo: widget.systemLogo,
          websiteConfig: cfg,
          showDesktopLinks: showDesktopNavbar,
          isSticky: _isNavbarSticky,
          currentPath: '/',
          onScrollToSection: _handleSectionKey,
        ),
      ),
      drawer: showDesktopNavbar
          ? null
          : PublicDrawer(
              systemName: name,
              systemLogo: PublicBrandHelper.brandLogo(cfg, widget.systemLogo),
              websiteConfig: cfg,
              onScrollToSection: _handleSectionKey,
            ),
      body: SingleChildScrollView(
        controller: _scrollController,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (vis('hero')) _buildHeroSection(isDesktop, name, primary, secondary),
            if (vis('trusted')) _buildTrustedInstitutesSection(primary),
            if (vis('stats')) _buildStatsSection(isDesktop, primary, secondary),
            if (vis('modules')) _buildModulesSection(isDesktop, name, primary, secondary),
            if (vis('benefits')) _buildWhyChooseUsSection(isDesktop, name, primary),
            if (vis('testimonials')) _buildTestimonialsSection(isDesktop, name, primary, secondary),
            if (vis('cta')) _buildCTABanner(isDesktop, name, primary, secondary),
            PublicFooter(
              showWideFooter: screenWidth >= 1100,
              name: name,
              websiteConfig: cfg,
              onScrollToSection: _handleSectionKey,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroSection(bool isDesktop, String name, Color primary, Color secondary) {
    final cfg = widget.websiteConfig;
    final hero = cfg?.hero ?? const {};

    final badge = PublicBrandHelper.resolveText(
      cfg,
      (hero['badge']?.toString().trim().isNotEmpty == true)
          ? hero['badge'].toString().trim()
          : 'All-in-One Education & Institute Management Solution',
      name,
    );
    final line1 = PublicBrandHelper.resolveText(
      cfg,
      (hero['headline_line1']?.toString().trim().isNotEmpty == true)
          ? hero['headline_line1'].toString().trim()
          : 'Manage Your Institution',
      name,
    );
    final highlight = PublicBrandHelper.resolveText(
      cfg,
      (hero['headline_highlight']?.toString().trim().isNotEmpty == true)
          ? hero['headline_highlight'].toString().trim()
          : 'Smarter, Faster & Better',
      name,
    );
    final subtitle = PublicBrandHelper.resolveText(
      cfg,
      (hero['subtitle']?.toString().trim().isNotEmpty == true)
          ? hero['subtitle'].toString().trim()
          : '$name simplifies academic administration, enhances communication, and improves overall efficiency — all in one integrated platform.',
      name,
    );
    final primaryCtaLabel = (hero['primary_cta_label']?.toString().trim().isNotEmpty == true)
        ? hero['primary_cta_label'].toString().trim()
        : 'Request Demo';
    final primaryCtaRoute = (hero['primary_cta_route']?.toString().trim().isNotEmpty == true)
        ? hero['primary_cta_route'].toString().trim()
        : '/contact';
    final secondaryCtaLabel = (hero['secondary_cta_label']?.toString().trim().isNotEmpty == true)
        ? hero['secondary_cta_label'].toString().trim()
        : 'Explore Features';

    final rawHighlights = hero['highlights'] is List ? (hero['highlights'] as List) : const [];
    final highlights = rawHighlights.isNotEmpty
        ? rawHighlights.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const [
            {'title': 'Secure & Reliable', 'subtitle': 'Enterprise-grade security', 'icon': 'verified_user'},
            {'title': 'Easy to Use', 'subtitle': 'Intuitive & user-friendly', 'icon': 'thumb_up'},
            {'title': '24/7 Support', 'subtitle': "We're here to help", 'icon': 'support_agent'},
          ];

    final heroImage = PublicBrandHelper.buildIllustration(
      networkUrl: hero['image_url']?.toString(),
      assetPath: 'assets/images/hero_illustration.png',
      width: null,
      fallbackHeight: isDesktop ? 400 : 240,
      fallbackIcon: Icons.laptop_mac_rounded,
      accentColor: secondary,
    );

    return Container(
      key: _homeKey,
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 64 : 24,
        vertical: isDesktop ? 80 : 40,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            primary.withValues(alpha: 0.08),
            Colors.white,
          ],
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                flex: isDesktop ? 5 : 1,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        badge,
                        style: GoogleFonts.dmSans(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: primary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    RichText(
                      text: TextSpan(
                        style: GoogleFonts.outfit(
                          fontSize: isDesktop ? 48 : 32,
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF0F172A),
                          height: 1.2,
                        ),
                        children: [
                          TextSpan(text: '$line1\n'),
                          TextSpan(
                            text: highlight,
                            style: GoogleFonts.outfit(color: secondary),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      subtitle,
                      style: GoogleFonts.dmSans(
                        fontSize: 15,
                        color: const Color(0xFF475569),
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 32),
                    Wrap(
                      spacing: 16,
                      runSpacing: 12,
                      children: [
                        ElevatedButton(
                          onPressed: () {
                            if (primaryCtaRoute.startsWith('/')) {
                              context.go(primaryCtaRoute);
                            } else {
                              _scrollToSection(_aboutKey);
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: primary,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(140, 48),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          child: Text(primaryCtaLabel),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _scrollToSection(_featuresKey),
                          icon: const Icon(Icons.play_circle_outline, size: 18),
                          label: Text(secondaryCtaLabel),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: primary,
                            side: const BorderSide(color: Color(0xFFE2E8F0)),
                            minimumSize: const Size(160, 48),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 48),
                    Wrap(
                      spacing: 24,
                      runSpacing: 16,
                      children: highlights.map((h) {
                        return _buildHeroHighlight(
                          PublicBrandHelper.resolveIcon(h['icon']?.toString(), fallback: Icons.verified_user_outlined),
                          h['title']?.toString() ?? '',
                          h['subtitle']?.toString() ?? '',
                          secondary,
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              if (isDesktop) ...[
                const SizedBox(width: 48),
                Expanded(flex: 6, child: heroImage),
              ],
            ],
          ),
          if (!isDesktop) ...[
            const SizedBox(height: 40),
            heroImage,
          ],
        ],
      ),
    );
  }

  Widget _buildHeroHighlight(IconData icon, String title, String subtitle, Color accent) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.08),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: accent, size: 18),
        ),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: GoogleFonts.outfit(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: const Color(0xFF0F172A),
              ),
            ),
            Text(
              subtitle,
              style: GoogleFonts.dmSans(
                fontSize: 10,
                color: const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTrustedInstitutesSection(Color primary) {
    final trusted = widget.websiteConfig?.trusted ?? const {};
    final title = (trusted['title']?.toString().trim().isNotEmpty == true)
        ? trusted['title'].toString().trim()
        : 'TRUSTED BY 500+ INSTITUTES & ORGANIZATIONS';
    final logosRaw = trusted['logos'] is List ? (trusted['logos'] as List) : const [];
    final logos = logosRaw.isNotEmpty
        ? logosRaw.map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList()
        : const [
            'SUNRISE PUBLIC INSTITUTE',
            'GREENFIELD ACADEMY',
            'HOLY CROSS INSTITUTE',
            'BRIGHT FUTURE INSTITUTE',
            'WISDOM WORLD INSTITUTE',
            'PINE GROVE ACADEMY',
          ];

    return Container(
      key: _featuresKey,
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      color: const Color(0xFFF8FAFC),
      child: Column(
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: GoogleFonts.outfit(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: const Color(0xFF64748B),
              letterSpacing: 1.5,
            ),
          ),
          const SizedBox(height: 32),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: logos.map((l) => _buildInstituteLogo(l, primary)).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInstituteLogo(String name, Color primary) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        children: [
          Icon(Icons.school, color: primary.withValues(alpha: 0.45), size: 20),
          const SizedBox(width: 8),
          Text(
            name,
            style: GoogleFonts.outfit(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: const Color(0xFF94A3B8),
              letterSpacing: 1.0,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatsSection(bool isDesktop, Color primary, Color secondary) {
    final statsList = (widget.websiteConfig?.stats.isNotEmpty == true)
        ? widget.websiteConfig!.stats
        : const [
            {'value': '500+', 'label': 'Institutions', 'icon': 'apartment'},
            {'value': '50,000+', 'label': 'Students', 'icon': 'school'},
            {'value': '5,000+', 'label': 'Educators', 'icon': 'groups'},
            {'value': '99.9%', 'label': 'Satisfaction', 'icon': 'analytics'},
          ];

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 64 : 24,
        vertical: 40,
      ),
      color: Colors.white,
      child: Center(
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: isDesktop ? 80 : 32,
          runSpacing: 24,
          children: statsList.map((s) {
            return _buildStatItem(
              s['value']?.toString() ?? '0',
              s['label']?.toString() ?? '',
              PublicBrandHelper.resolveIcon(s['icon']?.toString(), fallback: Icons.analytics_outlined),
              primary,
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildStatItem(String val, String label, IconData icon, Color primary) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Center(child: Icon(icon, color: primary, size: 20)),
        ),
        const SizedBox(width: 16),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              val,
              style: GoogleFonts.outfit(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: const Color(0xFF0F172A),
              ),
            ),
            Text(
              label,
              style: GoogleFonts.dmSans(
                fontSize: 12,
                color: const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildModulesSection(bool isDesktop, String name, Color primary, Color secondary) {
    final cfg = widget.websiteConfig;
    final mods = cfg?.modules ?? const {};
    final sectionTitle = PublicBrandHelper.resolveText(
      cfg,
      (mods['title']?.toString().trim().isNotEmpty == true)
          ? mods['title'].toString().trim()
          : 'Everything You Need in One Platform',
      name,
    );
    final sectionSubtitle = PublicBrandHelper.resolveText(
      cfg,
      (mods['subtitle']?.toString().trim().isNotEmpty == true)
          ? mods['subtitle'].toString().trim()
          : 'Powerful modules to streamline every aspect of your operations.',
      name,
    );
    final ctaLabel = (mods['cta_label']?.toString().trim().isNotEmpty == true)
        ? mods['cta_label'].toString().trim()
        : 'View All Modules';
    final rawItems = mods['items'] is List ? (mods['items'] as List) : const [];
    final items = rawItems.isNotEmpty
        ? rawItems.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const [
            {'icon': 'people', 'title': 'Student Management', 'description': 'Manage student information, admissions, documents, and profiles easily.'},
            {'icon': 'how_to_reg', 'title': 'Attendance Management', 'description': 'Track attendance in real-time with advanced analytics and reports.'},
            {'icon': 'assignment', 'title': 'Examination Management', 'description': 'Create exams, assign grades, and generate result reports effortlessly.'},
            {'icon': 'receipt_long', 'title': 'Fee Management', 'description': 'Automate fee collection, invoices, discounts and payment tracking.'},
            {'icon': 'directions_bus', 'title': 'Transport Management', 'description': 'Manage routes, vehicles, drivers and student transport details.'},
            {'icon': 'local_library', 'title': 'Library Management', 'description': 'Organize books, issue/return logs, fines and maintain library inventory.'},
          ];

    return Container(
      key: _modulesKey,
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 64 : 24,
        vertical: 80,
      ),
      color: const Color(0xFFF8FAFC),
      child: Column(
        children: [
          Text(
            sectionTitle,
            textAlign: TextAlign.center,
            style: GoogleFonts.outfit(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            sectionSubtitle,
            textAlign: TextAlign.center,
            style: GoogleFonts.dmSans(
              fontSize: 14,
              color: const Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 48),
          GridView.count(
            crossAxisCount: isDesktop ? 3 : 1,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 24,
            crossAxisSpacing: 24,
            childAspectRatio: isDesktop ? 1.5 : 1.8,
            children: items.map((m) {
              return _buildModuleCard(
                PublicBrandHelper.resolveIcon(m['icon']?.toString(), fallback: Icons.widgets_outlined),
                m['title']?.toString() ?? 'Module',
                m['description']?.toString() ?? '',
                primary,
                secondary,
              );
            }).toList(),
          ),
          const SizedBox(height: 40),
          ElevatedButton(
            onPressed: () {
              final r = mods['cta_route']?.toString().trim();
              context.go((r != null && r.isNotEmpty) ? r : '/modules');
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: primary,
              foregroundColor: Colors.white,
              minimumSize: const Size(180, 48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: Text(ctaLabel),
          ),
        ],
      ),
    );
  }

  Widget _buildModuleCard(IconData icon, String title, String desc, Color primary, Color secondary) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.01),
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: secondary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: secondary, size: 20),
          ),
          const Spacer(),
          Text(
            title,
            style: GoogleFonts.outfit(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            desc,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.dmSans(
              fontSize: 12,
              color: const Color(0xFF64748B),
              height: 1.4,
            ),
          ),
          const Spacer(),
          InkWell(
            onTap: () => context.go('/modules'),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Learn more',
                  style: GoogleFonts.dmSans(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: primary,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.arrow_forward, size: 10, color: primary),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWhyChooseUsSection(bool isDesktop, String name, Color primary) {
    final cfg = widget.websiteConfig;
    final ben = cfg?.benefits ?? const {};
    final sectionTitle = PublicBrandHelper.resolveText(
      cfg,
      (ben['title']?.toString().trim().isNotEmpty == true)
          ? ben['title'].toString().trim()
          : 'Why Institutions Choose $name',
      name,
    );
    final rawItems = ben['items'] is List ? (ben['items'] as List) : const [];
    final items = rawItems.isNotEmpty
        ? rawItems.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const [
            {'title': 'Centralized Data', 'description': 'All your data in one place, accessible anytime.'},
            {'title': 'Save Time & Effort', 'description': 'Automate tasks and reduce paperwork.'},
            {'title': 'Better Communication', 'description': 'Connect students, parents and staff seamlessly.'},
            {'title': 'Insightful Reports', 'description': 'Make data-driven decisions with reports.'},
            {'title': 'Scalable Solution', 'description': 'Designed to grow with your institution.'},
            {'title': 'Secure & Compliant', 'description': 'Your data is always safe with us.'},
          ];

    return Container(
      key: _benefitsKey,
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 64 : 24,
        vertical: 80,
      ),
      color: Colors.white,
      child: Row(
        children: [
          if (isDesktop)
            Expanded(
              flex: 5,
              child: PublicBrandHelper.buildIllustration(
                networkUrl: ben['image_url']?.toString(),
                assetPath: 'assets/images/institute_building_illustration.png',
                width: null,
                fallbackHeight: 360,
                fallbackIcon: Icons.business_outlined,
                accentColor: primary,
              ),
            ),
          if (isDesktop) const SizedBox(width: 64),
          Expanded(
            flex: 6,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sectionTitle,
                  style: GoogleFonts.outfit(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 24),
                Wrap(
                  spacing: 24,
                  runSpacing: 20,
                  children: items.map((b) {
                    return _buildBenefitItem(
                      b['title']?.toString() ?? '',
                      b['description']?.toString() ?? '',
                      isDesktop,
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBenefitItem(String title, String desc, bool isDesktop) {
    return SizedBox(
      width: isDesktop ? 240 : double.infinity,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.check_circle, color: Color(0xFF10B981), size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: GoogleFonts.outfit(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  desc,
                  style: GoogleFonts.dmSans(
                    fontSize: 11,
                    color: const Color(0xFF64748B),
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTestimonialsSection(bool isDesktop, String name, Color primary, Color secondary) {
    final cfg = widget.websiteConfig;
    final testm = cfg?.testimonials ?? const {};
    final sectionTitle = PublicBrandHelper.resolveText(
      cfg,
      (testm['title']?.toString().trim().isNotEmpty == true)
          ? testm['title'].toString().trim()
          : 'What Our Partners & Users Say',
      name,
    );
    final sectionSubtitle = PublicBrandHelper.resolveText(
      cfg,
      (testm['subtitle']?.toString().trim().isNotEmpty == true)
          ? testm['subtitle'].toString().trim()
          : 'Institutions trust $name to power their daily campus operations.',
      name,
    );
    final rawItems = testm['items'] is List ? (testm['items'] as List) : const [];
    final items = rawItems.isNotEmpty
        ? rawItems.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const [
            {'quote': 'This platform completely transformed how we manage daily operations with responsive support.', 'name': 'Rohit Sharma', 'role': 'Principal, Sunrise Public Institute'},
            {'quote': 'Automated fee invoicing and real-time attendance tracking saved dozens of staff hours weekly.', 'name': 'Neha Verma', 'role': 'Admin Head, Greenfield Academy'},
            {'quote': 'An all-in-one campus platform from admissions through report cards—parents love it.', 'name': 'Amit Patel', 'role': 'Director, Bright Future Institute'},
          ];

    return Container(
      key: _pricingKey,
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 64 : 24,
        vertical: 80,
      ),
      color: const Color(0xFFF8FAFC),
      child: Column(
        children: [
          Text(
            sectionTitle,
            textAlign: TextAlign.center,
            style: GoogleFonts.outfit(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            sectionSubtitle,
            textAlign: TextAlign.center,
            style: GoogleFonts.dmSans(
              fontSize: 14,
              color: const Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 48),
          Wrap(
            spacing: 24,
            runSpacing: 24,
            alignment: WrapAlignment.center,
            children: items.map((t) {
              return _buildTestimonialCard(
                t['quote']?.toString() ?? '',
                t['name']?.toString() ?? 'User',
                t['role']?.toString() ?? '',
                primary,
                secondary,
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildTestimonialCard(String quote, String authorName, String role, Color primary, Color secondary) {
    final initial = authorName.trim().isNotEmpty ? authorName.trim()[0].toUpperCase() : 'U';
    return Container(
      width: 320,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: List.generate(5, (_) => const Icon(Icons.star, color: Colors.amber, size: 14)),
          ),
          const SizedBox(height: 16),
          Text(
            '"$quote"',
            style: GoogleFonts.dmSans(
              fontSize: 12,
              color: const Color(0xFF475569),
              height: 1.5,
              fontStyle: FontStyle.italic,
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              CircleAvatar(
                backgroundColor: secondary.withValues(alpha: 0.1),
                radius: 18,
                child: Text(
                  initial,
                  style: TextStyle(fontWeight: FontWeight.bold, color: primary, fontSize: 13),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      authorName,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.outfit(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: const Color(0xFF0F172A),
                      ),
                    ),
                    Text(
                      role,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(
                        fontSize: 10,
                        color: const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCTABanner(bool isDesktop, String name, Color primary, Color secondary) {
    final cfg = widget.websiteConfig;
    final cta = cfg?.cta ?? const {};
    final title = PublicBrandHelper.resolveText(
      cfg,
      (cta['title']?.toString().trim().isNotEmpty == true)
          ? cta['title'].toString().trim()
          : 'Ready to Transform Your Institute Management?',
      name,
    );
    final subtitle = PublicBrandHelper.resolveText(
      cfg,
      (cta['subtitle']?.toString().trim().isNotEmpty == true)
          ? cta['subtitle'].toString().trim()
          : 'Join institutions that trust $name to simplify their daily operations.',
      name,
    );
    final pLabel = (cta['primary_label']?.toString().trim().isNotEmpty == true)
        ? cta['primary_label'].toString().trim()
        : 'Request Demo';
    final pRoute = (cta['primary_route']?.toString().trim().isNotEmpty == true)
        ? cta['primary_route'].toString().trim()
        : '/contact';
    final sLabel = (cta['secondary_label']?.toString().trim().isNotEmpty == true)
        ? cta['secondary_label'].toString().trim()
        : 'Get Started Now';
    final sRoute = (cta['secondary_route']?.toString().trim().isNotEmpty == true)
        ? cta['secondary_route'].toString().trim()
        : '/get-started';

    return Container(
      key: _aboutKey,
      margin: EdgeInsets.symmetric(
        horizontal: isDesktop ? 64 : 24,
        vertical: 48,
      ),
      padding: EdgeInsets.all(isDesktop ? 48 : 32),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [primary, secondary]),
        borderRadius: BorderRadius.circular(24),
      ),
      child: isDesktop
          ? Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: GoogleFonts.outfit(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        subtitle,
                        style: GoogleFonts.dmSans(
                          fontSize: 13,
                          color: Colors.white.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 32),
                ElevatedButton(
                  onPressed: () => context.go(pRoute),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: primary,
                    minimumSize: const Size(140, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: Text(pLabel),
                ),
                const SizedBox(width: 12),
                OutlinedButton(
                  onPressed: () => context.go(sRoute),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white),
                    minimumSize: const Size(150, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: Text(sLabel),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  style: GoogleFonts.outfit(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: () => context.go(pRoute),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: primary,
                    minimumSize: const Size(double.infinity, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: Text(pLabel),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => context.go(sRoute),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white),
                    minimumSize: const Size(double.infinity, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: Text(sLabel),
                ),
              ],
            ),
    );
  }
}
