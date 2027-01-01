import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';

import 'platform_compliance_dialogs.dart';

class PlatformInstituteRegisterScreen extends ConsumerStatefulWidget {
  const PlatformInstituteRegisterScreen({super.key});

  @override
  ConsumerState<PlatformInstituteRegisterScreen> createState() =>
      _PlatformInstituteRegisterScreenState();
}

class _PlatformInstituteRegisterScreenState
    extends ConsumerState<PlatformInstituteRegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _udiseCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _cityStateCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _instituteEmailCtrl = TextEditingController();

  final _adminNameCtrl = TextEditingController();
  final _adminEmailCtrl = TextEditingController();
  final _adminPhoneCtrl = TextEditingController();
  final _ownerPasswordCtrl = TextEditingController();
  final _billingEmailCtrl = TextEditingController();

  final _domainCtrl = TextEditingController();
  final _primaryColorCtrl = TextEditingController(text: '#10B981');

  int _currentStep = 0;
  bool _obscurePassword = true;
  String _instituteType = 'Institute';
  String _board = 'CBSE';
  String _academicYear = '2026-27';
  String _planCode = 'premium';
  String _billingCycle = 'trial';
  bool _seedDemoData = true;
  bool _sendRenewalReminders = true;
  bool _showAdvancedModules = false;

  List<Map<String, dynamic>> _plans = [];
  List<Map<String, dynamic>> _featuresCatalog = [];
  List<Map<String, dynamic>> _agreements = [];
  final Set<String> _acceptedAgreements = {};
  final Map<String, bool> _featureOverrides = {};

  Map<String, dynamic>? _availability;
  bool _checkingAvail = false;
  bool _submitting = false;
  Map<String, dynamic>? _result;

  @override
  void initState() {
    super.initState();
    _loadMetadata();
    _nameCtrl.addListener(_onNameChanged);
  }

  void _onNameChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadMetadata() async {
    try {
      final subRes = await ApiService().get('/platform/subscriptions', useCache: false);
      if (subRes['success'] == true && subRes['data'] is Map) {
        final d = subRes['data'] as Map;
        final p = (d['plans'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((e) => (e['plan_type'] ?? 'erp') == 'erp')
            .toList();
        final cat = (d['features_catalog'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (mounted) {
          setState(() {
            _plans = p;
            _featuresCatalog = cat;
            if (p.isNotEmpty) {
              _planCode = p.first['code'].toString();
            }
          });
        }
      }
      final compRes = await ApiService().get('/platform/compliance', useCache: false);
      if (compRes['success'] == true && compRes['data'] is Map) {
        final ags = (compRes['data']['agreements'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (mounted) {
          setState(() {
            _agreements = ags;
            for (final a in ags) {
              if (a['is_mandatory'] == true && a['id'] != null) {
                _acceptedAgreements.add(a['id'].toString());
              }
            }
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _checkAvailability() async {
    setState(() => _checkingAvail = true);
    try {
      final res = await ApiService().get(
        '/platform/institutes/availability',
        query: {
          if (_nameCtrl.text.trim().isNotEmpty) 'name': _nameCtrl.text.trim(),
          if (_codeCtrl.text.trim().isNotEmpty) 'institute_code': _codeCtrl.text.trim(),
          if (_domainCtrl.text.trim().isNotEmpty) 'custom_domain': _domainCtrl.text.trim(),
          if (_adminEmailCtrl.text.trim().isNotEmpty) 'admin_email': _adminEmailCtrl.text.trim(),
        },
        useCache: false,
      );
      if (res['success'] == true && res['data'] is Map && mounted) {
        final d = Map<String, dynamic>.from(res['data'] as Map);
        setState(() {
          _availability = d;
          if (_codeCtrl.text.trim().isEmpty && d['suggested_code'] != null) {
            _codeCtrl.text = '${d['suggested_code']}';
          }
          if (_domainCtrl.text.trim().isEmpty && d['suggested_domain'] != null) {
            _domainCtrl.text = '${d['suggested_domain']}';
          }
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _checkingAvail = false);
    }
  }

  @override
  void dispose() {
    _nameCtrl.removeListener(_onNameChanged);
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _udiseCtrl.dispose();
    _addressCtrl.dispose();
    _cityStateCtrl.dispose();
    _phoneCtrl.dispose();
    _instituteEmailCtrl.dispose();
    _adminNameCtrl.dispose();
    _adminEmailCtrl.dispose();
    _adminPhoneCtrl.dispose();
    _ownerPasswordCtrl.dispose();
    _billingEmailCtrl.dispose();
    _domainCtrl.dispose();
    _primaryColorCtrl.dispose();
    super.dispose();
  }

  Map<String, dynamic>? get _selectedPlan {
    for (final p in _plans) {
      if ('${p['code']}'.toLowerCase() == _planCode.toLowerCase()) return p;
    }
    return _plans.isNotEmpty ? _plans.first : null;
  }

  Color get _brandColor {
    final hex = _primaryColorCtrl.text.trim().replaceFirst('#', '');
    if (hex.length == 6) {
      final v = int.tryParse('FF$hex', radix: 16);
      if (v != null) return Color(v);
    }
    return const Color(0xFF10B981);
  }

  String get _computedSlug {
    if (_domainCtrl.text.trim().isNotEmpty) return _domainCtrl.text.trim();
    final raw = _nameCtrl.text.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
    return '${raw.isEmpty ? 'new-campus' : raw}.edushamiit.in';
  }

  String _generateStrongPassword() {
    const upper = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
    const lower = 'abcdefghijkmnopqrstuvwxyz';
    const digits = '23456789';
    const syms = '@#!%*';
    const all = '$upper$lower$digits$syms';
    final rng = Random.secure();
    final chars = <String>[
      upper[rng.nextInt(upper.length)],
      lower[rng.nextInt(lower.length)],
      digits[rng.nextInt(digits.length)],
      syms[rng.nextInt(syms.length)],
      for (int i = 0; i < 8; i++) all[rng.nextInt(all.length)],
    ]..shuffle(rng);
    return chars.join();
  }

  Future<void> _submit() async {
    if (_nameCtrl.text.trim().isEmpty || !_instituteEmailCtrl.text.contains('@')) {
      setState(() => _currentStep = 0);
      showPlatformToast(context, 'Complete Institute Name and Official Email in Step 1.', isError: true);
      return;
    }
    if (_adminNameCtrl.text.trim().isEmpty || !_adminEmailCtrl.text.contains('@')) {
      setState(() => _currentStep = 1);
      showPlatformToast(context, 'Complete Primary Admin Full Name and Email in Step 2.', isError: true);
      return;
    }
    final initialPw = _ownerPasswordCtrl.text.trim();
    if (initialPw.isNotEmpty && initialPw.length < 8) {
      setState(() => _currentStep = 1);
      showPlatformToast(context, 'Initial Admin Password must be at least 8 characters long (or leave blank).', isError: true);
      return;
    }
    if (!(_formKey.currentState?.validate() ?? true)) {
      showPlatformToast(context, 'Please complete the highlighted required fields.', isError: true);
      return;
    }
    final missingMandatory = _agreements.any(
      (a) => a['is_mandatory'] == true && !_acceptedAgreements.contains('${a['id']}'),
    );
    if (missingMandatory) {
      setState(() => _currentStep = 3);
      showPlatformToast(context, 'Mandatory SaaS & DPDP disclosures must be acknowledged before provisioning.', isError: true);
      return;
    }

    setState(() => _submitting = true);
    try {
      final overrides = _featureOverrides.entries
          .map((e) => {'feature_key': e.key, 'is_enabled': e.value, 'reason': 'Initial tenant provisioning customization'})
          .toList();
      final res = await ApiService().post('/platform/institutes/register', {
        'name': _nameCtrl.text.trim(),
        'institute_code': _codeCtrl.text.trim().isEmpty ? null : _codeCtrl.text.trim().toUpperCase(),
        'address': [_addressCtrl.text.trim(), _cityStateCtrl.text.trim()].where((x) => x.isNotEmpty).join(', '),
        'phone': _phoneCtrl.text.trim(),
        'institute_email': _instituteEmailCtrl.text.trim(),
        'board': _board,
        'admin_name': _adminNameCtrl.text.trim(),
        'admin_email': _adminEmailCtrl.text.trim(),
        'admin_phone': _adminPhoneCtrl.text.trim(),
        if (initialPw.isNotEmpty) 'owner_password': initialPw,
        'plan_code': _planCode,
        'billing_cycle': _billingCycle,
        'custom_domain': _domainCtrl.text.trim().isEmpty ? null : _domainCtrl.text.trim(),
        'branding': {
          'primary_color': _primaryColorCtrl.text.trim().isEmpty ? '#10B981' : _primaryColorCtrl.text.trim(),
          'institute_type': _instituteType,
        },
        'academic_config': {
          'academic_year': _academicYear,
          'board': _board,
          'udise_affiliation': _udiseCtrl.text.trim(),
          'billing_email': _billingEmailCtrl.text.trim(),
          'seed_demo_data': _seedDemoData,
          'send_renewal_reminders': _sendRenewalReminders,
        },
        'feature_overrides': overrides,
        'agreement_ids_accepted': _acceptedAgreements.toList(),
      });
      if (res['success'] == true && res['data'] is Map) {
        setState(() => _result = Map<String, dynamic>.from(res['data'] as Map));
        if (mounted) showPlatformToast(context, 'Isolated institute tenant provisioned & activation invite dispatched!');
      } else {
        if (mounted) showPlatformToast(context, (res['detail'] ?? 'Registration failed').toString(), isError: true);
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lookups = ref.watch(platformLookupsProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;

    final boardOpts = resolveLookupOptions(lookups, 'INSTITUTE_BOARD', const [
      {'code': 'CBSE', 'label': 'CBSE'},
      {'code': 'ICSE', 'label': 'ICSE / ISC'},
      {'code': 'STATE_BOARD', 'label': 'State Board'},
      {'code': 'IB', 'label': 'International Baccalaureate (IB)'},
      {'code': 'CAMBRIDGE', 'label': 'Cambridge (IGCSE)'},
    ]);
    final yearOpts = resolveLookupOptions(lookups, 'ACADEMIC_YEAR', const [
      {'code': '2026-27', 'label': 'AY 2026-27'},
      {'code': '2025-26', 'label': 'AY 2025-26'},
      {'code': '2027-28', 'label': 'AY 2027-28'},
    ]);
    final cycleOpts = resolveLookupOptions(lookups, 'BILLING_CYCLE', const [
      {'code': 'trial', 'label': 'Free Trial'},
      {'code': 'monthly', 'label': 'Monthly'},
      {'code': 'yearly', 'label': 'Yearly'},
    ]);
    final colorPresets = resolveLookupOptions(lookups, 'THEME_COLOR_PRESET', const [
      {'code': '#10B981', 'label': 'Emerald Green'},
      {'code': '#059669', 'label': 'Forest Green'},
      {'code': '#0EA5E9', 'label': 'Sky Blue'},
      {'code': '#3B82F6', 'label': 'Royal Blue'},
      {'code': '#6366F1', 'label': 'Indigo'},
      {'code': '#F59E0B', 'label': 'Amber Gold'},
    ]);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlatformPageHeader(
            eyebrow: 'MULTI-TENANT PROVISIONING CONSOLE',
            title: 'Register & Invite New Institute',
            subtitle: 'Allocates isolated institute_id RLS partitions, provisions subscription & storage quota, maps custom domains, records DPDP notices, and dispatches a zero-password 72h activation link.',
            icon: Icons.add_business_rounded,
            actions: [
              ShamiitRouteLink(
                route: '/platform/institutes',
                onTapOverride: () => context.go('/platform/institutes'),
                child: PlatformPageHeader.secondaryButton(
                  context: context,
                  onPressed: () => context.go('/platform/institutes'),
                  icon: Icons.arrow_back_rounded,
                  label: 'Back to Directory',
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_result != null)
            _buildSuccessLaunchpad(context, primary, isDark)
          else
            LayoutBuilder(
              builder: (ctx, c) {
                final wizard = Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildStepperBar(isDark, primary),
                      const SizedBox(height: 14),
                      if (_currentStep == 0) _buildStep1Identity(boardOpts, isDark, primary),
                      if (_currentStep == 1) _buildStep2Admins(isDark, primary),
                      if (_currentStep == 2) _buildStep3PlanAndBranding(cycleOpts, yearOpts, colorPresets, isDark, primary),
                      if (_currentStep == 3) _buildStep4ReviewAndLegal(isDark, primary),
                      const SizedBox(height: 14),
                      _buildWizardNavButtons(primary),
                    ],
                  ),
                );
                final preview = _buildLiveTenantPreviewCard(isDark, primary);
                if (c.maxWidth < 1040) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      wizard,
                      const SizedBox(height: 16),
                      preview,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 7, child: wizard),
                    const SizedBox(width: 16),
                    Expanded(flex: 4, child: preview),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildStepperBar(bool isDark, Color primary) {
    const steps = [
      (0, 'Identity & Domain', Icons.apartment_rounded),
      (1, 'Admin Delegation', Icons.admin_panel_settings_outlined),
      (2, 'Plan & Branding', Icons.workspace_premium_outlined),
      (3, 'DPDP & Launch', Icons.verified_user_outlined),
    ];
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: steps.map((s) {
          final active = _currentStep == s.$1;
          final done = _currentStep > s.$1;
          return InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _currentStep = s.$1),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: active
                    ? primary.withValues(alpha: 0.14)
                    : done
                        ? const Color(0xFF10B981).withValues(alpha: 0.1)
                        : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: active
                      ? primary
                      : done
                          ? const Color(0xFF10B981).withValues(alpha: 0.4)
                          : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(done ? Icons.check_circle : s.$3, size: 16, color: active ? primary : (done ? const Color(0xFF10B981) : Colors.grey)),
                  const SizedBox(width: 6),
                  Text(
                    '${s.$1 + 1}. ${s.$2}',
                    style: GoogleFonts.dmSans(
                      fontSize: 12.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                      color: active ? primary : null,
                    ),
                  ),
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildStep1Identity(List<Map<String, String>> boardOpts, bool isDark, Color primary) {
    return PlatformSectionCard(
      title: 'Step 1 • Institutional Identity, Regulatory Board & Tenant Domain',
      subtitle: 'Establishes unique institute code, institutional email, UDISE / affiliation metadata, and isolated tenant slug.',
      trailing: [
        PlatformPageHeader.secondaryButton(
          context: context,
          onPressed: _checkingAvail ? null : _checkAvailability,
          icon: Icons.verified_outlined,
          label: _checkingAvail ? 'Checking...' : 'Check Availability & Auto-Slug',
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_availability != null) ...[
            Builder(builder: (_) {
              final allOk = _availability!['name_available'] == true &&
                  _availability!['code_available'] == true &&
                  _availability!['domain_available'] != false &&
                  _availability!['admin_email_available'] != false;
              final domReason = _availability!['domain_conflict_reason']?.toString();
              final emailReason = _availability!['admin_email_conflict_reason']?.toString();
              return Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: allOk
                      ? const Color(0xFF10B981).withValues(alpha: 0.1)
                      : const Color(0xFFEF4444).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: allOk
                        ? const Color(0xFF10B981).withValues(alpha: 0.4)
                        : const Color(0xFFEF4444).withValues(alpha: 0.4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 14,
                      runSpacing: 6,
                      children: [
                        Text('Name: ${_availability!['name_available'] == true ? 'Available' : 'Already Taken'}', style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w700)),
                        Text('Code: ${_availability!['code_available'] == true ? 'Available' : 'Conflict'}', style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w700)),
                        Text('Domain: ${_availability!['domain_available'] == true ? 'Available' : 'Taken / Unavailable'}', style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w700)),
                      ],
                    ),
                    if (domReason != null && domReason.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(domReason, style: GoogleFonts.dmSans(fontSize: 11.5, color: const Color(0xFFDC2626))),
                      ),
                    if (emailReason != null && emailReason.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(emailReason, style: GoogleFonts.dmSans(fontSize: 11.5, color: const Color(0xFFDC2626))),
                      ),
                  ],
                ),
              );
            }),
          ],
          _twoCol(
            context,
            TextFormField(
              controller: _nameCtrl,
              decoration: complianceInputDecoration(context, 'Institute / Organization Full Name *', hint: 'e.g. Heritage International Academy'),
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Institute name is required' : null,
            ),
            TextFormField(
              controller: _codeCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: complianceInputDecoration(context, 'Institute Code (Auto-generated if empty)', hint: 'e.g. SCH-HIA01'),
            ),
          ),
          const SizedBox(height: 12),
          _threeCol(
            context,
            AppSearchableDropdown<String>(
              label: 'Education Board *',
              value: boardOpts.any((b) => b['code'] == _board) ? _board : boardOpts.first['code'],
              items: boardOpts.map((b) => b['code']!).toList(),
              itemLabel: (c) => labelForCode(boardOpts, c),
              compact: false,
              pinAllOption: false,
              onChanged: (v) => setState(() => _board = v ?? _board),
            ),
            Builder(
              builder: (_) {
                final typeOpts = ref.watch(platformLookupsProvider).optionsFor('INSTITUTE_TYPE');
                final typeItems = typeOpts.isNotEmpty
                    ? typeOpts.map((e) => e.label).toSet().toList()
                    : const ['School', 'Institute', 'College', 'University', 'Coaching / Academy'];
                final curType = typeItems.contains(_instituteType) ? _instituteType : typeItems.first;
                return AppSearchableDropdown<String>(
                  label: 'Institution Type',
                  value: curType,
                  items: typeItems,
                  compact: false,
                  pinAllOption: false,
                  onChanged: (v) => setState(() => _instituteType = v ?? curType),
                );
              },
            ),
            TextFormField(
              controller: _udiseCtrl,
              decoration: complianceInputDecoration(context, 'Affiliation / UDISE No.', hint: 'e.g. CBSE-2730142'),
            ),
          ),
          const SizedBox(height: 12),
          _threeCol(
            context,
            TextFormField(
              controller: _instituteEmailCtrl,
              decoration: complianceInputDecoration(context, 'Official Institute Email *', hint: 'office@institute.edu.in'),
              validator: (v) => (v == null || !v.contains('@')) ? 'Valid institute email required' : null,
            ),
            TextFormField(
              controller: _phoneCtrl,
              decoration: complianceInputDecoration(context, 'Campus Phone Number', hint: '+91 80 4123 9900'),
            ),
            TextFormField(
              controller: _domainCtrl,
              onChanged: (_) => setState(() {}),
              decoration: complianceInputDecoration(context, 'Tenant Subdomain / Custom Domain', hint: 'campus.edushamiit.in'),
            ),
          ),
          const SizedBox(height: 12),
          _twoCol(
            context,
            TextFormField(
              controller: _cityStateCtrl,
              decoration: complianceInputDecoration(context, 'City, State & Pincode', hint: 'Bengaluru, Karnataka - 560103'),
            ),
            TextFormField(
              controller: _addressCtrl,
              decoration: complianceInputDecoration(context, 'Registered Campus Address', hint: 'Plot 14, Knowledge Park Road'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStep2Admins(bool isDark, Color primary) {
    return PlatformSectionCard(
      title: 'Step 2 • Primary Institute Administrator & Campus Delegation',
      subtitle: 'Set an optional initial login password or let the administrator activate via a 72-hour invite link.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: primary.withValues(alpha: 0.3)),
            ),
            child: Row(
              children: [
                Icon(Icons.lock_outline_rounded, size: 18, color: primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Credential Provisioning: Set an optional Initial Admin Password (min 8 chars) for instant sign-in, or leave blank to use the 72-hour activation link. Admins can reset their password anytime via Forgot Password.',
                    style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          _threeCol(
            context,
            TextFormField(
              controller: _adminNameCtrl,
              decoration: complianceInputDecoration(context, 'Primary Admin Full Name *', hint: 'Dr. Meenakshi Rao'),
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Primary admin name required' : null,
            ),
            TextFormField(
              controller: _adminEmailCtrl,
              onChanged: (_) {
                if (_availability != null && _availability!.containsKey('admin_email_available')) {
                  setState(() {
                    _availability!.remove('admin_email_available');
                    _availability!.remove('admin_email_conflict_reason');
                  });
                }
              },
              onEditingComplete: _checkAvailability,
              decoration: complianceInputDecoration(context, 'Primary Admin Official Email *', hint: 'principal@institute.edu.in').copyWith(
                suffixIcon: IconButton(
                  tooltip: 'Verify Email Availability',
                  icon: const Icon(Icons.verified_user_outlined, size: 18),
                  onPressed: _checkAvailability,
                ),
              ),
              validator: (v) => (v == null || !v.contains('@')) ? 'Valid admin email required' : null,
            ),
            TextFormField(
              controller: _adminPhoneCtrl,
              decoration: complianceInputDecoration(context, 'Admin Mobile (WhatsApp / SMS OTP)', hint: '+91 98450 11223'),
            ),
          ),
          if (_availability != null && _availability!['admin_email_available'] == false) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFEF4444).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFEF4444).withValues(alpha: 0.4)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline_rounded, size: 18, color: Color(0xFFDC2626)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${_availability!['admin_email_conflict_reason'] ?? 'This administrator email is already in use.'}',
                      style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w600, color: const Color(0xFFB91C1C)),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          _twoCol(
            context,
            TextFormField(
              controller: _ownerPasswordCtrl,
              obscureText: _obscurePassword,
              decoration: complianceInputDecoration(
                context,
                'Initial Admin Password (Optional — min 8 chars)',
                hint: 'Leave blank to use activation link only',
              ).copyWith(
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Generate strong password',
                      icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                      onPressed: () {
                        setState(() {
                          _ownerPasswordCtrl.text = _generateStrongPassword();
                          _obscurePassword = false;
                        });
                      },
                    ),
                    IconButton(
                      tooltip: _obscurePassword ? 'Show password' : 'Hide password',
                      icon: Icon(_obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
                      onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                    ),
                  ],
                ),
              ),
              validator: (v) {
                final val = (v ?? '').trim();
                if (val.isNotEmpty && val.length < 8) {
                  return 'Minimum 8 characters required if setting a password';
                }
                return null;
              },
            ),
            TextFormField(
              controller: _billingEmailCtrl,
              decoration: complianceInputDecoration(context, 'Finance / Invoice Contact Email (Optional — defaults to Principal)', hint: 'accounts@institute.edu.in'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStep3PlanAndBranding(
    List<Map<String, String>> cycleOpts,
    List<Map<String, String>> yearOpts,
    List<Map<String, String>> colorPresets,
    bool isDark,
    Color primary,
  ) {
    return PlatformSectionCard(
      title: 'Step 3 • Subscription Tier, Quotas, Branding & Module Entitlements',
      subtitle: 'Select commercial SaaS tier, student/storage caps, portal color palette, and optional module overrides.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_plans.isNotEmpty) ...[
            Text('Compare & Select SaaS Plan', style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: _plans.map((p) {
                final code = '${p['code']}';
                final selected = code.toLowerCase() == _planCode.toLowerCase();
                final cur = '${p['currency'] ?? 'INR'}'.toUpperCase();
                final perUserDay = (p['price_per_user_per_day'] as num?)?.toDouble() ?? 0;
                final maxUsers = (p['max_users'] as num?)?.toInt() ?? 500;
                final yearly = (p['price_per_year'] as num?) ?? (perUserDay * maxUsers * 365);
                final serverType = '${p['server_type'] ?? 'professional'}'.toLowerCase();
                final serverLabel = serverType == 'bare_metal' ? 'Bare Metal' : 'Professional';
                final serverGb = (p['server_size_gb'] as num?)?.toInt() ??
                    (((p['max_storage_mb'] as num?) ?? 51200) / 1024).ceil();
                final aiOn = p['ai_enabled'] == true || ((p['ai_token_limit'] as num?) ?? 0) > 0;
                final aiTokens = (p['ai_token_limit'] as num?)?.toInt() ?? 0;
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setState(() => _planCode = code),
                  child: Container(
                    width: 240,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: selected ? primary.withValues(alpha: 0.1) : (isDark ? const Color(0xFF111827) : const Color(0xFFF8FAFC)),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected ? primary : (isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
                        width: selected ? 1.8 : 1.0,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(child: Text('${p['name']}', style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.w700, color: selected ? primary : null))),
                            if (selected) Icon(Icons.check_circle_rounded, size: 18, color: primary),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          perUserDay > 0
                              ? '$cur ${perUserDay.toStringAsFixed(2)} / user / day'
                              : '$cur ${yearly.toStringAsFixed(0)} / yr',
                          style: GoogleFonts.dmSans(fontSize: 13.5, fontWeight: FontWeight.w800, color: primary),
                        ),
                        if (_billingCycle == 'trial') ...[
                          const SizedBox(height: 3),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: primary.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              'Includes ${p['trial_days'] ?? 14}-Day Free Trial',
                              style: GoogleFonts.dmSans(fontSize: 10.5, fontWeight: FontWeight.w700, color: primary),
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          'Up to $maxUsers Users • $serverLabel ($serverGb GB)\n${aiOn ? 'AI Quota: $aiTokens tokens' : 'AI Add-on Optional'}',
                          style: GoogleFonts.dmSans(fontSize: 11.5, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
          ],
          _threeCol(
            context,
            AppSearchableDropdown<String>(
              label: 'Billing Cycle',
              value: cycleOpts.any((c) => c['code'] == _billingCycle) ? _billingCycle : 'trial',
              items: cycleOpts.map((c) => c['code']!).toList(),
              itemLabel: (c) => labelForCode(cycleOpts, c),
              compact: false,
              pinAllOption: false,
              onChanged: (v) => setState(() => _billingCycle = v ?? _billingCycle),
            ),
            AppSearchableDropdown<String>(
              label: 'Default Academic Year',
              value: yearOpts.any((y) => y['value_name'] == _academicYear || y['code'] == _academicYear) ? _academicYear : yearOpts.first['code'],
              items: yearOpts.map((y) => y['code']!).toList(),
              itemLabel: (c) => labelForCode(yearOpts, c),
              compact: false,
              pinAllOption: false,
              onChanged: (v) => setState(() => _academicYear = v ?? _academicYear),
            ),
            TextFormField(
              controller: _primaryColorCtrl,
              onChanged: (_) => setState(() {}),
              decoration: complianceInputDecoration(context, 'Campus Theme Color Hex', hint: '#10B981'),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: colorPresets.map((cp) {
              final hex = cp['code']!;
              final active = _primaryColorCtrl.text.trim().toUpperCase() == hex.toUpperCase();
              final colVal = int.tryParse('FF${hex.replaceFirst('#', '')}', radix: 16);
              return ChoiceChip(
                selected: active,
                avatar: colVal != null ? CircleAvatar(backgroundColor: Color(colVal), radius: 8) : null,
                label: Text('${cp['label']}', style: GoogleFonts.dmSans(fontSize: 11.5)),
                onSelected: (_) => setState(() => _primaryColorCtrl.text = hex),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          AppGradientSwitchListTile(
            value: _seedDemoData,
            onChanged: (v) => setState(() => _seedDemoData = v),
            contentPadding: EdgeInsets.zero,
            title: const Text('Pre-seed Starter Academic Classes & Sample Roles'),
            subtitle: const Text('Helps new principals explore timetable and attendance immediately upon activation'),
          ),
          AppGradientSwitchListTile(
            value: _sendRenewalReminders,
            onChanged: (v) => setState(() => _sendRenewalReminders = v),
            contentPadding: EdgeInsets.zero,
            title: const Text('Automated Billing & Trial Renewal Reminders'),
          ),
          if (_featuresCatalog.isNotEmpty) ...[
            const SizedBox(height: 6),
            TextButton.icon(
              onPressed: () => setState(() => _showAdvancedModules = !_showAdvancedModules),
              icon: Icon(_showAdvancedModules ? Icons.expand_less : Icons.tune_rounded, size: 17),
              label: Text(_showAdvancedModules ? 'Hide Initial Feature Overrides' : 'Customize Initial Feature Overrides (${_featureOverrides.length} customized)'),
            ),
            if (_showAdvancedModules)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _featuresCatalog.map((f) {
                  final k = '${f['feature_key']}';
                  final cur = _featureOverrides[k];
                  return FilterChip(
                    selected: cur == true,
                    label: Text('${f['feature_name']}', style: GoogleFonts.dmSans(fontSize: 11.5)),
                    onSelected: (v) => setState(() => _featureOverrides[k] = v),
                  );
                }).toList(),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildStep4ReviewAndLegal(bool isDark, Color primary) {
    return PlatformSectionCard(
      title: 'Step 4 • India DPDP Act 2023 Disclosures & Provisioning Review',
      subtitle: 'Acknowledge mandatory SaaS agreements recorded cleanly in agreement_acceptances.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_agreements.isNotEmpty)
            ..._agreements.map((a) {
              final id = '${a['id']}';
              final mandatory = a['is_mandatory'] == true;
              return CheckboxListTile(
                value: _acceptedAgreements.contains(id),
                onChanged: (v) => setState(() {
                  if (v == true) {
                    _acceptedAgreements.add(id);
                  } else {
                    _acceptedAgreements.remove(id);
                  }
                }),
                title: Row(
                  children: [
                    Expanded(child: Text('${a['title']}', style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 13.5))),
                    if (mandatory) const PlatformStatusBadge('mandatory'),
                  ],
                ),
                subtitle: Text('${a['summary'] ?? ''}', style: GoogleFonts.dmSans(fontSize: 12)),
              );
            })
          else
            const Text('All platform compliance baselines active.'),
        ],
      ),
    );
  }

  Widget _buildWizardNavButtons(Color primary) {
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 10,
        children: [
          if (_currentStep > 0)
            PlatformPageHeader.secondaryButton(
              context: context,
              onPressed: () => setState(() => _currentStep -= 1),
              icon: Icons.arrow_back_rounded,
              label: 'Previous Step',
            )
          else
            const SizedBox.shrink(),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (_currentStep < 3)
                PlatformPageHeader.secondaryButton(
                  context: context,
                  onPressed: () => setState(() => _currentStep += 1),
                  icon: Icons.arrow_forward_rounded,
                  label: 'Next Step',
                ),
              PlatformPageHeader.primaryButton(
                onPressed: _submitting ? null : _submit,
                icon: Icons.rocket_launch_rounded,
                label: _submitting ? 'Provisioning Tenant...' : 'Register Institute & Send Invite',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLiveTenantPreviewCard(bool isDark, Color primary) {
    final plan = _selectedPlan;
    final checks = [
      ('Institute Identity', _nameCtrl.text.trim().isNotEmpty && _instituteEmailCtrl.text.contains('@')),
      ('Admin Invite', _adminNameCtrl.text.trim().isNotEmpty && _adminEmailCtrl.text.contains('@')),
      ('SaaS Tier Chosen', _planCode.isNotEmpty),
      ('DPDP Notices Ack', _agreements.where((a) => a['is_mandatory'] == true).every((a) => _acceptedAgreements.contains('${a['id']}'))),
    ];
    final readyCount = checks.where((c) => c.$2).length;

    return PlatformSectionCard(
      title: 'Live Tenant Preview',
      subtitle: 'Readiness: $readyCount / ${checks.length} essentials verified',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [_brandColor, Color.lerp(_brandColor, const Color(0xFF0F172A), 0.25) ?? _brandColor]),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _nameCtrl.text.trim().isEmpty ? 'New Institute Campus' : _nameCtrl.text.trim(),
                  style: GoogleFonts.outfit(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  '${_codeCtrl.text.trim().isEmpty ? 'AUTO-CODE' : _codeCtrl.text.trim().toUpperCase()} • $_board • AY $_academicYear',
                  style: GoogleFonts.dmSans(color: Colors.white.withValues(alpha: 0.9), fontSize: 12),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(6)),
                  child: Text(_computedSlug, style: GoogleFonts.jetBrainsMono(color: Colors.white, fontSize: 11)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text('Allocated Quotas & Plan', style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          _kv('Plan Tier', '${plan?['name'] ?? _planCode.toUpperCase()} ($_billingCycle)'),
          _kv('Per-User / Day', '${plan?['currency'] ?? 'INR'} ${((plan?['price_per_user_per_day'] as num?) ?? 0).toStringAsFixed(2)}'),
          _kv('User Capacity', '${plan?['max_users'] ?? 500} max users'),
          _kv(
            'Server Tier',
            '${'${plan?['server_type'] ?? 'professional'}' == 'bare_metal' ? 'Bare Metal' : 'Professional'} (${plan?['server_size_gb'] ?? 100} GB)',
          ),
          _kv(
            'AI Integration',
            (plan?['ai_enabled'] == true || ((plan?['ai_token_limit'] as num?) ?? 0) > 0)
                ? '${plan?['ai_token_limit'] ?? 0} tokens/mo'
                : 'Disabled',
          ),
          _kv('Primary Admin', _adminEmailCtrl.text.trim().isEmpty ? 'Pending' : _adminEmailCtrl.text.trim()),
          const Divider(height: 20),
          ...checks.map((c) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Icon(c.$2 ? Icons.check_circle_rounded : Icons.radio_button_unchecked, size: 16, color: c.$2 ? const Color(0xFF10B981) : Colors.grey),
                    const SizedBox(width: 8),
                    Text(c.$1, style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: c.$2 ? FontWeight.w600 : FontWeight.w400)),
                  ],
                ),
              )),
        ],
      ),
    );
  }

  Widget _buildSuccessLaunchpad(BuildContext context, Color primary, bool isDark) {
    final token = '${_result!['activation_token'] ?? ''}';
    final activationUrl = '${_result!['activation_url'] ?? ''}';
    final portalLoginUrl = '${_result!['portal_login_url'] ?? ''}';
    final emailDispatched = _result!['email_dispatched'] == true;
    final hasInitPw = _result!['initial_password_configured'] == true;
    final probe = _result!['domain_probe'] is Map
        ? Map<String, dynamic>.from(_result!['domain_probe'] as Map)
        : null;
    final dnsSt = probe?['dns_status']?.toString();
    final tlsSt = probe?['tls_status']?.toString();
    final domUrl = probe?['domain']?.toString() ?? _domainCtrl.text.trim();
    return PlatformSectionCard(
      title: 'Tenant Provisioned Successfully • ${_result!['institute_code']}',
      subtitle: hasInitPw
          ? 'Row-level isolation, storage quota, DPDP disclosures, and initial admin login credentials are live. The administrator can reset their password anytime via Forgot Password.'
          : 'Row-level isolation, storage quota, DPDP disclosures, and 72-hour admin invitation are live.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              PlatformStatusBadge('${_result!['status'] ?? 'trial'}'),
              Chip(avatar: const Icon(Icons.check_circle, color: Color(0xFF10B981), size: 16), label: Text('Admin: ${_adminEmailCtrl.text.trim()}')),
              Chip(avatar: const Icon(Icons.language, size: 16), label: Text(domUrl.isNotEmpty ? domUrl : _computedSlug)),
              Chip(
                avatar: Icon(
                  emailDispatched ? Icons.mark_email_read_rounded : Icons.mark_email_unread_rounded,
                  color: emailDispatched ? const Color(0xFF10B981) : const Color(0xFFD97706),
                  size: 16,
                ),
                label: Text(emailDispatched ? 'Activation Email Sent' : 'Email Not Dispatched — Copy Link Below'),
              ),
              if (tlsSt == 'active')
                const Chip(
                  avatar: Icon(Icons.lock_rounded, color: Color(0xFF10B981), size: 16),
                  label: Text("Let's Encrypt SSL Active"),
                )
              else if (dnsSt != null && dnsSt.isNotEmpty)
                Chip(
                  avatar: const Icon(Icons.dns_outlined, color: Color(0xFF0EA5E9), size: 16),
                  label: Text('DNS: $dnsSt • SSL: ${tlsSt ?? 'pending'}'),
                ),
              if (hasInitPw)
                const Chip(
                  avatar: Icon(Icons.vpn_key_rounded, color: Color(0xFF10B981), size: 16),
                  label: Text('Initial Password Ready (Resettable via Forgot Password)'),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (activationUrl.isNotEmpty) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF111827) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: primary.withValues(alpha: 0.4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    'Activation Link: $activationUrl',
                    style: GoogleFonts.jetBrainsMono(fontSize: 12.5, fontWeight: FontWeight.w700, color: primary),
                  ),
                  if (portalLoginUrl.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    SelectableText(
                      'Portal Login URL: $portalLoginUrl',
                      style: GoogleFonts.jetBrainsMono(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF111827) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: primary.withValues(alpha: 0.4)),
            ),
            child: SelectableText(
              '72-Hour Activation Token: $token',
              style: GoogleFonts.jetBrainsMono(fontSize: 13, fontWeight: FontWeight.w700, color: primary),
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (activationUrl.isNotEmpty)
                PlatformPageHeader.secondaryButton(
                  context: context,
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: activationUrl));
                    showPlatformToast(context, 'Activation link copied to clipboard.');
                  },
                  icon: Icons.link_rounded,
                  label: 'Copy Activation Link',
                ),
              PlatformPageHeader.secondaryButton(
                context: context,
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: token));
                  showPlatformToast(context, 'Activation token copied to clipboard.');
                },
                icon: Icons.copy_rounded,
                label: 'Copy Token',
              ),
              PlatformPageHeader.secondaryButton(
                context: context,
                onPressed: () => setState(() {
                  _result = null;
                  _currentStep = 0;
                }),
                icon: Icons.add_rounded,
                label: 'Register Another Institute',
              ),
              ShamiitRouteLink(
                route: '/platform/institutes/${_result!['institute_id']}',
                onTapOverride: () => context.go('/platform/institutes/${_result!['institute_id']}'),
                child: PlatformPageHeader.primaryButton(
                  onPressed: () => context.go('/platform/institutes/${_result!['institute_id']}'),
                  icon: Icons.open_in_new_rounded,
                  label: 'Open Tenant 360 Console',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k, style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
            Flexible(child: Text(v, textAlign: TextAlign.end, style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w700))),
          ],
        ),
      );

  Widget _twoCol(BuildContext context, Widget a, Widget b) {
    return LayoutBuilder(
      builder: (ctx, c) => c.maxWidth < 680
          ? Column(children: [a, const SizedBox(height: 12), b])
          : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)]),
    );
  }

  Widget _threeCol(BuildContext context, Widget a, Widget b, Widget d) {
    return LayoutBuilder(
      builder: (ctx, c) => c.maxWidth < 780
          ? Column(children: [a, const SizedBox(height: 12), b, const SizedBox(height: 12), d])
          : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b), const SizedBox(width: 12), Expanded(child: d)]),
    );
  }
}
