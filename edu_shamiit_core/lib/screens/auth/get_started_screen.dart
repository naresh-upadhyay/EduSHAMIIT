import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/providers/public_website_config.dart';
import 'package:edu_shamiit_core/services/tenant_domain_service.dart';
import 'package:edu_shamiit_core/utils/js_helper.dart';
import 'package:edu_shamiit_core/widgets/public_brand_widgets.dart';
import 'package:edu_shamiit_core/widgets/public_drawer.dart';
import 'package:edu_shamiit_core/widgets/public_footer.dart';

class SharedGetStartedScreen extends StatefulWidget {
  final String? systemName;
  final String? systemLogo;
  final PublicWebsiteConfig? websiteConfig;
  final String? initialPlanCode;

  const SharedGetStartedScreen({
    super.key,
    this.systemName,
    this.systemLogo,
    this.websiteConfig,
    this.initialPlanCode,
  });

  @override
  State<SharedGetStartedScreen> createState() => _SharedGetStartedScreenState();
}

class _SharedGetStartedScreenState extends State<SharedGetStartedScreen> {
  final _scrollController = ScrollController();
  int _currentStep = 0;
  bool _isLoading = false;
  bool _isLoadingPlans = true;
  String? _plansError;

  // Step 1: Basic Info Form Controllers
  final _basicFormKey = GlobalKey<FormState>();
  final _fullNameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _otpController = TextEditingController();
  bool _sendingOtp = false;
  bool _verifyingOtp = false;
  bool _otpSent = false;
  bool _emailVerified = false;
  String _emailVerifiedFor = '';
  String _otpVerificationToken = '';
  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;
  bool _agreeToTerms = true;

  // Step 2: Institute Info Form Controllers
  final _instituteFormKey = GlobalKey<FormState>();
  final _instituteNameController = TextEditingController();
  final _instituteAddressController = TextEditingController();
  final _institutePhoneController = TextEditingController();
  final _domainController = TextEditingController();
  String _selectedBoard = 'CBSE';
  final List<String> _boards = ['CBSE', 'ICSE', 'State Board', 'IB', 'Cambridge (IGCSE)', 'Other'];
  String _selectedInstituteType = 'School';
  final List<String> _instituteTypes = ['School', 'College', 'Institute', 'University', 'Coaching / Academy'];
  bool _checkingAvail = false;
  Map<String, dynamic>? _availability;

  // Step 3: Plan & Payment Controllers
  List<dynamic> _plans = [];
  String _selectedPlanCode = 'premium';
  String _billingCycle = 'yearly'; // 'yearly' or 'trial'
  String _paymentMethod = 'upi'; // 'upi', 'card', 'netbanking'
  int _selectedUsers = 250;
  final _couponController = TextEditingController();
  bool _validatingCoupon = false;
  String _appliedCouponCode = '';
  double _couponDiscount = 0.0;
  Map<String, dynamic>? _onboardResult;

  // Payment Details Controllers
  final _paymentFormKey = GlobalKey<FormState>();
  final _upiIdController = TextEditingController();
  final _cardNumberController = TextEditingController();
  final _cardExpiryController = TextEditingController();
  final _cardCvvController = TextEditingController();
  String _selectedBank = 'State Bank of India';
  final List<String> _banks = [
    'State Bank of India',
    'HDFC Bank',
    'ICICI Bank',
    'Axis Bank',
    'Punjab National Bank'
  ];

  @override
  void initState() {
    super.initState();
    if (widget.initialPlanCode != null && widget.initialPlanCode!.trim().isNotEmpty) {
      _selectedPlanCode = widget.initialPlanCode!.trim();
    }
    _fetchPlans();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _fullNameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _otpController.dispose();
    _couponController.dispose();

    _instituteNameController.dispose();
    _instituteAddressController.dispose();
    _institutePhoneController.dispose();
    _domainController.dispose();

    _upiIdController.dispose();
    _cardNumberController.dispose();
    _cardExpiryController.dispose();
    _cardCvvController.dispose();
    super.dispose();
  }

  Map<String, dynamic>? get _activePlan {
    if (_plans.isEmpty) return null;
    for (final p in _plans) {
      if ('${p['code']}'.toLowerCase() == _selectedPlanCode.toLowerCase()) {
        return Map<String, dynamic>.from(p as Map);
      }
    }
    return Map<String, dynamic>.from(_plans.first as Map);
  }

  Future<void> _fetchPlans() async {
    if (mounted) {
      setState(() {
        _isLoadingPlans = true;
        _plansError = null;
      });
    }
    try {
      final pid = TenantDomainService.instance.partnerId?.trim() ?? '';
      final host = Uri.base.host.trim();
      final uri = Uri.parse('${AppConfig.apiBaseUrl}/public/plans').replace(
        queryParameters: {
          if (pid.isNotEmpty) 'partner_id': pid,
          if (host.isNotEmpty) 'host': host,
        },
      );
      final response = await http.get(uri, headers: TenantDomainService.instance.tenantHeaders);
      if (response.statusCode == 200) {
        final body = json.decode(response.body);
        final loaded = (body['data']?['plans'] as List?) ?? [];
        if (loaded.isEmpty) {
          throw Exception('No active subscription plans returned by server');
        }
        if (mounted) {
          final hasSelected = loaded.any((p) => '${p['code']}'.toLowerCase() == _selectedPlanCode.toLowerCase());
          final firstPlan = Map<String, dynamic>.from(loaded.first as Map);
          setState(() {
            _plans = loaded;
            if (!hasSelected) {
              _selectedPlanCode = '${firstPlan['code'] ?? 'premium'}';
            }
            final plan = _activePlan ?? firstPlan;
            final maxU = (plan['max_users'] as num?)?.toInt() ?? 500;
            _selectedUsers = _selectedUsers.clamp(50, maxU > 50 ? maxU : 50);
            _plansError = null;
            _isLoadingPlans = false;
          });
        }
      } else {
        throw Exception('Server returned ${response.statusCode}');
      }
    } catch (e) {
      debugPrint('Error fetching plans: $e');
      if (mounted) {
        setState(() {
          _plans = [];
          _plansError = 'Unable to load subscription plans from the server. Please check your connection and retry.';
          _isLoadingPlans = false;
        });
      }
    }
  }

