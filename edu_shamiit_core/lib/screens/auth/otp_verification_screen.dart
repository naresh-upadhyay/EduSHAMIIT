import 'dart:math';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:async';
import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/providers/auth_provider.dart';
import 'package:edu_shamiit_core/providers/role_provider.dart';
import 'package:edu_shamiit_core/services/tenant_domain_service.dart';

class OtpLoginResult {
  final bool success;
  final bool mfaRequired;
  final String? error;
  final String? redirectRoute;

  const OtpLoginResult({
    required this.success,
    this.mfaRequired = false,
    this.error,
    this.redirectRoute,
  });
}

class SharedOtpVerificationScreen extends ConsumerStatefulWidget {
  final String email;
  final bool isLogin;
  final UserRole? role;
  final bool isAdmin;
  final String? systemName;
  final String? systemTagline;
  final String? systemLogo;
  final String? illustrationUrl;
  final String authApiPrefix;
  final String loginRoute;
  final String resetPasswordRoute;
  final Future<OtpLoginResult> Function(String email, String otp)?
      onVerifyLoginOtp;

  const SharedOtpVerificationScreen({
    super.key,
    required this.email,
    this.isLogin = false,
    this.role,
    this.isAdmin = false,
    this.systemName,
    this.systemTagline,
    this.systemLogo,
    this.illustrationUrl,
    this.authApiPrefix = '/auth',
    this.loginRoute = '/login',
    this.resetPasswordRoute = '/reset-password',
    this.onVerifyLoginOtp,
  });

  @override
  ConsumerState<SharedOtpVerificationScreen> createState() =>
      _SharedOtpVerificationScreenState();
}

