import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/providers/auth_provider.dart';
import 'package:edu_shamiit_core/providers/role_provider.dart';
import 'package:edu_shamiit_core/providers/system_config_provider.dart';
import 'auth_controls.dart';
import 'package:edu_shamiit_core/services/tenant_domain_service.dart';
import 'package:edu_shamiit_core/utils/oauth_callback_store.dart';
import 'package:url_launcher/url_launcher.dart';

/// Shared, responsive login screen supporting Admin, Academic, and Partner applications.
/// Features:
/// - Password login with Enter-key submit
/// - Robust "Remember me" persistence with SharedPreferences
/// - Secure OTP login & 2FA MFA verification
/// - Google OAuth SSO callback handling
/// - Responsive Desktop & Mobile layout
/// - Dynamic branding & illustration from SystemConfig / PublicWebsiteConfig
class SharedLoginScreen extends ConsumerStatefulWidget {
  final bool isAdmin;
  final String? defaultRedirectPath;
  final VoidCallback? onLoginSuccess;

  // Optional auth adapter overrides (used by Partner/Platform portal)
  final bool? authLoadingOverride;
  final bool? mfaRequiredOverride;
  final String? mfaEmailOverride;
  final String? authErrorOverride;
  final Future<bool> Function(String email, String password)?
      onPasswordLoginOverride;
  final Future<bool> Function(String code)? onMfaVerifyOverride;
  final VoidCallback? onCancelMfaOverride;
  final Future<String?> Function(String email)? onSendOtpOverride;
  final Future<bool> Function(String token, {required bool isTicket})?
      onGoogleTokenOverride;
  final String? oauthAppCode;
  final String? oauthMobileRedirectScheme;

  // Optional branding & copy overrides (white-label / Partner portal)
  final String? systemNameOverride;
  final String? systemTaglineOverride;
  final String? systemLogoOverride;
  final Widget? logoFallbackWidget;
  final String? heroBadgeText;
  final String? heroTitleOverride;
  final String? heroSubtitlePrefixOverride;
  final String? heroSubtitleHighlightOverride;
  final String? heroDescOverride;
  final String? heroNoticeMessage;
  final List<(IconData, String)>? featureItemsOverride;
  final String? cardBadgeTextOverride;
  final String? cardTitleOverride;
  final String? cardSubtitleOverride;
  final String? emailLabelOverride;
  final String? emailHintOverride;
  final String? otpTabLabelOverride;
  final String? submitButtonLabelOverride;
  final String? mfaLabelOverride;
  final String? mfaButtonLabelOverride;
  final String? googleButtonLabelOverride;
  final bool? showActivateInstituteLink;
  final String? footerCopyrightOverride;
  final Widget? footerWidgetOverride;
  final String? emailValidatorMessage;
  final String? passwordValidatorMessage;

  const SharedLoginScreen({
    super.key,
    this.isAdmin = true,
    this.defaultRedirectPath,
    this.onLoginSuccess,
    this.authLoadingOverride,
    this.mfaRequiredOverride,
    this.mfaEmailOverride,
    this.authErrorOverride,
    this.onPasswordLoginOverride,
    this.onMfaVerifyOverride,
    this.onCancelMfaOverride,
    this.onSendOtpOverride,
    this.onGoogleTokenOverride,
    this.oauthAppCode,
    this.oauthMobileRedirectScheme,
    this.systemNameOverride,
    this.systemTaglineOverride,
    this.systemLogoOverride,
    this.logoFallbackWidget,
    this.heroBadgeText,
    this.heroTitleOverride,
    this.heroSubtitlePrefixOverride,
    this.heroSubtitleHighlightOverride,
    this.heroDescOverride,
    this.heroNoticeMessage,
    this.featureItemsOverride,
    this.cardBadgeTextOverride,
    this.cardTitleOverride,
    this.cardSubtitleOverride,
    this.emailLabelOverride,
    this.emailHintOverride,
    this.otpTabLabelOverride,
    this.submitButtonLabelOverride,
    this.mfaLabelOverride,
    this.mfaButtonLabelOverride,
    this.googleButtonLabelOverride,
    this.showActivateInstituteLink,
    this.footerCopyrightOverride,
    this.footerWidgetOverride,
    this.emailValidatorMessage,
    this.passwordValidatorMessage,
  });

  @override
  ConsumerState<SharedLoginScreen> createState() => _SharedLoginScreenState();
}

/// Backwards compatibility alias for Admin application
typedef AdminLoginScreen = SharedLoginScreen;

