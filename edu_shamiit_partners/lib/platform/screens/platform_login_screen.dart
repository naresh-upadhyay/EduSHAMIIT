import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';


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
  String? _otpError;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _totpCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final pAuth = ref.read(platformAuthProvider);
    if (pAuth.mfaRequired) {
      if (_totpCtrl.text.trim().length < 6) {
        showPlatformToast(context, 'Enter a valid 6-digit authenticator code or backup code', isError: true);
        return;
      }
      final ok = await ref.read(platformAuthProvider.notifier).verifyMfa(_totpCtrl.text.trim());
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
    final err = await ref.read(platformAuthProvider.notifier).sendLoginOtp(email);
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

  @override
  Widget build(BuildContext context) {
    final pAuth = ref.watch(platformAuthProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? [const Color(0xFF060913), const Color(0xFF0F172A), const Color(0xFF1E1B4B)]
                : [const Color(0xFFEEF2FF), const Color(0xFFF8FAFC), const Color(0xFFE0F2FE)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(
                  MediaQuery.sizeOf(context).width < 420 ? 14 : 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Container(
                  padding: EdgeInsets.all(
                      MediaQuery.sizeOf(context).width < 420 ? 18 : 28),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF0F172A) : Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.14),
                        blurRadius: 32,
                        offset: const Offset(0, 14),
                      ),
                    ],
                  ),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Builder(
                        builder: (context) {
                          final td = TenantDomainService.instance;
                          final brandTitle = (td.isPartnerDomain &&
                                  (td.companyName ?? '').isNotEmpty)
                              ? td.companyName!
                              : 'EduSHAMIIT Partners';
                          final brandEyebrow = (td.isPartnerDomain &&
                                  (td.partnerCode ?? '').isNotEmpty)
                              ? 'WHITE-LABEL PARTNER PORTAL • ${td.partnerCode}'
                              : 'EDUSHAMIIT PARTNERS CONSOLE';
                          return Row(
                            children: [
                              const BrandLogoBadge(
                                size: 42,
                                borderRadius: 12,
                                fallbackIcon: Icons.public_rounded,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      brandEyebrow,
                                      style: GoogleFonts.dmSans(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.2,
                                        color: Theme.of(context).colorScheme.primary,
                                      ),
                                    ),
                                    Text(
                                      brandTitle,
                                      style: GoogleFonts.outfit(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      Text(
                        pAuth.mfaRequired
                            ? 'Enter the 6-digit TOTP verification code from your authenticator app.'
                            : 'Private SaaS operations portal for Platform Owners and authorized internal staff.',
                        style: GoogleFonts.dmSans(
                          fontSize: 13,
                          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
                        ),
                      ),
                      const SizedBox(height: 20),
                      if ((_activeTab == 1 ? _otpError : pAuth.error) != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFEF4444).withValues(alpha: 0.4)),
                          ),
                          child: Text(
                            (_activeTab == 1 ? _otpError : pAuth.error)!,
                            style: GoogleFonts.dmSans(color: const Color(0xFFEF4444), fontSize: 12.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (!pAuth.mfaRequired) ...[
                        TextFormField(
                          controller: _emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          decoration: const InputDecoration(
                            labelText: 'Platform Staff Email',
                            prefixIcon: Icon(Icons.alternate_email_rounded),
                          ),
                          onChanged: (_) {
                            if (_otpError != null) setState(() => _otpError = null);
                          },
                          validator: (v) => (v == null || !v.contains('@')) ? 'Enter a valid email' : null,
                        ),
                        const SizedBox(height: 14),
                        LoginMethodSelector(
                          activeTab: _activeTab,
                          onChanged: (idx) => setState(() {
                            _activeTab = idx;
                            _otpError = null;
                          }),
                        ),
                        const SizedBox(height: 14),
                        if (_activeTab == 0) ...[
                          TextFormField(
                            controller: _passCtrl,
                            obscureText: _obscure,
                            decoration: InputDecoration(
                              labelText: 'Password',
                              prefixIcon: const Icon(Icons.lock_outline_rounded),
                              suffixIcon: IconButton(
                                icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility),
                                onPressed: () => setState(() => _obscure = !_obscure),
                              ),
                            ),
                            validator: (v) => (_activeTab == 0 && (v == null || v.isEmpty)) ? 'Password required' : null,
                            onFieldSubmitted: (_) => _submit(),
                          ),
                          const SizedBox(height: 6),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: () => context.go('/forgot-password'),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                'Forgot Password?',
                                style: GoogleFonts.dmSans(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                              ),
                            ),
                          ),
                        ] else ...[
                          Text(
                            'We will send a 6-digit one-time verification code to your registered email.',
                            style: GoogleFonts.dmSans(
                              fontSize: 12.5,
                              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ] else ...[
                        TextFormField(
                          controller: _totpCtrl,
                          maxLength: 16,
                          decoration: const InputDecoration(
                            counterText: '',
                            labelText: 'Authenticator TOTP or Backup Code',
                            hintText: '6-digit code or backup code',
                            prefixIcon: Icon(Icons.verified_user_outlined),
                          ),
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
                            child: const Text('Back to Password Login'),
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: ElevatedButton(
                          onPressed: (pAuth.isLoading || _sendingOtp) ? null : _submit,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Theme.of(context).colorScheme.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          child: (pAuth.isLoading || _sendingOtp)
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : Text(
                                  pAuth.mfaRequired
                                      ? 'Verify MFA & Sign In'
                                      : (_activeTab == 1
                                          ? 'Send OTP to Email'
                                          : 'Sign In to Platform Console'),
                                  style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 14),
                                ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Divider(),
                      const SizedBox(height: 8),
                      if (TenantDomainService.instance.isPartnerDomain)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.35)),
                          ),
                          child: Text(
                            'White-Label Partner Portal • ${(TenantDomainService.instance.companyName ?? '').isNotEmpty ? TenantDomainService.instance.companyName! : 'Dedicated Partner Console'}',
                            style: GoogleFonts.dmSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isDark ? const Color(0xFF6EE7B7) : const Color(0xFF065F46),
                            ),
                          ),
                        )
                      else if (TenantDomainService.instance.isTenantDomain)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.4)),
                          ),
                          child: Text(
                            'Note: This domain is registered as an institute portal. Use your dedicated Partners domain for platform operations.',
                            style: GoogleFonts.dmSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF92400E),
                            ),
                          ),
                        )
                      else
                        Center(
                          child: Text(
                            'Dedicated Multi-Tenant SaaS Partner Control Plane',
                            style: GoogleFonts.dmSans(
                              fontSize: 11.5,
                              color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}
