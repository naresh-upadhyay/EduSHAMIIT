import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

import 'platform_compliance_dialogs.dart';

Future<bool> showInviteInstituteAdminDialog(
  BuildContext context, {
  required String instituteId,
  required String instituteName,
  String? prefillEmail,
  String? prefillName,
}) async {
  final nameCtrl = TextEditingController(text: prefillName ?? '');
  final emailCtrl = TextEditingController(text: prefillEmail ?? '');
  final phoneCtrl = TextEditingController();
  String roleName = 'admin';
  String? issuedToken;
  bool saving = false;

  final res = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: Text(
          issuedToken == null ? 'Invite Institute Administrator • $instituteName' : 'Activation Invitation Ready',
          style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
        ),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: issuedToken != null
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('72-hour zero-password activation token issued to ${emailCtrl.text.trim()}:', style: GoogleFonts.dmSans(fontSize: 13)),
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Theme.of(ctx).colorScheme.primary.withValues(alpha: 0.4)),
                        ),
                        child: SelectableText(issuedToken!, style: GoogleFonts.jetBrainsMono(fontSize: 12.5, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(controller: nameCtrl, decoration: complianceInputDecoration(ctx, 'Full Name *')),
                      const SizedBox(height: 12),
                      TextField(controller: emailCtrl, decoration: complianceInputDecoration(ctx, 'Official Email *')),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(child: TextField(controller: phoneCtrl, decoration: complianceInputDecoration(ctx, 'Mobile Phone'))),
                          const SizedBox(width: 12),
                          Expanded(
                            child: AppSearchableDropdown<String>(
                              label: 'Role',
                              value: roleName,
                              items: SystemLookupService.instance.cachedCodes(
                                'INSTITUTE_USER_ROLE',
                                platformMode: true,
                                fallback: const ['admin', 'principal', 'accountant', 'it_coordinator'],
                              ),
                              itemLabel: (r) => r.replaceAll('_', ' ').toUpperCase(),
                              compact: false,
                              pinAllOption: false,
                              onChanged: (v) => setS(() => roleName = v ?? roleName),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
        ),
        actions: issuedToken != null
            ? [
                TextButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: issuedToken!));
                    showPlatformToast(ctx, 'Token copied.');
                  },
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('Copy Token'),
                ),
                ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Done')),
              ]
            : [
                TextButton(onPressed: saving ? null : () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                ElevatedButton.icon(
                  onPressed: saving
                      ? null
                      : () async {
                          if (nameCtrl.text.trim().isEmpty || !emailCtrl.text.contains('@')) {
                            showPlatformToast(ctx, 'Full name and valid email required', isError: true);
                            return;
                          }
                          setS(() => saving = true);
                          try {
                            final r = await ApiService().post('/platform/institutes/$instituteId/invite-admin', {
                              'full_name': nameCtrl.text.trim(),
                              'email': emailCtrl.text.trim(),
                              'phone': phoneCtrl.text.trim(),
                              'role_name': roleName,
                            });
                            setS(() {
                              issuedToken = '${r['data']?['activation_token'] ?? ''}';
                              saving = false;
                            });
                          } catch (e) {
                            setS(() => saving = false);
                            if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                          }
                        },
                  icon: const Icon(Icons.send_rounded, size: 17),
                  label: const Text('Send Activation Invite'),
                ),
              ],
      ),
    ),
  );
  return res == true;
}

