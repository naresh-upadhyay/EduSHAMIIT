import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../services/api_service.dart';
import '../services/tenant_domain_service.dart';
import 'institute_section_renderer.dart';
import 'institute_website_models.dart';
import 'institute_website_provider.dart';
import 'institute_website_shell.dart';

/// News, Events & Announcements Hub (`/news-events`)
class InstituteNewsEventsScreen extends ConsumerStatefulWidget {
  const InstituteNewsEventsScreen({super.key});

  @override
  ConsumerState<InstituteNewsEventsScreen> createState() => _InstituteNewsEventsScreenState();
}

class _InstituteNewsEventsScreenState extends ConsumerState<InstituteNewsEventsScreen> {
  String _tab = 'All';

  @override
  Widget build(BuildContext context) {
    final news = ref.watch(instituteContentProvider('news')).valueOrNull ?? const [];
    final announcements = ref.watch(instituteContentProvider('announcement')).valueOrNull ?? const [];
    final achievements = ref.watch(instituteContentProvider('achievement')).valueOrNull ?? const [];
    final events = ref.watch(instituteEventsProvider).valueOrNull ?? const [];
    final galleries = ref.watch(instituteGalleriesProvider).valueOrNull ?? const [];

    return InstituteSubpageFrame(
      slug: 'news-events',
      fallbackTitle: 'News & Events',
      fallbackSubtitle: 'Stay updated with the latest happenings, achievements, announcements and upcoming events.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('News & Events'),
      ],
      showLeftSidebar: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in const [
                ('All', 'All Updates', Icons.grid_view_rounded),
                ('News', 'News', Icons.newspaper_rounded),
                ('Events', 'Events', Icons.event_rounded),
                ('Announcements', 'Announcements', Icons.campaign_rounded),
                ('Achievements', 'Achievements', Icons.emoji_events_rounded),
              ])
                InkWell(
                  onTap: () => setState(() => _tab = t.$1),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: _tab == t.$1 ? WebsiteColors.primaryBlue : Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _tab == t.$1 ? WebsiteColors.primaryBlue : WebsiteColors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(t.$3, size: 16, color: _tab == t.$1 ? Colors.white : WebsiteColors.primaryBlue),
                        const SizedBox(width: 7),
                        Text(t.$2, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _tab == t.$1 ? Colors.white : WebsiteColors.navyDark)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (_tab == 'All' || _tab == 'Events') ...[
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.event_available_rounded, color: WebsiteColors.primaryBlue, size: 19),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('Upcoming Events', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                      TextButton(onPressed: () => context.go('/campus-life/events'), child: const Text('View All Events →')),
                    ],
                  ),
                  const SizedBox(height: 12),
                  WebsiteResponsiveGrid(
                    itemCount: events.take(3).length,
                    desktopCols: 3,
                    tabletCols: 2,
                    mobileCols: 1,
                    desktopBreakpoint: 700,
                    tabletBreakpoint: 460,
                    spacing: 10,
                    runSpacing: 10,
                    itemBuilder: (_, idx) {
                      final ev = events[idx];
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
                        child: Row(
                          children: [
                            Container(
                              width: 58,
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(9)),
                              child: Text((ev['event_date'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: WebsiteColors.primaryBlue)),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text((ev['title'] ?? '').toString(), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                                  Text((ev['description'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (_tab == 'All' || _tab == 'News') ...[
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.newspaper_rounded, color: WebsiteColors.primaryBlue, size: 19),
                      SizedBox(width: 8),
                      Expanded(child: Text('Latest News', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  WebsiteResponsiveGrid(
                    itemCount: news.length,
                    desktopCols: 3,
                    tabletCols: 2,
                    mobileCols: 1,
                    desktopBreakpoint: 660,
                    tabletBreakpoint: 420,
                    spacing: 12,
                    runSpacing: 12,
                    itemBuilder: (_, idx) {
                      final n = news[idx];
                      return Container(
                        decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Stack(
                              children: [
                                WebsiteMediaImage(url: (n['image_url'] ?? '').toString(), height: 128, width: double.infinity),
                                if (n['is_featured'] == true)
                                  Positioned(
                                    top: 8,
                                    right: 8,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(color: const Color(0xFFDC2626), borderRadius: BorderRadius.circular(5)),
                                      child: const Text('NEW', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
                                    ),
                                  ),
                              ],
                            ),
                            Padding(
                              padding: const EdgeInsets.all(11),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  WebsiteFormattedText(
                                    text: (n['title'] ?? '').toString(),
                                    baseStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
                                  ),
                                  const SizedBox(height: 5),
                                  WebsiteFormattedText(
                                    text: (n['summary'] ?? n['body_md'] ?? '').toString(),
                                    maxLines: 3,
                                    baseStyle: const TextStyle(fontSize: 11.8, color: WebsiteColors.textMuted),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (_tab == 'All' || _tab == 'Announcements') ...[
            for (final a in announcements)
              InkWell(
                onTap: () => context.go('/news-events/announcements/${a['slug'] ?? a['id']}'),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
                  child: Row(
                    children: [
                      const Icon(Icons.campaign_rounded, color: WebsiteColors.primaryBlue),
                      const SizedBox(width: 12),
                      Expanded(
                        child: WebsiteFormattedText(
                          text: '${a['title'] ?? ''} — ${a['summary'] ?? ''}',
                          baseStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, color: WebsiteColors.textDark),
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded, color: WebsiteColors.primaryBlue),
                    ],
                  ),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => context.go('/news-events/announcements'),
                child: const Text('View All Announcements →'),
              ),
            ),
          ],
          if (_tab == 'All' || _tab == 'Achievements') ...[
            for (final ch in achievements.take(5))
              InkWell(
                onTap: () => context.go('/news-events/achievements/${ch['slug'] ?? ch['id']}'),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
                  child: Row(
                    children: [
                      const Icon(Icons.emoji_events_rounded, color: WebsiteColors.amber),
                      const SizedBox(width: 12),
                      Expanded(
                        child: WebsiteFormattedText(
                          text: '${ch['title'] ?? ''} — ${ch['summary'] ?? ''}',
                          baseStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, color: WebsiteColors.textDark),
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded, color: WebsiteColors.primaryBlue),
                    ],
                  ),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => context.go('/news-events/achievements'),
                child: const Text('View All Achievements →'),
              ),
            ),
          ],
          if (galleries.isNotEmpty && _tab == 'All') ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.photo_library_rounded, color: WebsiteColors.primaryBlue, size: 19),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('Event Gallery', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                      TextButton(onPressed: () => context.go('/campus-life/gallery'), child: const Text('View All Photos →')),
                    ],
                  ),
                  const SizedBox(height: 10),
                  WebsiteResponsiveGrid(
                    itemCount: galleries.take(5).length,
                    desktopCols: 5,
                    tabletCols: 3,
                    mobileCols: 2,
                    desktopBreakpoint: 600,
                    tabletBreakpoint: 380,
                    spacing: 8,
                    runSpacing: 8,
                    itemBuilder: (_, idx) => SizedBox(
                      height: 102,
                      child: WebsiteMediaImage(url: (galleries[idx]['cover_image_url'] ?? '').toString(), borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Public Contact Us Page (`/contact`)
class InstituteContactScreen extends ConsumerStatefulWidget {
  const InstituteContactScreen({super.key});

  @override
  ConsumerState<InstituteContactScreen> createState() => _InstituteContactScreenState();
}

class _InstituteContactScreenState extends ConsumerState<InstituteContactScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _subject = TextEditingController();
  final _msg = TextEditingController();
  bool _consent = true;
  bool _sending = false;
  String? _status;

  @override
  void dispose() {
    for (final c in [_name, _email, _phone, _subject, _msg]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_name.text.trim().isEmpty || _email.text.trim().isEmpty || _msg.text.trim().isEmpty) {
      setState(() => _status = 'Please fill in Full Name, Email Address and Message.');
      return;
    }
    if (!_consent) {
      setState(() => _status = 'Please accept the Privacy Policy consent checkbox.');
      return;
    }
    setState(() {
      _sending = true;
      _status = null;
    });
    try {
      final host = TenantDomainService.instance.activeHost;
      await ApiService().post(
        '/v1/public/forms/contact-enquiry${host.isNotEmpty ? '?host=$host' : ''}/submit',
        {'name': _name.text.trim(), 'email': _email.text.trim(), 'phone': _phone.text.trim(), 'subject': _subject.text.trim(), 'message': _msg.text.trim()},
      );
      if (mounted) {
        for (final c in [_name, _email, _phone, _subject, _msg]) {
          c.clear();
        }
        setState(() => _status = 'Thank you! Your message has been routed to our office.');
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Unable to send message right now. Please check your connection and try again.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final contact = ref.watch(instituteContactProvider).valueOrNull ?? const {};

    return InstituteSubpageFrame(
      slug: 'contact',
      fallbackTitle: 'Contact Us',
      fallbackSubtitle: 'We are here to help. Reach out to us for admissions, academic information or campus visits.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Contact Us'),
      ],
      showLeftSidebar: false,
      showRightRail: false,
      fullWidthBottom: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.support_agent_rounded, color: WebsiteColors.primaryBlue, size: 20),
                SizedBox(width: 8),
                Expanded(child: Text('How Can We Help?', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
              ],
            ),
            const SizedBox(height: 12),
            WebsiteResponsiveGrid(
              itemCount: 5,
              desktopCols: 5,
              tabletCols: 3,
              mobileCols: 1,
              desktopBreakpoint: 820,
              tabletBreakpoint: 480,
              spacing: 10,
              runSpacing: 10,
              itemBuilder: (_, idx) {
                const topics = [
                  ('Admissions', 'Process, eligibility & online apply', '/admissions', Color(0xFFEFF6FF), Color(0xFF1D63DC), Icons.school_rounded),
                  ('Academics', 'Programmes & curriculum', '/academics', Color(0xFFECFDF5), Color(0xFF16A34A), Icons.menu_book_rounded),
                  ('Transport', 'Routes, stops & safety', '/facilities/transport', Color(0xFFF3E8FF), Color(0xFF7C3AED), Icons.directions_bus_rounded),
                  ('Cafeteria', 'Balanced meal plans & hygiene', '/facilities/cafeteria', Color(0xFFFFFBEB), Color(0xFFD97706), Icons.restaurant_rounded),
                  ('Facilities', 'Classrooms, labs & campus', '/facilities', Color(0xFFFCE7F3), Color(0xFFDB2777), Icons.apartment_rounded),
                ];
                final t = topics[idx];
                return InkWell(
                  onTap: () => context.go(t.$3),
                  borderRadius: BorderRadius.circular(11),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: t.$4, borderRadius: BorderRadius.circular(11), border: Border.all(color: t.$5.withValues(alpha: 0.2))),
                    child: Row(
                      children: [
                        Icon(t.$6, color: t.$5, size: 22),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(t.$1, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                              Text(t.$2, style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
                            ],
                          ),
                        ),
                        Icon(Icons.arrow_forward_rounded, size: 15, color: t.$5),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
      child: Builder(
        builder: (context) {
          final w = MediaQuery.sizeOf(context).width;
          final colLeft = Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Get in Touch', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                const SizedBox(height: 12),
                _contactRow(Icons.phone_rounded, 'Phone', (contact['phone'] ?? '').toString(), bold: true),
                const SizedBox(height: 10),
                _contactRow(Icons.mail_rounded, 'Email', (contact['email'] ?? '').toString(), bold: true),
                const SizedBox(height: 10),
                _contactRow(Icons.location_on_rounded, 'Address', (contact['address'] ?? '').toString()),
                const Divider(height: 22, color: WebsiteColors.border),
                const Row(
                  children: [
                    Icon(Icons.share_rounded, size: 16, color: WebsiteColors.primaryBlue),
                    SizedBox(width: 6),
                    Expanded(child: Text('Connect With Us', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                  ],
                ),
                const SizedBox(height: 4),
                const Text('Follow us for the latest updates and highlights.', style: TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final s in const [
                      (Icons.play_arrow_rounded, Color(0xFFDC2626), 'YouTube', ''),
                      (Icons.public_rounded, Color(0xFF1D63DC), 'Facebook', 'f'),
                      (Icons.camera_alt_rounded, Color(0xFFE11D48), 'Instagram', ''),
                      (Icons.public_rounded, Color(0xFF0A66C2), 'LinkedIn', 'in'),
                      (Icons.close_rounded, Color(0xFF0F172A), 'X', '𝕏'),
                    ])
                      Tooltip(
                        message: s.$3,
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(color: s.$2, borderRadius: BorderRadius.circular(8)),
                          alignment: Alignment.center,
                          child: s.$4.isNotEmpty
                              ? Text(s.$4, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900))
                              : Icon(s.$1, size: 16, color: Colors.white),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );

          final colCenter = Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.chat_bubble_outline_rounded, color: WebsiteColors.primaryBlue, size: 19),
                    SizedBox(width: 8),
                    Expanded(child: Text('Send Us a Message', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                  ],
                ),
                const SizedBox(height: 4),
                const Text('Fill in the form below and our team will get back to you soon.', style: TextStyle(fontSize: 12.2, color: WebsiteColors.textMuted)),
                const SizedBox(height: 14),
                WebsiteFormPair(
                  left: WebsiteLabeledField(
                    label: 'Full Name',
                    required: true,
                    child: TextField(controller: _name, decoration: const InputDecoration(hintText: 'Enter your name')),
                  ),
                  right: WebsiteLabeledField(
                    label: 'Email Address',
                    required: true,
                    child: TextField(controller: _email, decoration: const InputDecoration(hintText: 'Enter your email')),
                  ),
                ),
                const SizedBox(height: 12),
                WebsiteFormPair(
                  left: WebsiteLabeledField(
                    label: 'Phone Number',
                    required: true,
                    child: TextField(controller: _phone, decoration: const InputDecoration(hintText: 'Enter phone number')),
                  ),
                  right: WebsiteLabeledField(
                    label: 'Subject',
                    required: true,
                    child: TextField(controller: _subject, decoration: const InputDecoration(hintText: 'Admissions, Academics, Transport...')),
                  ),
                ),
                const SizedBox(height: 12),
                WebsiteLabeledField(
                  label: 'Your Message',
                  required: true,
                  child: TextField(controller: _msg, maxLines: 4, maxLength: 500, decoration: const InputDecoration(hintText: 'Type your message here...')),
                ),
                InkWell(
                  onTap: () => setState(() => _consent = !_consent),
                  child: Row(
                    children: [
                      Checkbox(value: _consent, onChanged: (v) => setState(() => _consent = v ?? true)),
                      const Expanded(
                        child: Text('I agree to the Privacy Policy and consent to be contacted regarding my query.', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ),
                if (_status != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_status!, style: const TextStyle(color: WebsiteColors.emerald, fontWeight: FontWeight.w700))),
                Align(
                  alignment: Alignment.centerRight,
                  child: ElevatedButton.icon(
                    onPressed: _sending ? null : _submit,
                    icon: const Icon(Icons.send_rounded, size: 16),
                    label: Text(_sending ? 'Sending...' : 'Send Message'),
                    style: ElevatedButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14)),
                  ),
                ),
              ],
            ),
          );

          final colRight = Column(
            children: [
              _InteractiveCampusMapCard(
                title: 'Find Us on Map',
                instituteName: (contact['institute_name'] ?? 'Campus Location').toString(),
                address: (contact['address'] ?? '').toString(),
                landmark: (contact['landmark'] ?? 'Near Metro Station (Approx. 1 km)').toString(),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.schedule_rounded, size: 17, color: WebsiteColors.primaryBlue),
                        SizedBox(width: 7),
                        Text('Working Hours', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                      ],
                    ),
                    SizedBox(height: 10),
                    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Expanded(child: Text('Monday – Friday', style: TextStyle(fontSize: 12.5))), SizedBox(width: 6), Text('08:00 AM – 04:30 PM', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))]),
                    SizedBox(height: 6),
                    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Expanded(child: Text('Saturday', style: TextStyle(fontSize: 12.5))), SizedBox(width: 6), Text('09:00 AM – 01:00 PM', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))]),
                    SizedBox(height: 6),
                    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Expanded(child: Text('Sunday & Holidays', style: TextStyle(fontSize: 12.5))), SizedBox(width: 6), Text('Closed', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: Color(0xFFDC2626)))]),
                  ],
                ),
              ),
            ],
          );

          if (w >= 980) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: colLeft),
                const SizedBox(width: 16),
                Expanded(flex: 5, child: colCenter),
                const SizedBox(width: 16),
                Expanded(flex: 4, child: colRight),
              ],
            );
          }
          return Column(children: [colLeft, const SizedBox(height: 14), colCenter, const SizedBox(height: 14), colRight]);
        },
      ),
    );
  }

  Widget _contactRow(IconData icon, String label, String val, {bool bold = false}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(backgroundColor: WebsiteColors.softBlueBg, child: Icon(icon, color: WebsiteColors.primaryBlue, size: 18)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
              Text(val, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w600, color: WebsiteColors.navyDark)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Interactive stylized street map card matching `Greenwood School Contact Page.png`
class _InteractiveCampusMapCard extends StatefulWidget {
  final String title;
  final String instituteName;
  final String address;
  final String landmark;

  const _InteractiveCampusMapCard({
    required this.title,
    required this.instituteName,
    required this.address,
    required this.landmark,
  });

  @override
  State<_InteractiveCampusMapCard> createState() => _InteractiveCampusMapCardState();
}

class _InteractiveCampusMapCardState extends State<_InteractiveCampusMapCard> {
  double _zoom = 1.0;

  @override
  Widget build(BuildContext context) {
    final mapQuery = Uri.encodeComponent('${widget.instituteName} ${widget.address}');
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.location_pin, size: 18, color: WebsiteColors.primaryBlue),
              const SizedBox(width: 6),
              Expanded(child: Text(widget.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 158,
            width: double.infinity,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: DecoratedBox(
                decoration: BoxDecoration(border: Border.all(color: WebsiteColors.border)),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Transform.scale(
                      scale: _zoom,
                      child: CustomPaint(painter: _VectorStreetMapPainter()),
                    ),
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.location_on_rounded, size: 32, color: Color(0xFFDC2626)),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.95),
                              borderRadius: BorderRadius.circular(9),
                              boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 6)],
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(widget.instituteName, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                if (widget.address.isNotEmpty)
                                  Text(widget.address, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.5, color: WebsiteColors.textMuted)),
                              ],
                            ),
                            ),
                          ),
                        ],
                      ),
                      ),
                    ),
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: Column(
                        children: [
                          _zoomBtn(Icons.add_rounded, () => setState(() => _zoom = (_zoom + 0.15).clamp(0.85, 1.45))),
                          const SizedBox(height: 4),
                          _zoomBtn(Icons.remove_rounded, () => setState(() => _zoom = (_zoom - 0.15).clamp(0.85, 1.45))),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => openWebsiteDocumentUrl(context, 'https://maps.google.com/?q=$mapQuery'),
                icon: const Icon(Icons.directions_rounded, size: 15),
                label: const Text('Get Directions', style: TextStyle(fontSize: 11.5)),
              ),
              OutlinedButton.icon(
                onPressed: () => openWebsiteDocumentUrl(context, 'https://maps.google.com/?q=$mapQuery'),
                icon: const Icon(Icons.open_in_new_rounded, size: 14),
                label: const Text('View on Google Maps', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _zoomBtn(IconData icon, VoidCallback onTap) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(6),
      elevation: 2,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(width: 26, height: 26, child: Icon(icon, size: 16, color: WebsiteColors.navyDark)),
      ),
    );
  }
}