  Future<void> _checkAvailability() async {
    setState(() => _checkingAvail = true);
    try {
      final host = Uri.base.host.trim();
      final uri = Uri.parse('${AppConfig.apiBaseUrl}/public/institutes/check-availability').replace(
        queryParameters: {
          'name': _instituteNameController.text.trim(),
          'admin_email': _emailController.text.trim(),
          'subdomain': _domainController.text.trim(),
          if (host.isNotEmpty) 'host': host,
        },
      );
      final res = await http.get(uri, headers: TenantDomainService.instance.tenantHeaders);
      if (res.statusCode == 200) {
        final parsed = json.decode(res.body);
        if (parsed is Map && parsed['data'] is Map && mounted) {
          final data = Map<String, dynamic>.from(parsed['data'] as Map);
          setState(() {
            _availability = data;
            if (_domainController.text.trim().isEmpty && '${data['suggested_domain'] ?? ''}'.isNotEmpty) {
              _domainController.text = '${data['suggested_domain']}';
            }
          });
        }
      }
    } catch (_) {
      // ignore transient check failure
    } finally {
      if (mounted) setState(() => _checkingAvail = false);
    }
  }

  double _calculateBaseSubtotal() {
    if (_billingCycle == 'trial') return 0.0;
    final plan = _activePlan;
    if (plan == null) return 0.0;
    final discPct = (plan['discount_percent'] as num?)?.toDouble() ?? 0.0;
    final perUserDay = (plan['price_per_user_per_day'] as num?)?.toDouble() ?? 0.0;
    if (perUserDay > 0) {
      return double.parse((perUserDay * _selectedUsers * 365 * (1.0 - discPct / 100.0)).toStringAsFixed(2));
    }
    final rawYear = ((plan['price_per_year'] as num?) ?? 0.0).toDouble();
    return double.parse((rawYear * (1.0 - discPct / 100.0)).toStringAsFixed(2));
  }

  double _calculateTaxAmount() {
    if (_billingCycle == 'trial') return 0.0;
    final net = (_calculateBaseSubtotal() - _couponDiscount).clamp(0.0, double.infinity);
    return double.parse((net * 0.18).toStringAsFixed(2));
  }

  double _calculateAmount() {
    if (_billingCycle == 'trial') return 0.0;
    final net = (_calculateBaseSubtotal() - _couponDiscount).clamp(0.0, double.infinity);
    return double.parse((net + _calculateTaxAmount()).toStringAsFixed(2));
  }

  Future<void> _sendEmailOtp() async {
    final email = _emailController.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      _showErrorSnackBar('Enter a valid administrator email before requesting OTP.');
      return;
    }
    setState(() => _sendingOtp = true);
    try {
      final pid = TenantDomainService.instance.partnerId?.trim() ?? '';
      final host = Uri.base.host.trim();
      final res = await http.post(
        Uri.parse('${AppConfig.apiBaseUrl}/public/institutes/send-otp'),
        headers: {'Content-Type': 'application/json', ...TenantDomainService.instance.tenantHeaders},
        body: json.encode({'email': email, if (pid.isNotEmpty) 'partner_id': pid, if (host.isNotEmpty) 'host': host}),
      );
      final parsed = json.decode(res.body);
      if (res.statusCode == 200 && parsed['success'] == true) {
        if (!mounted) return;
        setState(() {
          _otpSent = true;
          _emailVerified = false;
          _otpVerificationToken = '';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Verification OTP sent to your email address.')),
        );
      } else {
        _showErrorSnackBar((parsed['detail'] ?? 'Could not send OTP').toString());
      }
    } catch (_) {
      _showErrorSnackBar('Failed to send email OTP. Check your network.');
    } finally {
      if (mounted) setState(() => _sendingOtp = false);
    }
  }

  Future<void> _verifyEmailOtp() async {
    final email = _emailController.text.trim();
    final otp = _otpController.text.trim();
    if (otp.length < 6) {
      _showErrorSnackBar('Enter the 6-digit OTP code sent to your email.');
      return;
    }
    setState(() => _verifyingOtp = true);
    try {
      final pid = TenantDomainService.instance.partnerId?.trim() ?? '';
      final host = Uri.base.host.trim();
      final res = await http.post(
        Uri.parse('${AppConfig.apiBaseUrl}/public/institutes/verify-otp'),
        headers: {'Content-Type': 'application/json', ...TenantDomainService.instance.tenantHeaders},
        body: json.encode({
          'email': email,
          'otp_code': otp,
          if (pid.isNotEmpty) 'partner_id': pid,
          if (host.isNotEmpty) 'host': host,
        }),
      );
      final parsed = json.decode(res.body);
      if (res.statusCode == 200 && parsed['success'] == true) {
        final d = (parsed['data'] as Map?) ?? {};
        if (!mounted) return;
        setState(() {
          _emailVerified = true;
          _emailVerifiedFor = email.toLowerCase();
          _otpVerificationToken = '${d['otp_verification_token'] ?? ''}';
        });
      } else {
        _showErrorSnackBar((parsed['detail'] ?? 'OTP verification failed').toString());
      }
    } catch (_) {
      _showErrorSnackBar('Failed to verify OTP.');
    } finally {
      if (mounted) setState(() => _verifyingOtp = false);
    }
  }

  Future<void> _applyCouponCode() async {
    final code = _couponController.text.trim().toUpperCase();
    if (code.isEmpty) {
      setState(() {
        _appliedCouponCode = '';
        _couponDiscount = 0.0;
      });
      return;
    }
    setState(() => _validatingCoupon = true);
    try {
      final pid = TenantDomainService.instance.partnerId?.trim() ?? '';
      final host = Uri.base.host.trim();
      final res = await http.post(
        Uri.parse('${AppConfig.apiBaseUrl}/public/coupons/validate'),
        headers: {'Content-Type': 'application/json', ...TenantDomainService.instance.tenantHeaders},
        body: json.encode({
          'coupon_code': code,
          'plan_code': _selectedPlanCode,
          'subtotal': _calculateBaseSubtotal(),
          'email': _emailController.text.trim(),
          if (pid.isNotEmpty) 'partner_id': pid,
          if (host.isNotEmpty) 'host': host,
        }),
      );
      final parsed = json.decode(res.body);
      if (res.statusCode == 200 && parsed['success'] == true) {
        final d = (parsed['data'] as Map?) ?? {};
        if (!mounted) return;
        setState(() {
          _appliedCouponCode = '${d['code'] ?? code}';
          _couponDiscount = ((d['discount_applied'] as num?) ?? 0.0).toDouble();
        });
      } else {
        _showErrorSnackBar((parsed['detail'] ?? 'Invalid coupon code').toString());
      }
    } catch (_) {
      _showErrorSnackBar('Could not validate coupon code.');
    } finally {
      if (mounted) setState(() => _validatingCoupon = false);
    }
  }