Future<bool> showExtendTrialDialog(
  BuildContext context, {
  required String instituteId,
  required String instituteName,
}) async {
  final daysCtrl = TextEditingController(text: '14');
  final reasonCtrl = TextEditingController(text: 'Extended onboarding evaluation window');
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: Text('Extend Trial / Period • $instituteName', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: daysCtrl,
                  keyboardType: TextInputType.number,
                  decoration: complianceInputDecoration(ctx, 'Additional Days (1–365) *'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: reasonCtrl,
                  maxLines: 2,
                  decoration: complianceInputDecoration(ctx, 'Audit Reason *'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: saving ? null : () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton.icon(
            onPressed: saving
                ? null
                : () async {
                    final days = int.tryParse(daysCtrl.text.trim()) ?? 0;
                    if (days < 1) {
                      showPlatformToast(ctx, 'Enter at least 1 day', isError: true);
                      return;
                    }
                    setS(() => saving = true);
                    try {
                      await ApiService().post('/platform/institutes/$instituteId/trial-extend', {
                        'extra_days': days,
                        'reason': reasonCtrl.text.trim(),
                      });
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                    }
                  },
            icon: const Icon(Icons.more_time_rounded, size: 17),
            label: const Text('Extend Period'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<bool> showChangeSubscriptionPlanDialog(
  BuildContext context, {
  required String instituteId,
  required String currentPlanCode,
  required String currentCycle,
}) async {
  List<Map<String, dynamic>> plans = [];
  try {
    final res = await ApiService().get('/platform/subscriptions', useCache: false);
    plans = (res['data']?['plans'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((e) => (e['plan_type'] ?? 'erp') == 'erp')
        .toList();
  } catch (_) {}

  if (!context.mounted) return false;
  String action = 'upgrade';
  String planCode = currentPlanCode.isNotEmpty ? currentPlanCode : (plans.isNotEmpty ? '${plans.first['code']}' : 'premium');
  String cycle = currentCycle.isNotEmpty ? currentCycle : 'yearly';
  final reasonCtrl = TextEditingController();
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: Text('Manage Subscription Lifecycle', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppSearchableDropdown<String>(
                  label: 'Lifecycle Action',
                  value: action,
                  items: SystemLookupService.instance.cachedCodes(
                    'SUBSCRIPTION_ACTION',
                    platformMode: true,
                    fallback: const ['activate', 'renew', 'upgrade', 'downgrade', 'grace_period', 'cancel'],
                  ),
                  itemLabel: (a) => a.replaceAll('_', ' ').toUpperCase(),
                  compact: false,
                  pinAllOption: false,
                  onChanged: (v) => setS(() => action = v ?? action),
                ),
                const SizedBox(height: 12),
                if (plans.isNotEmpty)
                  AppSearchableDropdown<String>(
                    label: 'Target Plan Tier',
                    value: plans.any((p) => '${p['code']}' == planCode) ? planCode : '${plans.first['code']}',
                    items: plans.map((p) => '${p['code']}').toList(),
                    itemLabel: (c) {
                      final p = plans.firstWhere((e) => '${e['code']}' == c, orElse: () => {});
                      return '${p['name'] ?? c} (${formatInr(p['price_per_month'] as num?)}/mo)';
                    },
                    compact: false,
                    pinAllOption: false,
                    onChanged: (v) => setS(() => planCode = v ?? planCode),
                  ),
                const SizedBox(height: 12),
                AppSearchableDropdown<String>(
                  label: 'Billing Cycle',
                  value: const ['trial', 'monthly', 'yearly'].contains(cycle) ? cycle : 'monthly',
                  items: SystemLookupService.instance.cachedCodes(
                    'BILLING_CYCLE',
                    platformMode: true,
                    fallback: const ['trial', 'monthly', 'yearly'],
                  ),
                  itemLabel: (c) => c.toUpperCase(),
                  compact: false,
                  pinAllOption: false,
                  onChanged: (v) => setS(() => cycle = v ?? cycle),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: reasonCtrl,
                  maxLines: 2,
                  decoration: complianceInputDecoration(ctx, 'Commercial / Audit Note *'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: saving ? null : () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton.icon(
            onPressed: saving
                ? null
                : () async {
                    setS(() => saving = true);
                    try {
                      await ApiService().post('/platform/subscriptions/$instituteId/transition', {
                        'action': action,
                        'plan_code': planCode,
                        'billing_cycle': cycle,
                        'reason': reasonCtrl.text.trim().isEmpty ? 'Platform console lifecycle update' : reasonCtrl.text.trim(),
                      });
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                    }
                  },
            icon: const Icon(Icons.check_rounded, size: 17),
            label: const Text('Apply Transition'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<bool> showIssueInstituteInvoiceDialog(
  BuildContext context, {
  required String instituteId,
  required String instituteName,
  String? planId,
  double defaultSubtotal = 9999,
}) async {
  final subCtrl = TextEditingController(text: defaultSubtotal.toStringAsFixed(0));
  final taxCtrl = TextEditingController(text: (defaultSubtotal * 0.18).toStringAsFixed(0));
  final discCtrl = TextEditingController(text: '0');
  final noteCtrl = TextEditingController(text: 'Annual / Monthly SaaS Subscription Invoice');
  String cycle = 'yearly';
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: Text('Issue SaaS Invoice • $instituteName', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppSearchableDropdown<String>(
                  label: 'Billing Cycle',
                  value: cycle,
                  items: SystemLookupService.instance.cachedCodes(
                    'BILLING_CYCLE',
                    platformMode: true,
                    fallback: const ['monthly', 'yearly'],
                  ),
                  itemLabel: (c) => c.toUpperCase(),
                  compact: false,
                  pinAllOption: false,
                  onChanged: (v) => setS(() => cycle = v ?? cycle),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: subCtrl, keyboardType: TextInputType.number, decoration: complianceInputDecoration(ctx, 'Subtotal (INR) *'))),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: taxCtrl, keyboardType: TextInputType.number, decoration: complianceInputDecoration(ctx, 'GST 18% (INR)'))),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: discCtrl, keyboardType: TextInputType.number, decoration: complianceInputDecoration(ctx, 'Discount'))),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(controller: noteCtrl, maxLines: 2, decoration: complianceInputDecoration(ctx, 'Invoice Line Notes')),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: saving ? null : () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton.icon(
            onPressed: saving
                ? null
                : () async {
                    final sub = double.tryParse(subCtrl.text.trim()) ?? 0;
                    if (sub <= 0) {
                      showPlatformToast(ctx, 'Subtotal must be > 0', isError: true);
                      return;
                    }
                    setS(() => saving = true);
                    try {
                      await ApiService().post('/platform/billing/invoices', {
                        'institute_id': instituteId,
                        if (planId != null) 'plan_id': planId,
                        'billing_cycle': cycle,
                        'subtotal': sub,
                        'tax_amount': double.tryParse(taxCtrl.text.trim()) ?? 0,
                        'discount_amount': double.tryParse(discCtrl.text.trim()) ?? 0,
                        'notes': noteCtrl.text.trim(),
                      });
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                    }
                  },
            icon: const Icon(Icons.receipt_long_rounded, size: 17),
            label: const Text('Generate Invoice'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<bool> showFeatureOverrideModal(
  BuildContext context, {
  required String instituteId,
  required Map<String, dynamic> feature,
}) async {
  bool enabled = feature['effective_enabled'] == true;
  final limitCtrl = TextEditingController(text: feature['effective_limit'] != null ? '${feature['effective_limit']}' : '');
  final reasonCtrl = TextEditingController(text: '${feature['override_reason'] ?? ''}');
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: Text('Feature Entitlement Override • ${feature['feature_name']}', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppGradientSwitchListTile(
                  value: enabled,
                  onChanged: (v) => setS(() => enabled = v),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Enable Feature for This Institute'),
                  subtitle: Text('Plan default: ${feature['plan_enabled'] == true ? 'Enabled' : 'Disabled'}'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: limitCtrl,
                  keyboardType: TextInputType.number,
                  decoration: complianceInputDecoration(ctx, 'Quota / Limit Override (Optional)', hint: 'e.g. 5000'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: reasonCtrl,
                  maxLines: 2,
                  decoration: complianceInputDecoration(ctx, 'Override Justification / Ticket Reference *'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (feature['is_overridden'] == true)
            TextButton(
              onPressed: saving
                  ? null
                  : () async {
                      setS(() => saving = true);
                      try {
                        await ApiService().delete('/platform/subscriptions/$instituteId/feature-override/${feature['feature_key']}');
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } catch (e) {
                        setS(() => saving = false);
                        if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                      }
                    },
              child: const Text('Revert to Plan Default', style: TextStyle(color: Color(0xFFF59E0B))),
            ),
          TextButton(onPressed: saving ? null : () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: saving
                ? null
                : () async {
                    setS(() => saving = true);
                    try {
                      await ApiService().post('/platform/subscriptions/$instituteId/feature-override', {
                        'feature_key': feature['feature_key'],
                        'is_enabled': enabled,
                        'limit_override': int.tryParse(limitCtrl.text.trim()),
                        'reason': reasonCtrl.text.trim().isEmpty ? 'Platform custom entitlement override' : reasonCtrl.text.trim(),
                      });
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                    }
                  },
            child: const Text('Save Override'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}