class _SharedLoginScreenState extends ConsumerState<SharedLoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _mfaCodeController = TextEditingController();
  final _emailFocusNode = FocusNode();
  final _passwordFocusNode = FocusNode();
  final _mfaFocusNode = FocusNode();
  bool _obscurePassword = true;
  bool _rememberMe = false;
  
  // 0: Password Login, 1: OTP Login
  int _activeTab = 0;
  bool _isSendingOtp = false;
  bool _checkingGoogle = false;
  String? _warningMessage;
  String? _otpErrorText;

  @override
  void initState() {
    super.initState();
    _emailController.addListener(_clearWarning);
    _passwordController.addListener(_clearWarning);
    _mfaCodeController.addListener(_clearWarning);
    _loadRememberedCredentials();
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumeGoogleOAuthCallback());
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
        setState(() => _warningMessage = oauthError.trim());
        _showSnackBar(oauthError.trim(), Colors.red);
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
      _warningMessage = null;
    });

    final ok = widget.onGoogleTokenOverride != null
        ? await widget.onGoogleTokenOverride!(tokenToUse, isTicket: isTicket)
        : await ref
            .read(authProvider.notifier)
            .signInWithGoogleToken(tokenToUse, isTicket: isTicket);
    if (!mounted) return;
    setState(() => _checkingGoogle = false);

    final mfaReq = widget.mfaRequiredOverride ?? ref.read(authProvider).mfaRequired;
    final authErr = widget.authErrorOverride ?? ref.read(authProvider).error;

    if (ok) {
      _showSnackBar('Google Sign-In successful!', Colors.green);
      _navigateAfterLogin();
    } else if (mfaReq) {
      _mfaCodeController.clear();
      _showSnackBar(
        'Google account verified. Enter your 6-digit authenticator code to continue.',
        const Color(0xFF4F46E5),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _mfaFocusNode.requestFocus();
      });
    } else {
      final err = authErr ?? 'Google sign-in failed';
      setState(() => _warningMessage = err);
      _showSnackBar(err, Colors.red);
    }
  }

  Future<void> _signInWithGoogle() async {
    if (_checkingGoogle) return;
    setState(() {
      _checkingGoogle = true;
      _warningMessage = null;
    });
    try {
      final resp = await http
          .get(
            Uri.parse('${AppConfig.apiBaseUrl}/auth/oauth/providers'),
            headers: {
              'Accept': 'application/json',
              ...TenantDomainService.instance.tenantHeaders,
            },
          )
          .timeout(AppConfig.apiTimeout);

      final dynamic body = resp.body.isNotEmpty ? jsonDecode(resp.body) : {};
      final Map<String, dynamic> decoded = body is Map
          ? Map<String, dynamic>.from(body)
          : <String, dynamic>{};
      final dataMap = decoded['data'] is Map
          ? Map<String, dynamic>.from(decoded['data'] as Map)
          : decoded;
      final google = dataMap['google'] is Map
          ? Map<String, dynamic>.from(dataMap['google'] as Map)
          : const <String, dynamic>{};
      final enabled = resp.statusCode == 200 && google['enabled'] == true;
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
            : (widget.oauthMobileRedirectScheme ??
                (widget.isAdmin
                    ? 'shamiit-admin://oauth-callback'
                    : 'edushamiit://oauth-callback'));
        final appCode = widget.oauthAppCode ?? (widget.isAdmin ? 'admin' : 'academic');
        final appParam =
            baseTarget.contains('/oauth/google/start') ? '&app=$appCode' : '';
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
        const msg =
            'Google Sign-In is currently unavailable. Please sign in using your email and password or Email OTP.';
        setState(() => _warningMessage = msg);
        _showSnackBar(msg, Colors.red);
      }
    } catch (_) {
      if (mounted) {
        const msg =
            'Unable to check Google SSO status. Sign in using your email and password or Email OTP.';
        setState(() => _warningMessage = msg);
        _showSnackBar(msg, Colors.red);
      }
    } finally {
      if (mounted) setState(() => _checkingGoogle = false);
    }
  }

  Future<void> _loadRememberedCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      bool rememberMe = false;
      try {
        rememberMe = prefs.getBool('remember_me_state') ?? false;
      } catch (_) {
        final val = prefs.get('remember_me_state');
        rememberMe = val == true || val == 'true' || val == 1;
      }
      final email = prefs.getString('remembered_email') ?? '';
      // Remove any legacy plaintext password stored by older versions
      if (prefs.containsKey('remembered_password')) {
        await prefs.remove('remembered_password');
      }

      if (rememberMe || email.isNotEmpty) {
        if (!mounted) return;
        setState(() {
          _rememberMe = true;
          if (email.isNotEmpty) {
            _emailController.text = email;
          }
        });
      }
    } catch (e) {
      debugPrint('[SharedLoginScreen] Error loading remembered credentials: $e');
    }
  }

  void _clearWarning() {
    if (_warningMessage != null) {
      setState(() {
        _warningMessage = null;
      });
    }
  }

  @override
  void dispose() {
    _emailController.removeListener(_clearWarning);
    _passwordController.removeListener(_clearWarning);
    _mfaCodeController.removeListener(_clearWarning);
    _emailController.dispose();
    _passwordController.dispose();
    _mfaCodeController.dispose();
    _emailFocusNode.dispose();
    _passwordFocusNode.dispose();
    _mfaFocusNode.dispose();
    super.dispose();
  }

  void _navigateAfterLogin() {
    String? redirectParam;
    try {
      redirectParam = GoRouterState.of(context).uri.queryParameters['redirect'];
    } catch (_) {}
    if (redirectParam == null || redirectParam.isEmpty) {
      redirectParam = Uri.base.queryParameters['redirect'];
    }
    if (redirectParam != null &&
        redirectParam.startsWith('/') &&
        !redirectParam.startsWith('//') &&
        !redirectParam.startsWith('/login')) {
      context.go(redirectParam);
      return;
    }

    if (widget.onLoginSuccess != null) {
      widget.onLoginSuccess!();
      return;
    }

    if (widget.defaultRedirectPath != null) {
      context.go(widget.defaultRedirectPath!);
      return;
    }

    if (widget.isAdmin) {
      context.go('/dashboard');
      return;
    }

    // Role-based routing for Academic application
    final authState = ref.read(authProvider);
    final role = authState.role;
    if (role == UserRole.teacher) {
      context.go('/teacher/dashboard');
    } else if (role == UserRole.student || role == UserRole.parent) {
      context.go('/student/dashboard');
    } else {
      // Non-academic account (e.g. Admin, Super Admin, Finance) logged into Academic app
      context.go('/unauthorized');
    }
  }

  Future<void> _handlePasswordLogin() async {
    final isLoading = widget.authLoadingOverride ?? ref.read(authProvider).isLoading;
    if (isLoading) return;

    setState(() {
      _warningMessage = null;
    });

    final isFormValid = _formKey.currentState?.validate() ?? false;
    if (!isFormValid) {
      return;
    }

    final email = _emailController.text.trim();
    final password = _passwordController.text;

    try {
      final success = widget.onPasswordLoginOverride != null
          ? await widget.onPasswordLoginOverride!(email, password)
          : await ref.read(authProvider.notifier).signIn(
                email: email,
                password: password,
              );

      if (!mounted) return;

      final mfaReq =
          widget.mfaRequiredOverride ?? ref.read(authProvider).mfaRequired;
      final authErr =
          widget.authErrorOverride ?? ref.read(authProvider).error;

      if (success) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('remembered_password');
        if (_rememberMe) {
          await prefs.setString('remembered_email', email);
          await prefs.setBool('remember_me_state', true);
        } else {
          await prefs.remove('remembered_email');
          await prefs.setBool('remember_me_state', false);
        }

        TextInput.finishAutofillContext();

        if (!mounted) return;

        setState(() {
          _warningMessage = null;
        });
        _showSnackBar('Successfully authenticated!', Colors.green);
        _navigateAfterLogin();
      } else if (mfaReq) {
        _mfaCodeController.clear();
        setState(() {
          _warningMessage = null;
        });
        _showSnackBar(
          'Two-Factor Authentication required. Enter code from your Authenticator app.',
          const Color(0xFF4F46E5),
        );
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _mfaFocusNode.requestFocus();
        });
      } else {
        final errorMessage =
            authErr ?? 'Login failed. Please check your credentials.';
        setState(() {
          _warningMessage = errorMessage;
        });
        _showSnackBar(errorMessage, Colors.red);
      }
    } catch (e) {
      final errorMsg = e.toString();
      setState(() {
        _warningMessage = errorMsg;
      });
      _showSnackBar('Error: $errorMsg', Colors.red);
    }
  }

  Future<void> _handleMfaVerify() async {
    final isLoading = widget.authLoadingOverride ?? ref.read(authProvider).isLoading;
    if (isLoading) return;
    final code = _mfaCodeController.text.trim();
    if (code.length < 6) {
      const msg = 'Enter your 6-digit authenticator code or 8-character backup code.';
      setState(() => _warningMessage = msg);
      _showSnackBar(msg, Colors.orange);
      return;
    }

    setState(() => _warningMessage = null);
    final success = widget.onMfaVerifyOverride != null
        ? await widget.onMfaVerifyOverride!(code)
        : await ref.read(authProvider.notifier).verifyMfaLogin(code: code);
    if (!mounted) return;

    if (success) {
      final email = _emailController.text.trim();
      final password = _passwordController.text;
      if (email.isNotEmpty && password.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('remembered_password');
        if (_rememberMe) {
          await prefs.setString('remembered_email', email);
          await prefs.setBool('remember_me_state', true);
        } else {
          await prefs.remove('remembered_email');
          await prefs.setBool('remember_me_state', false);
        }
      }
      _mfaCodeController.clear();
      TextInput.finishAutofillContext();
      if (!mounted) return;
      _showSnackBar('Two-Factor Verification successful!', Colors.green);
      _navigateAfterLogin();
    } else {
      final errorMessage = (widget.authErrorOverride ?? ref.read(authProvider).error) ??
          'Invalid authenticator or backup code.';
      setState(() => _warningMessage = errorMessage);
      _showSnackBar(errorMessage, Colors.red);
    }
  }

  Future<void> _handleSendOtp() async {
    setState(() {
      _otpErrorText = null;
    });

    final email = _emailController.text.trim();
    if (email.isEmpty) {
      _showSnackBar('Email is required', Colors.orange);
      return;
    }

    final emailRegex =
        RegExp(r"^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$");
    if (!emailRegex.hasMatch(email)) {
      _showSnackBar('Please enter a valid email address', Colors.orange);
      return;
    }

    setState(() {
      _isSendingOtp = true;
    });

    try {
      if (widget.onSendOtpOverride != null) {
        final err = await widget.onSendOtpOverride!(email);
        if (!mounted) return;
        if (err == null) {
          _showSnackBar('Verification code sent to your email!', Colors.green);
          context.go('/otp-verification', extra: {
            'email': email,
            'isLogin': true,
          });
        } else {
          setState(() => _otpErrorText = err);
        }
        return;
      }

      final response = await http.post(
        Uri.parse('${AppConfig.apiBaseUrl}/auth/send-login-otp'),
        headers: {
          'Content-Type': 'application/json',
          ...TenantDomainService.instance.tenantHeaders,
        },
        body: jsonEncode({'identifier': email}),
      );

      final body = jsonDecode(response.body) as Map<String, dynamic>;

      if (!mounted) return;

      if (response.statusCode == 200 && body['success'] == true) {
        _showSnackBar('Verification code sent to your email!', Colors.green);
        context.go('/otp-verification', extra: {
          'email': email,
          'isLogin': true,
          'role': null, // Automatically resolved by backend
        });
      } else {
        setState(() {
          _otpErrorText = body['detail'] ?? 'Failed to send OTP';
        });
      }
    } catch (e) {
      setState(() {
        _otpErrorText = 'Connection error: ${e.toString()}';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isSendingOtp = false;
        });
      }
    }
  }

  void _showSnackBar(String message, Color backgroundColor) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content:
            Text(message, style: const TextStyle(fontWeight: FontWeight.w600)),
        backgroundColor: backgroundColor,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final effectiveLoading = widget.authLoadingOverride ?? authState.isLoading;
    final isDesktop = MediaQuery.of(context).size.width >= 900;
    final config = ref.watch(systemConfigProvider);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final rightBg = isDark ? const Color(0xFF0B1120) : const Color(0xFFF8FAFC);

    return Scaffold(
      backgroundColor: isDesktop ? rightBg : const Color(0xFF0F1026),
      body: isDesktop
          ? LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: constraints.maxHeight),
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            const Color(0xFF1B1D3A), // Left side background fallback
                            rightBg, // Right side background fallback
                          ],
                          stops: const [0.4545, 0.4545],
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 5,
                            child: _buildLeftBanner(),
                          ),
                          Expanded(
                            flex: 6,
                            child: _buildRightLoginForm(effectiveLoading, isMobile: false),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            )
          : Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xFF0F1026),
                    Color(0xFF1B1D3A),
                  ],
                ),
              ),
              child: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildMobileHeader(config),
                        const SizedBox(height: 24),
                        _buildRightLoginForm(effectiveLoading, isMobile: true),
                      ],
                    ),
                  ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildMobileHeader(SystemConfig? config) {
    final logoUrl = widget.systemLogoOverride ?? config?.systemLogo;
    final name = widget.systemNameOverride ?? config?.systemName ?? 'Institute ERP';
    final tagline =
        widget.systemTaglineOverride ?? 'Smart Management. Better Education.';
    return InkWell(
      onTap: () => context.go('/'),
      child: Column(
        children: [
          if (logoUrl != null && logoUrl.isNotEmpty)
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Image.network(
                AppConfig.resolveUrl(logoUrl),
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) {
                  return widget.logoFallbackWidget ??
                      const Icon(
                        Icons.shield_outlined,
                        color: Color(0xFF818CF8),
                        size: 32,
                      );
                },
              ),
            )
          else if (widget.logoFallbackWidget != null)
            widget.logoFallbackWidget!
          else
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              ),
              child: const Icon(
                Icons.shield_outlined,
                color: Color(0xFF818CF8),
                size: 32,
              ),
            ),
          const SizedBox(height: 16),
          Text(
            name,
            textAlign: TextAlign.center,
            style: GoogleFonts.outfit(
              fontSize: 24,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            tagline,
            textAlign: TextAlign.center,
            style: GoogleFonts.outfit(
              fontSize: 12,
              color: Colors.white60,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLeftBanner({bool isMobile = false}) {
    final config = ref.watch(systemConfigProvider);
    final systemName =
        widget.systemNameOverride ?? config?.systemName ?? 'Institute ERP';
    final systemTagline =
        widget.systemTaglineOverride ?? 'Smart Management. Better Education.';
    final systemLogo = widget.systemLogoOverride ?? config?.systemLogo;
    final heroTitle = widget.heroTitleOverride ?? config?.loginTitle ?? 'Welcome Back!';
    final heroSubPrefix = widget.heroSubtitlePrefixOverride ?? 'Sign in to ';
    final heroSubHighlight =
        widget.heroSubtitleHighlightOverride ?? config?.loginSubtitle ?? 'your account';
    final heroDesc = widget.heroDescOverride ??
        config?.loginDesc ??
        'Access your dashboard and manage your institution with ease.';
    final features = widget.featureItemsOverride ??
        [
          (Icons.lock_outline, config?.loginFeature1.replaceAll(' ', '\n') ?? 'Secure\nAccess'),
          (Icons.bar_chart_outlined, config?.loginFeature2.replaceAll(' ', '\n') ?? 'Smart\nInsights'),
          (Icons.dashboard_outlined, config?.loginFeature3.replaceAll(' ', '\n') ?? 'Role Based\nDashboard'),
          (Icons.layers_outlined, config?.loginFeature4.replaceAll(' ', '\n') ?? 'Centralized\nManagement'),
        ];
    final screenWidth = MediaQuery.of(context).size.width;
    final horizontalPadding = (screenWidth * 0.04).clamp(24.0, 48.0);

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF0F1026),
            Color(0xFF1B1D3A),
          ],
        ),
      ),
      padding: const EdgeInsets.symmetric(
        vertical: 40,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Logo & Name
          Padding(
            padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
            child: InkWell(
              onTap: () => context.go('/'),
              child: Row(
                children: [
                  if (systemLogo != null && systemLogo.isNotEmpty)
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Image.network(
                        AppConfig.resolveUrl(systemLogo),
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) {
                          return widget.logoFallbackWidget ??
                              const Icon(
                                Icons.shield_outlined,
                                color: Color(0xFF818CF8),
                                size: 24,
                              );
                        },
                      ),
                    )
                  else if (widget.logoFallbackWidget != null)
                    widget.logoFallbackWidget!
                  else
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.shield_outlined,
                        color: Color(0xFF818CF8),
                        size: 24,
                      ),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          systemName,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.outfit(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          systemTagline,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.outfit(
                            fontSize: 10,
                            color: Colors.white60,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!isMobile) ...[
            const SizedBox(height: 36),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.heroBadgeText != null &&
                      widget.heroBadgeText!.trim().isNotEmpty) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF6366F1).withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: const Color(0xFF818CF8).withValues(alpha: 0.4),
                        ),
                      ),
                      child: Text(
                        widget.heroBadgeText!,
                        style: GoogleFonts.dmSans(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                          color: const Color(0xFFC7D2FE),
                        ),
                      ),
                    ),
                  ],
                  Text(
                    heroTitle,
                    style: GoogleFonts.outfit(
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (heroSubPrefix.isEmpty)
                    Text(
                      heroSubHighlight,
                      style: GoogleFonts.outfit(
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                        color: const Color(0xFF818CF8),
                      ),
                    )
                  else
                    RichText(
                      text: TextSpan(
                        style: GoogleFonts.outfit(
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                        children: [
                          TextSpan(text: heroSubPrefix),
                          TextSpan(
                            text: heroSubHighlight,
                            style: const TextStyle(color: Color(0xFF818CF8)),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 16),
                  // Glowing gradient underline accent
                  Container(
                    width: 40,
                    height: 3,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(1.5),
                      gradient: const LinearGradient(
                        colors: [Color(0xFF818CF8), Color(0xFF6366F1)],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    heroDesc,
                    style: GoogleFonts.dmSans(
                      fontSize: 14,
                      color: Colors.white60,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 36),
            // 3D Laptop illustration (dynamic with asset fallback)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ShaderMask(
                shaderCallback: (Rect bounds) {
                  return RadialGradient(
                    center: Alignment.center,
                    radius: 0.7,
                    colors: [
                      Colors.black,
                      Colors.black.withValues(alpha: 0.85),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.85, 1.0],
                  ).createShader(bounds);
                },
                blendMode: BlendMode.dstIn,
                child: Builder(
                  builder: (context) {
                    final screenHeight = MediaQuery.of(context).size.height;
                    final imageHeight = (screenHeight * 0.35).clamp(200.0, 380.0);
                    final imageUrl = config?.loginIllustration ?? '';
                    if (imageUrl.isNotEmpty) {
                      return Image.network(
                        AppConfig.resolveUrl(imageUrl),
                        width: double.infinity,
                        height: imageHeight,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) =>
                            _buildFallbackIllustration('assets/images/login_illustration.png', imageHeight: imageHeight),
                      );
                    }
                    return _buildFallbackIllustration('assets/images/login_illustration.png', imageHeight: imageHeight);
                  },
                ),
              ),
            ),
            const SizedBox(height: 36),
            // Feature grid & bottom banner
            Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (final feat in features.take(4))
                        Expanded(
                          child: _buildFeatureIcon(feat.$1, feat.$2),
                        ),
                    ],
                  ),
                  const SizedBox(height: 32),
                  // Bottom trusted banner
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.05),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                          ),
                          child: const Icon(
                            Icons.shield_outlined,
                            color: Color(0xFF818CF8),
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Secure & Trusted Platform',
                                style: GoogleFonts.outfit(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Your data is protected with enterprise-grade security and privacy.',
                                style: GoogleFonts.dmSans(
                                  fontSize: 11,
                                  color: Colors.white60,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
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

  Widget _buildFeatureIcon(IconData icon, String label) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            color: Colors.white,
            size: 20,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          textAlign: TextAlign.center,
          style: GoogleFonts.dmSans(
            fontSize: 10,
            color: Colors.white70,
            height: 1.2,
          ),
        ),
      ],
    );
  }

  Widget _buildRightLoginForm(bool isLoading, {bool isMobile = false}) {
    final authState = ref.watch(authProvider);
    final mfaRequired = widget.mfaRequiredOverride ?? authState.mfaRequired;
    final mfaEmail = widget.mfaEmailOverride ?? authState.mfaEmail;
    final effectiveError = _activeTab == 0
        ? (_warningMessage ?? widget.authErrorOverride)
        : _otpErrorText;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: isMobile ? 0 : 48,
        vertical: isMobile ? 0 : 24,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header Actions
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: () => context.go('/'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: Icon(Icons.arrow_back,
                        size: 14,
                        color: (isMobile || isDark) ? Colors.white70 : const Color(0xFF475569)),
                    label: Text(
                      'Back to Home',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: (isMobile || isDark) ? Colors.white70 : const Color(0xFF475569),
                      ),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AuthLanguageDropdownButton(isMobile: isMobile),
                      const SizedBox(width: 12),
                      AuthThemeToggleButton(isMobile: isMobile),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),
              // Main Form Card
              Container(
                padding: EdgeInsets.all(isMobile ? 24 : 32),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF131B2E) : Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isMobile ? 0.25 : 0.04),
                      blurRadius: isMobile ? 25 : 24,
                      spreadRadius: isMobile ? 0 : 4,
                      offset: isMobile ? const Offset(0, 10) : Offset.zero,
                    ),
                  ],
                  border: Border.all(
                    color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                    width: 1.5,
                  ),
                ),
                child: Form(
                  key: _formKey,
                  child: AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (widget.cardBadgeTextOverride != null &&
                            widget.cardBadgeTextOverride!.trim().isNotEmpty &&
                            !mfaRequired) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            margin: const EdgeInsets.only(bottom: 10),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF312E81).withValues(alpha: 0.45)
                                  : const Color(0xFFEEF2FF),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: isDark
                                    ? const Color(0xFF6366F1).withValues(alpha: 0.5)
                                    : const Color(0xFFC7D2FE),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.verified_user_outlined,
                                    size: 14,
                                    color: isDark
                                        ? const Color(0xFFA5B4FC)
                                        : const Color(0xFF4F46E5)),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    widget.cardBadgeTextOverride!,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.dmSans(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: isDark
                                          ? const Color(0xFFC7D2FE)
                                          : const Color(0xFF3730A3),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ] else if (TenantDomainService.instance.isTenantDomain &&
                            !mfaRequired) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            margin: const EdgeInsets.only(bottom: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEEF2FF),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: const Color(0xFFC7D2FE)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.verified_user_outlined,
                                    size: 14, color: Color(0xFF4F46E5)),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    '${TenantDomainService.instance.instituteName ?? TenantDomainService.instance.activeHost} • Dedicated Portal',
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.dmSans(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: const Color(0xFF3730A3),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        Text(
                          mfaRequired
                              ? 'Two-Factor Verification'
                              : (widget.cardTitleOverride ?? 'Login to Your Account'),
                          style: GoogleFonts.outfit(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          mfaRequired
                              ? 'Enter the 6-digit code from your Authenticator app or an 8-character recovery code'
                              : (widget.cardSubtitleOverride ??
                                  'Enter your email to login with password or OTP'),
                          style: GoogleFonts.dmSans(
                            fontSize: 13,
                            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                          ),
                        ),
                        if (widget.heroNoticeMessage != null &&
                            widget.heroNoticeMessage!.trim().isNotEmpty &&
                            !mfaRequired) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF1E3A8A).withValues(alpha: 0.35)
                                  : const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isDark
                                    ? const Color(0xFF60A5FA).withValues(alpha: 0.45)
                                    : const Color(0xFFBFDBFE),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.campaign_outlined,
                                    color: isDark
                                        ? const Color(0xFF93C5FD)
                                        : const Color(0xFF2563EB),
                                    size: 18),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    widget.heroNoticeMessage!.trim(),
                                    style: GoogleFonts.dmSans(
                                      color: isDark
                                          ? const Color(0xFFDBEAFE)
                                          : const Color(0xFF1E40AF),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if ((_activeTab == 0 || mfaRequired) && effectiveError != null && effectiveError.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFFCA5A5)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.error_outline, color: Color(0xFFEF4444), size: 20),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    effectiveError,
                                    style: GoogleFonts.dmSans(
                                      color: const Color(0xFF991B1B),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (_activeTab == 1 && _otpErrorText != null) ...[
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFFCA5A5)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.error_outline, color: Color(0xFFEF4444), size: 20),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    _otpErrorText!,
                                    style: GoogleFonts.dmSans(
                                      color: const Color(0xFF991B1B),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (mfaRequired) ...[
                          const SizedBox(height: 20),
                          if ((mfaEmail ?? _emailController.text.trim()).isNotEmpty) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEEF2FF),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: const Color(0xFFC7D2FE)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.verified_user_rounded, color: Color(0xFF4F46E5), size: 20),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'MFA protected account: ${mfaEmail ?? _emailController.text.trim()}',
                                      style: GoogleFonts.dmSans(
                                        color: const Color(0xFF312E81),
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 18),
                          ],
                          _buildInputLabel(widget.mfaLabelOverride ?? 'Authenticator or Backup Code'),
                          const SizedBox(height: 8),
                          _buildTextField(
                            controller: _mfaCodeController,
                            focusNode: _mfaFocusNode,
                            hint: 'Enter 6-digit code or backup code',
                            icon: Icons.security_rounded,
                            textInputAction: TextInputAction.done,
                            onFieldSubmitted: (_) => _handleMfaVerify(),
                          ),
                          const SizedBox(height: 22),
                          _buildPrimaryButton(
                            label: widget.mfaButtonLabelOverride ?? 'Verify & Sign In',
                            icon: Icons.verified_user_outlined,
                            isLoading: isLoading,
                            onPressed: _handleMfaVerify,
                          ),
                          const SizedBox(height: 12),
                          Center(
                            child: TextButton.icon(
                              onPressed: isLoading
                                  ? null
                                  : () {
                                      _mfaCodeController.clear();
                                      setState(() => _warningMessage = null);
                                      if (widget.onCancelMfaOverride != null) {
                                        widget.onCancelMfaOverride!();
                                      } else {
                                        ref.read(authProvider.notifier).cancelMfa();
                                      }
                                    },
                              icon: const Icon(Icons.arrow_back, size: 15),
                              label: Text(
                                'Back to Password Sign In',
                                style: GoogleFonts.dmSans(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ] else ...[
                          const SizedBox(height: 24),
                          // Email
                          _buildInputLabel(widget.emailLabelOverride ?? 'Email Address'),
                          const SizedBox(height: 8),
                          _buildTextField(
                            controller: _emailController,
                            focusNode: _emailFocusNode,
                            hint: widget.emailHintOverride ?? 'Enter your email address',
                            icon: Icons.email_outlined,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: _activeTab == 0 ? TextInputAction.next : TextInputAction.done,
                            autofillHints: const [AutofillHints.email, AutofillHints.username],
                            onFieldSubmitted: (_) {
                              if (_activeTab == 0) {
                                if (_passwordController.text.isNotEmpty) {
                                  _handlePasswordLogin();
                                } else {
                                  _passwordFocusNode.requestFocus();
                                }
                              } else {
                                _handleSendOtp();
                              }
                            },
                            validator: (value) {
                              if (value == null || value.trim().isEmpty) {
                                return widget.emailValidatorMessage ?? 'Email is required';
                              }
                              final emailRegex = RegExp(
                                  r"^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$");
                              if (!emailRegex.hasMatch(value.trim())) {
                                return widget.emailValidatorMessage ?? 'Please enter a valid email';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 20),
                          // Tab Selection
                          _buildMethodSelector(),
                          const SizedBox(height: 20),
                          if (_activeTab == 0) ...[
                            // Password Form
                            _buildInputLabel('Password'),
                            const SizedBox(height: 8),
                            _buildTextField(
                              controller: _passwordController,
                              focusNode: _passwordFocusNode,
                              hint: 'Enter your password',
                              icon: Icons.lock_outline,
                              obscureText: _obscurePassword,
                              textInputAction: TextInputAction.done,
                              autofillHints: const [AutofillHints.password],
                              onFieldSubmitted: (_) {
                                _handlePasswordLogin();
                              },
                              suffixIcon: IconButton(
                                icon: Icon(
                                  _obscurePassword
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                  size: 18,
                                  color: const Color(0xFF94A3B8),
                                ),
                                onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                              ),
                              validator: (value) {
                                if (_activeTab == 0 && (value == null || value.isEmpty)) {
                                  return widget.passwordValidatorMessage ?? 'Password is required';
                                }
                                return null;
                              },
                            ),
                            const SizedBox(height: 16),
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                InkWell(
                                  onTap: () async {
                                    final newVal = !_rememberMe;
                                    setState(() {
                                      _rememberMe = newVal;
                                    });
                                    try {
                                      final prefs = await SharedPreferences.getInstance();
                                      await prefs.setBool('remember_me_state', newVal);
                                      if (!newVal) {
                                        await prefs.remove('remembered_email');
                                        await prefs.remove('remembered_password');
                                      }
                                    } catch (_) {}
                                  },
                                  borderRadius: BorderRadius.circular(6),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        SizedBox(
                                          width: 24,
                                          height: 24,
                                          child: Checkbox(
                                            value: _rememberMe,
                                            activeColor: const Color(0xFF6366F1),
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            onChanged: (val) async {
                                              final newVal = val ?? false;
                                              setState(() {
                                                _rememberMe = newVal;
                                              });
                                              try {
                                                final prefs = await SharedPreferences.getInstance();
                                                await prefs.setBool('remember_me_state', newVal);
                                                if (!newVal) {
                                                  await prefs.remove('remembered_email');
                                                  await prefs.remove('remembered_password');
                                                }
                                              } catch (_) {}
                                            },
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          'Remember me',
                                          style: GoogleFonts.dmSans(
                                            fontSize: 12,
                                            color: isDark
                                                ? const Color(0xFFCBD5E1)
                                                : const Color(0xFF475569),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () => context.go('/forgot-password'),
                                  style: TextButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: Text(
                                    'Forgot Password?',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: const Color(0xFF4F46E5),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 24),
                            // Login Button
                            _buildPrimaryButton(
                              label: widget.submitButtonLabelOverride ?? 'Login',
                              icon: Icons.arrow_forward,
                              isLoading: isLoading,
                              onPressed: _handlePasswordLogin,
                            ),
                          ] else ...[
                            // OTP Form details
                            const SizedBox(height: 12),
                            Text(
                              'Click below to send a secure one-time passcode to your email.',
                              style: GoogleFonts.dmSans(
                                fontSize: 13,
                                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                              ),
                            ),
                            const SizedBox(height: 24),
                            _buildPrimaryButton(
                              label: 'Send OTP to Email',
                              icon: Icons.mail_outline,
                              isLoading: _isSendingOtp,
                              onPressed: _handleSendOtp,
                            ),
                          ],
                        ],

                        if (!mfaRequired) ...[
                          const SizedBox(height: 18),
                          Row(
                            children: [
                              Expanded(
                                child: Divider(
                                  height: 1,
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.14)
                                      : const Color(0xFFE2E8F0),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                child: Text(
                                  'Or continue with',
                                  style: GoogleFonts.dmSans(
                                    fontSize: 12,
                                    color: isDark
                                        ? const Color(0xFF94A3B8)
                                        : const Color(0xFF64748B),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Divider(
                                  height: 1,
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.14)
                                      : const Color(0xFFE2E8F0),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          OutlinedButton(
                            onPressed: _checkingGoogle ? null : _signInWithGoogle,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: isDark
                                  ? Colors.white
                                  : const Color(0xFF0F172A),
                              backgroundColor: isDark
                                  ? const Color(0xFF1E293B).withValues(alpha: 0.65)
                                  : Colors.white,
                              side: BorderSide(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.2)
                                    : const Color(0xFFCBD5E1),
                              ),
                              minimumSize: const Size.fromHeight(48),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: _checkingGoogle
                                ? SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: isDark
                                          ? Colors.white
                                          : const Color(0xFF4F46E5),
                                    ),
                                  )
                                : Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Container(
                                        width: 22,
                                        height: 22,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF1F5F9),
                                          borderRadius:
                                              BorderRadius.circular(99),
                                          border: Border.all(
                                            color: const Color(0xFFE2E8F0),
                                          ),
                                        ),
                                        child: const Text(
                                          'G',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 13.5,
                                            color: Color(0xFF4285F4),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Flexible(
                                        child: Text(
                                          widget.googleButtonLabelOverride ??
                                              (widget.isAdmin
                                                  ? 'Sign in with Google (Admin Account)'
                                                  : 'Sign in with Google'),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.dmSans(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: isDark
                                                ? Colors.white
                                                    .withValues(alpha: 0.94)
                                                : const Color(0xFF1E293B),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ],

                        const SizedBox(height: 24),
                        Center(
                          child: Column(
                            children: [
                              const ContactAdministratorLink(
                                isMobile: false,
                                prefixText: "Don't have an account? ",
                                contactRoute: '/contact',
                              ),
                              const SizedBox(height: 12),
                              TextButton.icon(
                                onPressed: () => context.go('/contact'),
                                icon: const Icon(Icons.mail_outline, size: 14, color: Color(0xFF4F46E5)),
                                label: Text(
                                  'Contact Us / Submit Query',
                                  style: GoogleFonts.dmSans(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: const Color(0xFF4F46E5),
                                  ),
                                ),
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    side: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                                  ),
                                ),
                              ),
                              if ((widget.showActivateInstituteLink ?? widget.isAdmin) &&
                                  !TenantDomainService.instance.isTenantDomain) ...[
                                const SizedBox(height: 10),
                                TextButton(
                                  onPressed: () => context.go('/activate-institute-admin'),
                                  child: Text(
                                    'Activate Invited Institute',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: const Color(0xFF0F766E),
                                    ),
                                  ),
                                ),
                              ],
                              if (widget.footerWidgetOverride != null) ...[
                                const SizedBox(height: 14),
                                widget.footerWidgetOverride!,
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.security_outlined,
                        size: 14,
                        color: isMobile
                            ? Colors.white38
                            : const Color(0xFF94A3B8),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        widget.footerCopyrightOverride ??
                            'Institute ERP © 2025. All rights reserved.',
                        style: GoogleFonts.dmSans(
                          fontSize: 11,
                          color: (isMobile || isDark)
                              ? Colors.white38
                              : const Color(0xFF94A3B8),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInputLabel(String label) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Text(
      label,
      style: GoogleFonts.outfit(
        fontSize: 13,
        fontWeight: FontWeight.bold,
        color: isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B),
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    bool obscureText = false,
    Widget? suffixIcon,
    TextInputType? keyboardType,
    TextInputAction? textInputAction,
    void Function(String)? onFieldSubmitted,
    FocusNode? focusNode,
    Iterable<String>? autofillHints,
    String? Function(String?)? validator,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return TextFormField(
      controller: controller,
      focusNode: focusNode,
      obscureText: obscureText,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      onFieldSubmitted: onFieldSubmitted,
      autofillHints: autofillHints,
      validator: validator,
      style: GoogleFonts.dmSans(
        fontSize: 14,
        color: isDark ? Colors.white : const Color(0xFF0F172A),
      ),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: GoogleFonts.dmSans(color: const Color(0xFF94A3B8), fontSize: 13),
        prefixIcon: Icon(icon, color: const Color(0xFF94A3B8), size: 18),
        suffixIcon: suffixIcon,
        filled: true,
        fillColor: isDark ? const Color(0xFF0F172A) : Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
              color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
              color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF6366F1), width: 1.5),
        ),
        errorStyle: const TextStyle(color: Color(0xFFFF5252), fontSize: 11),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
    );
  }

  Widget _buildMethodSelector() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Divider(
                color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
              ),
            ),
            Flexible(
              flex: 3,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  'Choose Login Method',
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                  ),
                ),
              ),
            ),
            Expanded(
              child: Divider(
                color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _activeTab = 0),
                child: Container(
                  height: 48,
                  decoration: BoxDecoration(
                    color: _activeTab == 0
                        ? (isDark
                            ? const Color(0xFF312E81).withValues(alpha: 0.45)
                            : const Color(0xFFEEF2FF))
                        : (isDark ? const Color(0xFF0F172A) : Colors.white),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _activeTab == 0
                          ? const Color(0xFF6366F1)
                          : (isDark
                              ? const Color(0xFF334155)
                              : const Color(0xFFE2E8F0)),
                      width: 1.5,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.lock_outline,
                            size: 16,
                            color: _activeTab == 0
                                ? (isDark
                                    ? const Color(0xFFA5B4FC)
                                    : const Color(0xFF6366F1))
                                : (isDark
                                    ? const Color(0xFF94A3B8)
                                    : const Color(0xFF64748B)),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Password Login',
                            style: GoogleFonts.dmSans(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: _activeTab == 0
                                  ? (isDark
                                      ? const Color(0xFFC7D2FE)
                                      : const Color(0xFF6366F1))
                                  : (isDark
                                      ? const Color(0xFF94A3B8)
                                      : const Color(0xFF64748B)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _activeTab = 1),
                child: Container(
                  height: 48,
                  decoration: BoxDecoration(
                    color: _activeTab == 1
                        ? (isDark
                            ? const Color(0xFF312E81).withValues(alpha: 0.45)
                            : const Color(0xFFEEF2FF))
                        : (isDark ? const Color(0xFF0F172A) : Colors.white),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _activeTab == 1
                          ? const Color(0xFF6366F1)
                          : (isDark
                              ? const Color(0xFF334155)
                              : const Color(0xFFE2E8F0)),
                      width: 1.5,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.mail_outline,
                            size: 16,
                            color: _activeTab == 1
                                ? (isDark
                                    ? const Color(0xFFA5B4FC)
                                    : const Color(0xFF6366F1))
                                : (isDark
                                    ? const Color(0xFF94A3B8)
                                    : const Color(0xFF64748B)),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            widget.otpTabLabelOverride ?? 'OTP Login',
                            style: GoogleFonts.dmSans(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: _activeTab == 1
                                  ? (isDark
                                      ? const Color(0xFFC7D2FE)
                                      : const Color(0xFF6366F1))
                                  : (isDark
                                      ? const Color(0xFF94A3B8)
                                      : const Color(0xFF64748B)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPrimaryButton({
    required String label,
    required IconData icon,
    required bool isLoading,
    required VoidCallback onPressed,
  }) {
    return ElevatedButton(
      onPressed: isLoading ? null : onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF6366F1),
        foregroundColor: Colors.white,
        elevation: 0,
        minimumSize: const Size(double.infinity, 48),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      child: isLoading
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation(Colors.white),
              ),
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 16),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildFallbackIllustration(String defaultUrl, {required double imageHeight}) {
    final isAsset = defaultUrl.startsWith('assets/');
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: isAsset
          ? Image.asset(
              defaultUrl,
              width: double.infinity,
              height: imageHeight,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) {
                return Container(
                  width: double.infinity,
                  height: imageHeight,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.image_outlined,
                      color: Colors.white30,
                      size: 64,
                    ),
                  ),
                );
              },
            )
          : Image.network(
              defaultUrl,
              width: double.infinity,
              height: imageHeight,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) {
                return Container(
                  width: double.infinity,
                  height: imageHeight,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.image_outlined,
                      color: Colors.white30,
                      size: 64,
                    ),
                  ),
                );
              },
            ),
    );
  }
}