  Future<void> _launchRazorpayForResult(Map<String, dynamic> onboardData) async {
    final instId = '${onboardData['institute_id'] ?? ''}'.trim();
    final invId = '${onboardData['invoice_id'] ?? ''}'.trim();
    if (instId.isEmpty || invId.isEmpty) return;

    final ordRes = await http.post(
      Uri.parse('${AppConfig.apiBaseUrl}/public/institutes/razorpay/create-order'),
      headers: {'Content-Type': 'application/json', ...TenantDomainService.instance.tenantHeaders},
      body: json.encode({'institute_id': instId, 'invoice_id': invId}),
    );
    if (ordRes.statusCode != 200) return;
    final ordData = (json.decode(ordRes.body)['data'] as Map?) ?? {};
    final keyId = '${ordData['key_id'] ?? ''}'.trim();
    final orderId = '${ordData['order_id'] ?? ''}'.trim();
    final amountPaise = (ordData['amount_paise'] as num?)?.toInt() ?? 0;
    if (keyId.isEmpty || orderId.isEmpty || amountPaise <= 0) return;

    final gwRes = await openRazorpayCheckout(
      keyId: keyId,
      orderId: orderId,
      amountPaise: amountPaise,
      currency: '${ordData['currency'] ?? 'INR'}',
      companyName: widget.systemName ?? 'EduSHAMIIT',
      description: 'Annual License • ${_instituteNameController.text.trim()}',
      prefillName: _fullNameController.text.trim(),
      prefillEmail: _emailController.text.trim(),
    );
    if (gwRes['status'] == 'success') {
      final verRes = await http.post(
        Uri.parse('${AppConfig.apiBaseUrl}/public/institutes/razorpay/verify-payment'),
        headers: {'Content-Type': 'application/json', ...TenantDomainService.instance.tenantHeaders},
        body: json.encode({
          'institute_id': instId,
          'invoice_id': invId,
          'razorpay_order_id': gwRes['razorpay_order_id'],
          'razorpay_payment_id': gwRes['razorpay_payment_id'],
          'razorpay_signature': gwRes['razorpay_signature'],
        }),
      );
      if (verRes.statusCode == 200 && mounted) {
        onboardData['status'] = 'active';
        onboardData['payment_required'] = false;
      }
    }
  }