class _VectorStreetMapPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), Paint()..color = const Color(0xFFF3F6F1));
    final parkPaint = Paint()..color = const Color(0xFFDDF3D5);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(size.width * 0.08, size.height * 0.14, size.width * 0.28, size.height * 0.28), const Radius.circular(8)), parkPaint);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(size.width * 0.62, size.height * 0.56, size.width * 0.26, size.height * 0.26), const Radius.circular(8)), parkPaint);

    final blockPaint = Paint()..color = const Color(0xFFE7ECE6);
    canvas.drawRect(Rect.fromLTWH(size.width * 0.42, size.height * 0.12, size.width * 0.20, size.height * 0.24), blockPaint);
    canvas.drawRect(Rect.fromLTWH(size.width * 0.14, size.height * 0.56, size.width * 0.32, size.height * 0.26), blockPaint);

    final roadPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 7
      ..style = PaintingStyle.stroke;
    final hiwayPaint = Paint()
      ..color = const Color(0xFFFDE68A)
      ..strokeWidth = 6
      ..style = PaintingStyle.stroke;

    canvas.drawLine(Offset(0, size.height * 0.48), Offset(size.width, size.height * 0.44), roadPaint);
    canvas.drawLine(Offset(size.width * 0.38, 0), Offset(size.width * 0.42, size.height), roadPaint);
    canvas.drawLine(Offset(0, size.height * 0.85), Offset(size.width, size.height * 0.18), hiwayPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Custom CMS Dynamic Page (`/page/:slug`)
class InstituteCustomCmsPageScreen extends ConsumerWidget {
  final String slug;
  const InstituteCustomCmsPageScreen({super.key, required this.slug});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bundle = ref.watch(instituteWebsiteProvider).valueOrNull ??
        InstituteWebsiteBundle(
          institute: const InstituteInfo(id: '', name: '', code: ''),
          theme: const InstituteThemeConfig(),
          navigation: InstituteWebsiteBundle.fallbackStructuralNav,
        );
    final pageMeta = ref.watch(institutePageDetailProvider(slug)).valueOrNull;

    return InstituteSubpageFrame(
      slug: slug,
      fallbackTitle: pageMeta?.title.isNotEmpty == true ? pageMeta!.title : slug.replaceAll('-', ' ').toUpperCase(),
      fallbackSubtitle: pageMeta?.subtitle,
      breadcrumbs: [
        const WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem(pageMeta?.title.isNotEmpty == true ? pageMeta!.title : slug),
      ],
      showLeftSidebar: false,
      child: pageMeta == null
          ? const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
          : InstituteSectionRenderer(bundle: bundle, sections: pageMeta.sections),
    );
  }
}