class _SharedOtpVerificationScreenState
    extends ConsumerState<SharedOtpVerificationScreen>
    with SingleTickerProviderStateMixin {
  final List<TextEditingController> _controllers =
      List.generate(6, (_) => TextEditingController());
  final List<FocusNode> _focusNodes = List.generate(6, (_) => FocusNode());
  bool _isLoading = false;
  int _remainingSeconds = 180; // 3 minutes
  bool _canResend = false;
  Timer? _timer;

  late AnimationController _shakeController;
  late Animation<double> _shakeAnimation;
  String? _errorMessage;
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    _shakeController = AnimationController(
      duration: const Duration(milliseconds: 450),
      vsync: this,
    );
    _shakeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _shakeController,
        curve: Curves.easeInOut,
      ),
    );
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    setState(() {
      _remainingSeconds = 180;
      _canResend = false;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) {
        setState(() {
          if (_remainingSeconds > 0) {
            _remainingSeconds--;
          } else {
            _canResend = true;
            _timer?.cancel();
          }
        });
      }
    });
  }

  String get _formattedTime {
    final minutes = _remainingSeconds ~/ 60;
    final seconds = _remainingSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  String get _otp => _controllers.map((c) => c.text).join();

  @override
  void dispose() {
    _timer?.cancel();
    _shakeController.dispose();
    for (var controller in _controllers) {
      controller.dispose();
    }
    for (var node in _focusNodes) {
      node.dispose();
    }
    super.dispose();
  }

  Future<void> _verifyOtp() async {
    if (_otp.length != 6) {
      setState(() {
        _errorMessage =
            'Please enter the complete 6-digit OTP code sent to your email.';
        _hasError = true;
      });
      _shakeController.forward(from: 0.0);
      _showSnackBar(
        'Please enter complete 6-digit OTP code',
        const Color(0xFFD97706),
        icon: Icons.warning_amber_rounded,
      );
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _hasError = false;
    });

    final prefix = widget.authApiPrefix.startsWith('/')
        ? widget.authApiPrefix
        : '/${widget.authApiPrefix}';

    try {
      if (widget.isLogin) {
        if (widget.onVerifyLoginOtp != null) {
          final res = await widget.onVerifyLoginOtp!(widget.email, _otp);
          if (!mounted) return;
          if (res.success) {
            context.go(res.redirectRoute ?? '/platform/dashboard');
            return;
          }
          if (res.mfaRequired) {
            context.go(widget.loginRoute);
            return;
          }
          final errorMsg = (res.error != null && res.error!.isNotEmpty)
              ? res.error!
              : 'The verification code you entered is invalid. Please check your email and try again.';
          setState(() {
            _errorMessage = errorMsg;
            _hasError = true;
          });
          _shakeController.forward(from: 0.0);
          _showSnackBar(
            errorMsg,
            const Color(0xFFDC2626),
            icon: Icons.error_outline_rounded,
          );
          _clearOtp();
          return;
        }

        final success = await ref.read(authProvider.notifier).signInWithOtp(
              email: widget.email,
              otp: _otp,
              role: widget.role,
            );

        if (!mounted) return;

        if (success) {
          if (widget.isAdmin) {
            context.go('/dashboard');
          } else {
            final userRole = ref.read(authProvider).role;
            if (userRole == UserRole.teacher) {
              context.go('/teacher/dashboard');
            } else {
              context.go('/student/dashboard');
            }
          }
        } else {
          final authState = ref.read(authProvider);
          if (authState.mfaRequired) {
            context.go(widget.loginRoute);
            return;
          }
          final rawError = authState.error;
          final errorMsg = (rawError != null && rawError.isNotEmpty)
              ? rawError
              : 'The verification code you entered is invalid. Please check your email and try again.';

          setState(() {
            _errorMessage = errorMsg;
            _hasError = true;
          });
          _shakeController.forward(from: 0.0);
          _showSnackBar(
            errorMsg,
            const Color(0xFFDC2626),
            icon: Icons.error_outline_rounded,
          );
          _clearOtp();
        }
      } else {
        final response = await http.post(
          Uri.parse('${AppConfig.apiBaseUrl}$prefix/verify-otp'),
          headers: {
            'Content-Type': 'application/json',
            ...TenantDomainService.instance.tenantHeaders,
          },
          body: jsonEncode({
            'identifier': widget.email,
            'otp': _otp,
          }),
        );

        final data = jsonDecode(response.body);

        if (!mounted) return;

        if (data['success'] == true) {
          context.go(
            widget.resetPasswordRoute,
            extra: {
              'email': widget.email,
              'otp': _otp,
              'authApiPrefix': widget.authApiPrefix,
              'loginRoute': widget.loginRoute,
            },
          );
        } else {
          final errorMsg = data['detail'] ??
              'The 6-digit OTP code entered is incorrect. Please check your email and try again.';
          setState(() {
            _errorMessage = errorMsg;
            _hasError = true;
          });
          _shakeController.forward(from: 0.0);
          _showSnackBar(
            errorMsg,
            const Color(0xFFDC2626),
            icon: Icons.error_outline_rounded,
          );
          _clearOtp();
        }
      }
    } catch (e) {
      if (!mounted) return;
      const errorMsg =
          'Network connection error. Please verify your connection and try again.';
      setState(() {
        _errorMessage = errorMsg;
        _hasError = true;
      });
      _shakeController.forward(from: 0.0);
      _showSnackBar(
        errorMsg,
        const Color(0xFFDC2626),
        icon: Icons.wifi_off_rounded,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _resendOtp() async {
    if (!_canResend) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _hasError = false;
    });

    try {
      final path = widget.isLogin ? 'send-login-otp' : 'send-otp';
      final prefix = widget.authApiPrefix.startsWith('/')
          ? widget.authApiPrefix
          : '/${widget.authApiPrefix}';
      final response = await http.post(
        Uri.parse('${AppConfig.apiBaseUrl}$prefix/$path'),
        headers: {
          'Content-Type': 'application/json',
          ...TenantDomainService.instance.tenantHeaders,
        },
        body: jsonEncode({
          'identifier': widget.email,
        }),
      );

      final data = jsonDecode(response.body);

      if (!mounted) return;

      if (data['success'] == true) {
        setState(() {
          _errorMessage = null;
          _hasError = false;
        });
        _showSnackBar(
          'A fresh 6-digit OTP code has been sent to your email',
          const Color(0xFF16A34A),
          icon: Icons.mark_email_read_outlined,
        );
        _startTimer();
      } else {
        final errorMsg =
            data['detail'] ?? 'Failed to resend OTP. Please try again.';
        setState(() {
          _errorMessage = errorMsg;
          _hasError = true;
        });
        _showSnackBar(
          errorMsg,
          const Color(0xFFDC2626),
          icon: Icons.error_outline_rounded,
        );
      }
    } catch (e) {
      if (!mounted) return;
      const errorMsg = 'Network connection error. Please try again.';
      setState(() {
        _errorMessage = errorMsg;
        _hasError = true;
      });
      _showSnackBar(
        errorMsg,
        const Color(0xFFDC2626),
        icon: Icons.wifi_off_rounded,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  void _clearOtp() {
    for (var controller in _controllers) {
      controller.clear();
    }
    if (_focusNodes.isNotEmpty) {
      _focusNodes[0].requestFocus();
    }
  }

  void _showSnackBar(String message, Color backgroundColor,
      {IconData icon = Icons.info_outline}) {
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(icon, color: Colors.white, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: GoogleFonts.dmSans(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: backgroundColor,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        elevation: 6,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.of(context).size.width >= 900;

    return Scaffold(
      backgroundColor:
          isDesktop ? const Color(0xFFF8FAFC) : const Color(0xFF0F1026),
      body: isDesktop
          ? LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints:
                        BoxConstraints(minHeight: constraints.maxHeight),
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Color(0xFF1B1D3A), // Left side background fallback
                            Color(0xFFF8FAFC), // Right side background fallback
                          ],
                          stops: [0.4545, 0.4545],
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
                            child: _buildRightForm(isMobile: false),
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
              child: Center(
                child: SingleChildScrollView(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildMobileHeader(),
                        const SizedBox(height: 24),
                        _buildRightForm(isMobile: true),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildMobileHeader() {
    final logoUrl = widget.systemLogo;
    final name = widget.systemName ?? 'Institute ERP';
    return Column(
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
                return const Icon(
                  Icons.shield_outlined,
                  color: Color(0xFF818CF8),
                  size: 32,
                );
              },
            ),
          )
        else
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Image.asset(
              'assets/images/shamiit_logo.png',
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const Icon(
                Icons.shield_outlined,
                color: Color(0xFF818CF8),
                size: 32,
              ),
            ),
          ),
        const SizedBox(height: 16),
        Text(
          name,
          style: GoogleFonts.outfit(
            fontSize: 24,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          widget.systemTagline ??
              (widget.systemName != null
                  ? 'Secure Identity & Access Control.'
                  : 'Smart Management. Better Education.'),
          style: GoogleFonts.outfit(
            fontSize: 12,
            color: Colors.white60,
          ),
        ),
      ],
    );
  }

  Widget _buildLeftBanner({bool isMobile = false}) {
    final logoUrl = widget.systemLogo;
    final name = widget.systemName ?? 'Institute ERP';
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
            child: Row(
              children: [
                if (logoUrl != null && logoUrl.isNotEmpty)
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Image.network(
                      AppConfig.resolveUrl(logoUrl),
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stackTrace) {
                        return const Icon(
                          Icons.shield_outlined,
                          color: Color(0xFF818CF8),
                          size: 24,
                        );
                      },
                    ),
                  )
                else
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Image.asset(
                      'assets/images/shamiit_logo.png',
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const Icon(
                        Icons.shield_outlined,
                        color: Color(0xFF818CF8),
                        size: 24,
                      ),
                    ),
                  ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: GoogleFonts.outfit(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      'Smart Management. Better Education.',
                      style: GoogleFonts.outfit(
                        fontSize: 10,
                        color: Colors.white60,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (!isMobile) ...[
            const SizedBox(height: 36),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RichText(
                    text: TextSpan(
                      style: GoogleFonts.outfit(
                        fontSize: 32,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                      children: const [
                        TextSpan(text: 'Verify Your '),
                        TextSpan(
                          text: 'OTP',
                          style: TextStyle(color: Color(0xFF818CF8)),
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
                    'Enter the one-time verification passcode sent to your registered email address to verify your identity.',
                    style: GoogleFonts.dmSans(
                      fontSize: 14,
                      color: Colors.white60,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 36),
            // 3D Reset password illustration (dynamic with fallback)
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
                    final imageHeight =
                        (screenHeight * 0.35).clamp(200.0, 380.0);
                    final imageUrl = widget.illustrationUrl ?? '';
                    if (imageUrl.isNotEmpty) {
                      return Image.network(
                        AppConfig.resolveUrl(imageUrl),
                        width: double.infinity,
                        height: imageHeight,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) =>
                            _buildFallbackIllustration(
                                'assets/images/reset_password_illustration.png',
                                imageHeight: imageHeight),
                      );
                    }
                    return _buildFallbackIllustration(
                        'assets/images/reset_password_illustration.png',
                        imageHeight: imageHeight);
                  },
                ),
              ),
            ),
            const SizedBox(height: 36),
            // Bottom trusted banner
            Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              child: Container(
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
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRightForm({bool isMobile = false}) {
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
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: isMobile
                          ? Colors.white.withValues(alpha: 0.12)
                          : Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: isMobile
                            ? Colors.white.withValues(alpha: 0.2)
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.language_outlined,
                            size: 14,
                            color: isMobile ? Colors.white70 : Colors.black54),
                        const SizedBox(width: 6),
                        Text(
                          'English',
                          style: GoogleFonts.dmSans(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: isMobile ? Colors.white70 : Colors.black54,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(Icons.keyboard_arrow_down,
                            size: 14,
                            color: isMobile ? Colors.white70 : Colors.black54),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: isMobile
                          ? Colors.white.withValues(alpha: 0.12)
                          : Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isMobile
                            ? Colors.white.withValues(alpha: 0.2)
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Icon(
                      Icons.wb_sunny_outlined,
                      size: 14,
                      color: isMobile ? Colors.white70 : Colors.black54,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              // Main Form Card
              Container(
                padding: EdgeInsets.all(isMobile ? 24 : 32),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black
                          .withValues(alpha: isMobile ? 0.25 : 0.04),
                      blurRadius: isMobile ? 25 : 24,
                      spreadRadius: isMobile ? 0 : 4,
                      offset: isMobile ? const Offset(0, 10) : Offset.zero,
                    ),
                  ],
                  border: Border.all(
                    color: const Color(0xFFF1F5F9),
                    width: 1.5,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Circular OTP Icon Header
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: const BoxDecoration(
                          color: Color(0xFFEEF2FF),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.lock_person_outlined,
                          color: Color(0xFF6366F1),
                          size: 32,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Center(
                      child: Text(
                        'Enter OTP',
                        style: GoogleFonts.outfit(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Center(
                      child: RichText(
                        textAlign: TextAlign.center,
                        text: TextSpan(
                          style: GoogleFonts.dmSans(
                            fontSize: 13,
                            color: const Color(0xFF64748B),
                            height: 1.4,
                          ),
                          children: [
                            const TextSpan(
                                text: 'We have sent a 6-digit OTP code to\n'),
                            TextSpan(
                              text: widget.email,
                              style: const TextStyle(
                                color: Color(0xFF4F46E5),
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    // In-Card Error Alert Banner
                    if (_errorMessage != null) ...[
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOut,
                        margin: const EdgeInsets.only(bottom: 20),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: const Color(0xFFFCA5A5), width: 1.2),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFEF4444)
                                  .withValues(alpha: 0.08),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(5),
                              decoration: const BoxDecoration(
                                color: Color(0xFFFEE2E2),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.error_outline_rounded,
                                color: Color(0xFFDC2626),
                                size: 18,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Incorrect Code',
                                    style: GoogleFonts.outfit(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: const Color(0xFF991B1B),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _errorMessage!,
                                    style: GoogleFonts.dmSans(
                                      fontSize: 12,
                                      color: const Color(0xFFB91C1C),
                                      height: 1.35,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            InkWell(
                              onTap: () {
                                setState(() {
                                  _errorMessage = null;
                                  _hasError = false;
                                });
                              },
                              borderRadius: BorderRadius.circular(16),
                              child: const Padding(
                                padding: EdgeInsets.all(2),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 16,
                                  color: Color(0xFF991B1B),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    // OTP Inputs
                    _buildOtpGrid(),
                    const SizedBox(height: 24),
                    // Resend Timer Info
                    Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            "Didn't receive OTP? ",
                            style: GoogleFonts.dmSans(
                              fontSize: 12,
                              color: const Color(0xFF64748B),
                            ),
                          ),
                          _canResend
                              ? TextButton(
                                  onPressed: _resendOtp,
                                  style: TextButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    minimumSize: Size.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: Text(
                                    'Resend OTP',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: const Color(0xFF4F46E5),
                                    ),
                                  ),
                                )
                              : Text(
                                  'Resend OTP in $_formattedTime',
                                  style: GoogleFonts.dmSans(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: const Color(0xFF475569),
                                  ),
                                ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    // Verify & Proceed Button
                    ElevatedButton(
                      onPressed: _isLoading ? null : _verifyOtp,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF6366F1),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        minimumSize: const Size(double.infinity, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _isLoading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                valueColor:
                                    AlwaysStoppedAnimation(Colors.white),
                              ),
                            )
                          : Text(
                              'Verify & Proceed',
                              style: GoogleFonts.dmSans(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                    ),
                    const SizedBox(height: 20),
                    // Back to Login Button
                    OutlinedButton.icon(
                      onPressed: () => context.go(widget.loginRoute),
                      icon: const Icon(Icons.arrow_back, size: 16),
                      label: Text(
                        'Back to Login',
                        style: GoogleFonts.dmSans(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF475569),
                        side: const BorderSide(color: Color(0xFFE2E8F0)),
                        minimumSize: const Size(double.infinity, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Row(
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
                    'Institute ERP © 2025. All rights reserved.',
                    style: GoogleFonts.dmSans(
                      fontSize: 11,
                      color: isMobile
                          ? Colors.white38
                          : const Color(0xFF94A3B8),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOtpGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final boxWidth = ((constraints.maxWidth - 40) / 6).clamp(36.0, 48.0);
        return AnimatedBuilder(
          animation: _shakeAnimation,
          builder: (context, child) {
            final shakeOffset = sin(_shakeAnimation.value * pi * 4) * 8.0;
            return Transform.translate(
              offset: Offset(shakeOffset, 0),
              child: child,
            );
          },
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(6, (index) {
              final isBoxActive = _controllers[index].text.isNotEmpty;
              return SizedBox(
                width: boxWidth,
                height: 48,
            child: TextFormField(
              controller: _controllers[index],
              focusNode: _focusNodes[index],
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              style: GoogleFonts.dmSans(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                color: _hasError
                    ? const Color(0xFFDC2626)
                    : const Color(0xFF0F172A),
              ),
              inputFormatters: [
                LengthLimitingTextInputFormatter(1),
                FilteringTextInputFormatter.digitsOnly,
              ],
              decoration: InputDecoration(
                filled: true,
                fillColor: _hasError
                    ? const Color(0xFFFEF2F2)
                    : (isBoxActive ? const Color(0xFFF8FAFC) : Colors.white),
                contentPadding: EdgeInsets.zero,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(
                    color: _hasError
                        ? const Color(0xFFEF4444)
                        : const Color(0xFFE2E8F0),
                    width: _hasError ? 1.5 : 1.0,
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(
                    color: _hasError
                        ? const Color(0xFFEF4444)
                        : const Color(0xFFE2E8F0),
                    width: _hasError ? 1.5 : 1.0,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(
                    color: _hasError
                        ? const Color(0xFFDC2626)
                        : const Color(0xFF6366F1),
                    width: 2.0,
                  ),
                ),
              ),
              onChanged: (value) {
                if (_hasError || _errorMessage != null) {
                  setState(() {
                    _hasError = false;
                    _errorMessage = null;
                  });
                }
                if (value.isNotEmpty) {
                  if (index < 5) {
                    _focusNodes[index + 1].requestFocus();
                  } else {
                    _focusNodes[index].unfocus();
                    _verifyOtp(); // Auto-verify on final digit
                  }
                } else {
                  if (index > 0) {
                    _focusNodes[index - 1].requestFocus();
                  }
                }
                setState(() {});
              },
            ),
          );
        }),
      ),
    );
      },
    );
  }

  Widget _buildFallbackIllustration(String defaultUrl,
      {required double imageHeight}) {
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
                      Icons.mark_email_unread_outlined,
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
                      Icons.mark_email_unread_outlined,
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
