import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/providers/public_website_config.dart';
import 'package:edu_shamiit_core/widgets/public_brand_widgets.dart';
import 'package:edu_shamiit_core/widgets/public_footer.dart';
import 'package:edu_shamiit_core/widgets/public_drawer.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/config/app_config.dart';

class SharedTermsConditionsScreen extends StatefulWidget {
  final String? systemName;
  final String? systemLogo;
  final String? illustrationUrl;
  final PublicWebsiteConfig? websiteConfig;

  const SharedTermsConditionsScreen({
    super.key,
    this.systemName,
    this.systemLogo,
    this.illustrationUrl,
    this.websiteConfig,
  });

  @override
  State<SharedTermsConditionsScreen> createState() =>
      _SharedTermsConditionsScreenState();
}

class _SharedTermsConditionsScreenState
    extends State<SharedTermsConditionsScreen> {
  final ScrollController _scrollController = ScrollController();
  List<GlobalKey> _sectionKeys = [];
  int _activeSectionIndex = 0;

  static const List<Map<String, String>> _defaultSections = [
    {
      'title': 'Acceptance of Terms',
      'content':
          r'By accessing or using $name, you agree to be bound by these Terms and Conditions and our Privacy Policy. If you do not agree, please discontinue use of the platform.',
    },
    {
      'title': 'Use of the Platform',
      'content':
          r'$name provides administrative, learning, and operational workflows. You agree to use all services solely for lawful institutional and partner purposes.',
    },
    {
      'title': 'User Accounts & Security',
      'content':
          'You are responsible for safeguarding your login credentials, MFA tokens, and session activity, and notifying support immediately upon any suspected unauthorized access.',
    },
    {
      'title': 'Intellectual Property',
      'content':
          'Platform software remains the intellectual property of its licensor, while each partner and institute retains full ownership of uploaded media, branding, and records.',
    },
    {
      'title': 'Billing, Subscriptions & Compliance',
      'content':
          'Subscription terms, renewals, and data protection obligations follow applicable institutional agreements and regional compliance regulations.',
    },
    {
      'title': 'Contact Us',
      'content':
          r'If you have questions regarding these Terms and Conditions for $name, contact our team at $email.',
    },
  ];

  static const List<IconData> _sectionIcons = [
    Icons.description_outlined,
    Icons.computer_outlined,
    Icons.lock_outline,
    Icons.verified_outlined,
    Icons.receipt_long_outlined,
    Icons.mail_outline,
  ];

  List<Map<String, String>> _resolvedSections() {
    final cfg = widget.websiteConfig;
    final raw = cfg?.terms['sections'];
    final name = PublicBrandHelper.brandName(cfg, widget.systemName);
    if (raw is List && raw.isNotEmpty) {
      return raw.whereType<Map>().map((e) {
        return {
          'title': PublicBrandHelper.resolveText(cfg, e['title']?.toString() ?? 'Section', name),
          'content': PublicBrandHelper.resolveText(cfg, e['content']?.toString() ?? '', name),
        };
      }).toList();
    }
    return _defaultSections
        .map((e) => {
              'title': PublicBrandHelper.resolveText(cfg, e['title']!, name),
              'content': PublicBrandHelper.resolveText(cfg, e['content']!, name),
            })
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_sectionKeys.isEmpty) return;
    double minDistance = double.maxFinite;
    int closestIndex = 0;

    for (int i = 0; i < _sectionKeys.length; i++) {
      final ctx = _sectionKeys[i].currentContext;
      if (ctx != null) {
        final renderBox = ctx.findRenderObject() as RenderBox?;
        if (renderBox != null) {
          final position = renderBox.localToGlobal(Offset.zero).dy;
          final distance = (position - 120).abs();
          if (distance < minDistance) {
            minDistance = distance;
            closestIndex = i;
          }
        }
      }
    }

    if (closestIndex != _activeSectionIndex && mounted) {
      setState(() => _activeSectionIndex = closestIndex);
    }
  }

  void _scrollToSection(int index) {
    if (index < 0 || index >= _sectionKeys.length) return;
    _scrollController.removeListener(_onScroll);
    setState(() => _activeSectionIndex = index);

    final ctx = _sectionKeys[index].currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeInOut,
      ).then((_) {
        Future.delayed(const Duration(milliseconds: 100), () {
          if (mounted) _scrollController.addListener(_onScroll);
        });
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 950;
    final cfg = widget.websiteConfig;
    final name = PublicBrandHelper.brandName(cfg, widget.systemName);
    final primary = PublicBrandHelper.primaryColor(cfg);
    final secondary = PublicBrandHelper.secondaryColor(cfg);
    final sections = _resolvedSections();
    if (_sectionKeys.length != sections.length) {
      _sectionKeys = List.generate(sections.length, (_) => GlobalKey());
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(70),
        child: PublicBrandNavbar(
          systemName: name,
          systemLogo: widget.systemLogo,
          websiteConfig: cfg,
          showDesktopLinks: screenWidth >= 1050,
          currentPath: '/terms-conditions',
        ),
      ),
      drawer: screenWidth >= 1050
          ? null
          : PublicDrawer(
              systemName: name,
              systemLogo: PublicBrandHelper.brandLogo(cfg, widget.systemLogo),
              websiteConfig: cfg,
            ),
      body: SingleChildScrollView(
        controller: _scrollController,
        child: Column(
          children: [
            _buildHeroSection(isDesktop, name, primary, secondary),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: isDesktop ? 64 : 20,
                vertical: 40,
              ),
              child: isDesktop
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(width: 280, child: _buildLeftIndexPanel(sections, name, primary, secondary)),
                        const SizedBox(width: 40),
                        Expanded(child: _buildContentPanel(sections, secondary)),
                      ],
                    )
                  : _buildContentPanel(sections, secondary),
            ),
            PublicFooter(
              showWideFooter: screenWidth >= 1100,
              name: name,
              websiteConfig: cfg,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroSection(bool isDesktop, String name, Color primary, Color secondary) {
    final cfg = widget.websiteConfig;
    final terms = cfg?.terms ?? const {};
    final imageWidth = isDesktop ? 220.0 : 140.0;
    final title = PublicBrandHelper.resolveText(
      cfg,
      (terms['title']?.toString().trim().isNotEmpty == true)
          ? terms['title'].toString().trim()
          : 'Terms & Conditions',
      name,
    );
    final subtitle = PublicBrandHelper.resolveText(
      cfg,
      (terms['subtitle']?.toString().trim().isNotEmpty == true)
          ? terms['subtitle'].toString().trim()
          : 'Please review these terms and conditions before accessing $name services.',
      name,
    );
    final updated = terms['last_updated']?.toString().trim() ?? '';

    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: EdgeInsets.symmetric(horizontal: isDesktop ? 64 : 20, vertical: 40),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: secondary.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.description_outlined, color: secondary, size: 24),
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  style: GoogleFonts.outfit(
                    fontSize: isDesktop ? 36 : 28,
                    fontWeight: FontWeight.bold,
                    color: const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  style: GoogleFonts.dmSans(fontSize: 14, color: const Color(0xFF64748B), height: 1.5),
                ),
                if (updated.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'Effective: $updated',
                      style: GoogleFonts.dmSans(fontSize: 11, fontWeight: FontWeight.w600, color: primary),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 24),
          PublicBrandHelper.buildIllustration(
            networkUrl: terms['illustration_url']?.toString(),
            assetPath: widget.illustrationUrl ?? 'assets/images/terms_illustration.png',
            width: imageWidth,
            fallbackHeight: imageWidth * 0.8,
            fallbackIcon: Icons.assignment_outlined,
            accentColor: secondary,
          ),
        ],
      ),
    );
  }

  Widget _buildLeftIndexPanel(List<Map<String, String>> sections, String name, Color primary, Color secondary) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'In this page',
            style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: const Color(0xFF0F172A)),
          ),
          const SizedBox(height: 16),
          ListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: sections.length,
            itemBuilder: (context, index) {
              final isActive = index == _activeSectionIndex;
              return Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: InkWell(
                  onTap: () => _scrollToSection(index),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: isActive ? secondary.withValues(alpha: 0.08) : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${index + 1}.  ${sections[index]['title']}',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                        color: isActive ? primary : const Color(0xFF475569),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: secondary.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: secondary.withValues(alpha: 0.1)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.shield_outlined, size: 16, color: secondary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'By using $name, you agree to these Terms and Conditions.',
                    style: GoogleFonts.dmSans(fontSize: 11, color: primary, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContentPanel(List<Map<String, String>> sections, Color secondary) {
    final intro = PublicBrandHelper.resolveText(
      widget.websiteConfig,
      widget.websiteConfig?.terms['intro']?.toString() ?? '',
      widget.systemName,
    );
    final email = widget.websiteConfig?.contact['email']?.toString().trim().isNotEmpty == true
        ? widget.websiteConfig!.contact['email'].toString().trim()
        : AppConfig.contactEmail;
    final phone = widget.websiteConfig?.contact['phone']?.toString().trim().isNotEmpty == true
        ? widget.websiteConfig!.contact['phone'].toString().trim()
        : AppConfig.contactPhone;
    final address = widget.websiteConfig?.contact['address']?.toString().trim().isNotEmpty == true
        ? widget.websiteConfig!.contact['address'].toString().trim()
        : AppConfig.contactAddress;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (intro.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 24),
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Text(
              intro,
              style: GoogleFonts.dmSans(fontSize: 13.5, color: const Color(0xFF334155), height: 1.6),
            ),
          ),
        ...List.generate(sections.length, (index) {
          final sec = sections[index];
          final icon = _sectionIcons[index % _sectionIcons.length];
          final isLast = index == sections.length - 1;
          return Container(
            key: _sectionKeys[index],
            margin: const EdgeInsets.only(bottom: 24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: secondary.withValues(alpha: 0.08),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, color: secondary, size: 20),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        '${index + 1}. ${sec['title']}',
                        style: GoogleFonts.outfit(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  sec['content'] ?? '',
                  style: GoogleFonts.dmSans(fontSize: 13, color: const Color(0xFF475569), height: 1.6),
                ),
                if (isLast && (email.isNotEmpty || phone.isNotEmpty || address.isNotEmpty)) ...[
                  const SizedBox(height: 20),
                  if (email.isNotEmpty) _buildContactInfoRow(Icons.email_outlined, email, secondary),
                  if (phone.isNotEmpty) _buildContactInfoRow(Icons.phone_outlined, phone, secondary),
                  if (address.isNotEmpty) _buildContactInfoRow(Icons.location_on_outlined, address, secondary),
                ],
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildContactInfoRow(IconData icon, String label, Color secondary) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Icon(icon, color: secondary, size: 16),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.dmSans(fontSize: 13, color: const Color(0xFF475569), fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}
