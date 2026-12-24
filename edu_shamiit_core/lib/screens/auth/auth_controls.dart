import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/providers/user_appearance_provider.dart';
import 'package:edu_shamiit_core/services/tenant_domain_service.dart';

class AuthLanguageOption {
  final String code;
  final String label;
  const AuthLanguageOption(this.code, this.label);
}

const kAuthLanguages = <AuthLanguageOption>[
  AuthLanguageOption('en', 'English'),
  AuthLanguageOption('hi', 'हिन्दी (Hindi)'),
  AuthLanguageOption('es', 'Español'),
  AuthLanguageOption('fr', 'Français'),
  AuthLanguageOption('ar', 'العربية'),
];

class AuthLanguageNotifier extends StateNotifier<String> {
  static const _prefsKey = 'auth_ui_locale';

  AuthLanguageNotifier() : super('English') {
    _restore();
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefsKey);
      if (saved != null && saved.trim().isNotEmpty) {
        state = saved.trim();
      }
    } catch (_) {}
  }

  Future<void> setLanguage(String label) async {
    state = label;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, label);
    } catch (_) {}
  }
}

final authLanguageProvider =
    StateNotifierProvider<AuthLanguageNotifier, String>(
  (ref) => AuthLanguageNotifier(),
);

/// Interactive language dropdown used across Login, Forgot Password, OTP,
/// Reset Password, and Contact Us screens.
class AuthLanguageDropdownButton extends ConsumerWidget {
  final bool isMobile;

