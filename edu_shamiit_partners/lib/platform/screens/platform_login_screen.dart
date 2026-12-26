import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';
import '../widgets/partner_auth_shell.dart';

class PlatformLoginScreen extends ConsumerStatefulWidget {
  const PlatformLoginScreen({super.key});

  @override
  ConsumerState<PlatformLoginScreen> createState() => _PlatformLoginScreenState();
}

class _PlatformLoginScreenState extends ConsumerState<PlatformLoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _totpCtrl = TextEditingController();
  bool _obscure = true;
  int _activeTab = 0; // 0: Password, 1: Email OTP
  bool _sendingOtp = false;
  bool _checkingGoogle = false;
  String? _otpError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _consumeGoogleOAuthCallback(),
    );
  }

  Future<void> _consumeGoogleOAuthCallback() async {
    if (!kIsWeb) return;
    final captured = OAuthCallbackStore.takeInitialOAuthUri();
    await _handleOAuthCallbackUri(captured ?? Uri.base);
  }

  Future<void> _handleOAuthCallbackUri(Uri uri) async {
    if (_checkingGoogle) return;
    final frag = uri.fragment;
    Map<String, String> fragParams = const {};
    if (frag.isNotEmpty &&
        (frag.contains('oauth_ticket=') ||
            frag.contains('oauth_error=') ||
            frag.contains('access_token='))) {
      try {
        fragParams = Uri.splitQueryString(
          frag.startsWith('?') ? frag.substring(1) : frag,
        );
      } catch (_) {}
    }

    final oauthError =
        uri.queryParameters['oauth_error'] ?? fragParams['oauth_error'];
    if (oauthError != null && oauthError.trim().isNotEmpty) {
      if (kIsWeb) OAuthCallbackStore.clearOAuthUrlFromBar(cleanPath: '/login');
      if (mounted) {
        setState(() => _otpError = oauthError.trim());
        showPlatformToast(context, oauthError.trim(), isError: true);
      }
      return;
    }

    final oauthTicket =
        uri.queryParameters['oauth_ticket'] ?? fragParams['oauth_ticket'];
    final accessToken =
        uri.queryParameters['access_token'] ?? fragParams['access_token'];

    final isTicket = oauthTicket != null && oauthTicket.trim().isNotEmpty;
    final tokenToUse = isTicket ? oauthTicket : accessToken;
    if (tokenToUse == null || tokenToUse.trim().isEmpty) return;

    if (kIsWeb) OAuthCallbackStore.clearOAuthUrlFromBar(cleanPath: '/login');

    setState(() {
      _checkingGoogle = true;
      _otpError = null;
    });

    final ok = await ref
        .read(platformAuthProvider.notifier)
        .loginWithGoogleToken(tokenToUse, isTicket: isTicket);

    if (!mounted) return;
    setState(() => _checkingGoogle = false);

    if (ok) {
      showPlatformToast(context, 'Google Sign-In verified. Welcome back!');
      context.go('/platform/dashboard');
      return;
    }

    final updatedState = ref.read(platformAuthProvider);
    if (updatedState.mfaRequired) {
      showPlatformToast(
        context,
        'Google account verified. Enter your 6-digit authenticator code to continue.',
      );
    } else if ((updatedState.error ?? '').isNotEmpty) {
      setState(() => _otpError = updatedState.error);
      showPlatformToast(context, updatedState.error!, isError: true);
    }
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _totpCtrl.dispose();
    super.dispose();
  }

  Color _resolvePartnerPrimaryAccent(TenantDomainService td) {
    final raw =
        (td.branding['brand_color'] ?? td.branding['primary_color'] ?? '')
            .toString()
            .trim();
    if (raw.isEmpty) return const Color(0xFF853BFF);
    final hex = raw.replaceFirst('#', '').toUpperCase();
    final normalized = hex.length == 6 ? 'FF$hex' : hex;
    final parsed = int.tryParse(normalized, radix: 16);
    if (parsed == null) return const Color(0xFF853BFF);
    final c = Color(parsed);
    // Keep high contrast against deep midnight navy backdrop
    return Color.lerp(c, const Color(0xFF853BFF), 0.28) ??
        const Color(0xFF853BFF);
  }

  Future<void> _submit() async {
    final pAuth = ref.read(platformAuthProvider);
    if (pAuth.mfaRequired) {
      if (_totpCtrl.text.trim().length < 6) {
        showPlatformToast(
          context,
          'Enter a valid 6-digit authenticator code or backup code',
          isError: true,
        );
        return;
      }
      final ok = await ref
          .read(platformAuthProvider.notifier)
          .verifyMfa(_totpCtrl.text.trim());
      if (ok && mounted) context.go('/platform/dashboard');
      return;
    }

    if (!_formKey.currentState!.validate()) return;
    if (_activeTab == 1) {
      await _sendLoginOtp();
      return;
    }
    final ok = await ref.read(platformAuthProvider.notifier).login(
          _emailCtrl.text.trim(),
          _passCtrl.text,
        );
    if (ok && mounted) {
      context.go('/platform/dashboard');
    }
  }

  Future<void> _sendLoginOtp() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _sendingOtp = true;
      _otpError = null;
    });
    final email = _emailCtrl.text.trim();
    final err =
        await ref.read(platformAuthProvider.notifier).sendLoginOtp(email);
    if (!mounted) return;
    setState(() => _sendingOtp = false);
    if (err == null) {
      showPlatformToast(context, 'Verification OTP sent to your email.');
      context.go('/otp-verification', extra: {
        'email': email,
        'isLogin': true,
      });
    } else {
      setState(() => _otpError = err);
    }
  }

  Future<void> _signInWithGoogle() async {
    if (_checkingGoogle) return;
    setState(() {
      _checkingGoogle = true;
      _otpError = null;
    });
    try {
      final res = await ApiService().get('/auth/oauth/providers');
      final dataMap = res['data'] is Map
          ? Map<String, dynamic>.from(res['data'] as Map)
          : res;
      final google = dataMap['google'] is Map
          ? Map<String, dynamic>.from(dataMap['google'] as Map)
          : const <String, dynamic>{};
      final enabled = google['enabled'] == true;
      final startUrl = '${google['start_url'] ?? ''}'.trim();
      final centralBase = '${google['central_auth_base_url'] ?? ''}'.trim();
      if (centralBase.isNotEmpty) {
        AppConfig.setCentralAuthBaseUrl(centralBase);
      }
      final authPath = '${google['authorize_url'] ?? ''}'.trim();
      if (!mounted) return;
      if (enabled && (startUrl.isNotEmpty || authPath.isNotEmpty)) {
        final String baseTarget;
        if (startUrl.startsWith('http://') || startUrl.startsWith('https://')) {
          baseTarget = startUrl;
        } else if (authPath.startsWith('http://') || authPath.startsWith('https://')) {
          baseTarget = authPath;
        } else if (authPath.contains('/auth/v1/authorize')) {
          baseTarget = '${AppConfig.baseUrl}$authPath';
        } else {
          final originBase = centralBase.startsWith('http')
              ? centralBase.replaceAll(RegExp(r'/+$'), '')
              : AppConfig.centralAuthBaseUrl;
          baseTarget = '$originBase$authPath';
        }
        final sep = baseTarget.contains('?') ? '&' : '?';
        final redirectTo = kIsWeb
            ? '${Uri.base.origin}/login'
            : 'shamiit-partners://oauth-callback';
        final appParam =
            baseTarget.contains('/oauth/google/start') ? '&app=partners' : '';
        final targetUrl =
            '$baseTarget${sep}redirect_to=${Uri.encodeComponent(redirectTo)}$appParam';
        await launchUrl(
          Uri.parse(targetUrl),
          mode: kIsWeb
              ? LaunchMode.platformDefault
              : LaunchMode.externalApplication,
          webOnlyWindowName: kIsWeb ? '_self' : null,
        );
      } else {
        setState(() {
          _otpError =
              'Google Sign-In is currently unavailable. Please sign in using your Partner Email & Password or Email OTP.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _otpError =
              'Unable to check Google SSO status. Sign in using Partner Email & Password or Email OTP.';
        });
      }
    } finally {
      if (mounted) setState(() => _checkingGoogle = false);
    }
  }

  @override
  Widget build(BuildContext context) {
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
    final primaryAccent = (wc != null && wc.hasCustomOverride)
        ? Color.lerp(wc.primaryColorValue, const Color(0xFF853BFF), 0.25) ??
            _resolvePartnerPrimaryAccent(td)
        : _resolvePartnerPrimaryAccent(td);
    const secondaryAccent = Color(0xFF19D5F2);

    final isCompactH = MediaQuery.sizeOf(context).height < 700;
    final errMsg = _activeTab == 1 ? _otpError : (pAuth.error ?? _otpError);

    final badgeLabel = hasPartnerName
        ? (partnerCode.isNotEmpty
            ? 'WHITE-LABEL PARTNER PORTAL • $partnerCode'
            : 'WHITE-LABEL PARTNER PORTAL')
        : 'EDUSHAMIIT PARTNERS CONTROL PLANE';

    final dbLoginTitle = (wc?.login['login_title'] ?? '').toString().trim();
    final dbLoginSub = (wc?.login['login_subtitle'] ?? '').toString().trim();
    final dbLoginDesc = (wc?.login['login_desc'] ?? '').toString().trim();

    final heroLine1 = dbLoginTitle.isNotEmpty
        ? dbLoginTitle
        : (hasPartnerName ? partnerName : 'Partner');
    final heroHighlight = dbLoginSub.isNotEmpty
        ? dbLoginSub
        : (hasPartnerName ? 'Partner Portal' : 'Console');

    final heroSubtitle = pAuth.mfaRequired
        ? 'Enter the 6-digit TOTP verification code from your authenticator app to unlock the $partnerName console.'
        : dbLoginDesc.isNotEmpty
            ? dbLoginDesc
            : hasPartnerName
                ? 'Dedicated white-label operations console for $partnerName'
                    '${partnerQuota != null ? ' — provisioned for up to $partnerQuota licensed institutes' : ''}. '
                    'Manage onboarded institutions, custom domains, billing plans & live support.'
                : 'Unified partner operations hub to onboard educational institutions, manage white-label domains, '
                    'configure licensing plans & deliver live tenant support.';

    final pillars = [
      PartnerAuthPillar(
        icon: Icons.apartment_rounded,
        title: 'Institute Network',
        subtitle: partnerQuota != null
            ? 'Scale up to $partnerQuota licensed institutes'
            : 'Onboard & govern your institutes',
      ),
      PartnerAuthPillar(
        icon: Icons.verified_user_outlined,
        title: 'Tenant Isolation',
        subtitle: (td.isPartnerDomain && partnerHost.isNotEmpty)
            ? partnerHost
            : 'Isolated org data, RBAC & MFA',
      ),
      const PartnerAuthPillar(
        icon: Icons.hub_rounded,
        title: 'White-Label Control',
        subtitle: 'Custom domains, billing & support',
      ),
    ];

    return PartnerAuthShell(
      headerTitle: partnerName,
      headerSubtitle: hasPartnerName
          ? 'White-Label Partner Portal${partnerCode.isNotEmpty ? ' • $partnerCode' : ''}'
          : 'Shami Innovation and Technologies LLP • SaaS Partner Network',
      topActionLabel: 'Partner Support',
      topActionIcon: Icons.support_agent_rounded,
      onTopAction: () => context.go('/contact'),
      badgeLabel: badgeLabel,
      badgeIcon: Icons.hub_rounded,
      heroLine1: heroLine1,
      heroHighlight: heroHighlight,
      heroSubtitle: heroSubtitle,
      pillars: pillars,
      cardTitle: hasPartnerName ? partnerName : 'Partner Console',
      cardSubtitle: pAuth.mfaRequired
          ? 'MFA Security Check'
          : (hasPartnerName ? 'Partner Staff Sign In' : 'White-Label Sign In'),
      partnerLogoUrl: partnerLogo.isEmpty ? null : partnerLogo,
      primaryAccent: primaryAccent,
      secondaryAccent: secondaryAccent,
      cardChild: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (errMsg != null && errMsg.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFFFCA5A5).withValues(alpha: 0.45),
                  ),
                ),
                child: Text(
                  errMsg,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.2,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFFFECACA),
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],
            if (!pAuth.mfaRequired) ...[
              Text(
                'Partner Staff Email',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12.8,
                  fontWeight: FontWeight.w600,
                  color: Colors.white.withValues(alpha: 0.9),
                ),
              ),
              const SizedBox(height: 6),
              TextFormField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13.8,
                  color: Colors.white,
                ),
                decoration: partnerAuthInputDecoration(
                  hint: hasPartnerName
                      ? 'Enter your $partnerName staff email'
                      : 'Enter your partner account email',
                  prefixIcon: Icons.alternate_email_rounded,
                  accentColor: primaryAccent,
                ),
                onChanged: (_) {
                  if (_otpError != null) setState(() => _otpError = null);
                },
                validator: (v) =>
                    (v == null || !v.contains('@')) ? 'Enter a valid email' : null,
              ),
              SizedBox(height: isCompactH ? 8 : 14),
              PartnerAuthModeToggle(
                activeIndex: _activeTab,
                primaryAccent: primaryAccent,
                onChanged: (idx) => setState(() {
                  _activeTab = idx;
                  _otpError = null;
                }),
              ),
              SizedBox(height: isCompactH ? 8 : 14),
              if (_activeTab == 0) ...[
                Text(
                  'Password',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.8,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.9),
                  ),
                ),
                const SizedBox(height: 6),
                TextFormField(
                  controller: _passCtrl,
                  obscureText: _obscure,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13.8,
                    color: Colors.white,
                  ),
                  decoration: partnerAuthInputDecoration(
                    hint: 'Enter your password',
                    prefixIcon: Icons.lock_outline_rounded,
                    accentColor: primaryAccent,
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscure
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        size: 18,
                        color: Colors.white60,
                      ),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                  validator: (v) => (_activeTab == 0 && (v == null || v.isEmpty))
                      ? 'Password required'
                      : null,
                  onFieldSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => context.go('/forgot-password'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      'Forgot Password?',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFFA5B4FC),
                      ),
                    ),
                  ),
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.12),
                    ),
                  ),
                  child: Text(
                    'We will send a 6-digit one-time verification code to your registered partner email.',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12.5,
                      color: const Color(0xFFCBD5E1),
                    ),
                  ),
                ),
              ],
            ] else ...[
              Text(
                'Authenticator TOTP or Backup Code',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12.8,
                  fontWeight: FontWeight.w600,
                  color: Colors.white.withValues(alpha: 0.9),
                ),
              ),
              const SizedBox(height: 6),
              TextFormField(
                controller: _totpCtrl,
                maxLength: 16,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 14,
                  color: Colors.white,
                ),
                decoration: partnerAuthInputDecoration(
                  hint: '6-digit code or backup code',
                  prefixIcon: Icons.verified_user_outlined,
                  accentColor: primaryAccent,
                ).copyWith(counterText: ''),
                onFieldSubmitted: (_) => _submit(),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: pAuth.isLoading
                      ? null
                      : () {
                          _totpCtrl.clear();
                          ref.read(platformAuthProvider.notifier).cancelMfa();
                        },
                  child: Text(
                    'Back to Password Login',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12.5,
                      color: const Color(0xFFA5B4FC),
                    ),
                  ),
                ),
              ),
            ],
            SizedBox(height: isCompactH ? 10 : 18),
            PartnerAuthPrimaryButton(
              loading: pAuth.isLoading || _sendingOtp,
              primaryAccent: primaryAccent,
              secondaryAccent: secondaryAccent,
              label: pAuth.mfaRequired
                  ? 'Verify MFA & Sign In'
                  : (_activeTab == 1
                      ? 'Send OTP to Email'
                      : 'Sign In to Platform Console'),
              onPressed: (pAuth.isLoading || _sendingOtp) ? null : _submit,
            ),
            if (!pAuth.mfaRequired) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 1,
                      color: Colors.white.withValues(alpha: 0.14),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      'Or continue with',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11.5,
                        color: Colors.white.withValues(alpha: 0.55),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Container(
                      height: 1,
                      color: Colors.white.withValues(alpha: 0.14),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              OutlinedButton(
                onPressed: _checkingGoogle ? null : _signInWithGoogle,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor:
                      const Color(0xFF0A0F28).withValues(alpha: 0.72),
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
                  minimumSize: const Size.fromHeight(46),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
                child: _checkingGoogle
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 20,
                            height: 20,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: const Text(
                              'G',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                                color: Color(0xFF4285F4),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              'Sign in with Google (Partner Account)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Colors.white.withValues(alpha: 0.92),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ],
            const SizedBox(height: 18),
            Container(
              height: 1,
              color: Colors.white.withValues(alpha: 0.1),
            ),
            const SizedBox(height: 12),
            if (td.isPartnerDomain)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFF10B981).withValues(alpha: 0.38),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.verified_rounded,
                      size: 16,
                      color: Color(0xFF6EE7B7),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        partnerHost.isNotEmpty
                            ? 'Isolated Partner Portal • $partnerHost'
                            : 'White-Label Partner Portal • $partnerName',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF6EE7B7),
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else if (td.isTenantDomain)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
                  ),
                ),
                child: Text(
                  'Note: This domain is registered as an institute portal. Use your dedicated Partners domain for platform operations.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFFFDE68A),
                  ),
                ),
              )
            else
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.shield_outlined,
                        size: 14,
                        color: Color(0xFF94A3B8),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Dedicated Partner Control Plane',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11.8,
                          color: Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                    ],
                  ),
                  TextButton.icon(
                    onPressed: () => context.go('/contact'),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFFC4B5FD),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.help_outline_rounded, size: 15),
                    label: Text(
                      'Partner Helpdesk',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFFC4B5FD),
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
