import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';


InputDecoration complianceInputDecoration(
  BuildContext context,
  String label, {
  String? hint,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final primary = Theme.of(context).colorScheme.primary;
  final borderColor = isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1);
  return InputDecoration(
    labelText: label,
    hintText: hint,
    filled: true,
    fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: borderColor, width: 1.15),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: primary, width: 1.6),
    ),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: borderColor, width: 1.15),
    ),
  );
}

List<Map<String, String>> resolveLookupOptions(
  PlatformLookupsState lookups,
  String keyCode,
  List<Map<String, String>> fallback,
) {
  final list = lookups.valuesFor(keyCode);
  return list.isNotEmpty ? list : fallback;
}

String labelForCode(List<Map<String, String>> opts, String? code) {
  final target = (code ?? '').toLowerCase();
  for (final o in opts) {
    if ((o['code'] ?? '').toLowerCase() == target) return o['label'] ?? target;
  }
  return (code ?? '').replaceAll('_', ' ');
}

Future<bool> showAgreementUpsertDialog(
  BuildContext context, {
  required PlatformLookupsState lookups,
  Map<String, dynamic>? existing,
}) async {
  final isEdit = existing != null;
  final typeOpts = resolveLookupOptions(lookups, 'AGREEMENT_TYPE', const [
    {'code': 'msa_saas', 'label': 'SaaS Master Subscription Agreement'},
    {'code': 'dpa', 'label': 'Data Processing Addendum (DPDP)'},
    {'code': 'children_data_notice', 'label': 'Children Data Safeguards Notice'},
    {'code': 'privacy_policy', 'label': 'Privacy Policy'},
    {'code': 'acceptable_use', 'label': 'Acceptable Use Policy'},
    {'code': 'sla_addendum', 'label': 'Service Level Addendum (SLA)'},
  ]);
  final statusOpts = resolveLookupOptions(lookups, 'AGREEMENT_STATUS', const [
    {'code': 'active', 'label': 'Active'},
    {'code': 'draft', 'label': 'Draft'},
    {'code': 'archived', 'label': 'Archived'},
  ]);

  final codeCtrl = TextEditingController(text: '${existing?['code'] ?? ''}');
  final titleCtrl = TextEditingController(text: '${existing?['title'] ?? ''}');
  final summaryCtrl = TextEditingController(text: '${existing?['summary'] ?? ''}');
  String type = '${existing?['agreement_type'] ?? typeOpts.first['code']}';
  String status = '${existing?['status'] ?? 'active'}';
  bool mandatory = existing == null ? true : existing['is_mandatory'] == true;
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
        title: Text(
          isEdit ? 'Edit Legal Agreement Metadata' : 'Create New Legal Agreement',
          style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
        ),
        content: SizedBox(
          width: 540,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!isEdit) ...[
                  TextField(
                    controller: codeCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: complianceInputDecoration(ctx, 'Document Code *', hint: 'e.g. DPDP_CONSENT_NOTICE'),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: titleCtrl,
                  decoration: complianceInputDecoration(ctx, 'Legal Agreement Title *'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Agreement Type',
                        value: typeOpts.any((o) => o['code'] == type) ? type : typeOpts.first['code'],
                        items: typeOpts.map((o) => o['code']!).toList(),
                        itemLabel: (c) => labelForCode(typeOpts, c),
                        compact: false,
                        pinAllOption: false,
                        onChanged: (v) => setS(() => type = v ?? type),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Lifecycle Status',
                        value: statusOpts.any((o) => o['code'] == status) ? status : 'active',
                        items: statusOpts.map((o) => o['code']!).toList(),
                        itemLabel: (c) => labelForCode(statusOpts, c),
                        compact: false,
                        pinAllOption: false,
                        onChanged: (v) => setS(() => status = v ?? status),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: summaryCtrl,
                  maxLines: 3,
                  decoration: complianceInputDecoration(ctx, 'Executive Summary & DPDP Scope'),
                ),
                const SizedBox(height: 8),
                AppGradientSwitchListTile(
                  value: mandatory,
                  onChanged: (v) => setS(() => mandatory = v),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mandatory Institute Sign-Off Required'),
                  subtitle: const Text('Enforces acceptance tracking across all active subscribing institutes'),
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
                    if ((!isEdit && codeCtrl.text.trim().isEmpty) || titleCtrl.text.trim().isEmpty) {
                      showPlatformToast(ctx, 'Document code and title are required', isError: true);
                      return;
                    }
                    setS(() => saving = true);
                    try {
                      await ApiService().post('/platform/compliance/agreements', {
                        'agreement_id': existing?['id'],
                        'code': isEdit ? existing['code'] : codeCtrl.text.trim().toUpperCase(),
                        'agreement_type': type,
                        'title': titleCtrl.text.trim(),
                        'summary': summaryCtrl.text.trim(),
                        'is_mandatory': mandatory,
                        'status': status,
                      });
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                    }
                  },
            icon: const Icon(Icons.save_rounded, size: 17),
            label: Text(isEdit ? 'Save Changes' : 'Create Agreement'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<bool> showPublishVersionDialog(
  BuildContext context,
  Map<String, dynamic> agreement,
) async {
  final current = agreement['current_version'] as Map<String, dynamic>?;
  final currentVer = '${current?['version_number'] ?? '1.0.0'}';
  final parts = currentVer.split('.');
  String nextVer = '1.1.0';
  if (parts.length == 3) {
    final minor = (int.tryParse(parts[1]) ?? 0) + 1;
    nextVer = '${parts[0]}.$minor.0';
  }
  final verCtrl = TextEditingController(text: nextVer);
  final jurCtrl = TextEditingController(text: '${current?['jurisdiction'] ?? 'India (DPDP Act 2023 & Rules 2025)'}');
  final chgCtrl = TextEditingController();
  final mdCtrl = TextEditingController(
    text: '${current?['content_markdown'] ?? '# ${agreement['title']}\n\nEffective Jurisdiction: India (DPDP Act 2023)'}',
  );
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(maxWidth: 640),
        title: Text('Publish New Version • ${agreement['title']}', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 640,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: verCtrl,
                        decoration: complianceInputDecoration(ctx, 'Version Number *', hint: 'e.g. 2.0.0'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: jurCtrl,
                        decoration: complianceInputDecoration(ctx, 'Jurisdiction & Regulatory Framework'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: chgCtrl,
                  decoration: complianceInputDecoration(ctx, 'Change Summary (What Changed)', hint: 'e.g. Aligned verifiable parental consent clause to DPDP Rules 2025 Rule 10'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: mdCtrl,
                  maxLines: 10,
                  style: GoogleFonts.jetBrainsMono(fontSize: 12.5),
                  decoration: complianceInputDecoration(ctx, 'Legal Agreement Text (Markdown) *'),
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
                    if (verCtrl.text.trim().isEmpty || mdCtrl.text.trim().isEmpty) {
                      showPlatformToast(ctx, 'Version and legal text are required', isError: true);
                      return;
                    }
                    setS(() => saving = true);
                    try {
                      await ApiService().post('/platform/compliance/agreements/${agreement['id']}/versions', {
                        'version_number': verCtrl.text.trim(),
                        'content_markdown': mdCtrl.text,
                        'jurisdiction': jurCtrl.text.trim(),
                        'change_summary': chgCtrl.text.trim(),
                      });
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                    }
                  },
            icon: const Icon(Icons.publish_rounded, size: 17),
            label: const Text('Publish & Make Current'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<bool> showRecordAcceptanceDialog(
  BuildContext context, {
  required List<Map<String, dynamic>> institutes,
  required List<Map<String, dynamic>> agreements,
  String? preselectedInstituteId,
  String? preselectedAgreementId,
}) async {
  if (institutes.isEmpty || agreements.isEmpty) {
    showPlatformToast(context, 'Active institutes and agreements are required', isError: true);
    return false;
  }
  String instituteId = preselectedInstituteId ?? '${institutes.first['id']}';
  String agreementId = preselectedAgreementId ?? '${agreements.first['id']}';

  Map<String, dynamic>? selectedInstitute() {
    for (final s in institutes) {
      if ('${s['id']}' == instituteId) return s;
    }
    return institutes.first;
  }

  Map<String, dynamic>? selectedAgreement() {
    for (final a in agreements) {
      if ('${a['id']}' == agreementId) return a;
    }
    return agreements.first;
  }

  final s0 = selectedInstitute();
  final nameCtrl = TextEditingController(text: '${s0?['owner_name'] ?? ''}'.isNotEmpty ? '${s0?['owner_name']}' : 'Institute Authorized Signatory');
  final emailCtrl = TextEditingController(text: '${s0?['owner_email'] ?? ''}');
  String signerRole = 'institute_owner';
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final ag = selectedAgreement();
        final curVer = ag?['current_version'] as Map<String, dynamic>?;
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 520),
          title: Text('Record Signed Institute Acceptance', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppSearchableDropdown<String>(
                    label: 'Subscribing Institute *',
                    value: instituteId,
                    items: institutes.map((e) => '${e['id']}').toList(),
                    itemLabel: (id) => '${institutes.firstWhere((e) => '${e['id']}' == id, orElse: () => {})['name'] ?? id}',
                    compact: false,
                    pinAllOption: false,
                    onChanged: (v) {
                      if (v == null) return;
                      setS(() {
                        instituteId = v;
                        final sc = selectedInstitute();
                        if ('${sc?['owner_name'] ?? ''}'.isNotEmpty) nameCtrl.text = '${sc?['owner_name']}';
                        if ('${sc?['owner_email'] ?? ''}'.isNotEmpty) emailCtrl.text = '${sc?['owner_email']}';
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  AppSearchableDropdown<String>(
                    label: 'Legal Document *',
                    value: agreementId,
                    items: agreements.map((e) => '${e['id']}').toList(),
                    itemLabel: (id) {
                      final item = agreements.firstWhere((e) => '${e['id']}' == id, orElse: () => {});
                      final ver = (item['current_version'] as Map?)?['version_number'] ?? '1.0.0';
                      return '${item['title'] ?? id} (v$ver)';
                    },
                    compact: false,
                    pinAllOption: false,
                    onChanged: (v) => setS(() => agreementId = v ?? agreementId),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: nameCtrl,
                          decoration: complianceInputDecoration(ctx, 'Authorized Signer Name *'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: AppSearchableDropdown<String>(
                          label: 'Signer Role',
                          value: signerRole,
                          items: SystemLookupService.instance.cachedCodes(
                            'AGREEMENT_SIGNER_ROLE',
                            platformMode: true,
                            fallback: const ['institute_owner', 'institute_admin', 'principal', 'trustee_board'],
                          ),
                          itemLabel: (v) => v.replaceAll('_', ' ').toUpperCase(),
                          compact: false,
                          pinAllOption: false,
                          onChanged: (v) => setS(() => signerRole = v ?? signerRole),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: emailCtrl,
                    decoration: complianceInputDecoration(ctx, 'Signer Official Email *'),
                  ),
                  if (curVer == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text('Selected document has no published version yet.', style: GoogleFonts.dmSans(color: const Color(0xFFEF4444), fontSize: 12)),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: saving ? null : () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton.icon(
              onPressed: saving || curVer == null
                  ? null
                  : () async {
                      if (nameCtrl.text.trim().isEmpty || emailCtrl.text.trim().isEmpty) {
                        showPlatformToast(ctx, 'Signer name and email are required', isError: true);
                        return;
                      }
                      setS(() => saving = true);
                      try {
                        await ApiService().post('/platform/compliance/agreements/accept', {
                          'institute_id': instituteId,
                          'agreement_id': agreementId,
                          'version_id': curVer['id'],
                          'accepted_by_name': nameCtrl.text.trim(),
                          'accepted_by_email': emailCtrl.text.trim(),
                          'accepted_by_role': signerRole,
                        });
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } catch (e) {
                        setS(() => saving = false);
                        if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                      }
                    },
              icon: const Icon(Icons.verified_rounded, size: 17),
              label: const Text('Record Signed Acceptance'),
            ),
          ],
        );
      },
    ),
  );
  return ok == true;
}

Future<bool> showDpdpRequestDialog(
  BuildContext context, {
  required PlatformLookupsState lookups,
  required List<Map<String, dynamic>> institutes,
  Map<String, dynamic>? existing,
}) async {
  final isEdit = existing != null;
  final reqTypes = resolveLookupOptions(lookups, 'DPDP_REQUEST_TYPE', const [
    {'code': 'access', 'label': 'Data Access Summary'},
    {'code': 'correction', 'label': 'Data Correction'},
    {'code': 'portability', 'label': 'Data Export / Portability'},
    {'code': 'consent_withdrawal', 'label': 'Consent Withdrawal'},
    {'code': 'erasure', 'label': 'Right to Erasure (Sec. 12)'},
  ]);
  final subjTypes = resolveLookupOptions(lookups, 'DPDP_SUBJECT_TYPE', const [
    {'code': 'student', 'label': 'Student (Minor <18)'},
    {'code': 'parent_guardian', 'label': 'Parent / Legal Guardian'},
    {'code': 'teacher', 'label': 'Teacher / Faculty'},
    {'code': 'staff', 'label': 'Institute Staff'},
    {'code': 'institute_admin', 'label': 'Institute Administrator'},
  ]);
  final statusOpts = resolveLookupOptions(lookups, 'DPDP_REQUEST_STATUS', const [
    {'code': 'submitted', 'label': 'Submitted'},
    {'code': 'verifying', 'label': 'Verifying Identity / Guardian'},
    {'code': 'in_progress', 'label': 'In Progress'},
    {'code': 'completed', 'label': 'Completed'},
    {'code': 'rejected', 'label': 'Rejected'},
  ]);
  final guardianOpts = resolveLookupOptions(lookups, 'DPDP_GUARDIAN_STATUS', const [
    {'code': 'not_required', 'label': 'Not Required (Adult)'},
    {'code': 'pending', 'label': 'Pending Guardian Verification'},
    {'code': 'verified', 'label': 'Verified Guardian Consent'},
    {'code': 'rejected', 'label': 'Verification Rejected'},
  ]);

  String? instituteId = existing?['institute_id']?.toString() ?? (institutes.isNotEmpty ? '${institutes.first['id']}' : null);
  String reqType = '${existing?['request_type'] ?? 'access'}';
  String subjType = '${existing?['subject_type'] ?? 'parent_guardian'}';
  String status = '${existing?['status'] ?? 'submitted'}';
  String guardianStatus = '${existing?['guardian_verification_status'] ?? 'not_required'}';

  final emailCtrl = TextEditingController(text: '${existing?['subject_email'] ?? ''}');
  final descCtrl = TextEditingController(text: '${existing?['description'] ?? ''}');
  final methodCtrl = TextEditingController(text: '${existing?['verified_by_method'] ?? ''}');
  final notesCtrl = TextEditingController(text: '${existing?['resolution_notes'] ?? ''}');
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(maxWidth: 580),
        title: Text(
          isEdit ? 'Process DPDP Request • ${existing['request_code']}' : 'Log New DPDP Data Principal Request',
          style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
        ),
        content: SizedBox(
          width: 580,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (subjType == 'student')
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      'India DPDP Section 9 Safeguard: Minor (<18 yrs) data requests require Verifiable Parental / Legal Guardian Consent prior to fulfillment.',
                      style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Institute Context',
                        value: instituteId,
                        items: institutes.map((e) => '${e['id']}').toList(),
                        itemLabel: (id) => '${institutes.firstWhere((e) => '${e['id']}' == id, orElse: () => {})['name'] ?? id}',
                        compact: false,
                        pinAllOption: false,
                        onChanged: (v) => setS(() => instituteId = v),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: emailCtrl,
                        decoration: complianceInputDecoration(ctx, 'Data Principal Email *'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Data Principal Type',
                        value: subjTypes.any((o) => o['code'] == subjType) ? subjType : 'parent_guardian',
                        items: subjTypes.map((o) => o['code']!).toList(),
                        itemLabel: (c) => labelForCode(subjTypes, c),
                        compact: false,
                        pinAllOption: false,
                        onChanged: (v) {
                          if (v == null) return;
                          setS(() {
                            subjType = v;
                            if (!isEdit && v == 'student' && guardianStatus == 'not_required') {
                              guardianStatus = 'pending';
                            }
                          });
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Statutory Right Type',
                        value: reqTypes.any((o) => o['code'] == reqType) ? reqType : 'access',
                        items: reqTypes.map((o) => o['code']!).toList(),
                        itemLabel: (c) => labelForCode(reqTypes, c),
                        compact: false,
                        pinAllOption: false,
                        onChanged: (v) => setS(() => reqType = v ?? reqType),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Workflow Status',
                        value: statusOpts.any((o) => o['code'] == status) ? status : 'submitted',
                        items: statusOpts.map((o) => o['code']!).toList(),
                        itemLabel: (c) => labelForCode(statusOpts, c),
                        compact: false,
                        pinAllOption: false,
                        onChanged: (v) => setS(() => status = v ?? status),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Guardian Verification (Sec. 9)',
                        value: guardianOpts.any((o) => o['code'] == guardianStatus) ? guardianStatus : 'not_required',
                        items: guardianOpts.map((o) => o['code']!).toList(),
                        itemLabel: (c) => labelForCode(guardianOpts, c),
                        compact: false,
                        pinAllOption: false,
                        onChanged: (v) => setS(() => guardianStatus = v ?? guardianStatus),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: methodCtrl,
                  decoration: complianceInputDecoration(ctx, 'Identity / Guardian Verification Proof Method', hint: 'e.g. DigiLocker Token / Registered Guardian OTP / Institute KYC'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  maxLines: 2,
                  decoration: complianceInputDecoration(ctx, 'Request Scope & Details *'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesCtrl,
                  maxLines: 3,
                  decoration: complianceInputDecoration(ctx, 'DPO / Handler Resolution Notes'),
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
                    if (emailCtrl.text.trim().isEmpty || descCtrl.text.trim().isEmpty) {
                      showPlatformToast(ctx, 'Subject email and description are required', isError: true);
                      return;
                    }
                    setS(() => saving = true);
                    try {
                      await ApiService().post('/platform/compliance/dpdp-requests', {
                        'request_id': existing?['id'],
                        'institute_id': instituteId,
                        'subject_email': emailCtrl.text.trim(),
                        'subject_type': subjType,
                        'request_type': reqType,
                        'status': status,
                        'description': descCtrl.text.trim(),
                        'guardian_verification_status': guardianStatus,
                        'verified_by_method': methodCtrl.text.trim(),
                        'resolution_notes': notesCtrl.text.trim(),
                      });
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                    }
                  },
            icon: const Icon(Icons.check_circle_rounded, size: 17),
            label: Text(isEdit ? 'Save Processing State' : 'Create DSAR'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<bool> showBreachIncidentDialog(
  BuildContext context, {
  required PlatformLookupsState lookups,
  required List<Map<String, dynamic>> institutes,
  Map<String, dynamic>? existing,
}) async {
  final isEdit = existing != null;
  final sevOpts = resolveLookupOptions(lookups, 'BREACH_SEVERITY', const [
    {'code': 'low', 'label': 'Low'},
    {'code': 'medium', 'label': 'Medium'},
    {'code': 'high', 'label': 'High'},
    {'code': 'critical', 'label': 'Critical'},
  ]);
  final statusOpts = resolveLookupOptions(lookups, 'BREACH_STATUS', const [
    {'code': 'investigating', 'label': 'Investigating'},
    {'code': 'contained', 'label': 'Contained'},
    {'code': 'notified_board', 'label': 'DPBI Board Notified (<72h)'},
    {'code': 'notified_principals', 'label': 'Data Principals Notified'},
    {'code': 'resolved', 'label': 'Resolved'},
    {'code': 'closed', 'label': 'Closed & Audited'},
  ]);

  final titleCtrl = TextEditingController(text: '${existing?['title'] ?? ''}');
  final sumCtrl = TextEditingController(text: '${existing?['summary'] ?? ''}');
  final containCtrl = TextEditingController(text: '${existing?['containment_actions'] ?? ''}');
  final recCtrl = TextEditingController(text: '${existing?['affected_records_estimate'] ?? 0}');
  String severity = '${existing?['severity'] ?? 'medium'}';
  String status = '${existing?['status'] ?? 'investigating'}';
  bool includesChildren = existing?['includes_children_data'] == true;
  bool dpbiNotified = existing?['dpdp_board_notified_at'] != null;
  bool principalsNotified = existing?['principals_notified_at'] != null;
  final selectedInstitutes = <String>{
    for (final s in (existing?['affected_institute_ids'] as List<dynamic>? ?? [])) s.toString(),
  };
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(maxWidth: 600),
        title: Text(
          isEdit ? 'Manage Incident • ${existing['incident_code']}' : 'Log Data Breach Incident (72-Hr DPDP SLA)',
          style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
        ),
        content: SizedBox(
          width: 600,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: complianceInputDecoration(ctx, 'Incident Title *'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Severity Tier',
                        value: sevOpts.any((o) => o['code'] == severity) ? severity : 'medium',
                        items: sevOpts.map((o) => o['code']!).toList(),
                        itemLabel: (c) => labelForCode(sevOpts, c),
                        compact: false,
                        pinAllOption: false,
                        onChanged: (v) => setS(() => severity = v ?? severity),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Response Stage',
                        value: statusOpts.any((o) => o['code'] == status) ? status : 'investigating',
                        items: statusOpts.map((o) => o['code']!).toList(),
                        itemLabel: (c) => labelForCode(statusOpts, c),
                        compact: false,
                        pinAllOption: false,
                        onChanged: (v) => setS(() => status = v ?? status),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 140,
                      child: TextField(
                        controller: recCtrl,
                        keyboardType: TextInputType.number,
                        decoration: complianceInputDecoration(ctx, 'Est. Records'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text('Affected Institutes (${selectedInstitutes.length})', style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: institutes.take(12).map((s) {
                    final id = '${s['id']}';
                    final on = selectedInstitutes.contains(id);
                    return FilterChip(
                      selected: on,
                      label: Text('${s['name']}', style: GoogleFonts.dmSans(fontSize: 11.5)),
                      onSelected: (v) => setS(() => v ? selectedInstitutes.add(id) : selectedInstitutes.remove(id)),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: sumCtrl,
                  maxLines: 3,
                  decoration: complianceInputDecoration(ctx, 'Incident Summary & Impact Assessment *'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: containCtrl,
                  maxLines: 3,
                  decoration: complianceInputDecoration(ctx, 'Containment & Eradication Actions'),
                ),
                const SizedBox(height: 8),
                AppGradientSwitchListTile(
                  value: includesChildren,
                  onChanged: (v) => setS(() => includesChildren = v),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Involves Minor / Children Personal Data (<18)'),
                ),
                AppGradientSwitchListTile(
                  value: dpbiNotified,
                  onChanged: (v) => setS(() {
                    dpbiNotified = v;
                    if (v && (status == 'investigating' || status == 'contained')) status = 'notified_board';
                  }),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Data Protection Board of India (DPBI) Notified (Within 72 Hrs)'),
                ),
                AppGradientSwitchListTile(
                  value: principalsNotified,
                  onChanged: (v) => setS(() => principalsNotified = v),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Affected Institutes & Data Principals Notified'),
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
                    if (titleCtrl.text.trim().isEmpty || sumCtrl.text.trim().isEmpty) {
                      showPlatformToast(ctx, 'Title and incident summary are required', isError: true);
                      return;
                    }
                    setS(() => saving = true);
                    try {
                      await ApiService().post('/platform/compliance/breach-incidents', {
                        'incident_id': existing?['id'],
                        'title': titleCtrl.text.trim(),
                        'severity': severity,
                        'status': status,
                        'affected_institute_ids': selectedInstitutes.toList(),
                        'affected_records_estimate': int.tryParse(recCtrl.text.trim()) ?? 0,
                        'includes_children_data': includesChildren,
                        'summary': sumCtrl.text.trim(),
                        'containment_actions': containCtrl.text.trim(),
                        'dpdp_board_notified': dpbiNotified,
                        'principals_notified': principalsNotified,
                      });
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                    }
                  },
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
            icon: const Icon(Icons.shield_rounded, size: 17),
            label: Text(isEdit ? 'Update Incident' : 'Log Incident'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<bool> showRetentionPolicyDialog(
  BuildContext context, {
  required PlatformLookupsState lookups,
  Map<String, dynamic>? existing,
}) async {
  final isEdit = existing != null;
  final actionOpts = resolveLookupOptions(lookups, 'RETENTION_ACTION', const [
    {'code': 'anonymize', 'label': 'Anonymize PII'},
    {'code': 'archive', 'label': 'Encrypted Cold Archive'},
    {'code': 'hard_delete', 'label': 'Irreversible Purge / Hard Delete'},
  ]);

  final codeCtrl = TextEditingController(text: '${existing?['policy_code'] ?? ''}');
  final catCtrl = TextEditingController(text: '${existing?['data_category'] ?? ''}');
  final daysCtrl = TextEditingController(text: '${existing?['retention_days'] ?? 1095}');
  final basisCtrl = TextEditingController(text: '${existing?['legal_basis'] ?? ''}');
  String action = '${existing?['post_expiry_action'] ?? 'anonymize'}';
  bool minors = existing?['applies_to_minors'] == true;
  bool active = existing == null ? true : existing['is_active'] != false;
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
        title: Text(isEdit ? 'Edit Retention Schedule • ${existing['policy_code']}' : 'Create Retention Schedule', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 540,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!isEdit) ...[
                  TextField(
                    controller: codeCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: complianceInputDecoration(ctx, 'Policy Code *', hint: 'e.g. RET_ALUMNI_TRANSCRIPTS'),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: catCtrl,
                  decoration: complianceInputDecoration(ctx, 'Personal Data Category *'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    SizedBox(
                      width: 170,
                      child: TextField(
                        controller: daysCtrl,
                        keyboardType: TextInputType.number,
                        decoration: complianceInputDecoration(ctx, 'Retention Window (Days) *'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Post-Expiry Action',
                        value: actionOpts.any((o) => o['code'] == action) ? action : 'anonymize',
                        items: actionOpts.map((o) => o['code']!).toList(),
                        itemLabel: (c) => labelForCode(actionOpts, c),
                        compact: false,
                        pinAllOption: false,
                        onChanged: (v) => setS(() => action = v ?? action),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: basisCtrl,
                  maxLines: 2,
                  decoration: complianceInputDecoration(ctx, 'Statutory / Legal Basis *', hint: 'e.g. DPDP Rules 2025 Sec. 8(7) + Income Tax Act Sec. 44AA'),
                ),
                const SizedBox(height: 8),
                AppGradientSwitchListTile(
                  value: minors,
                  onChanged: (v) => setS(() => minors = v),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Applies to Children Data (<18 Years)'),
                ),
                AppGradientSwitchListTile(
                  value: active,
                  onChanged: (v) => setS(() => active = v),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Policy Active & Enforced'),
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
                    if ((!isEdit && codeCtrl.text.trim().isEmpty) || catCtrl.text.trim().isEmpty || basisCtrl.text.trim().isEmpty || days < 1) {
                      showPlatformToast(ctx, 'Code, category, legal basis, and retention days >= 1 are required', isError: true);
                      return;
                    }
                    setS(() => saving = true);
                    try {
                      await ApiService().post('/platform/compliance/retention-policies', {
                        'policy_id': existing?['id'],
                        'policy_code': isEdit ? existing['policy_code'] : codeCtrl.text.trim().toUpperCase(),
                        'data_category': catCtrl.text.trim(),
                        'retention_days': days,
                        'post_expiry_action': action,
                        'legal_basis': basisCtrl.text.trim(),
                        'applies_to_minors': minors,
                        'is_active': active,
                      });
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                    }
                  },
            icon: const Icon(Icons.save_rounded, size: 17),
            label: Text(isEdit ? 'Save Policy' : 'Create Policy'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<bool> showSubprocessorDialog(
  BuildContext context, {
  required PlatformLookupsState lookups,
  Map<String, dynamic>? existing,
}) async {
  final isEdit = existing != null;
  final riskOpts = resolveLookupOptions(lookups, 'SUBPROCESSOR_RISK_LEVEL', const [
    {'code': 'low', 'label': 'Low Risk'},
    {'code': 'medium', 'label': 'Medium Risk'},
    {'code': 'high', 'label': 'High Risk (DPIA Required)'},
  ]);
  final statusOpts = resolveLookupOptions(lookups, 'SUBPROCESSOR_STATUS', const [
    {'code': 'active', 'label': 'Active & Authorized'},
    {'code': 'under_review', 'label': '30-Day Review Notice'},
    {'code': 'deprecated', 'label': 'Deprecated / Offboarded'},
  ]);

  final nameCtrl = TextEditingController(text: '${existing?['vendor_name'] ?? ''}');
  final purposeCtrl = TextEditingController(text: '${existing?['service_purpose'] ?? ''}');
  final catCtrl = TextEditingController(text: '${existing?['data_categories'] ?? 'Tenant Metadata'}');
  final regCtrl = TextEditingController(text: '${existing?['data_region'] ?? 'Mumbai, India (ap-south-1)'}');
  final mechCtrl = TextEditingController(text: '${existing?['transfer_mechanism'] ?? 'India Data Residency'}');
  final certCtrl = TextEditingController(text: '${existing?['certifications'] ?? 'ISO 27001, SOC 2 Type II'}');
  final noticeCtrl = TextEditingController(text: '${existing?['notice_period_days'] ?? 30}');
  final emailCtrl = TextEditingController(text: '${existing?['contact_email'] ?? ''}');
  String risk = '${existing?['risk_level'] ?? 'low'}';
  String status = '${existing?['status'] ?? 'active'}';
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(maxWidth: 580),
        title: Text(isEdit ? 'Edit Sub-processor • ${existing['vendor_name']}' : 'Add Authorized Sub-processor', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 580,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: complianceInputDecoration(ctx, 'Vendor / Sub-processor Name *')),
                const SizedBox(height: 12),
                TextField(controller: purposeCtrl, maxLines: 2, decoration: complianceInputDecoration(ctx, 'Processing Service & Purpose *')),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: regCtrl, decoration: complianceInputDecoration(ctx, 'Hosting Data Region'))),
                    const SizedBox(width: 12),
                    Expanded(child: TextField(controller: certCtrl, decoration: complianceInputDecoration(ctx, 'Attestations / Certifications'))),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(controller: catCtrl, decoration: complianceInputDecoration(ctx, 'Personal Data Categories Shared')),
                const SizedBox(height: 12),
                TextField(controller: mechCtrl, decoration: complianceInputDecoration(ctx, 'Transfer / Localization Safeguard')),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Risk Tier',
                        value: riskOpts.any((o) => o['code'] == risk) ? risk : 'low',
                        items: riskOpts.map((o) => o['code']!).toList(),
                        itemLabel: (c) => labelForCode(riskOpts, c),
                        compact: false,
                        pinAllOption: false,
                        onChanged: (v) => setS(() => risk = v ?? risk),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Status',
                        value: statusOpts.any((o) => o['code'] == status) ? status : 'active',
                        items: statusOpts.map((o) => o['code']!).toList(),
                        itemLabel: (c) => labelForCode(statusOpts, c),
                        compact: false,
                        pinAllOption: false,
                        onChanged: (v) => setS(() => status = v ?? status),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 120,
                      child: TextField(
                        controller: noticeCtrl,
                        keyboardType: TextInputType.number,
                        decoration: complianceInputDecoration(ctx, 'Notice Days'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(controller: emailCtrl, decoration: complianceInputDecoration(ctx, 'Vendor DPO / Privacy Contact Email')),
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
                    if (nameCtrl.text.trim().isEmpty || purposeCtrl.text.trim().isEmpty) {
                      showPlatformToast(ctx, 'Vendor name and purpose are required', isError: true);
                      return;
                    }
                    setS(() => saving = true);
                    try {
                      await ApiService().post('/platform/compliance/subprocessors', {
                        'subprocessor_id': existing?['id'],
                        'vendor_name': nameCtrl.text.trim(),
                        'service_purpose': purposeCtrl.text.trim(),
                        'data_categories': catCtrl.text.trim(),
                        'data_region': regCtrl.text.trim(),
                        'transfer_mechanism': mechCtrl.text.trim(),
                        'certifications': certCtrl.text.trim(),
                        'risk_level': risk,
                        'status': status,
                        'notice_period_days': int.tryParse(noticeCtrl.text.trim()) ?? 30,
                        'contact_email': emailCtrl.text.trim(),
                      });
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                    }
                  },
            icon: const Icon(Icons.save_rounded, size: 17),
            label: Text(isEdit ? 'Save Vendor' : 'Add Sub-processor'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<bool> showRopaEntryDialog(
  BuildContext context, {
  required PlatformLookupsState lookups,
  Map<String, dynamic>? existing,
}) async {
  final isEdit = existing != null;
  final roleOpts = resolveLookupOptions(lookups, 'ROPA_ROLE', const [
    {'code': 'data_processor', 'label': 'Data Processor (On Behalf of Institute)'},
    {'code': 'data_fiduciary', 'label': 'Data Fiduciary (Platform Control)'},
    {'code': 'joint_fiduciary', 'label': 'Joint Data Fiduciary'},
  ]);

  final codeCtrl = TextEditingController(text: '${existing?['activity_code'] ?? ''}');
  final nameCtrl = TextEditingController(text: '${existing?['activity_name'] ?? ''}');
  final purposeCtrl = TextEditingController(text: '${existing?['purpose_of_processing'] ?? ''}');
  final basisCtrl = TextEditingController(text: '${existing?['lawful_basis'] ?? 'Institute Contract & Explicit Consent (DPDP Sec. 4 & 6)'}');
  final subjCtrl = TextEditingController(text: '${existing?['data_subjects'] ?? 'Students (<18), Parents/Guardians, Teachers'}');
  final catCtrl = TextEditingController(text: '${existing?['personal_data_categories'] ?? ''}');
  final retCtrl = TextEditingController(text: '${existing?['retention_period'] ?? 'As per active Retention Policy'}');
  final secCtrl = TextEditingController(text: '${existing?['security_controls'] ?? 'AES-256 at rest, TLS 1.3, Tenant RLS'}');
  final xferCtrl = TextEditingController(text: '${existing?['cross_border_transfer'] ?? 'None (India Region Only)'}');
  String role = '${existing?['platform_role'] ?? 'data_processor'}';
  bool children = existing?['processes_children_data'] == true;
  bool consent = existing?['parental_consent_required'] == true;
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(maxWidth: 600),
        title: Text(isEdit ? 'Edit RoPA Record • ${existing['activity_code']}' : 'Add Record of Processing Activity (RoPA)', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 600,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: 150,
                      child: TextField(
                        controller: codeCtrl,
                        enabled: !isEdit,
                        decoration: complianceInputDecoration(ctx, 'RoPA Code', hint: 'ROPA-005'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(controller: nameCtrl, decoration: complianceInputDecoration(ctx, 'Processing Activity Name *')),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                AppSearchableDropdown<String>(
                  label: 'Statutory DPDP Role',
                  value: roleOpts.any((o) => o['code'] == role) ? role : 'data_processor',
                  items: roleOpts.map((o) => o['code']!).toList(),
                  itemLabel: (c) => labelForCode(roleOpts, c),
                  compact: false,
                  pinAllOption: false,
                  onChanged: (v) => setS(() => role = v ?? role),
                ),
                const SizedBox(height: 12),
                TextField(controller: purposeCtrl, maxLines: 2, decoration: complianceInputDecoration(ctx, 'Purpose of Processing *')),
                const SizedBox(height: 12),
                TextField(controller: catCtrl, decoration: complianceInputDecoration(ctx, 'Personal Data Categories *')),
                const SizedBox(height: 12),
                TextField(controller: basisCtrl, decoration: complianceInputDecoration(ctx, 'Lawful Basis')),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: subjCtrl, decoration: complianceInputDecoration(ctx, 'Data Subjects'))),
                    const SizedBox(width: 12),
                    Expanded(child: TextField(controller: retCtrl, decoration: complianceInputDecoration(ctx, 'Retention Reference'))),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: secCtrl, decoration: complianceInputDecoration(ctx, 'Technical Security Safeguards'))),
                    const SizedBox(width: 12),
                    Expanded(child: TextField(controller: xferCtrl, decoration: complianceInputDecoration(ctx, 'Cross-Border Transfer Status'))),
                  ],
                ),
                const SizedBox(height: 8),
                AppGradientSwitchListTile(
                  value: children,
                  onChanged: (v) => setS(() => children = v),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Processes Minor / Student Data (<18 Years)'),
                ),
                AppGradientSwitchListTile(
                  value: consent,
                  onChanged: (v) => setS(() => consent = v),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Requires Verifiable Parental Consent (DPDP Sec. 9)'),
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
                    if (nameCtrl.text.trim().isEmpty || purposeCtrl.text.trim().isEmpty || catCtrl.text.trim().isEmpty) {
                      showPlatformToast(ctx, 'Activity name, purpose, and data categories are required', isError: true);
                      return;
                    }
                    setS(() => saving = true);
                    try {
                      await ApiService().post('/platform/compliance/ropa', {
                        'ropa_id': existing?['id'],
                        'activity_code': codeCtrl.text.trim().toUpperCase(),
                        'activity_name': nameCtrl.text.trim(),
                        'platform_role': role,
                        'purpose_of_processing': purposeCtrl.text.trim(),
                        'lawful_basis': basisCtrl.text.trim(),
                        'data_subjects': subjCtrl.text.trim(),
                        'personal_data_categories': catCtrl.text.trim(),
                        'processes_children_data': children,
                        'parental_consent_required': consent,
                        'retention_period': retCtrl.text.trim(),
                        'security_controls': secCtrl.text.trim(),
                        'cross_border_transfer': xferCtrl.text.trim(),
                        'status': 'active',
                      });
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                    }
                  },
            icon: const Icon(Icons.save_rounded, size: 17),
            label: Text(isEdit ? 'Save RoPA Entry' : 'Add RoPA Entry'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<bool> showGrievanceOfficerDialog(
  BuildContext context,
  Map<String, dynamic> current,
) async {
  final nameCtrl = TextEditingController(text: '${current['officer_name'] ?? ''}');
  final desigCtrl = TextEditingController(text: '${current['designation'] ?? 'Group Data Protection & Grievance Officer'}');
  final emailCtrl = TextEditingController(text: '${current['email'] ?? 'dpo@edushamiit.in'}');
  final phoneCtrl = TextEditingController(text: '${current['phone'] ?? ''}');
  final addrCtrl = TextEditingController(text: '${current['office_address'] ?? ''}');
  final breachHrsCtrl = TextEditingController(text: '${current['breach_sla_hours'] ?? 72}');
  final dsarDaysCtrl = TextEditingController(text: '${current['dsar_sla_days'] ?? 30}');
  final minorAgeCtrl = TextEditingController(text: '${current['minor_age_threshold'] ?? 18}');
  bool childBlock = current['child_profiling_blocked'] != false;
  bool iso27001 = current['iso27001_certified'] != false;
  bool soc2 = current['soc2_type2_attested'] != false;
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(maxWidth: 560),
        title: Text('Statutory DPO & Grievance Governance (DPDP Sec. 13)', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: complianceInputDecoration(ctx, 'Designated Officer Name *')),
                const SizedBox(height: 12),
                TextField(controller: desigCtrl, decoration: complianceInputDecoration(ctx, 'Official Designation *')),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: emailCtrl, decoration: complianceInputDecoration(ctx, 'Grievance Email *'))),
                    const SizedBox(width: 12),
                    Expanded(child: TextField(controller: phoneCtrl, decoration: complianceInputDecoration(ctx, 'Contact Phone *'))),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(controller: addrCtrl, maxLines: 2, decoration: complianceInputDecoration(ctx, 'Registered Office Address')),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: breachHrsCtrl, keyboardType: TextInputType.number, decoration: complianceInputDecoration(ctx, 'DPBI Breach SLA (Hrs)'))),
                    const SizedBox(width: 12),
                    Expanded(child: TextField(controller: dsarDaysCtrl, keyboardType: TextInputType.number, decoration: complianceInputDecoration(ctx, 'DSAR SLA (Days)'))),
                    const SizedBox(width: 12),
                    Expanded(child: TextField(controller: minorAgeCtrl, keyboardType: TextInputType.number, decoration: complianceInputDecoration(ctx, 'Minor Age Threshold'))),
                  ],
                ),
                const SizedBox(height: 8),
                AppGradientSwitchListTile(value: childBlock, onChanged: (v) => setS(() => childBlock = v), contentPadding: EdgeInsets.zero, title: const Text('Enforce Zero Child Tracking & Behavioral Ads Block')),
                AppGradientSwitchListTile(value: iso27001, onChanged: (v) => setS(() => iso27001 = v), contentPadding: EdgeInsets.zero, title: const Text('ISO/IEC 27001:2022 Attested')),
                AppGradientSwitchListTile(value: soc2, onChanged: (v) => setS(() => soc2 = v), contentPadding: EdgeInsets.zero, title: const Text('SOC 2 Type II Audited')),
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
                    if (nameCtrl.text.trim().isEmpty || emailCtrl.text.trim().isEmpty) {
                      showPlatformToast(ctx, 'Officer name and grievance email are required', isError: true);
                      return;
                    }
                    setS(() => saving = true);
                    try {
                      await ApiService().post('/platform/compliance/grievance-officer', {
                        'officer_name': nameCtrl.text.trim(),
                        'designation': desigCtrl.text.trim(),
                        'email': emailCtrl.text.trim(),
                        'phone': phoneCtrl.text.trim(),
                        'office_address': addrCtrl.text.trim(),
                        'breach_sla_hours': int.tryParse(breachHrsCtrl.text.trim()) ?? 72,
                        'dsar_sla_days': int.tryParse(dsarDaysCtrl.text.trim()) ?? 30,
                        'minor_age_threshold': int.tryParse(minorAgeCtrl.text.trim()) ?? 18,
                        'subprocessor_notice_days': (current['subprocessor_notice_days'] as num?)?.toInt() ?? 30,
                        'consent_manager_integrated': current['consent_manager_integrated'] != false,
                        'child_profiling_blocked': childBlock,
                        'iso27001_certified': iso27001,
                        'soc2_type2_attested': soc2,
                      });
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                    }
                  },
            icon: const Icon(Icons.save_rounded, size: 17),
            label: const Text('Save Governance Config'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}