  const AuthLanguageDropdownButton({
    super.key,
    this.isMobile = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeLang = ref.watch(authLanguageProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final useLightFg = isMobile || isDark;

    return PopupMenuButton<String>(
      tooltip: 'Select Language',
      offset: const Offset(0, 36),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onSelected: (lang) async {
        await ref.read(authLanguageProvider.notifier).setLanguage(lang);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Language preference set to $lang'),
              duration: const Duration(seconds: 2),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      },
      itemBuilder: (_) => kAuthLanguages
          .map(
            (opt) => PopupMenuItem<String>(
              value: opt.label,
              child: Row(
                children: [
                  Icon(
                    activeLang == opt.label
                        ? Icons.check_rounded
                        : Icons.language_outlined,
                    size: 16,
                    color: activeLang == opt.label
                        ? Theme.of(context).colorScheme.primary
                        : Colors.grey,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    opt.label,
                    style: GoogleFonts.dmSans(
                      fontSize: 13,
                      fontWeight: activeLang == opt.label
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: useLightFg
              ? Colors.white.withValues(alpha: isDark && !isMobile ? 0.08 : 0.12)
              : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: useLightFg
                ? Colors.white.withValues(alpha: 0.2)
                : const Color(0xFFE2E8F0),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.language_outlined,
              size: 14,
              color: useLightFg ? Colors.white70 : Colors.black54,
            ),
            const SizedBox(width: 6),
            Text(
              activeLang.split(' ').first,
              style: GoogleFonts.dmSans(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: useLightFg ? Colors.white70 : Colors.black54,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.keyboard_arrow_down,
              size: 14,
              color: useLightFg ? Colors.white70 : Colors.black54,
            ),
          ],
        ),
      ),
    );
  }
}

/// Interactive Light/Dark theme toggle button for auth screens.
class AuthThemeToggleButton extends ConsumerWidget {
  final bool isMobile;

  const AuthThemeToggleButton({
    super.key,
    this.isMobile = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance = ref.watch(userAppearanceProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        normalizeVisualMode(appearance.themeMode) == 'Dark';
    final useLightFg = isMobile || isDark;

    return Tooltip(
      message: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () {
            final next = isDark ? 'Light' : 'Dark';
            ref.read(userAppearanceProvider.notifier).setThemeMode(next);
          },
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: useLightFg
                  ? Colors.white.withValues(alpha: isDark && !isMobile ? 0.08 : 0.12)
                  : Colors.white,
              shape: BoxShape.circle,
              border: Border.all(
                color: useLightFg
                    ? Colors.white.withValues(alpha: 0.2)
                    : const Color(0xFFE2E8F0),
              ),
            ),
            child: Icon(
              isDark ? Icons.dark_mode_outlined : Icons.wb_sunny_outlined,
              size: 14,
              color: useLightFg ? Colors.white70 : Colors.black54,
            ),
          ),
        ),
      ),
    );
  }
}

/// Clickable "Contact your administrator" link that opens an interactive
/// support modal with copyable contact details and optional `/contact` route.
class ContactAdministratorLink extends StatelessWidget {
  final bool isMobile;
  final String? contactRoute;
  final String prefixText;
  final String linkText;

  const ContactAdministratorLink({
    super.key,
    this.isMobile = false,
    this.contactRoute = '/contact',
    this.prefixText = 'Still having trouble? ',
    this.linkText = 'Contact your administrator',
  });

  static Future<void> showAdminContactDialog(
    BuildContext context, {
    String? contactRoute,
  }) async {
    final tenant = TenantDomainService.instance;
    final orgName = (tenant.instituteName?.trim().isNotEmpty ?? false)
        ? tenant.instituteName!.trim()
        : ((tenant.companyName?.trim().isNotEmpty ?? false)
            ? tenant.companyName!.trim()
            : 'SHAMIIT Support');
    final cfgEmail = (tenant.systemConfig?['support_email'] ??
            tenant.systemConfig?['contact_email'] ??
            tenant.branding['support_email'] ??
            '')
        .toString()
        .trim();
    final supportEmail =
        cfgEmail.isNotEmpty ? cfgEmail : 'support@shamiit.com';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.support_agent_rounded,
                color: primary,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Contact Administrator',
                style: GoogleFonts.outfit(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'If you cannot sign in or did not receive your reset OTP, reach out to your $orgName administrator:',
                style: GoogleFonts.dmSans(
                  fontSize: 13.5,
                  height: 1.45,
                  color: isDark ? Colors.white70 : const Color(0xFF475569),
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.12)
                        : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.email_outlined,
                      size: 18,
                      color: Color(0xFF6366F1),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SelectableText(
                        supportEmail,
                        style: GoogleFonts.dmSans(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy email',
                      icon: const Icon(Icons.copy_rounded, size: 17),
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: supportEmail),
                        );
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(
                              content: Text('Copied $supportEmail'),
                              duration: const Duration(seconds: 2),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '• Check your Spam/Junk folder for OTP emails.\n'
                '• Ensure you are signing in on your assigned organization portal.\n'
                '• If 2FA is active, use the current 6-digit code from your authenticator app.',
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  height: 1.5,
                  color: isDark ? Colors.white60 : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
          if (contactRoute != null && contactRoute.isNotEmpty)
            ElevatedButton.icon(
              onPressed: () {
                Navigator.of(ctx).pop();
                try {
                  context.go(contactRoute);
                } catch (_) {}
              },
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('Open Support Form'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final useLightFg = isMobile || isDark;

    return Center(
      child: Text.rich(
        TextSpan(
          style: GoogleFonts.dmSans(
            fontSize: 12,
            color: useLightFg ? Colors.white70 : const Color(0xFF64748B),
          ),
          children: [
            TextSpan(text: prefixText),
            TextSpan(
              text: linkText,
              style: TextStyle(
                color: useLightFg
                    ? const Color(0xFF818CF8)
                    : const Color(0xFF4F46E5),
                fontWeight: FontWeight.bold,
                decoration: TextDecoration.underline,
                decorationColor: (useLightFg
                        ? const Color(0xFF818CF8)
                        : const Color(0xFF4F46E5))
                    .withValues(alpha: 0.45),
              ),
              recognizer: TapGestureRecognizer()
                ..onTap = () => showAdminContactDialog(
                      context,
                      contactRoute: contactRoute,
                    ),
            ),
          ],
        ),
        textAlign: TextAlign.center,
      ),
    );
  }
}
