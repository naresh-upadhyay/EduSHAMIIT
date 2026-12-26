import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

class PublicFooter extends StatelessWidget {
  final bool showWideFooter;
  final String name;
  final PublicWebsiteConfig? websiteConfig;
  final Function(String section)? onScrollToSection;

  const PublicFooter({
    super.key,
    required this.showWideFooter,
    required this.name,
    this.websiteConfig,
    this.onScrollToSection,
  });

  List<FooterLink> _resolveLinks(String key, List<FooterLink> fallback) {
    final raw = websiteConfig?.footer[key];
    if (raw is List && raw.isNotEmpty) {
      return raw
          .whereType<Map>()
          .map((e) => FooterLink.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    return fallback;
  }

  List<FooterSocialLink> _resolveSocial() {
    final raw = websiteConfig?.footer['social_links'];
    if (raw is List && raw.isNotEmpty) {
      return raw
          .whereType<Map>()
          .map((e) => FooterSocialLink.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    return AppConfig.footerSocialLinks;
  }

  Future<void> _launchURL(String urlString) async {
    try {
      final Uri url = Uri.parse(urlString);
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  IconData _getSocialIconData(String platform) {
    switch (platform.toLowerCase().trim()) {
      case 'facebook':
        return Icons.facebook;
      case 'instagram':
        return Icons.camera_alt;
      case 'twitter':
      case 'x':
        return Icons.close;
      case 'email':
      case 'mail':
        return Icons.alternate_email;
      case 'youtube':
      case 'play':
        return Icons.play_circle_filled;
      case 'linkedin':
        return Icons.business;
      default:
        return Icons.link;
    }
  }

  @override
  Widget build(BuildContext context) {
    final accentColor = PublicBrandHelper.primaryColor(websiteConfig);
    final effName = PublicBrandHelper.brandName(websiteConfig, name);
    final logoUrl = PublicBrandHelper.brandLogo(websiteConfig, null);
    final footerDesc = (websiteConfig?.footer['description']?.toString().trim().isNotEmpty == true)
        ? PublicBrandHelper.resolveText(websiteConfig, websiteConfig!.footer['description'].toString().trim(), effName)
        : PublicBrandHelper.resolveText(websiteConfig, AppConfig.footerDesc, effName);
    final footerCopyrightRaw = (websiteConfig?.footer['copyright']?.toString().trim().isNotEmpty == true)
        ? websiteConfig!.footer['copyright'].toString().trim()
        : AppConfig.footerCopyright;
    final footerCopyright = PublicBrandHelper.resolveText(websiteConfig, footerCopyrightRaw, effName);

    final quickLinks = _resolveLinks('quick_links', AppConfig.footerQuickLinks);
    final modulesLinks = _resolveLinks('modules', AppConfig.footerModules);
    final supportLinks = _resolveLinks('support', AppConfig.footerSupport);
    final socialLinks = _resolveSocial();

    final contactAddr = websiteConfig?.contact['address']?.toString().trim().isNotEmpty == true
        ? websiteConfig!.contact['address'].toString().trim()
        : AppConfig.contactAddress;
    final contactMail = websiteConfig?.contact['email']?.toString().trim().isNotEmpty == true
        ? websiteConfig!.contact['email'].toString().trim()
        : AppConfig.contactEmail;
    final contactPh = websiteConfig?.contact['phone']?.toString().trim().isNotEmpty == true
        ? websiteConfig!.contact['phone'].toString().trim()
        : AppConfig.contactPhone;
    final supportHrs = websiteConfig?.contact['support_hours']?.toString().trim().isNotEmpty == true
        ? websiteConfig!.contact['support_hours'].toString().trim()
        : AppConfig.supportHours;

    return Container(
      color: const Color(0xFF0F1026),
      padding: EdgeInsets.symmetric(
        horizontal: showWideFooter ? 64 : 24,
        vertical: 60,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Logo & Column 1
              Expanded(
                flex: showWideFooter ? 3 : 1,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (logoUrl != null && logoUrl.isNotEmpty)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.network(
                              AppConfig.resolveUrl(logoUrl),
                              width: 24,
                              height: 24,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) =>
                                  const Icon(Icons.school, color: Colors.white, size: 24),
                            ),
                          )
                        else
                          const Icon(Icons.school, color: Colors.white, size: 24),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            effName,
                            style: GoogleFonts.outfit(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      footerDesc,
                      style: GoogleFonts.dmSans(
                        fontSize: 11,
                        color: Colors.white60,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 24),
                    Row(
                      children: socialLinks.map((social) {
                        return InkWell(
                          onTap: () => _launchURL(social.url),
                          child: _buildSocialIcon(_getSocialIconData(social.platform)),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              if (showWideFooter) ...[
                const SizedBox(width: 48),
                Expanded(
                  flex: 2,
                  child: _buildFooterColumn(context, 'Quick Links', quickLinks),
                ),
                const SizedBox(width: 32),
                Expanded(
                  flex: 2,
                  child: _buildFooterColumn(context, 'Modules', modulesLinks),
                ),
                const SizedBox(width: 32),
                Expanded(
                  flex: 2,
                  child: _buildFooterColumn(context, 'Support', supportLinks),
                ),
                const SizedBox(width: 32),
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Contact Us',
                        style: GoogleFonts.outfit(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (contactAddr.isNotEmpty)
                        _buildFooterContactItem(Icons.location_on_outlined, contactAddr, accentColor),
                      if (contactMail.isNotEmpty)
                        _buildFooterContactItem(Icons.email_outlined, contactMail, accentColor),
                      if (contactPh.isNotEmpty)
                        _buildFooterContactItem(Icons.phone_outlined, contactPh, accentColor),
                      _buildFooterContactItem(Icons.access_time_outlined, supportHrs, accentColor),
                    ],
                  ),
                ),
              ],
            ],
          ),
          if (!showWideFooter) ...[
            const SizedBox(height: 32),
            const Divider(color: Colors.white10),
            const SizedBox(height: 24),
            Wrap(
              spacing: 48,
              runSpacing: 32,
              children: [
                SizedBox(
                  width: 180,
                  child: _buildFooterColumn(context, 'Quick Links', quickLinks),
                ),
                SizedBox(
                  width: 220,
                  child: _buildFooterColumn(context, 'Modules', modulesLinks),
                ),
                SizedBox(
                  width: 180,
                  child: _buildFooterColumn(context, 'Support', supportLinks),
                ),
                SizedBox(
                  width: 260,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Contact Us',
                        style: GoogleFonts.outfit(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (contactAddr.isNotEmpty)
                        _buildFooterContactItem(Icons.location_on_outlined, contactAddr, accentColor),
                      if (contactMail.isNotEmpty)
                        _buildFooterContactItem(Icons.email_outlined, contactMail, accentColor),
                      if (contactPh.isNotEmpty)
                        _buildFooterContactItem(Icons.phone_outlined, contactPh, accentColor),
                      _buildFooterContactItem(Icons.access_time_outlined, supportHrs, accentColor),
                    ],
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 48),
          const Divider(color: Colors.white10),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  footerCopyright,
                  style: GoogleFonts.dmSans(
                    fontSize: 10,
                    color: Colors.white38,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.arrow_upward, color: Colors.white54, size: 16),
                onPressed: () {
                  if (onScrollToSection != null) {
                    onScrollToSection!('Home');
                  } else {
                    context.go('/');
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSocialIcon(IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: Colors.white, size: 14),
      ),
    );
  }

  Widget _buildFooterColumn(BuildContext context, String title, List<FooterLink> items) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: GoogleFonts.outfit(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 16),
        ...items.map((item) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                onTap: () {
                  final url = item.url.trim();
                  if (url.startsWith('http://') || url.startsWith('https://') || url.startsWith('mailto:')) {
                    _launchURL(url);
                  } else {
                    if (url == '/' && onScrollToSection != null) {
                      onScrollToSection!('Home');
                    } else if (url == '/#features' && onScrollToSection != null) {
                      onScrollToSection!('Features');
                    } else if (url == '/#modules' && onScrollToSection != null) {
                      onScrollToSection!('Modules');
                    } else if (url == '/#pricing' && onScrollToSection != null) {
                      onScrollToSection!('Pricing');
                    } else if (url == '/#about' && onScrollToSection != null) {
                      onScrollToSection!('About Us');
                    } else if ((url == '/careers' || url == '/#careers') && onScrollToSection != null) {
                      onScrollToSection!('Careers');
                    } else {
                      context.go(url);
                    }
                  }
                },
                child: Text(
                  item.label,
                  style: GoogleFonts.dmSans(
                    fontSize: 11,
                    color: Colors.white60,
                  ),
                ),
              ),
            )),
      ],
    );
  }

  Widget _buildFooterContactItem(IconData icon, String text, Color accentColor) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Icon(icon, color: accentColor, size: 14),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: GoogleFonts.dmSans(
                fontSize: 11,
                color: Colors.white60,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
