import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';

/// Partner Portal Login screen — uses the exact Admin [SharedLoginScreen] UI
/// wired to [platformAuthProvider], white-label [TenantDomainService] metadata,
/// and DB-backed [PublicWebsiteConfig] login customization.
class PlatformLoginScreen extends ConsumerWidget {
  const PlatformLoginScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pAuth = ref.watch(platformAuthProvider);
    final sysCfg = ref.watch(systemConfigProvider);
    final wc = sysCfg?.publicWebsite;
    final td = TenantDomainService.instance;

    final hasCustomWebName = wc != null &&
        wc.hasCustomOverride &&
        wc.brandName.trim().isNotEmpty;
    final hasPartnerName = hasCustomWebName ||
        (td.isPartnerDomain && (td.companyName ?? '').trim().isNotEmpty);
    final partnerName = hasCustomWebName
        ? wc.brandName.trim()
        : (td.isPartnerDomain && (td.companyName ?? '').trim().isNotEmpty)
            ? td.companyName!.trim()
            : 'EduSHAMIIT Partners';
    final partnerCode = (td.partnerCode ?? '').trim();
    final partnerHost = td.activeHost.trim();
    final partnerQuota = td.maxInstitutesQuota;
    final customWebLogo = (wc?.logoUrl ?? '').trim();
    final partnerLogo = customWebLogo.isNotEmpty
        ? customWebLogo
        : (td.logoUrl ?? td.branding['logo_url']?.toString() ?? '').trim();

    final badgeLabel = hasPartnerName
        ? (partnerCode.isNotEmpty
            ? 'WHITE-LABEL PARTNER PORTAL • $partnerCode'
            : 'WHITE-LABEL PARTNER PORTAL')
        : 'EDUSHAMIIT PARTNERS CONTROL PLANE';

    final dbLoginTitle = (wc?.login['login_title'] ?? '').toString().trim();
    final dbLoginSub = (wc?.login['login_subtitle'] ?? '').toString().trim();
    final dbLoginDesc = (wc?.login['login_desc'] ?? '').toString().trim();
    final dbLoginMsg = (wc?.login['login_message'] ?? '').toString().trim();

    final heroTitle = dbLoginTitle.isNotEmpty
        ? dbLoginTitle
        : (hasPartnerName ? partnerName : 'Partner');
    final heroHighlight = dbLoginSub.isNotEmpty
        ? dbLoginSub
        : (hasPartnerName ? 'Partner Portal' : 'Console');
    final heroDesc = pAuth.mfaRequired
        ? 'Enter the 6-digit TOTP verification code from your authenticator app to unlock the $partnerName console.'
        : dbLoginDesc.isNotEmpty
            ? dbLoginDesc
            : hasPartnerName
                ? 'Dedicated white-label operations console for $partnerName'
                    '${partnerQuota != null ? ' — provisioned for up to $partnerQuota licensed institutes' : ''}. '
                    'Manage onboarded institutions, custom domains, billing plans & live support.'
                : 'Unified partner operations hub to onboard educational institutions, manage white-label domains, '
                    'configure licensing plans & deliver live tenant support.';

    final features = <(IconData, String)>[
      (
        Icons.apartment_rounded,
        partnerQuota != null
            ? 'Scale up to $partnerQuota licensed institutes'
            : 'Institute\nNetwork',
      ),
      (
        Icons.verified_user_outlined,
        (td.isPartnerDomain && partnerHost.isNotEmpty)
            ? 'Tenant\nIsolation'
            : 'RBAC &\nMFA Security',
      ),
      (Icons.hub_rounded, 'White-Label\nControl'),
      (Icons.support_agent_rounded, 'Live Partner\nSupport'),
    ];

    Widget? footerNotice;
    if (td.isPartnerDomain) {
      footerNotice = Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF10B981).withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: const Color(0xFF10B981).withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.verified_rounded,
              size: 16,
              color: Color(0xFF059669),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                partnerHost.isNotEmpty
                    ? 'Isolated Partner Portal • $partnerHost'
                    : 'White-Label Partner Portal • $partnerName',
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFF059669),
                ),
              ),
            ),
          ],
        ),
      );
    } else if (td.isTenantDomain) {
      footerNotice = Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF59E0B).withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: const Color(0xFFF59E0B).withValues(alpha: 0.4),
          ),
        ),
        child: Text(
          'Note: This domain is registered as an institute portal. Use your dedicated Partners domain for platform operations.',
          style: GoogleFonts.dmSans(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: const Color(0xFFB45309),
          ),
        ),
      );
    }

    return SharedLoginScreen(
      isAdmin: true,
      defaultRedirectPath: '/platform/dashboard',
      authLoadingOverride: pAuth.isLoading,
      mfaRequiredOverride: pAuth.mfaRequired,
      authErrorOverride: pAuth.error,
      onPasswordLoginOverride: (email, password) =>
          ref.read(platformAuthProvider.notifier).login(email, password),
      onMfaVerifyOverride: (code) =>
          ref.read(platformAuthProvider.notifier).verifyMfa(code),
      onCancelMfaOverride: () =>
          ref.read(platformAuthProvider.notifier).cancelMfa(),
      onSendOtpOverride: (email) =>
          ref.read(platformAuthProvider.notifier).sendLoginOtp(email),
      onGoogleTokenOverride: (token, {required bool isTicket}) => ref
          .read(platformAuthProvider.notifier)
          .loginWithGoogleToken(token, isTicket: isTicket),
      oauthAppCode: 'partners',
      oauthMobileRedirectScheme: 'shamiit-partners://oauth-callback',
      systemNameOverride: partnerName,
      systemTaglineOverride: hasPartnerName
          ? 'White-Label Partner Portal${partnerCode.isNotEmpty ? ' • $partnerCode' : ''}'
          : 'Shami Innovation and Technologies LLP • SaaS Partner Network',
      systemLogoOverride: partnerLogo.isEmpty ? null : partnerLogo,
      logoFallbackWidget: const BrandLogoBadge(size: 40, borderRadius: 12),
      heroBadgeText: badgeLabel,
      heroTitleOverride: heroTitle,
      heroSubtitlePrefixOverride: '',
      heroSubtitleHighlightOverride: heroHighlight,
      heroDescOverride: heroDesc,
      heroNoticeMessage: dbLoginMsg.isEmpty ? null : dbLoginMsg,
      featureItemsOverride: features,
      cardBadgeTextOverride: hasPartnerName
          ? '$partnerName${partnerHost.isNotEmpty ? ' • $partnerHost' : ''}'
          : null,
      cardTitleOverride:
          hasPartnerName ? 'Partner Staff Sign In' : 'White-Label Sign In',
      cardSubtitleOverride:
          'Enter your partner email to sign in with password, OTP, or Google SSO',
      emailLabelOverride: 'Partner Staff Email',
      emailHintOverride: hasPartnerName
          ? 'Enter your $partnerName staff email'
          : 'Enter your partner account email',
      otpTabLabelOverride: 'Email OTP Login',
      submitButtonLabelOverride: 'Sign In to Platform Console',
      mfaLabelOverride: 'Authenticator TOTP or Backup Code',
      mfaButtonLabelOverride: 'Verify MFA & Sign In',
      googleButtonLabelOverride: 'Sign in with Google (Partner Account)',
      showActivateInstituteLink: false,
      footerCopyrightOverride: '$partnerName © 2026. All rights reserved.',
      footerWidgetOverride: footerNotice,
      emailValidatorMessage: 'Enter a valid email',
      passwordValidatorMessage: 'Password required',
    );
  }
}