  Future<void> _submitOnboarding() async {
    if (_billingCycle != 'trial' && !(_paymentFormKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() {
      _isLoading = true;
    });

    final pid = TenantDomainService.instance.partnerId?.trim() ?? '';
    final host = Uri.base.host.trim();
    final refSuffix = DateTime.now().millisecondsSinceEpoch.toString().substring(6);
    final payload = {
      'email': _emailController.text.trim(),
      'otp_verification_token': _otpVerificationToken,
      'password': _passwordController.text,
      'full_name': _fullNameController.text.trim(),
      'phone': _phoneController.text.trim(),
      'institute_name': _instituteNameController.text.trim(),
      'institute_address': _instituteAddressController.text.trim(),
      'institute_phone': _institutePhoneController.text.trim(),
      'board': _selectedBoard,
      'institute_type': _selectedInstituteType,
      if (_domainController.text.trim().isNotEmpty) 'custom_domain': _domainController.text.trim(),
      'plan_code': _selectedPlanCode,
      'max_users': _selectedUsers,
      'billing_cycle': _billingCycle,
      if (_appliedCouponCode.isNotEmpty) 'coupon_code': _appliedCouponCode,
      'payment_method': _billingCycle == 'trial' ? 'trial' : _paymentMethod,
      'payment_amount': _calculateAmount(),
      if (_billingCycle != 'trial')
        'payment_ref': _paymentMethod == 'upi' && _upiIdController.text.trim().isNotEmpty
            ? 'UPI-$refSuffix'
            : 'PAY-$refSuffix',
      if (pid.isNotEmpty) 'partner_id': pid,
      if (host.isNotEmpty) 'host': host,
    };

    try {
      final response = await http.post(
        Uri.parse('${AppConfig.apiBaseUrl}/public/institutes/onboard'),
        headers: {
          'Content-Type': 'application/json',
          ...TenantDomainService.instance.tenantHeaders,
        },
        body: json.encode(payload),
      );

      final data = json.decode(response.body);
      if (response.statusCode == 200 && data['success'] == true) {
        final onboardData = data['data'] is Map
            ? Map<String, dynamic>.from(data['data'] as Map)
            : <String, dynamic>{};
        if (onboardData['payment_required'] == true && _billingCycle != 'trial') {
          try {
            await _launchRazorpayForResult(onboardData);
          } catch (_) {
            // Gracefully advance to Step 4 pending_activation state with Retry button if gateway isn't configured
          }
        }
        if (!mounted) return;
        setState(() {
          _onboardResult = onboardData;
          _currentStep = 3; // Step 4 (Done)
        });
      } else {
        _showErrorSnackBar(
          (data['detail'] ?? 'Registration failed. Please check your details and try again.').toString(),
        );
      }
    } catch (e) {
      _showErrorSnackBar('Network error occurred. Please try again.');
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  void _showErrorSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.error_outline, color: Colors.white),
            const SizedBox(width: 12),
            Expanded(child: Text(message)),
          ],
        ),
        backgroundColor: const Color(0xFFEF4444),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 950;
    final name =
        PublicBrandHelper.brandName(widget.websiteConfig, widget.systemName);
    final resolvedLogo =
        PublicBrandHelper.brandLogo(widget.websiteConfig, widget.systemLogo);

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(70),
        child: PublicBrandNavbar(
          systemName: name,
          systemLogo: resolvedLogo,
          websiteConfig: widget.websiteConfig,
          showDesktopLinks: screenWidth >= 1150,
          currentPath: '/get-started',
        ),
      ),
      drawer: screenWidth >= 1150
          ? null
          : PublicDrawer(
              systemName: name,
              systemLogo: resolvedLogo,
              websiteConfig: widget.websiteConfig,
            ),
      body: SingleChildScrollView(
        controller: _scrollController,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: isDesktop ? 64 : 20,
                vertical: 40,
              ),
              child: isDesktop
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Left column
                        Expanded(
                          flex: 5,
                          child: _buildLeftInfoColumn(),
                        ),
                        const SizedBox(width: 60),
                        // Right column (Stepper Card)
                        Expanded(
                          flex: 6,
                          child: _buildRightStepperCard(name),
                        ),
                      ],
                    )
                  : Column(
                      children: [
                        _buildLeftInfoColumn(),
                        const SizedBox(height: 40),
                        _buildRightStepperCard(name),
                      ],
                    ),
            ),
            _buildFooter(screenWidth >= 1100, name),
          ],
        ),
      ),
    );
  }

  Widget _buildLeftInfoColumn() {
    final wc = widget.websiteConfig;
    final gs = wc?.getStarted ?? const <String, dynamic>{};
    final brandColor = PublicBrandHelper.primaryColor(wc);
    final name = PublicBrandHelper.brandName(wc, widget.systemName);
    final badgeText = gs['badge']?.toString().trim().isNotEmpty == true
        ? gs['badge'].toString()
        : 'Get Started in Minutes';
    final rawTitle = gs['title']?.toString().trim().isNotEmpty == true
        ? gs['title'].toString()
        : 'Let\'s Set Up Your\n\$name';
    final rawSubtitle = gs['subtitle']?.toString().trim().isNotEmpty == true
        ? gs['subtitle'].toString()
        : 'Create your account and take the first step towards smarter institute management with \$name. It\'s quick, easy, and guided end-to-end!';
    final whyTitle = gs['why_title']?.toString().trim().isNotEmpty == true
        ? gs['why_title'].toString()
        : 'Why Institutes Choose \$name';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: brandColor.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            PublicBrandHelper.resolveText(wc, badgeText, name),
            style: GoogleFonts.dmSans(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: brandColor,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          PublicBrandHelper.resolveText(wc, rawTitle, name),
          style: GoogleFonts.outfit(
            fontSize: 36,
            fontWeight: FontWeight.bold,
            color: const Color(0xFF0F172A),
            height: 1.2,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          PublicBrandHelper.resolveText(wc, rawSubtitle, name),
          style: GoogleFonts.dmSans(
            fontSize: 14,
            color: const Color(0xFF64748B),
            height: 1.6,
          ),
        ),
        const SizedBox(height: 32),
        // Institute Illustration
        Center(
          child: Image.asset(
            'assets/images/institute_building_illustration.png',
            width: 320,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) => Container(
              width: 320,
              height: 200,
              decoration: BoxDecoration(
                color: brandColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(16),
              ),
              child:
                  Icon(Icons.school, size: 80, color: brandColor),
            ),
          ),
        ),
        const SizedBox(height: 48),
        Text(
          PublicBrandHelper.resolveText(wc, whyTitle, name),
          style: GoogleFonts.outfit(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: const Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 24),
        _buildBenefitItem(Icons.verified_user_outlined, 'All-in-One Solution',
            'Manage all academic and administrative operations in one integrated platform.'),
        _buildBenefitItem(Icons.assignment_outlined, 'Save Time & Effort',
            'Automate repetitive tasks and streamline workflows to save valuable time.'),
        _buildBenefitItem(Icons.people_outline, 'Better Communication',
            'Enhance communication between teachers, students, and parents.'),
        _buildBenefitItem(Icons.lock_outline, 'Secure & Reliable',
            'Your data is protected with enterprise-grade security and regular backups.'),
        _buildBenefitItem(Icons.headset_mic_outlined, '24/7 Support',
            'Our dedicated support team is always here to help you succeed.'),
        const SizedBox(height: 32),
        // Help Card
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF6366F1).withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
                color: const Color(0xFF6366F1).withValues(alpha: 0.1)),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF6366F1).withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.headset_mic,
                    color: Color(0xFF6366F1), size: 20),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Need Help Getting Started?',
                      style: GoogleFonts.outfit(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Our team is here to help you every step of the way.',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        color: const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () => context.go('/contact'),
                child: Row(
                  children: [
                    Text(
                      'Contact Support',
                      style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF4F46E5)),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.arrow_forward,
                        size: 12, color: Color(0xFF4F46E5)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBenefitItem(IconData icon, String title, String subtitle) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF6366F1).withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: const Color(0xFF6366F1), size: 20),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.outfit(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    color: const Color(0xFF64748B),
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRightStepperCard(String name) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      padding: const EdgeInsets.all(40),
      child: Column(
        children: [
          // Step 1-3 Header Icon
          if (_currentStep < 3) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF6366F1).withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.rocket_launch_outlined,
                  color: Color(0xFF6366F1), size: 36),
            ),
            const SizedBox(height: 16),
            Text(
              'Get Started',
              style: GoogleFonts.outfit(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: const Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Create your ${PublicBrandHelper.brandName(widget.websiteConfig, widget.systemName)} account',
              style: GoogleFonts.dmSans(
                fontSize: 14,
                color: const Color(0xFF64748B),
              ),
            ),
            const SizedBox(height: 32),
            // Custom Stepper Progress Indicator
            _buildStepperProgress(),
            const SizedBox(height: 40),
          ],
          // Step Content Switcher
          _buildStepContent(name),
        ],
      ),
    );
  }

  Widget _buildStepperProgress() {
    return Row(
      children: [
        _buildStepIndicator(0, 'Basic Info'),
        _buildStepLine(0),
        _buildStepIndicator(1, 'Institute Info'),
        _buildStepLine(1),
        _buildStepIndicator(2, 'Payment'),
      ],
    );
  }

  Widget _buildStepIndicator(int index, String label) {
    final isActive = _currentStep == index;
    final isDone = _currentStep > index;

    return Expanded(
      child: Column(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: isDone
                  ? const Color(0xFF10B981)
                  : (isActive
                      ? const Color(0xFF6366F1)
                      : const Color(0xFFE2E8F0)),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: isDone
                  ? const Icon(Icons.check, color: Colors.white, size: 16)
                  : Text(
                      '${index + 1}',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: isActive || isDone
                            ? Colors.white
                            : const Color(0xFF64748B),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: GoogleFonts.dmSans(
              fontSize: 10,
              fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
              color:
                  isActive ? const Color(0xFF4F46E5) : const Color(0xFF64748B),
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildStepLine(int afterIndex) {
    final isDone = _currentStep > afterIndex;
    return Container(
      width: 40,
      height: 2,
      margin: const EdgeInsets.only(bottom: 20),
      color: isDone ? const Color(0xFF10B981) : const Color(0xFFE2E8F0),
    );
  }

  Widget _buildStepContent(String name) {
    switch (_currentStep) {
      case 0:
        return _buildStep1BasicInfo();
      case 1:
        return _buildStep2InstituteInfo();
      case 2:
        return _buildStep3Payment();
      case 3:
        return _buildStep4Done(name);
      default:
        return const SizedBox();
    }
  }

  Widget _buildStep1BasicInfo() {
    return Form(
      key: _basicFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTextField(
            controller: _fullNameController,
            label: 'Full Name',
            hint: 'Enter your full name',
            icon: Icons.person_outline,
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Full name is required'
                : null,
          ),
          const SizedBox(height: 20),
          _buildTextField(
            controller: _emailController,
            label: 'Email Address',
            hint: 'Enter your email address',
            icon: Icons.email_outlined,
            keyboardType: TextInputType.emailAddress,
            onChanged: (v) {
              if (_emailVerified && v.trim().toLowerCase() != _emailVerifiedFor) {
                setState(() {
                  _emailVerified = false;
                  _otpVerificationToken = '';
                  _otpSent = false;
                });
              }
            },
            suffixIcon: TextButton(
              onPressed: _sendingOtp ? null : _sendEmailOtp,
              child: Text(
                _sendingOtp ? 'Sending...' : (_emailVerified ? 'Verified ✓' : (_otpSent ? 'Resend OTP' : 'Send OTP')),
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _emailVerified ? const Color(0xFF10B981) : const Color(0xFF4F46E5),
                ),
              ),
            ),
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return 'Email is required';
              }
              if (!RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$')
                  .hasMatch(value)) {
                return 'Invalid email format';
              }
              return null;
            },
          ),
          if (_otpSent && !_emailVerified) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _otpController,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: InputDecoration(
                      counterText: '',
                      hintText: 'Enter 6-digit Email OTP',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: _verifyingOtp ? null : _verifyEmailOtp,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF4F46E5),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                  ),
                  child: Text(_verifyingOtp ? 'Checking...' : 'Verify OTP'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 20),
          _buildTextField(
            controller: _phoneController,
            label: 'Phone Number',
            hint: 'Enter your phone number',
            icon: Icons.phone_outlined,
            keyboardType: TextInputType.phone,
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Phone number is required'
                : null,
          ),
          const SizedBox(height: 20),
          _buildTextField(
            controller: _passwordController,
            label: 'Password',
            hint: 'Create a password',
            icon: Icons.lock_outline,
            obscureText: _obscurePassword,
            suffixIcon: IconButton(
              icon: Icon(
                  _obscurePassword ? Icons.visibility_off : Icons.visibility,
                  color: const Color(0xFF64748B),
                  size: 18),
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
            ),
            validator: (value) {
              if (value == null || value.isEmpty) return 'Password is required';
              if (value.length < 8) {
                return 'Password must be at least 8 characters';
              }
              return null;
            },
          ),
          const SizedBox(height: 20),
          _buildTextField(
            controller: _confirmPasswordController,
            label: 'Confirm Password',
            hint: 'Confirm your password',
            icon: Icons.lock_outline,
            obscureText: _obscureConfirmPassword,
            suffixIcon: IconButton(
              icon: Icon(
                  _obscureConfirmPassword
                      ? Icons.visibility_off
                      : Icons.visibility,
                  color: const Color(0xFF64748B),
                  size: 18),
              onPressed: () => setState(
                  () => _obscureConfirmPassword = !_obscureConfirmPassword),
            ),
            validator: (value) {
              if (value == null || value.isEmpty) {
                return 'Confirm password is required';
              }
              if (value != _passwordController.text) {
                return 'Passwords do not match';
              }
              return null;
            },
          ),
          const SizedBox(height: 24),
          // Agreement Row
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(
                value: _agreeToTerms,
                activeColor: const Color(0xFF6366F1),
                onChanged: (val) => setState(() => _agreeToTerms = val ?? true),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: RichText(
                    text: TextSpan(
                      text: 'By creating an account, you agree to our ',
                      style: GoogleFonts.dmSans(
                          fontSize: 12, color: const Color(0xFF64748B)),
                      children: [
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: InkWell(
                            onTap: () => context.go('/terms-conditions'),
                            child: Text(
                              'Terms & Conditions',
                              style: GoogleFonts.dmSans(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: const Color(0xFF4F46E5)),
                            ),
                          ),
                        ),
                        const TextSpan(text: ' and '),
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: InkWell(
                            onTap: () => context.go('/privacy-policy'),
                            child: Text(
                              'Privacy Policy',
                              style: GoogleFonts.dmSans(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: const Color(0xFF4F46E5)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 32),
          ElevatedButton(
            onPressed: () {
              if (!_basicFormKey.currentState!.validate() || !_agreeToTerms) return;
              if (!_emailVerified || _otpVerificationToken.isEmpty) {
                _showErrorSnackBar('Verify your email address with OTP before continuing.');
                return;
              }
              setState(() => _currentStep = 1);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF6366F1),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(vertical: 18),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'Next: Add Institute Information',
                  style: GoogleFonts.dmSans(
                      fontSize: 14, fontWeight: FontWeight.bold),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.arrow_forward, size: 16),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('Already have an account? ',
                  style: GoogleFonts.dmSans(
                      fontSize: 13, color: const Color(0xFF64748B))),
              InkWell(
                onTap: () => context.go('/login'),
                child: Text('Login',
                    style: GoogleFonts.dmSans(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: const Color(0xFF4F46E5))),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStep2InstituteInfo() {
    return Form(
      key: _instituteFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTextField(
            controller: _instituteNameController,
            label: 'Institute Name',
            hint: 'Enter your institute/institution name',
            icon: Icons.school_outlined,
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Institute name is required'
                : null,
          ),
          const SizedBox(height: 20),
          _buildTextField(
            controller: _instituteAddressController,
            label: 'Institute Address',
            hint: 'Enter full institute address',
            icon: Icons.location_on_outlined,
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Institute address is required'
                : null,
          ),
          const SizedBox(height: 20),
          // Board Dropdown
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Affiliation Board',
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 8),
              AppSearchableDropdownFormField<String>.fromMenuItems(
                initialValue: _selectedBoard,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.assignment_ind_outlined,
                      color: Color(0xFF94A3B8), size: 18),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide:
                        const BorderSide(color: Color(0xFF6366F1), width: 1.5),
                  ),
                  filled: true,
                  fillColor: Colors.white,
                ),
                style: GoogleFonts.dmSans(
                    fontSize: 13, color: const Color(0xFF0F172A)),
                items: _boards.map((board) {
                  return DropdownMenuItem<String>(
                    value: board,
                    child: Text(board),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _selectedBoard = val);
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 20),
          _buildTextField(
            controller: _institutePhoneController,
            label: 'Institute Phone',
            hint: 'Enter institute contact number',
            icon: Icons.phone_android_outlined,
            keyboardType: TextInputType.phone,
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Institute contact number is required'
                : null,
          ),
          const SizedBox(height: 20),
          // Institution Type Dropdown
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Institution Type',
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 8),
              AppSearchableDropdownFormField<String>.fromMenuItems(
                initialValue: _selectedInstituteType,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.apartment_outlined,
                      color: Color(0xFF94A3B8), size: 18),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide:
                        const BorderSide(color: Color(0xFF6366F1), width: 1.5),
                  ),
                  filled: true,
                  fillColor: Colors.white,
                ),
                style: GoogleFonts.dmSans(
                    fontSize: 13, color: const Color(0xFF0F172A)),
                items: _instituteTypes.map((t) {
                  return DropdownMenuItem<String>(
                    value: t,
                    child: Text(t),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) setState(() => _selectedInstituteType = val);
                },
              ),
            ],
          ),
          const SizedBox(height: 20),
          _buildTextField(
            controller: _domainController,
            label: 'Preferred Portal Domain / Subdomain (Optional)',
            hint: 'e.g. campus.shamiit.com',
            icon: Icons.language_outlined,
            suffixIcon: TextButton(
              onPressed: _checkingAvail ? null : _checkAvailability,
              child: Text(
                _checkingAvail ? 'Checking...' : 'Check',
                style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.bold, color: const Color(0xFF4F46E5)),
              ),
            ),
          ),
          if (_availability != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: (_availability!['email_available'] == true &&
                        _availability!['name_available'] == true &&
                        _availability!['domain_available'] != false)
                    ? const Color(0xFF10B981).withValues(alpha: 0.08)
                    : const Color(0xFFEF4444).withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text('Name: ${_availability!['name_available'] == true ? 'Available' : 'In Use'}',
                      style: GoogleFonts.dmSans(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  Text('Email: ${_availability!['email_available'] == true ? 'Available' : 'Registered'}',
                      style: GoogleFonts.dmSans(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  Text('Domain: ${_availability!['domain_available'] != false ? 'Available' : 'Taken'}',
                      style: GoogleFonts.dmSans(fontSize: 11.5, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ],
          const SizedBox(height: 32),
          ElevatedButton(
            onPressed: () async {
              if (_instituteFormKey.currentState!.validate()) {
                await _checkAvailability();
                if (!mounted) return;
                if (_availability != null && _availability!['email_available'] == false) {
                  _showErrorSnackBar(
                    '${_availability!['email_conflict_reason'] ?? 'This email is already registered.'}',
                  );
                  return;
                }
                setState(() => _currentStep = 2);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF6366F1),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(vertical: 18),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'Next: Choose Plan & Pay',
                  style: GoogleFonts.dmSans(
                      fontSize: 14, fontWeight: FontWeight.bold),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.arrow_forward, size: 16),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => setState(() => _currentStep = 0),
            style:
                TextButton.styleFrom(foregroundColor: const Color(0xFF64748B)),
            child: Text('Back to Basic Info',
                style: GoogleFonts.dmSans(
                    fontSize: 13, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Widget _buildStep3Payment() {
    if (_isLoadingPlans) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 40),
          child: CircularProgressIndicator(color: Color(0xFF6366F1)),
        ),
      );
    }

    if (_plansError != null || _plans.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_rounded, size: 36, color: Color(0xFFEF4444)),
              const SizedBox(height: 12),
              Text(
                _plansError ?? 'No subscription plans available.',
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(fontSize: 13, color: const Color(0xFF475569)),
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: _fetchPlans,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Retry Loading Plans'),
              ),
            ],
          ),
        ),
      );
    }

    return Form(
      key: _paymentFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Select Subscription Plan',
            style: GoogleFonts.outfit(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 16),
          // Plans List
          ..._plans.map((plan) {
            final isSelected = '${plan['code']}'.toLowerCase() == _selectedPlanCode.toLowerCase();
            final cur = '${plan['currency'] ?? 'INR'}'.toUpperCase();
            final perUserDay = (plan['price_per_user_per_day'] as num?)?.toDouble() ?? 0.0;
            final maxUsers = (plan['max_users'] as num?)?.toInt() ?? 500;
            final serverType = '${plan['server_type'] ?? 'professional'}'.toLowerCase();
            final serverLabel = serverType == 'bare_metal' ? 'Bare Metal Server' : 'Professional Server';
            final serverGb = (plan['server_size_gb'] as num?)?.toInt() ??
                (((plan['max_storage_mb'] as num?) ?? 51200) / 1024).ceil();
            final aiOn = plan['ai_enabled'] == true || ((plan['ai_token_limit'] as num?) ?? 0) > 0;
            final aiTokens = (plan['ai_token_limit'] as num?)?.toInt() ?? 0;
            final trialDays = (plan['trial_days'] as num?)?.toInt() ?? 14;
            final features = List<String>.from(plan['features'] ?? []);

            return InkWell(
              onTap: () => setState(() {
                _selectedPlanCode = '${plan['code']}';
                final cap = maxUsers > 50 ? maxUsers : 50;
                if (_selectedUsers > cap) _selectedUsers = cap;
              }),
              child: Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: isSelected
                      ? const Color(0xFF6366F1).withValues(alpha: 0.04)
                      : Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isSelected
                        ? const Color(0xFF6366F1)
                        : const Color(0xFFE2E8F0),
                    width: isSelected ? 2 : 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '${plan['name'] ?? 'Plan'}',
                            style: GoogleFonts.outfit(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: const Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        Text(
                          perUserDay > 0
                              ? '$cur ${perUserDay.toStringAsFixed(2)} / user / day'
                              : '$cur ${((plan['price_per_year'] as num?) ?? 0).toInt()} / yr',
                          style: GoogleFonts.outfit(
                            fontSize: 13.5,
                            fontWeight: FontWeight.bold,
                            color: const Color(0xFF6366F1),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(color: const Color(0xFFDBEAFE), borderRadius: BorderRadius.circular(6)),
                          child: Text('Up to $maxUsers Users', style: GoogleFonts.dmSans(fontSize: 11, fontWeight: FontWeight.w700, color: const Color(0xFF1D4ED8))),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(color: const Color(0xFFEDE9FE), borderRadius: BorderRadius.circular(6)),
                          child: Text('$serverLabel • $serverGb GB', style: GoogleFonts.dmSans(fontSize: 11, fontWeight: FontWeight.w700, color: const Color(0xFF6D28D9))),
                        ),
                        if (aiOn)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(color: const Color(0xFFDCFCE7), borderRadius: BorderRadius.circular(6)),
                            child: Text(
                              aiTokens >= 1000000
                                  ? 'AI: ${(aiTokens / 1000000).toStringAsFixed(aiTokens % 1000000 == 0 ? 0 : 1)}M Tokens'
                                  : 'AI: ${(aiTokens / 1000).round()}K Tokens',
                              style: GoogleFonts.dmSans(fontSize: 11, fontWeight: FontWeight.w700, color: const Color(0xFF047857)),
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(color: const Color(0xFFFEF3C7), borderRadius: BorderRadius.circular(6)),
                          child: Text('${trialDays}d Free Trial', style: GoogleFonts.dmSans(fontSize: 11, fontWeight: FontWeight.w700, color: const Color(0xFFB45309))),
                        ),
                      ],
                    ),
                    if (features.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        features.join(' • '),
                        style: GoogleFonts.dmSans(fontSize: 11, color: const Color(0xFF64748B)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
            );
          }),
          const SizedBox(height: 12),
          // Active User Seats Slider + Billing Option (Annual vs Free Trial)
          if (_activePlan != null) ...[
            Builder(builder: (_) {
              final p = _activePlan!;
              final maxU = ((p['max_users'] as num?)?.toInt() ?? 500).clamp(50, 100000);
              final clampedUsers = _selectedUsers.clamp(50, maxU);
              final cur = '${p['currency'] ?? 'INR'}'.toUpperCase();
              return Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Provisioned Users: $clampedUsers / $maxU max', style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w700, color: const Color(0xFF0F172A))),
                        Text(
                          _billingCycle == 'trial' ? '$cur 0 Today (${p['trial_days'] ?? 14}d Trial)' : '$cur ${_calculateAmount().toStringAsFixed(0)} / yr',
                          style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.w800, color: const Color(0xFF4F46E5)),
                        ),
                      ],
                    ),
                    if (maxU > 50)
                      Slider(
                        value: clampedUsers.toDouble(),
                        min: 50,
                        max: maxU.toDouble(),
                        divisions: ((maxU - 50) / 50).round().clamp(1, 100),
                        activeColor: const Color(0xFF6366F1),
                        onChanged: (v) => setState(() => _selectedUsers = v.round()),
                      ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            selected: _billingCycle == 'yearly',
                            label: const Center(child: Text('Annual License')),
                            onSelected: (_) => setState(() => _billingCycle = 'yearly'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ChoiceChip(
                            selected: _billingCycle == 'trial',
                            label: Center(child: Text('Start ${p['trial_days'] ?? 14}d Free Trial')),
                            onSelected: (_) => setState(() => _billingCycle = 'trial'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
          ],
          if (_billingCycle != 'trial') ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _couponController,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: 'Promo Coupon Code (Optional)',
                      hintText: 'e.g. EDU10 or LAUNCH20',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: _validatingCoupon ? null : _applyCouponCode,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                  ),
                  child: Text(_validatingCoupon ? 'Checking...' : 'Apply'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Builder(builder: (_) {
              final cur = '${_activePlan?['currency'] ?? 'INR'}'.toUpperCase();
              final subAmt = _calculateBaseSubtotal();
              final gstAmt = _calculateTaxAmount();
              final totAmt = _calculateAmount();
              return Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFC7D2FE)),
                ),
                child: Column(
                  children: [
                    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('Yearly License Subtotal'), Text('$cur ${subAmt.toStringAsFixed(2)}')]),
                    if (_couponDiscount > 0)
                      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('Coupon (${_appliedCouponCode})'), Text('- $cur ${_couponDiscount.toStringAsFixed(2)}', style: const TextStyle(color: Color(0xFF059669), fontWeight: FontWeight.bold))]),
                    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('GST (18%)'), Text('$cur ${gstAmt.toStringAsFixed(2)}')]),
                    const Divider(),
                    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('Total Payable', style: GoogleFonts.outfit(fontWeight: FontWeight.bold)), Text('$cur ${totAmt.toStringAsFixed(2)}', style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: const Color(0xFF4F46E5)))]),
                  ],
                ),
              );
            }),
            const SizedBox(height: 20),
            Text(
              'Select Payment Method',
              style: GoogleFonts.outfit(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: const Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                _buildPaymentMethodOption('upi', 'UPI', Icons.qr_code_outlined),
                const SizedBox(width: 12),
                _buildPaymentMethodOption('card', 'Cards', Icons.credit_card_outlined),
                const SizedBox(width: 12),
                _buildPaymentMethodOption('netbanking', 'NetBanking', Icons.account_balance_outlined),
              ],
            ),
            const SizedBox(height: 20),
            _buildPaymentDetailsInputs(),
          ],
          const SizedBox(height: 28),
          // Complete Onboarding Button
          ElevatedButton(
            onPressed: _isLoading ? null : _submitOnboarding,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF6366F1),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(vertical: 18),
            ),
            child: _isLoading
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        _billingCycle == 'trial'
                            ? 'Activate Free Trial & Launch Institute'
                            : 'Pay ${_activePlan?['currency'] ?? 'INR'} ${_calculateAmount().toInt()} & Register Institute',
                        style: GoogleFonts.dmSans(fontSize: 14, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(width: 8),
                      const Icon(Icons.arrow_forward, size: 16),
                    ],
                  ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => setState(() => _currentStep = 1),
            style: TextButton.styleFrom(foregroundColor: const Color(0xFF64748B)),
            child: Text('Back to Institute Info', style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Widget _buildPaymentMethodOption(String code, String label, IconData icon) {
    final isSelected = _paymentMethod == code;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _paymentMethod = code),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: isSelected
                ? const Color(0xFF6366F1).withValues(alpha: 0.04)
                : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected
                  ? const Color(0xFF6366F1)
                  : const Color(0xFFE2E8F0),
              width: isSelected ? 1.5 : 1,
            ),
          ),
          child: Column(
            children: [
              Icon(icon,
                  color: isSelected
                      ? const Color(0xFF6366F1)
                      : const Color(0xFF64748B),
                  size: 20),
              const SizedBox(height: 6),
              Text(
                label,
                style: GoogleFonts.dmSans(
                  fontSize: 11,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  color: isSelected
                      ? const Color(0xFF4F46E5)
                      : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPaymentDetailsInputs() {
    if (_paymentMethod == 'upi') {
      return _buildTextField(
        controller: _upiIdController,
        label: 'UPI ID',
        hint: 'username@upi',
        icon: Icons.qr_code,
        validator: (value) {
          if (value == null || value.trim().isEmpty) {
            return 'UPI ID is required';
          }
          if (!value.contains('@')) return 'Invalid UPI ID';
          return null;
        },
      );
    } else if (_paymentMethod == 'card') {
      return Column(
        children: [
          _buildTextField(
            controller: _cardNumberController,
            label: 'Card Number',
            hint: '1234 5678 1234 5678',
            icon: Icons.credit_card,
            keyboardType: TextInputType.number,
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Card number is required'
                : null,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _buildTextField(
                  controller: _cardExpiryController,
                  label: 'Expiry Date',
                  hint: 'MM/YY',
                  icon: Icons.calendar_today_outlined,
                  keyboardType: TextInputType.datetime,
                  validator: (value) =>
                      value == null || value.trim().isEmpty ? 'Required' : null,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _buildTextField(
                  controller: _cardCvvController,
                  label: 'CVV',
                  hint: '123',
                  icon: Icons.lock_outline,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  validator: (value) =>
                      value == null || value.trim().isEmpty ? 'Required' : null,
                ),
              ),
            ],
          ),
        ],
      );
    } else {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Select Bank',
            style: GoogleFonts.dmSans(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 8),
          AppSearchableDropdownFormField<String>.fromMenuItems(
            initialValue: _selectedBank,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.account_balance,
                  color: Color(0xFF94A3B8), size: 18),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide:
                    const BorderSide(color: Color(0xFF6366F1), width: 1.5),
              ),
              filled: true,
              fillColor: Colors.white,
            ),
            style: GoogleFonts.dmSans(
                fontSize: 13, color: const Color(0xFF0F172A)),
            items: _banks.map((bank) {
              return DropdownMenuItem<String>(
                value: bank,
                child: Text(bank),
              );
            }).toList(),
            onChanged: (val) {
              if (val != null) {
                setState(() => _selectedBank = val);
              }
            },
          ),
        ],
      );
    }
  }

  Widget _buildStep4Done(String name) {
    final res = _onboardResult ?? const <String, dynamic>{};
    final instCode = '${res['institute_code'] ?? ''}';
    final loginUrl = '${res['portal_login_url'] ?? ''}';
    final invoiceNo = '${res['invoice_number'] ?? ''}';
    final txRef = '${res['transaction_ref'] ?? ''}';
    final isPendingPayment = '${res['status'] ?? ''}'.toLowerCase() == 'pending_activation';
    final serverType = '${res['server_type'] ?? 'professional'}';
    final serverGb = res['server_size_gb'] ?? 100;
    final aiTokens = res['ai_token_limit'] ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: (isPendingPayment ? const Color(0xFFF59E0B) : const Color(0xFF10B981)).withValues(alpha: 0.08),
            shape: BoxShape.circle,
          ),
          child: Icon(
            isPendingPayment ? Icons.pending_actions_rounded : Icons.check_circle_outline,
            color: isPendingPayment ? const Color(0xFFF59E0B) : const Color(0xFF10B981),
            size: 72,
          ),
        ),
        const SizedBox(height: 24),
        Text(
          isPendingPayment ? 'Institute Created — Complete Payment to Activate' : 'Institute Provisioned & Ready!',
          style: GoogleFonts.outfit(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: const Color(0xFF0F172A),
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 10),
        Text(
          isPendingPayment
              ? '${_instituteNameController.text.trim()} is registered ($instCode) and awaiting verified checkout payment (${res['currency'] ?? 'INR'} ${res['total_amount'] ?? _calculateAmount().toStringAsFixed(2)}) before portal activation.'
              : '${_instituteNameController.text.trim()} is active with dedicated multi-tenant isolation${instCode.isNotEmpty ? ' ($instCode)' : ''}. You can sign in right away using your administrator email (${_emailController.text.trim()}).',
          style: GoogleFonts.dmSans(
            fontSize: 13,
            color: const Color(0xFF64748B),
            height: 1.6,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (instCode.isNotEmpty)
                Text('Institute Code: $instCode', style: GoogleFonts.jetBrainsMono(fontSize: 12, fontWeight: FontWeight.bold)),
              Text(
                'Infrastructure: ${serverType == 'bare_metal' ? 'Bare Metal Server' : 'Professional Server'} • $serverGb GB',
                style: GoogleFonts.dmSans(fontSize: 12, color: const Color(0xFF334155)),
              ),
              if (aiTokens is num && aiTokens > 0)
                Text('AI Quota: $aiTokens tokens / month', style: GoogleFonts.dmSans(fontSize: 12, color: const Color(0xFF334155))),
              if (invoiceNo.isNotEmpty)
                Text('Invoice #: $invoiceNo${txRef.isNotEmpty ? ' • Ref: $txRef' : ''}', style: GoogleFonts.dmSans(fontSize: 12, color: const Color(0xFF047857), fontWeight: FontWeight.w600)),
              if (loginUrl.isNotEmpty) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        'Portal URL: $loginUrl',
                        style: GoogleFonts.jetBrainsMono(fontSize: 11.5, color: const Color(0xFF4F46E5)),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      tooltip: 'Copy Portal URL',
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: loginUrl));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Portal URL copied.')),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 28),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.center,
          children: [
            if (isPendingPayment)
              ElevatedButton.icon(
                onPressed: () async {
                  await _launchRazorpayForResult(res);
                  if (mounted) setState(() {});
                },
                icon: const Icon(Icons.payment_rounded, size: 18),
                label: const Text('Complete Payment & Activate'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF59E0B),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                ),
              ),
            ElevatedButton.icon(
              onPressed: () => context.go('/login'),
              icon: const Icon(Icons.login_rounded, size: 18),
              label: Text(
                'Sign In to Portal Now',
                style: GoogleFonts.dmSans(fontSize: 14, fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF6366F1),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
              ),
            ),
            OutlinedButton(
              onPressed: () => context.go('/'),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF0F1026),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
              ),
              child: Text(
                'Back to Home',
                style: GoogleFonts.dmSans(fontSize: 14, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    bool obscureText = false,
    Widget? suffixIcon,
    ValueChanged<String>? onChanged,
    TextInputType keyboardType = TextInputType.text,
    String? Function(String?)? validator,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.dmSans(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: const Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 8),
        TextFormField(
          controller: controller,
          obscureText: obscureText,
          onChanged: onChanged,
          keyboardType: keyboardType,
          validator: validator,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: GoogleFonts.dmSans(
                color: const Color(0xFF94A3B8), fontSize: 13),
            prefixIcon: Icon(icon, color: const Color(0xFF94A3B8), size: 18),
            suffixIcon: suffixIcon,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide:
                  const BorderSide(color: Color(0xFF6366F1), width: 1.5),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: Color(0xFFEF4444)),
            ),
            focusedErrorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide:
                  const BorderSide(color: Color(0xFFEF4444), width: 1.5),
            ),
            filled: true,
            fillColor: Colors.white,
          ),
          style:
              GoogleFonts.dmSans(fontSize: 13, color: const Color(0xFF0F172A)),
        ),
      ],
    );
  }

  Widget _buildFooter(bool showWideFooter, String name) {
    return PublicFooter(
      showWideFooter: showWideFooter,
      name: name,
      websiteConfig: widget.websiteConfig,
      onScrollToSection: (section) {
        if (section == 'ScrollToTop' && _scrollController.hasClients) {
          _scrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeOut,
          );
        } else {
          context.go('/');
        }
      },
    );
  }
}
