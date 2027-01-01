import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_core/utils/js_helper.dart';



import '../platform_providers.dart';
import 'platform_compliance_dialogs.dart';
import 'platform_institute_detail_dialogs.dart';

class PlatformSubscriptionsScreen extends ConsumerStatefulWidget {
  final int initialTab;
  final String? initialInstituteId;
  final String? initialPlanCode;
  final String? initialInvoiceId;
  const PlatformSubscriptionsScreen({
    super.key,
    this.initialTab = 1,
    this.initialInstituteId,
    this.initialPlanCode,
    this.initialInvoiceId,
  });

  @override
  ConsumerState<PlatformSubscriptionsScreen> createState() =>
      _PlatformSubscriptionsScreenState();
}

class _PlatformSubscriptionsScreenState
    extends ConsumerState<PlatformSubscriptionsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  bool _loading = true;
  String? _error;

  Map<String, dynamic> _subKpis = {};
  Map<String, dynamic> _billKpis = {};
  List<Map<String, dynamic>> _plans = [];
  List<Map<String, dynamic>> _coupons = [];
  List<Map<String, dynamic>> _subs = [];
  List<Map<String, dynamic>> _invoices = [];
  List<Map<String, dynamic>> _payments = [];
  List<Map<String, dynamic>> _featuresCatalog = [];

  // Interactive UI controls
  String _planCatalogFilter = 'all'; // all | erp | mail
  bool _showYearlyPricing = true;
  bool _showComparisonMatrix = false;
  int _billingSubView = 0; // 0: Invoices, 1: Payments & Webhooks
  String? _instituteFilterId;
  String? _planFilterCode;
  String _subSortBy = 'current_period_end';
  String _subSortDir = 'ASC';
  String _invSortBy = 'created_at';
  String _invSortDir = 'DESC';
  String _paySortBy = 'created_at';
  String _paySortDir = 'DESC';
  int _subsResetVer = 0;
  int _invResetVer = 0;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 4, vsync: this, initialIndex: widget.initialTab.clamp(0, 3));
    _instituteFilterId = widget.initialInstituteId;
    _planFilterCode = widget.initialPlanCode;
    _load();
  }

  @override
  void didUpdateWidget(PlatformSubscriptionsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      _tabCtrl.animateTo(widget.initialTab.clamp(0, 3));
    }
    if (oldWidget.initialInstituteId != widget.initialInstituteId ||
        oldWidget.initialPlanCode != widget.initialPlanCode) {
      setState(() {
        _instituteFilterId = widget.initialInstituteId;
        _planFilterCode = widget.initialPlanCode;
      });
    }
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _mapList(dynamic raw) {
    return (raw as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final subRes = await ApiService().get(
        '/platform/subscriptions',
        query: {
          'sort_by': _subSortBy,
          'sort_dir': _subSortDir,
        },
        useCache: false,
      );
      final billRes = await ApiService().get(
        '/platform/billing',
        query: {
          'inv_sort_by': _invSortBy,
          'inv_sort_dir': _invSortDir,
          'pay_sort_by': _paySortBy,
          'pay_sort_dir': _paySortDir,
        },
        useCache: false,
      );
      setState(() {
        _subKpis = Map<String, dynamic>.from(subRes['data']?['kpis'] as Map? ?? {});
        _subs = _mapList(subRes['data']?['subscriptions']);
        _plans = _mapList(subRes['data']?['plans']);
        _coupons = _mapList(subRes['data']?['coupons']);
        _featuresCatalog = _mapList(subRes['data']?['features_catalog']);
        _billKpis = Map<String, dynamic>.from(billRes['data']?['kpis'] as Map? ?? {});
        _invoices = _mapList(billRes['data']?['invoices']);
        _payments = _mapList(billRes['data']?['payments']);
        _loading = false;
      });
      final invId = widget.initialInvoiceId?.trim() ?? '';
      if (mounted && invId.isNotEmpty) {
        final match = _invoices.where((i) => '${i['id']}' == invId).firstOrNull;
        if (match != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            showDialog(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text('Invoice ${match['invoice_number'] ?? ''}', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Institute: ${match['institute_name'] ?? '-'}'),
                    Text('Plan: ${match['plan_name'] ?? '-'} (${match['billing_cycle'] ?? ''})'),
                    Text('Amount: ₹${match['total_amount'] ?? 0}'),
                    Text('Status: ${(match['status'] ?? 'pending').toString().toUpperCase()}'),
                    Text('Due Date: ${match['due_date'] ?? '-'}'),
                  ],
                ),
                actions: [
                  TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close')),
                ],
              ),
            );
          });
        }
      }
    } catch (e) {
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _exportBillingCsv() async {
    try {
      final buf = StringBuffer();
      buf.writeln('Invoice #,Institute,Plan,Cycle,Subtotal INR,GST Tax INR,Total INR,Status,Due Date,Paid At');
      for (final inv in _invoices) {
        if (_instituteFilterId != null && '${inv['institute_id']}' != _instituteFilterId) continue;
        buf.writeln('"${inv['invoice_number']}","${inv['institute_name']}","${inv['plan_name'] ?? '-'}","${inv['billing_cycle']}",${inv['subtotal'] ?? 0},${inv['tax_amount'] ?? 0},${inv['total_amount'] ?? 0},"${inv['status']}","${inv['due_date'] ?? ''}","${inv['paid_at'] ?? ''}"');
      }
      downloadFile(buf.toString(), 'edushamiit_billing_ledger.csv');
      if (mounted) showPlatformToast(context, 'Billing ledger exported.');
    } catch (e) {
      if (mounted) showPlatformToast(context, 'Export failed: $e', isError: true);
    }
  }

  Future<void> _openPlanDialog({Map<String, dynamic>? existing}) async {
    final isEdit = existing != null;
    final nameCtrl = TextEditingController(text: '${existing?['name'] ?? ''}');
    final codeCtrl = TextEditingController(text: '${existing?['code'] ?? ''}');
    final descCtrl = TextEditingController(text: '${existing?['description'] ?? ''}');
    final offerCtrl = TextEditingController(text: '${existing?['offer_text'] ?? ''}');
    final initMaxUsers = (existing?['max_users'] as num?)?.toInt() ?? 500;
    final initPerUserDay = (existing?['price_per_user_per_day'] as num?)?.toDouble() ??
        (() {
          final yr = (existing?['price_per_year'] as num?)?.toDouble() ?? 0;
          return yr > 0 && initMaxUsers > 0
              ? double.parse((yr / (initMaxUsers * 365)).toStringAsFixed(2))
              : 1.5;
        })();
    final perUserDayCtrl = TextEditingController(text: '$initPerUserDay');
    final yrCtrl = TextEditingController(
      text: '${existing?['price_per_year'] ?? (initPerUserDay * initMaxUsers * 365).round()}',
    );
    final maxUsersCtrl = TextEditingController(text: '$initMaxUsers');
    final serverSizeGbCtrl = TextEditingController(
      text: '${existing?['server_size_gb'] ?? ((existing?['max_storage_mb'] as num?) != null ? (((existing!['max_storage_mb'] as num) / 1024).ceil()) : 100)}',
    );
    final serverSpecCtrl = TextEditingController(
      text: '${existing?['server_spec'] ?? 'High-Availability NVMe Managed Cluster'}',
    );
    final aiTokenLimitCtrl = TextEditingController(
      text: '${existing?['ai_token_limit'] ?? 1000000}',
    );
    final stoCtrl = TextEditingController(text: '${existing?['max_storage_mb'] ?? 51200}');
    final graceCtrl = TextEditingController(text: '${existing?['grace_period_days'] ?? 7}');
    final trialCtrl = TextEditingController(text: '${existing?['trial_days'] ?? 14}');
    final discCtrl = TextEditingController(text: '${existing?['discount_percent'] ?? 0}');
    String? discountExpiresAt = existing?['discount_expires_at']?.toString();
    String? planExpiresAt = existing?['expires_at']?.toString();
    String planType = '${existing?['plan_type'] ?? 'erp'}';
    String currency = '${existing?['currency'] ?? 'INR'}'.toUpperCase();
    String serverType = '${existing?['server_type'] ?? 'professional'}'.toLowerCase();
    if (serverType != 'bare_metal' && serverType != 'professional') {
      serverType = 'professional';
    }
    bool aiEnabled = existing?['ai_enabled'] == true ||
        ((existing?['ai_token_limit'] as num?) ?? 0) > 0;
    bool yrManuallyEdited = isEdit && ((existing['price_per_year'] as num?) ?? 0) > 0;

    void recomputeYearly() {
      if (yrManuallyEdited) return;
      final u = int.tryParse(maxUsersCtrl.text.trim()) ?? 0;
      final r = double.tryParse(perUserDayCtrl.text.trim()) ?? 0;
      if (u > 0 && r > 0) {
        yrCtrl.text = (u * r * 365).toStringAsFixed(0);
      }
    }

    final enabledFeatures = <String>{
      for (final pf in (existing?['plan_features'] as List<dynamic>? ?? []))
        if (pf['is_enabled'] == true) pf['feature_key'].toString()
    };
    if (!isEdit) {
      for (final f in _featuresCatalog) {
        enabledFeatures.add(f['feature_key'].toString());
      }
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final usersPreview = int.tryParse(maxUsersCtrl.text.trim()) ?? 0;
          final ratePreview = double.tryParse(perUserDayCtrl.text.trim()) ?? 0;
          final dailyTotal = usersPreview * ratePreview;
          final yearlyPreview = double.tryParse(yrCtrl.text.trim()) ?? (dailyTotal * 365);
          return AlertDialog(
            insetPadding: const ResponsiveInsetPadding(maxWidth: 660),
            title: Text(
              isEdit ? 'Edit Plan • ${existing['name']}' : 'Create SaaS Subscription Plan',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
            ),
            content: SizedBox(
              width: 640,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(child: TextField(controller: nameCtrl, decoration: complianceInputDecoration(ctx, 'Plan Name *'))),
                      const SizedBox(width: 10),
                      Expanded(child: TextField(controller: codeCtrl, enabled: !isEdit, decoration: complianceInputDecoration(ctx, 'Slug Code *'))),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 120,
                        child: AppSearchableDropdown<String>(
                          label: 'Type',
                          value: planType,
                          items: (() {
                            final opts = ref
                                .read(platformLookupsProvider)
                                .optionsFor('PLAN_TYPE')
                                .map((e) => e.code)
                                .toList();
                            return opts.isNotEmpty ? opts : const ['erp', 'mail'];
                          })(),
                          itemLabel: (v) => v.toUpperCase(),
                          compact: false,
                          pinAllOption: false,
                          onChanged: (v) => setS(() => planType = v ?? planType),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 10),
                    Row(children: [
                      Expanded(flex: 2, child: TextField(controller: descCtrl, decoration: complianceInputDecoration(ctx, 'Value Proposition Description'))),
                      const SizedBox(width: 10),
                      Expanded(child: TextField(controller: offerCtrl, decoration: complianceInputDecoration(ctx, 'Offer Ribbon (e.g. Save 20%)'))),
                    ]),
                    const SizedBox(height: 12),
                    Text('Per-User Daily Pricing & Seat Capacity', style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 12.5)),
                    const SizedBox(height: 6),
                    Row(children: [
                      SizedBox(
                        width: 96,
                        child: AppSearchableDropdown<String>(
                          label: 'Currency',
                          value: currency,
                          items: const ['INR', 'USD', 'EUR', 'GBP', 'AED'],
                          compact: false,
                          pinAllOption: false,
                          onChanged: (v) => setS(() => currency = v ?? currency),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: perUserDayCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onChanged: (_) => setS(recomputeYearly),
                          decoration: complianceInputDecoration(ctx, 'Rate / User / Day ($currency) *'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: maxUsersCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setS(recomputeYearly),
                          decoration: complianceInputDecoration(ctx, 'Max Users *'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: yrCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setS(() => yrManuallyEdited = true),
                          decoration: complianceInputDecoration(ctx, 'Yearly Package ($currency)'),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.25)),
                      ),
                      child: Text(
                        'Computed Estimate: $currency ${ratePreview.toStringAsFixed(2)}/user/day × $usersPreview max users = $currency ${dailyTotal.toStringAsFixed(2)}/day (~$currency ${yearlyPreview.toStringAsFixed(0)}/yr)',
                        style: GoogleFonts.dmSans(fontSize: 11.5, fontWeight: FontWeight.w600, color: const Color(0xFF047857)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text('Infrastructure Server Tier & Allocatable Storage', style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 12.5)),
                    const SizedBox(height: 6),
                    Row(children: [
                      Expanded(
                        flex: 2,
                        child: Wrap(
                          spacing: 8,
                          children: [
                            ChoiceChip(
                              selected: serverType == 'professional',
                              avatar: const Icon(Icons.dns_outlined, size: 16),
                              label: const Text('Professional Server'),
                              onSelected: (_) => setS(() {
                                serverType = 'professional';
                                if ((int.tryParse(serverSizeGbCtrl.text) ?? 0) <= 0) {
                                  serverSizeGbCtrl.text = '100';
                                }
                              }),
                            ),
                            ChoiceChip(
                              selected: serverType == 'bare_metal',
                              avatar: const Icon(Icons.memory_rounded, size: 16),
                              label: const Text('Bare Metal Server'),
                              onSelected: (_) => setS(() {
                                serverType = 'bare_metal';
                                if ((int.tryParse(serverSizeGbCtrl.text) ?? 0) < 250) {
                                  serverSizeGbCtrl.text = '500';
                                }
                              }),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 145,
                        child: TextField(
                          controller: serverSizeGbCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) {
                            final gb = int.tryParse(serverSizeGbCtrl.text.trim()) ?? 0;
                            if (gb > 0) stoCtrl.text = '${gb * 1024}';
                          },
                          decoration: complianceInputDecoration(ctx, 'Server Size (GB) *'),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: serverSpecCtrl,
                          decoration: complianceInputDecoration(ctx, 'Server Spec (CPU / RAM / Region)', hint: 'e.g. Dedicated Bare Metal 16 vCPU, 64 GB RAM, India DC'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: trialCtrl,
                          keyboardType: TextInputType.number,
                          decoration: complianceInputDecoration(ctx, 'Trial Days'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: graceCtrl,
                          keyboardType: TextInputType.number,
                          decoration: complianceInputDecoration(ctx, 'Grace Days'),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 10),
                    Row(children: [
                      SizedBox(
                        width: 120,
                        child: TextField(
                          controller: discCtrl,
                          keyboardType: TextInputType.number,
                          decoration: complianceInputDecoration(ctx, 'Discount %'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: ctx,
                              initialDate: DateTime.now().add(const Duration(days: 30)),
                              firstDate: DateTime.now(),
                              lastDate: DateTime.now().add(const Duration(days: 1825)),
                            );
                            if (picked != null) {
                              setS(() => discountExpiresAt = DateTime.utc(picked.year, picked.month, picked.day, 23, 59, 59).toIso8601String());
                            }
                          },
                          icon: const Icon(Icons.local_offer_outlined, size: 15),
                          label: Text(discountExpiresAt == null || discountExpiresAt!.isEmpty ? 'Discount Deadline: None' : 'Disc Ends: ${discountExpiresAt!.split('T').first}', overflow: TextOverflow.ellipsis),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: ctx,
                              initialDate: DateTime.now().add(const Duration(days: 90)),
                              firstDate: DateTime.now(),
                              lastDate: DateTime.now().add(const Duration(days: 1825)),
                            );
                            if (picked != null) {
                              setS(() => planExpiresAt = DateTime.utc(picked.year, picked.month, picked.day, 23, 59, 59).toIso8601String());
                            }
                          },
                          icon: const Icon(Icons.event_busy_outlined, size: 15),
                          label: Text(planExpiresAt == null || planExpiresAt!.isEmpty ? 'Plan Expiry: Never' : 'Plan Ends: ${planExpiresAt!.split('T').first}', overflow: TextOverflow.ellipsis),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF6366F1).withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF6366F1).withValues(alpha: 0.25)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.auto_awesome_rounded, size: 18, color: Color(0xFF6366F1)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'AI Integration & Monthly Token Quota',
                                  style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 12.5),
                                ),
                              ),
                              Switch(
                                value: aiEnabled,
                                onChanged: (v) => setS(() => aiEnabled = v),
                              ),
                            ],
                          ),
                          if (aiEnabled) ...[
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: aiTokenLimitCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: complianceInputDecoration(ctx, 'AI Token Limit (Tokens / Month)', hint: 'e.g. 1000000 for 1M tokens'),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Wrap(
                                  spacing: 6,
                                  children: [
                                    for (final preset in const [('500K', 500000), ('1M', 1000000), ('5M', 5000000), ('10M', 10000000)])
                                      ActionChip(
                                        label: Text(preset.$1, style: const TextStyle(fontSize: 11)),
                                        onPressed: () => setS(() => aiTokenLimitCtrl.text = '${preset.$2}'),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ] else
                            Text(
                              'AI Assistant & Token Quota disabled for this plan.',
                              style: GoogleFonts.dmSans(fontSize: 11.5, color: Colors.grey),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text('Included Platform Modules & Entitlements', style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 12.5)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _featuresCatalog.where((f) => f['value_type'] == 'boolean').map((f) {
                        final fk = f['feature_key'].toString();
                        return FilterChip(
                          label: Text('${f['feature_name']}', style: GoogleFonts.dmSans(fontSize: 11.5)),
                          selected: enabledFeatures.contains(fk),
                          onSelected: (v) => setS(() => v ? enabledFeatures.add(fk) : enabledFeatures.remove(fk)),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              ElevatedButton.icon(
                onPressed: () async {
                  try {
                    final maxUsers = int.tryParse(maxUsersCtrl.text.trim()) ?? 500;
                    final perUserDay = double.tryParse(perUserDayCtrl.text.trim()) ?? 0;
                    final serverSizeGb = int.tryParse(serverSizeGbCtrl.text.trim()) ?? 100;
                    final maxSto = serverSizeGb > 0 ? serverSizeGb * 1024 : (int.tryParse(stoCtrl.text) ?? 51200);
                    final yearly = double.tryParse(yrCtrl.text.trim()) ?? (maxUsers * perUserDay * 365);
                    final aiTokens = aiEnabled ? (int.tryParse(aiTokenLimitCtrl.text.trim()) ?? 1000000) : 0;
                    final pfList = [
                      for (final f in _featuresCatalog)
                        {
                          'feature_key': f['feature_key'],
                          'is_enabled': f['value_type'] == 'limit' ? true : enabledFeatures.contains(f['feature_key']),
                          'limit_value': f['feature_key'] == 'limit.max_storage_mb'
                              ? maxSto
                              : (f['feature_key'] == 'limit.max_users' ? maxUsers : null),
                        }
                    ];
                    await ApiService().post('/platform/subscriptions/plans', {
                      if (isEdit) 'plan_id': existing['id'],
                      'name': nameCtrl.text.trim(),
                      'code': codeCtrl.text.trim(),
                      'plan_type': planType,
                      'description': descCtrl.text.trim(),
                      'offer_text': offerCtrl.text.trim().isEmpty ? null : offerCtrl.text.trim(),
                      'currency': currency,
                      'price_per_user_per_day': perUserDay,
                      'price_per_year': yearly,
                      'price_per_month': double.parse((yearly / 12).toStringAsFixed(2)),
                      'discount_percent': double.tryParse(discCtrl.text.trim()) ?? 0,
                      if (discountExpiresAt != null && discountExpiresAt!.isNotEmpty) 'discount_expires_at': discountExpiresAt,
                      if (planExpiresAt != null && planExpiresAt!.isNotEmpty) 'expires_at': planExpiresAt,
                      'trial_days': int.tryParse(trialCtrl.text) ?? 14,
                      'grace_period_days': int.tryParse(graceCtrl.text) ?? 7,
                      'max_users': maxUsers,
                      'server_type': serverType,
                      'server_size_gb': serverSizeGb,
                      'server_spec': serverSpecCtrl.text.trim(),
                      'ai_enabled': aiEnabled,
                      'ai_token_limit': aiTokens,
                      'max_storage_mb': maxSto,
                      'is_active': existing?['is_active'] != false,
                      'features': enabledFeatures.toList(),
                      'plan_features': pfList,
                    });
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  } catch (e) {
                    if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                  }
                },
                icon: const Icon(Icons.save_rounded, size: 17),
                label: const Text('Save Plan'),
              ),
            ],
          );
        },
      ),
    );
    if (saved == true) {
      if (mounted) showPlatformToast(context, 'Subscription plan saved.');
      _load();
    }
  }

  Future<void> _clonePlan(Map<String, dynamic> p) async {
    try {
      await ApiService().post('/platform/subscriptions/plans/${p['id']}/clone', {});
      if (mounted) showPlatformToast(context, 'Cloned plan "${p['name']}".');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _togglePlanStatus(Map<String, dynamic> p) async {
    final next = p['is_active'] != true;
    try {
      await ApiService().patch('/platform/subscriptions/plans/${p['id']}/status', {'is_active': next});
      if (mounted) showPlatformToast(context, next ? 'Plan activated.' : 'Plan paused/archived.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _deletePlan(Map<String, dynamic> p) async {
    final ok = await showPlatformConfirmDialog(
      context,
      title: 'Delete Plan "${p['name']}"?',
      message: 'Unused subscription plans can be permanently deleted.',
      confirmLabel: 'Delete Plan',
    );
    if (!ok) return;
    try {
      await ApiService().delete('/platform/subscriptions/plans/${p['id']}');
      if (mounted) showPlatformToast(context, 'Plan deleted.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _transitionSub(Map<String, dynamic> sub) async {
    final saved = await showChangeSubscriptionPlanDialog(
      context,
      instituteId: '${sub['institute_id']}',
      currentPlanCode: '${sub['plan_code'] ?? 'premium'}',
      currentCycle: '${sub['billing_cycle'] ?? 'yearly'}',
    );
    if (saved) {
      if (mounted) showPlatformToast(context, 'Subscription updated.');
      await _load();
    }
  }

  Future<void> _openCreateInvoiceDialog({String? preselectedInstituteId}) async {
    if (_subs.isEmpty) return;
    String instituteId = preselectedInstituteId ?? _instituteFilterId ?? _subs.first['institute_id'].toString();
    if (!_subs.any((s) => '${s['institute_id']}' == instituteId)) {
      instituteId = _subs.first['institute_id'].toString();
    }
    final sub = _subs.firstWhere((s) => '${s['institute_id']}' == instituteId);
    final ok = await showIssueInstituteInvoiceDialog(
      context,
      instituteId: instituteId,
      instituteName: '${sub['institute_name']}',
      planId: sub['plan_id']?.toString(),
    );
    if (ok) {
      if (mounted) showPlatformToast(context, 'Invoice issued with GST tax calculation.');
      await _load();
    }
  }

  Future<void> _recordManualPayment(Map<String, dynamic> inv) async {
    final refCtrl = TextEditingController();
    String gateway = 'bank_transfer';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: Text('Record Payment • ${inv['invoice_number']}', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppSearchableDropdown<String>(
                    label: 'Payment Channel',
                    value: gateway,
                    items: SystemLookupService.instance.cachedCodes(
                      'PAYMENT_MODE',
                      platformMode: true,
                      fallback: const ['bank_transfer', 'upi', 'razorpay', 'manual'],
                    ),
                    itemLabel: (g) => g.replaceAll('_', ' ').toUpperCase(),
                    compact: false,
                    pinAllOption: false,
                    onChanged: (v) => setS(() => gateway = v ?? gateway),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: refCtrl,
                    decoration: complianceInputDecoration(ctx, 'UTR / Bank Reference / Razorpay ID *'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (refCtrl.text.trim().isEmpty) return;
                try {
                  await ApiService().post('/platform/billing/payments/manual', {
                    'institute_id': inv['institute_id'],
                    'invoice_id': inv['id'],
                    'gateway': gateway,
                    'reference_id': refCtrl.text.trim(),
                    'amount': double.tryParse('${inv['total_amount']}') ?? 0,
                    'status': 'captured',
                  });
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                }
              },
              child: const Text('Mark Paid'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      if (mounted) showPlatformToast(context, 'Payment recorded & subscription renewed.');
      await _load();
    }
  }

  Future<void> _sendDunningReminder(Map<String, dynamic> inv) async {
    try {
      await ApiService().post('/platform/billing/invoices/${inv['id']}/remind', {});
      if (mounted) showPlatformToast(context, 'Payment dunning notice dispatched to ${inv['institute_name']}.');
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _refundInvoice(Map<String, dynamic> inv) async {
    final reasonCtrl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Refund Invoice ${inv['invoice_number'] ?? ''}'),
        content: SizedBox(
          width: 400,
          child: TextField(
            controller: reasonCtrl,
            maxLines: 3,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Mandatory Refund Reason *',
              hintText: 'State reason for refund / credit adjustment...',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
            onPressed: () {
              if (reasonCtrl.text.trim().isNotEmpty) Navigator.pop(ctx, reasonCtrl.text.trim());
            },
            child: const Text('Confirm Refund'),
          ),
        ],
      ),
    );
    if (reason == null || reason.isEmpty) return;
    try {
      await ApiService().patch('/platform/billing/invoices/${inv['id']}/status', {
        'status': 'refunded',
        'notes': reason,
      });
      if (mounted) showPlatformToast(context, 'Invoice ${inv['invoice_number']} marked refunded.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _setInvoiceStatus(Map<String, dynamic> inv, String status) async {
    try {
      await ApiService().patch('/platform/billing/invoices/${inv['id']}/status', {'status': status});
      if (mounted) showPlatformToast(context, 'Invoice ${inv['invoice_number']} marked $status.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _payOnlineWithRazorpay(Map<String, dynamic> inv) async {
    try {
      final orderRes = await ApiService().post('/platform/billing/razorpay/create-order', {
        'institute_id': '${inv['institute_id']}',
        'invoice_id': '${inv['id']}',
        'billing_cycle': '${inv['billing_cycle'] ?? 'yearly'}',
      });
      final order = (orderRes['data'] as Map<String, dynamic>?) ?? {};
      final keyId = '${order['key_id'] ?? ''}'.trim();
      final orderId = '${order['order_id'] ?? ''}'.trim();
      final amountPaise = (order['amount_paise'] as num?)?.toInt() ?? 0;
      if (keyId.isEmpty || orderId.isEmpty || amountPaise <= 0) {
        if (mounted) {
          showPlatformToast(context, 'Unable to initialize Razorpay order. Check Vault keys.', isError: true);
        }
        return;
      }

      final prefill = (order['prefill'] as Map?) ?? {};
      final gwRes = await openRazorpayCheckout(
        keyId: keyId,
        orderId: orderId,
        amountPaise: amountPaise,
        currency: '${order['currency'] ?? 'INR'}',
        companyName: 'EduSHAMIIT',
        description: 'Invoice ${inv['invoice_number']} • ${inv['institute_name'] ?? ''}',
        prefillName: prefill['name']?.toString(),
        prefillEmail: prefill['email']?.toString(),
      );

      if (gwRes['status'] != 'success') {
        final msg = (gwRes['error'] ?? 'Razorpay checkout cancelled').toString();
        if (mounted) showPlatformToast(context, msg, isError: gwRes['status'] == 'failed');
        return;
      }

      await ApiService().post('/platform/billing/razorpay/verify-payment', {
        'institute_id': '${inv['institute_id']}',
        'invoice_id': '${inv['id']}',
        'razorpay_order_id': gwRes['razorpay_order_id'],
        'razorpay_payment_id': gwRes['razorpay_payment_id'],
        'razorpay_signature': gwRes['razorpay_signature'],
        'billing_cycle': '${inv['billing_cycle'] ?? 'yearly'}',
        'amount': inv['total_amount'],
      });
      if (mounted) {
        showPlatformToast(context, 'Payment verified & invoice ${inv['invoice_number']} settled via Razorpay!');
      }
      await _load();
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      if (msg.toLowerCase().contains('not configured') || msg.contains('503')) {
        final fallback = await showPlatformConfirmDialog(
          context,
          title: 'Razorpay Keys Not Configured in Vault',
          message: 'Add RAZORPAY_KEY_ID and RAZORPAY_SECRET in Platform Vault Secrets to accept live/test Razorpay checkouts. Record an offline/UTR payment instead?',
          confirmLabel: 'Record Offline Payment',
        );
        if (fallback && mounted) {
          await _recordManualPayment(inv);
        }
      } else {
        showPlatformToast(context, msg, isError: true);
      }
    }
  }

  Future<void> _deleteInvoice(Map<String, dynamic> inv) async {
    final ok = await showPlatformConfirmDialog(
      context,
      title: 'Delete Invoice ${inv['invoice_number']}?',
      message: 'Permanently remove this invoice from billing history?',
      confirmLabel: 'Delete Invoice',
      confirmColor: const Color(0xFFEF4444),
    );
    if (!ok) return;
    try {
      await ApiService().delete('/platform/billing/invoices/${inv['id']}');
      if (mounted) showPlatformToast(context, 'Invoice deleted.');
      setState(() => _invResetVer++);
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _bulkSubsAction(List<Map<String, dynamic>> selected, String action) async {
    if (selected.isEmpty) return;
    final ok = await showPlatformConfirmDialog(
      context,
      title: '${action.replaceAll('_', ' ').toUpperCase()} (${selected.length} Subscriptions)?',
      message: 'Apply "$action" across all selected institute subscriptions?',
      confirmLabel: 'Confirm',
      confirmColor: action == 'suspend' ? const Color(0xFFEF4444) : const Color(0xFF10B981),
    );
    if (!ok) return;
    try {
      await ApiService().post('/platform/subscriptions/bulk-action', {
        'institute_ids': selected.map((e) => e['institute_id'] ?? e['id']).toList(),
        'action': action,
      });
      if (mounted) showPlatformToast(context, 'Updated ${selected.length} subscription(s).');
      setState(() => _subsResetVer++);
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _bulkInvoicesAction(List<Map<String, dynamic>> selected, String action) async {
    if (selected.isEmpty) return;
    if (action == 'delete' || action == 'void') {
      final ok = await showPlatformConfirmDialog(
        context,
        title: '${action == 'delete' ? 'Delete' : 'Void'} ${selected.length} Invoice(s)?',
        message: 'This action updates or deletes the selected GST invoices.',
        confirmLabel: action == 'delete' ? 'Delete Selected' : 'Void Selected',
        confirmColor: const Color(0xFFEF4444),
      );
      if (!ok) return;
    }
    try {
      await ApiService().post('/platform/billing/invoices/bulk-action', {
        'invoice_ids': selected.map((e) => e['id']).toList(),
        'action': action,
      });
      if (mounted) showPlatformToast(context, 'Applied "${action.replaceAll('_', ' ')}" to ${selected.length} invoice(s).');
      setState(() => _invResetVer++);
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  static const _tabPermKeys = [
    'platform.subscriptions.screen.main.tab.plans.view',
    'platform.subscriptions.screen.main.tab.institute_subscriptions.view',
    'platform.subscriptions.screen.main.tab.billing_invoices.view',
    'platform.subscriptions.screen.main.tab.plans.view',
  ];

  @override
  Widget build(BuildContext context) {
    final pAuth = ref.watch(platformAuthProvider);
    final canCreate = pAuth.canCreate('platform.subscriptions.screen.main');
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;

    final filteredSubs = _subs.where((s) {
      if (_instituteFilterId != null && '${s['institute_id']}' != _instituteFilterId) return false;
      if (_planFilterCode != null && '${s['plan_code']}'.toLowerCase() != _planFilterCode!.toLowerCase()) return false;
      return true;
    }).toList();

    final filteredInvoices = _invoices.where((i) {
      if (_instituteFilterId != null && '${i['institute_id']}' != _instituteFilterId) return false;
      return true;
    }).toList();

    final filteredPayments = _payments.where((p) {
      if (_instituteFilterId != null && '${p['institute_id']}' != _instituteFilterId) return false;
      return true;
    }).toList();

    String? filteredInstituteName;
    if (_instituteFilterId != null) {
      for (final s in _subs) {
        if ('${s['institute_id']}' == _instituteFilterId) {
          filteredInstituteName = '${s['institute_name']}';
          break;
        }
      }
    }

    final visibleIndices = [
      for (int i = 0; i < _tabPermKeys.length; i++)
        if (pAuth.canViewTab(_tabPermKeys[i])) i,
    ];
    if (visibleIndices.isEmpty) {
      return const PlatformEmptyState(
        title: 'Access Restricted',
        subtitle: 'No Subscriptions & Billing tabs are enabled for your role.',
        icon: Icons.lock_outline_rounded,
      );
    }
    final activeOrigIdx = visibleIndices.contains(_tabCtrl.index)
        ? _tabCtrl.index
        : visibleIndices.first;
    final initialVisiblePos = visibleIndices.indexOf(activeOrigIdx);

    return DefaultTabController(
      key: ValueKey('subs_${visibleIndices.join("_")}_$initialVisiblePos'),
      length: visibleIndices.length,
      initialIndex: initialVisiblePos >= 0 ? initialVisiblePos : 0,
      child: Builder(builder: (tabCtx) {
        final tabController = DefaultTabController.of(tabCtx);
        const allTabItems = [
          PlatformTabItem('Yearly Plans & Tiers'),
          PlatformTabItem('Institute Subscriptions'),
          PlatformTabItem('Invoices & Payments'),
          PlatformTabItem('Coupons & Discounts'),
        ];
        final allTabViews = [
          _buildPlansTab(isDark, primary),
          _buildInstituteSubscriptionsTab(filteredSubs, isDark, primary),
          _buildBillingTab(filteredInvoices, filteredPayments, isDark, primary),
          _buildCouponsTab(isDark, primary),
        ];

        return PlatformTabbedScaffold(
      loading: _loading && _plans.isEmpty && _subs.isEmpty,
      error: (_plans.isEmpty && _subs.isEmpty) ? _error : null,
      onRetry: _load,
      headerWidgets: [
                PlatformPageHeader(
                  eyebrow: 'SAAS COMMERCIALS, BILLING & DUNNING',
                  title: 'Subscriptions, Plans & Billing',
                  subtitle:
                      'Configure SaaS pricing tiers, track MRR/ARR & seat utilization, automate trial/grace dunning, and reconcile GST invoices & Razorpay webhooks.',
                  icon: Icons.workspace_premium_rounded,
                  isLoading: _loading,
                  onRefresh: _load,
                  actions: [
                    if (pAuth.canViewScreen('platform.institutes.screen.main.view'))
                      PlatformPageHeader.secondaryButton(
                        context: context,
                        onPressed: () => context.go('/platform/institutes'),
                        icon: Icons.apartment_rounded,
                        label: 'Institute Directory',
                      ),
                    PlatformPageHeader.secondaryButton(
                      context: context,
                      onPressed: _exportBillingCsv,
                      icon: Icons.download_rounded,
                      label: 'Export Billing CSV',
                    ),
                    if (canCreate)
                      PlatformPageHeader.secondaryButton(
                        context: context,
                        onPressed: () => _openCreateInvoiceDialog(),
                        icon: Icons.receipt_long_outlined,
                        label: 'Issue Invoice',
                      ),
                    if (canCreate)
                      PlatformPageHeader.primaryButton(
                        onPressed: () => _openPlanDialog(),
                        icon: Icons.add_rounded,
                        label: 'New Plan',
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                _buildKpiStrip(primary),
                if (_instituteFilterId != null || _planFilterCode != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: primary.withValues(alpha: 0.35)),
                    ),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Icon(Icons.filter_alt_rounded, size: 17, color: primary),
                        if (_instituteFilterId != null)
                          Text('Scoped to Institute: ${filteredInstituteName ?? _instituteFilterId}',
                              style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 12.5)),
                        if (_planFilterCode != null)
                          Text('Plan Filter: ${_planFilterCode!.toUpperCase()}',
                              style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 12.5)),
                        if (_instituteFilterId != null)
                          TextButton(
                            onPressed: () => context.go('/platform/institutes/$_instituteFilterId'),
                            child: const Text('Open Institute Tenant 360 →'),
                          ),
                        TextButton(
                          onPressed: () {
                            setState(() {
                              _instituteFilterId = null;
                              _planFilterCode = null;
                            });
                          },
                          child: const Text('Clear Filters'),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
      ],
      tabBar: PlatformTabBar(
        controller: tabController,
        onTap: (pos) {
          const routes = [
            '/platform/subscriptions/plans',
            '/platform/subscriptions',
            '/platform/billing',
            '/platform/subscriptions/plans',
          ];
          if (pos >= 0 && pos < visibleIndices.length) {
            final orig = visibleIndices[pos];
            if (_tabCtrl.index != orig) _tabCtrl.animateTo(orig);
            if (orig < 3) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) context.go(routes[orig]);
              });
            }
          }
        },
        tabs: [for (final orig in visibleIndices) allTabItems[orig]],
      ),
      body: TabBarView(
        controller: tabController,
        children: [for (final orig in visibleIndices) allTabViews[orig]],
      ),
    );
      }),
    );
  }

  Widget _buildKpiStrip(Color primary) {
    final mrr = (_subKpis['mrr_inr'] as num?) ?? 0;
    final arr = (_subKpis['arr_inr'] as num?) ?? 0;
    final active = (_subKpis['active_count'] as num?)?.toInt() ?? 0;
    final total = (_subKpis['total_subscriptions'] as num?)?.toInt() ?? _subs.length;
    final trial = (_subKpis['trial_count'] as num?)?.toInt() ?? 0;
    final exp7 = (_subKpis['trials_expiring_7d'] as num?)?.toInt() ?? 0;
    final collected = (_billKpis['collected_inr'] as num?) ?? 0;
    final outstanding = (_billKpis['outstanding_inr'] as num?) ?? 0;
    final overdue = (_billKpis['overdue_inr'] as num?) ?? 0;
    final grace = (_subKpis['grace_period_count'] as num?)?.toInt() ?? 0;

    return LayoutBuilder(
      builder: (ctx, c) {
        final cols = c.maxWidth >= 1150 ? 5 : (c.maxWidth >= 700 ? 3 : 1);
        final w = cols == 1 ? c.maxWidth : (c.maxWidth - (cols - 1) * 12) / cols;
        return Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            SizedBox(width: w, child: PlatformKpiCard(label: 'Monthly Recurring (MRR)', value: formatInr(mrr), sublabel: 'ARR: ${formatInr(arr)}', icon: Icons.trending_up_rounded, color: primary)),
            SizedBox(width: w, child: PlatformKpiCard(label: 'Active Subscriptions', value: '$active / $total', sublabel: '$trial in trial • $exp7 expiring ≤7d', icon: Icons.school_rounded, color: const Color(0xFF3B82F6))),
            SizedBox(width: w, child: PlatformKpiCard(label: 'Collected Revenue', value: formatInr(collected), sublabel: '${_billKpis['paid_count'] ?? 0} settled invoices', icon: Icons.payments_rounded, color: const Color(0xFF10B981))),
            SizedBox(width: w, child: PlatformKpiCard(label: 'Open / Overdue A/R', value: formatInr(outstanding), sublabel: '${formatInr(overdue)} overdue (${_billKpis['overdue_count'] ?? 0})', icon: Icons.receipt_long_rounded, color: overdue > 0 ? const Color(0xFFEF4444) : const Color(0xFFF59E0B))),
            SizedBox(width: w, child: PlatformKpiCard(label: 'Grace & Plans', value: '$grace Grace', sublabel: '${_subKpis['active_plans_count'] ?? _plans.length} active catalog tiers', icon: Icons.shield_outlined, color: const Color(0xFF8B5CF6))),
          ],
        );
      },
    );
  }

  Widget _buildPlansTab(bool isDark, Color primary) {
    final visiblePlans = _plans.where((p) {
      if (_planCatalogFilter == 'all') return true;
      return '${p['plan_type'] ?? 'erp'}'.toLowerCase() == _planCatalogFilter;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(selected: _planCatalogFilter == 'all', label: Text('All Plans (${_plans.length})'), onSelected: (_) => setState(() => _planCatalogFilter = 'all')),
                ChoiceChip(selected: _planCatalogFilter == 'erp', label: const Text('Institute ERP Tiers'), onSelected: (_) => setState(() => _planCatalogFilter = 'erp')),
                ChoiceChip(selected: _planCatalogFilter == 'mail', label: const Text('Mail Add-ons'), onSelected: (_) => setState(() => _planCatalogFilter = 'mail')),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilterChip(
                  selected: _showYearlyPricing,
                  label: Text(_showYearlyPricing ? 'Showing Yearly Estimate' : 'Showing Per-User / Day Rate'),
                  onSelected: (v) => setState(() => _showYearlyPricing = v),
                ),
                ChoiceChip(
                  selected: _showComparisonMatrix,
                  label: Text(_showComparisonMatrix ? 'Matrix View' : 'Pricing Cards View'),
                  onSelected: (v) => setState(() => _showComparisonMatrix = !_showComparisonMatrix),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: SingleChildScrollView(
            child: _showComparisonMatrix
                ? _buildPlanComparisonMatrix(visiblePlans, isDark, primary)
                : LayoutBuilder(
                    builder: (ctx, c) {
                      final cols = c.maxWidth >= 1060 ? 3 : (c.maxWidth >= 680 ? 2 : 1);
                      final w = cols == 1 ? c.maxWidth : (c.maxWidth - (cols - 1) * 14) / cols;
                      return Wrap(
                        spacing: 14,
                        runSpacing: 14,
                        children: visiblePlans.map((p) => _buildPricingTierCard(p, w, isDark, primary)).toList(),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildPricingTierCard(Map<String, dynamic> p, double width, bool isDark, Color primary) {
    final active = p['is_active'] != false;
    final perUserDay = (p['price_per_user_per_day'] as num?)?.toDouble() ?? 0;
    final yearlyPrice = (p['price_per_year'] as num?) ?? 0;
    final maxUsers = (p['max_users'] as num?)?.toInt() ?? 500;
    final serverType = '${p['server_type'] ?? 'professional'}'.toLowerCase();
    final serverLabel = serverType == 'bare_metal' ? 'Bare Metal Server' : 'Professional Server';
    final serverGb = (p['server_size_gb'] as num?)?.toInt() ??
        (((p['max_storage_mb'] as num?) ?? 51200) / 1024).ceil();
    final aiOn = p['ai_enabled'] == true || ((p['ai_token_limit'] as num?) ?? 0) > 0;
    final aiTokens = (p['ai_token_limit'] as num?)?.toInt() ?? 0;
    final cur = '${p['currency'] ?? 'INR'}'.toUpperCase();
    final pFeatures = (p['plan_features'] as List<dynamic>? ?? []).whereType<Map>().toList();
    final isPopular = '${p['code']}'.toLowerCase() == 'premium';

    String formatTokens(int n) {
      if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(n % 1000000 == 0 ? 0 : 1)}M Tokens';
      if (n >= 1000) return '${(n / 1000).toStringAsFixed(0)}K Tokens';
      return '$n Tokens';
    }

    return Container(
      width: width,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isPopular ? primary : (isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
          width: isPopular ? 1.8 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${p['name']}', style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.w700)),
                    Text('${p['code']} • ${'${p['plan_type'] ?? 'erp'}'.toUpperCase()}', style: GoogleFonts.jetBrainsMono(fontSize: 11, color: primary, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
              PlatformStatusBadge(active ? 'active' : 'suspended'),
            ],
          ),
          if ('${p['offer_text'] ?? ''}'.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: const Color(0xFFF59E0B).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(6)),
              child: Text('${p['offer_text']}', style: GoogleFonts.dmSans(fontSize: 11, fontWeight: FontWeight.w700, color: const Color(0xFFD97706))),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 2,
            children: [
              Text(
                _showYearlyPricing
                    ? (yearlyPrice > 0 ? '$cur ${yearlyPrice.toStringAsFixed(0)}' : '$cur ${(perUserDay * maxUsers * 365).toStringAsFixed(0)}')
                    : '$cur ${perUserDay.toStringAsFixed(2)}',
                style: GoogleFonts.outfit(fontSize: 26, fontWeight: FontWeight.w800, color: primary),
              ),
              Text(
                _showYearlyPricing ? '/ year (est.)' : '/ user / day',
                style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
          if (perUserDay > 0)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '$cur ${perUserDay.toStringAsFixed(2)} / user / day • Up to $maxUsers users',
                style: GoogleFonts.dmSans(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.grey),
              ),
            ),
          const SizedBox(height: 6),
          Text('${p['description'] ?? 'Multi-tenant campus license'}', maxLines: 2, overflow: TextOverflow.ellipsis, style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 10),
          InkWell(
            onTap: () {
              setState(() => _planFilterCode = '${p['code']}');
              _tabCtrl.animateTo(1);
            },
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _tag('${p['institutes_count'] ?? 0} Institutes →', primary),
                _tag('$maxUsers Max Users', const Color(0xFF3B82F6)),
                _tag('$serverLabel • $serverGb GB', const Color(0xFF8B5CF6)),
                _tag(aiOn ? 'AI: ${formatTokens(aiTokens)}' : 'AI Disabled', aiOn ? const Color(0xFF6366F1) : Colors.grey),
                _tag('${p['trial_days'] ?? 14}d Trial', const Color(0xFF10B981)),
              ],
            ),
          ),
          const Divider(height: 20),
          ...pFeatures.take(6).map((pf) {
            final on = pf['is_enabled'] == true;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 2.5),
              child: Row(
                children: [
                  Icon(on ? Icons.check_circle_rounded : Icons.cancel_outlined, size: 15, color: on ? const Color(0xFF10B981) : Colors.grey),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '${pf['feature_name']}${pf['limit_value'] != null ? ' (${pf['limit_value']})' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(fontSize: 12, color: on ? null : Colors.grey),
                    ),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 14),
          if (ref.watch(platformAuthProvider).canUpdate('platform.subscriptions.screen.main') ||
              ref.watch(platformAuthProvider).canCreate('platform.subscriptions.screen.main') ||
              ref.watch(platformAuthProvider).canDelete('platform.subscriptions.screen.main'))
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (ref.watch(platformAuthProvider).canUpdate('platform.subscriptions.screen.main'))
                  PlatformPageHeader.secondaryButton(context: context, onPressed: () => _openPlanDialog(existing: p), icon: Icons.edit_outlined, label: 'Edit'),
                if (ref.watch(platformAuthProvider).canCreate('platform.subscriptions.screen.main'))
                  PlatformPageHeader.secondaryButton(context: context, onPressed: () => _clonePlan(p), icon: Icons.copy_rounded, label: 'Clone'),
                if (ref.watch(platformAuthProvider).canUpdate('platform.subscriptions.screen.main'))
                  IconButton(
                    tooltip: active ? 'Archive / Pause Plan' : 'Activate Plan',
                    icon: Icon(active ? Icons.pause_circle_outline : Icons.play_circle_outline, size: 20),
                    onPressed: () => _togglePlanStatus(p),
                  ),
                if (ref.watch(platformAuthProvider).canDelete('platform.subscriptions.screen.main'))
                  IconButton(
                    tooltip: 'Delete Unused Plan',
                    icon: const Icon(Icons.delete_outline, size: 20, color: Color(0xFFEF4444)),
                    onPressed: () => _deletePlan(p),
                  ),
              ],
            )
          else
            Text(
              'Plan details (read-only)',
              style: GoogleFonts.dmSans(fontSize: 11, color: Colors.grey),
            ),
        ],
      ),
    );
  }

  Widget _buildPlanComparisonMatrix(List<Map<String, dynamic>> visiblePlans, bool isDark, Color primary) {
    if (visiblePlans.isEmpty) return const PlatformEmptyState(title: 'No Plans Found', subtitle: 'Create a plan tier to compare features.');
    final specRows = <DataRow>[
      DataRow(cells: [
        const DataCell(Text('Price / User / Day', style: TextStyle(fontWeight: FontWeight.w700))),
        ...visiblePlans.map((p) => DataCell(Text('${p['currency'] ?? 'INR'} ${p['price_per_user_per_day'] ?? 2}'))),
      ]),
      DataRow(cells: [
        const DataCell(Text('Max Users Capacity', style: TextStyle(fontWeight: FontWeight.w700))),
        ...visiblePlans.map((p) => DataCell(Text('${p['max_users'] ?? 500}'))),
      ]),
      DataRow(cells: [
        const DataCell(Text('Server Infrastructure', style: TextStyle(fontWeight: FontWeight.w700))),
        ...visiblePlans.map((p) => DataCell(Text('${'${p['server_type'] ?? 'professional'}' == 'bare_metal' ? 'Bare Metal' : 'Professional'} (${p['server_size_gb'] ?? 50} GB)'))),
      ]),
      DataRow(cells: [
        const DataCell(Text('Monthly AI Token Quota', style: TextStyle(fontWeight: FontWeight.w700))),
        ...visiblePlans.map((p) => DataCell(Text(p['ai_enabled'] == true ? '${p['ai_token_limit'] ?? 0}' : 'Disabled'))),
      ]),
      DataRow(cells: [
        const DataCell(Text('Discount / Offer', style: TextStyle(fontWeight: FontWeight.w700))),
        ...visiblePlans.map((p) {
          final eff = (p['effective_discount_percent'] as num?) ?? (p['discount_percent'] as num?) ?? 0;
          return DataCell(Text(eff > 0 ? '${eff.toStringAsFixed(0)}% OFF' : '-'));
        }),
      ]),
    ];
    return PlatformSectionCard(
      title: 'Plan Entitlement Comparison Matrix',
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ResizableDataTable(
          columns: [
            const DataColumn(label: Text('Feature / Entitlement')),
            ...visiblePlans.map((p) => DataColumn(label: Text('${p['name']} (${p['code']})'))),
          ],
          rows: [
            ...specRows,
            ..._featuresCatalog.map((f) {
            final fk = '${f['feature_key']}';
            return DataRow(
              cells: [
                DataCell(Text('${f['feature_name']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                ...visiblePlans.map((p) {
                  final list = (p['plan_features'] as List<dynamic>? ?? []).whereType<Map>();
                  Map? match;
                  for (final x in list) {
                    if ('${x['feature_key']}' == fk) {
                      match = x;
                      break;
                    }
                  }
                  final on = match?['is_enabled'] == true;
                  final lim = match?['limit_value'];
                  return DataCell(
                    on
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.check_circle, size: 16, color: Color(0xFF10B981)),
                              if (lim != null) Text(' $lim', style: const TextStyle(fontWeight: FontWeight.w700)),
                            ],
                          )
                        : const Icon(Icons.remove, size: 16, color: Colors.grey),
                  );
                }),
              ],
            );
          }),
          ],
        ),
      ),
    );
  }

  Widget _buildCouponsTab(bool isDark, Color primary) {
    final canManage = ref.watch(platformAuthProvider).hasPermission('platform.subscriptions.manage');
    return CommonGrid<Map<String, dynamic>>(
      title: 'Promo Coupons & Onboarding Discounts (${_coupons.length})',
      items: _coupons,
      onRefresh: _load,
      extraCommandActions: [
        if (canManage)
          PlatformPageHeader.primaryButton(
            onPressed: () => _openCouponDialog(),
            icon: Icons.local_offer_rounded,
            label: 'New Coupon',
          ),
      ],
      searchMatcher: (c) => '${c['code']} ${c['title']} ${c['description']}',
      columns: [
        CommonGridColumn(label: 'Code', width: 140, compare: (a, b) => '${a['code']}'.compareTo('${b['code']}'), cellBuilder: (c) => Text('${c['code']}', style: GoogleFonts.jetBrainsMono(fontWeight: FontWeight.w800))),
        CommonGridColumn(label: 'Title', width: 220, compare: (a, b) => '${a['title']}'.compareTo('${b['title']}'), cellBuilder: (c) => Text('${c['title']}', style: const TextStyle(fontWeight: FontWeight.w600))),
        CommonGridColumn(
          label: 'Discount',
          width: 140,
          compare: (a, b) => ((a['discount_value'] as num?) ?? 0).compareTo((b['discount_value'] as num?) ?? 0),
          cellBuilder: (c) => Text('${c['discount_type']}' == 'fixed' ? '₹${c['discount_value']}' : '${c['discount_value']}%'),
        ),
        CommonGridColumn(label: 'Used', width: 90, compare: (a, b) => ((a['redeemed_count'] as num?) ?? 0).compareTo((b['redeemed_count'] as num?) ?? 0), cellBuilder: (c) => Text('${c['redeemed_count'] ?? 0}')),
        CommonGridColumn(label: 'Status', width: 110, compare: (a, b) => '${a['is_active']}'.compareTo('${b['is_active']}'), cellBuilder: (c) => PlatformStatusBadge(c['is_active'] == true ? 'active' : 'inactive')),
        if (canManage)
          CommonGridColumn(
            label: 'Actions',
            width: 120,
            cellBuilder: (c) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(tooltip: 'Edit', onPressed: () => _openCouponDialog(existing: c), icon: const Icon(Icons.edit_outlined, size: 18)),
                IconButton(tooltip: 'Delete', onPressed: () => _deleteCoupon('${c['id']}'), icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFEF4444))),
              ],
            ),
          ),
      ],
      mobileCardBuilder: (ctx, c) => PlatformSectionCard(
        title: '${c['code']} • ${c['title']}',
        subtitle: '${c['discount_type'] == 'fixed' ? '₹${c['discount_value']}' : '${c['discount_value']}%'} • Used ${c['redeemed_count'] ?? 0}',
        trailing: [PlatformStatusBadge(c['is_active'] == true ? 'active' : 'inactive')],
        child: const SizedBox.shrink(),
      ),
    );
  }

  Future<void> _deleteCoupon(String couponId) async {
    final ok = await showPlatformConfirmDialog(context, title: 'Delete Coupon?', message: 'Remove this onboarding promo coupon?', confirmLabel: 'Delete', confirmColor: const Color(0xFFEF4444));
    if (!ok) return;
    try {
      await ApiService().delete('/platform/subscriptions/coupons/$couponId');
      if (mounted) showPlatformToast(context, 'Coupon deleted.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _openCouponDialog({Map<String, dynamic>? existing}) async {
    final codeCtrl = TextEditingController(text: '${existing?['code'] ?? ''}');
    final titleCtrl = TextEditingController(text: '${existing?['title'] ?? ''}');
    final valCtrl = TextEditingController(text: '${existing?['discount_value'] ?? 10}');
    final maxDCtrl = TextEditingController(text: '${existing?['max_discount_inr'] ?? ''}');
    String dtype = '${existing?['discount_type'] ?? 'percentage'}';
    bool active = existing?['is_active'] != false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setS) => AlertDialog(
          title: Text(existing == null ? 'Create Promo Coupon' : 'Edit Coupon ${existing['code']}'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: codeCtrl, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Coupon Code (e.g. EDU10)')),
                const SizedBox(height: 10),
                TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Coupon Title')),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ChoiceChip(selected: dtype == 'percentage', label: const Text('% Percentage'), onSelected: (_) => setS(() => dtype = 'percentage')),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ChoiceChip(selected: dtype == 'fixed', label: const Text('Fixed ₹'), onSelected: (_) => setS(() => dtype = 'fixed')),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(controller: valCtrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: dtype == 'fixed' ? 'Flat Discount INR' : 'Discount % (max 95)')),
                const SizedBox(height: 10),
                TextField(controller: maxDCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Max Discount Cap INR (Optional)')),
                SwitchListTile(value: active, onChanged: (v) => setS(() => active = v), title: const Text('Active on Onboarding'), contentPadding: EdgeInsets.zero),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dCtx, false), child: const Text('Cancel')),
            ElevatedButton(onPressed: () => Navigator.pop(dCtx, true), child: const Text('Save Coupon')),
          ],
        ),
      ),
    );
    if (saved != true) return;
    try {
      await ApiService().post('/platform/subscriptions/coupons', {
        if (existing?['id'] != null) 'id': existing!['id'],
        'code': codeCtrl.text.trim().toUpperCase(),
        'title': titleCtrl.text.trim(),
        'discount_type': dtype,
        'discount_value': double.tryParse(valCtrl.text.trim()) ?? 10,
        if (maxDCtrl.text.trim().isNotEmpty) 'max_discount_inr': double.tryParse(maxDCtrl.text.trim()),
        'is_active': active,
      });
      if (mounted) showPlatformToast(context, 'Coupon saved cleanly.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Widget _buildInstituteSubscriptionsTab(List<Map<String, dynamic>> filteredSubs, bool isDark, Color primary) {
    return CommonGrid<Map<String, dynamic>>(
      title: 'Institute Subscriptions & Contract Health (${filteredSubs.length})',
      items: filteredSubs,
      itemKey: (s) => '${s['institute_id'] ?? s['id']}',
      enableSelection: true,
      selectionResetVersion: _subsResetVer,
      onRefresh: _load,
      onSortChanged: (colIdx, sortKey, asc) {
        if (sortKey != null) {
          setState(() {
            _subSortBy = sortKey;
            _subSortDir = asc ? 'ASC' : 'DESC';
          });
          _load();
        }
      },
      onRowTap: (s) {
        final sid = s['institute_id']?.toString() ?? '';
        if (sid.isNotEmpty) context.go('/platform/institutes/$sid');
      },
      searchMatcher: (s) => '${s['institute_name']} ${s['institute_code']} ${s['plan_name']} ${s['status']} ${s['owner_email']}',
      filters: [
        CommonGridFilter<Map<String, dynamic>>(
          label: 'Status',
          options: const ['active', 'trial', 'grace_period', 'suspended', 'expired'],
          filterFn: (s, opt) => '${s['status']}'.toLowerCase() == opt,
        ),
        CommonGridFilter<Map<String, dynamic>>(
          label: 'Cycle',
          options: const ['yearly', 'trial'],
          filterFn: (s, opt) => '${s['billing_cycle']}'.toLowerCase() == opt,
        ),
      ],
      bulkActions: (bCtx, selected) => [
        PlatformPageHeader.secondaryButton(
          context: bCtx,
          onPressed: () => _bulkSubsAction(selected, 'activate'),
          icon: Icons.check_circle_outline,
          label: 'Activate (${selected.length})',
        ),
        PlatformPageHeader.secondaryButton(
          context: bCtx,
          onPressed: () => _bulkSubsAction(selected, 'extend_trial'),
          icon: Icons.more_time_rounded,
          label: 'Extend Trial +14d',
        ),
        PlatformPageHeader.primaryButton(
          onPressed: () => _bulkSubsAction(selected, 'suspend'),
          icon: Icons.pause_circle_outline,
          label: 'Suspend (${selected.length})',
          color: const Color(0xFFEF4444),
        ),
      ],
      columns: [
        CommonGridColumn(
          label: 'Institute (Click for 360)',
          sortKey: 'institute_name',
          width: 230,
          cellBuilder: (s) => ShamiitRouteLink(
            route: '/platform/institutes/${s['institute_id']}',
            onTapOverride: () => context.go('/platform/institutes/${s['institute_id']}'),
            child: InkWell(
              onTap: () => context.go('/platform/institutes/${s['institute_id']}'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${s['institute_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: primary)),
                  Text('${s['institute_code'] ?? '-'} • ${s['owner_email'] ?? '-'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                ],
              ),
            ),
          ),
        ),
        CommonGridColumn(label: 'Plan', sortKey: 'plan_name', width: 135, cellBuilder: (s) => Text('${s['plan_name'] ?? s['plan_code']}', style: const TextStyle(fontWeight: FontWeight.w600))),
        CommonGridColumn(label: 'Cycle', sortKey: 'billing_cycle', width: 95, cellBuilder: (s) => _tag('${s['billing_cycle']}'.toUpperCase(), const Color(0xFF3B82F6))),
        CommonGridColumn(label: 'Status', sortKey: 'status', width: 120, cellBuilder: (s) => PlatformStatusBadge('${s['status']}')),
        CommonGridColumn(
          label: 'Seat Usage',
          sortKey: 'students_count',
          width: 150,
          cellBuilder: (s) {
            final cur = (s['students_count'] as num?)?.toInt() ?? 0;
            final max = (s['max_students'] as num?)?.toInt() ?? 500;
            final ratio = max > 0 ? (cur / max).clamp(0.0, 1.0) : 0.0;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('$cur / $max stu', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 3),
                LinearProgressIndicator(value: ratio, minHeight: 4, color: ratio >= 0.9 ? const Color(0xFFEF4444) : primary),
              ],
            );
          },
        ),
        CommonGridColumn(label: 'Period End', sortKey: 'current_period_end', width: 115, cellBuilder: (s) => Text('${s['current_period_end'] ?? '-'}'.split('T').first)),
        CommonGridColumn(
          label: 'Actions',
          width: 285,
          cellBuilder: (s) => Wrap(
            spacing: 2,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (ref.watch(platformAuthProvider).canUpdate('platform.subscriptions.screen.main')) ...[
                TextButton.icon(
                  onPressed: () => _transitionSub(s),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.sync_alt, size: 15),
                  label: const Text('Change'),
                ),
                IconButton(
                  tooltip: 'Extend Trial / Period',
                  icon: const Icon(Icons.more_time_rounded, size: 18),
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  padding: const EdgeInsets.all(6),
                  onPressed: () async {
                    if (await showExtendTrialDialog(context, instituteId: '${s['institute_id']}', instituteName: '${s['institute_name']}')) await _load();
                  },
                ),
              ],
              if (ref.watch(platformAuthProvider).canViewTab('platform.subscriptions.screen.main.tab.billing_invoices.view'))
                IconButton(
                  tooltip: 'View Institute Invoices',
                  icon: const Icon(Icons.receipt_long_outlined, size: 18, color: Color(0xFF3B82F6)),
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  padding: const EdgeInsets.all(6),
                  onPressed: () {
                    setState(() => _instituteFilterId = '${s['institute_id']}');
                    _tabCtrl.animateTo(2);
                  },
                ),
              ShamiitRouteLink(
                route: '/platform/institutes/${s['institute_id']}',
                onTapOverride: () => context.go('/platform/institutes/${s['institute_id']}'),
                child: IconButton(
                  tooltip: 'Open Institute Tenant 360',
                  icon: Icon(Icons.open_in_new_rounded, size: 17, color: primary),
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  padding: const EdgeInsets.all(6),
                  onPressed: () => context.go('/platform/institutes/${s['institute_id']}'),
                ),
              ),
            ],
          ),
        ),
      ],
      mobileCardBuilder: (ctx, s) => PlatformSectionCard(
        title: '${s['institute_name']}',
        subtitle: '${s['plan_name']} • ${s['billing_cycle']} • ${s['students_count']}/${s['max_students']} stu',
        trailing: [PlatformStatusBadge('${s['status']}')],
        child: Wrap(
          spacing: 8,
          children: [
            PlatformPageHeader.secondaryButton(context: ctx, onPressed: () => _transitionSub(s), icon: Icons.sync_alt, label: 'Manage'),
            PlatformPageHeader.primaryButton(onPressed: () => context.go('/platform/institutes/${s['institute_id']}'), icon: Icons.open_in_new, label: 'Open 360'),
          ],
        ),
      ),
    );
  }

  Widget _buildBillingTab(List<Map<String, dynamic>> filteredInvoices, List<Map<String, dynamic>> filteredPayments, bool isDark, Color primary) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            ChoiceChip(selected: _billingSubView == 0, label: Text('Invoices & Dunning (${filteredInvoices.length})'), onSelected: (_) => setState(() => _billingSubView = 0)),
            ChoiceChip(selected: _billingSubView == 1, label: Text('Payments & Razorpay Webhooks (${filteredPayments.length})'), onSelected: (_) => setState(() => _billingSubView = 1)),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _billingSubView == 0
              ? CommonGrid<Map<String, dynamic>>(
                  title: 'GST Subscription Invoices & Overdue Dunning Queue',
                  items: filteredInvoices,
                  itemKey: (i) => '${i['id'] ?? i['invoice_number']}',
                  enableSelection: true,
                  selectionResetVersion: _invResetVer,
                  onRefresh: _load,
                  onSortChanged: (colIdx, sortKey, asc) {
                    if (sortKey != null) {
                      setState(() {
                        _invSortBy = sortKey;
                        _invSortDir = asc ? 'ASC' : 'DESC';
                      });
                      _load();
                    }
                  },
                  onRowTap: (inv) => context.go('/platform/institutes/${inv['institute_id']}'),
                  searchMatcher: (i) => '${i['invoice_number']} ${i['institute_name']} ${i['status']}',
                  filters: [
                    CommonGridFilter<Map<String, dynamic>>(
                      label: 'Status',
                      options: const ['issued', 'paid', 'overdue', 'void', 'draft'],
                      filterFn: (i, opt) => '${i['status']}'.toLowerCase() == opt,
                    ),
                  ],
                  bulkActions: (bCtx, selected) => [
                    PlatformPageHeader.secondaryButton(
                      context: bCtx,
                      onPressed: () => _bulkInvoicesAction(selected, 'mark_paid'),
                      icon: Icons.payments_outlined,
                      label: 'Mark Paid (${selected.length})',
                    ),
                    PlatformPageHeader.secondaryButton(
                      context: bCtx,
                      onPressed: () => _bulkInvoicesAction(selected, 'remind'),
                      icon: Icons.notifications_active_outlined,
                      label: 'Remind',
                    ),
                    PlatformPageHeader.secondaryButton(
                      context: bCtx,
                      onPressed: () => _bulkInvoicesAction(selected, 'void'),
                      icon: Icons.block_rounded,
                      label: 'Void',
                    ),
                    PlatformPageHeader.primaryButton(
                      onPressed: () => _bulkInvoicesAction(selected, 'delete'),
                      icon: Icons.delete_outline,
                      label: 'Delete (${selected.length})',
                      color: const Color(0xFFEF4444),
                    ),
                  ],
                  extraCommandActions: [
                    PlatformPageHeader.primaryButton(
                      onPressed: () => _openCreateInvoiceDialog(),
                      icon: Icons.add_rounded,
                      label: 'Create Invoice',
                    ),
                  ],
                  columns: [
                    CommonGridColumn(label: 'Invoice #', sortKey: 'invoice_number', width: 145, cellBuilder: (i) => Text('${i['invoice_number']}', style: GoogleFonts.jetBrainsMono(fontWeight: FontWeight.w700, fontSize: 12))),
                    CommonGridColumn(
                      label: 'Institute (Click for 360)',
                      sortKey: 'institute_name',
                      width: 215,
                      cellBuilder: (i) => InkWell(
                        onTap: () => context.go('/platform/institutes/${i['institute_id']}'),
                        child: Text('${i['institute_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: primary)),
                      ),
                    ),
                    CommonGridColumn(label: 'Total (incl. GST)', sortKey: 'total_amount', width: 135, cellBuilder: (i) => Text(formatInr(i['total_amount'] as num?), style: const TextStyle(fontWeight: FontWeight.w700))),
                    CommonGridColumn(label: 'Cycle', sortKey: 'billing_cycle', width: 95, cellBuilder: (i) => Text('${i['billing_cycle']}'.toUpperCase())),
                    CommonGridColumn(label: 'Due Date', sortKey: 'due_date', width: 115, cellBuilder: (i) => Text('${i['due_date'] ?? '-'}'.split('T').first)),
                    CommonGridColumn(label: 'Status', sortKey: 'status', width: 110, cellBuilder: (i) => PlatformStatusBadge('${i['status']}')),
                    CommonGridColumn(
                      label: 'Actions',
                      width: 280,
                      cellBuilder: (i) {
                        final st = '${i['status']}'.toLowerCase();
                        final canUpdInv = ref.watch(platformAuthProvider).canUpdate('platform.subscriptions.screen.main');
                        final canDelInv = ref.watch(platformAuthProvider).canDelete('platform.subscriptions.screen.main');
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (canUpdInv && st != 'paid' && st != 'void') ...[
                              FilledButton.tonalIcon(
                                onPressed: () => _payOnlineWithRazorpay(i),
                                icon: const Icon(Icons.lock_outline_rounded, size: 14),
                                label: const Text('Pay Online', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4), minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                              ),
                              TextButton(
                                onPressed: () => _recordManualPayment(i),
                                child: const Text('Record'),
                              ),
                            ],
                            if (canUpdInv && (st == 'issued' || st == 'overdue'))
                              IconButton(
                                tooltip: 'Send Dunning Reminder',
                                icon: const Icon(Icons.notifications_active_outlined, size: 18, color: Color(0xFFF59E0B)),
                                onPressed: () => _sendDunningReminder(i),
                              ),
                            if (canUpdInv && st == 'issued')
                              IconButton(
                                tooltip: 'Mark Overdue',
                                icon: const Icon(Icons.schedule_outlined, size: 18, color: Color(0xFFEF4444)),
                                onPressed: () => _setInvoiceStatus(i, 'overdue'),
                              ),
                            if (canUpdInv && st == 'paid')
                              IconButton(
                                tooltip: 'Issue Refund',
                                icon: const Icon(Icons.replay_circle_filled_outlined, size: 18, color: Color(0xFFEF4444)),
                                onPressed: () => _refundInvoice(i),
                              ),
                            if (canUpdInv && st != 'void' && st != 'paid')
                              IconButton(
                                tooltip: 'Void Invoice',
                                icon: const Icon(Icons.block_rounded, size: 18, color: Colors.grey),
                                onPressed: () => _setInvoiceStatus(i, 'void'),
                              ),
                            if (canDelInv)
                              IconButton(
                                tooltip: 'Delete Invoice',
                                icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFEF4444)),
                                onPressed: () => _deleteInvoice(i),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                  mobileCardBuilder: (ctx, i) => PlatformSectionCard(
                    title: '${i['invoice_number']} • ${i['institute_name']}',
                    subtitle: '${formatInr(i['total_amount'] as num?)} • Due: ${'${i['due_date'] ?? ''}'.split('T').first}',
                    trailing: [PlatformStatusBadge('${i['status']}')],
                    child: i['status'] != 'paid'
                        ? Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              PlatformPageHeader.primaryButton(onPressed: () => _payOnlineWithRazorpay(i), icon: Icons.lock_outline_rounded, label: 'Pay Online (Razorpay)'),
                              PlatformPageHeader.secondaryButton(context: context, onPressed: () => _recordManualPayment(i), icon: Icons.payments_outlined, label: 'Record Offline'),
                            ],
                          )
                        : const SizedBox.shrink(),
                  ),
                )
              : CommonGrid<Map<String, dynamic>>(
                  title: 'Payment Transactions & Verified Razorpay Webhook Log',
                  items: filteredPayments,
                  onRefresh: _load,
                  onSortChanged: (colIdx, sortKey, asc) {
                    if (sortKey != null) {
                      setState(() {
                        _paySortBy = sortKey;
                        _paySortDir = asc ? 'ASC' : 'DESC';
                      });
                      _load();
                    }
                  },
                  onRowTap: (p) => context.go('/platform/institutes/${p['institute_id']}'),
                  searchMatcher: (p) => '${p['institute_name']} ${p['gateway']} ${p['gateway_payment_id']} ${p['idempotency_key']}',
                  columns: [
                    CommonGridColumn(label: 'Institute', sortKey: 'institute_name', width: 215, cellBuilder: (p) => Text('${p['institute_name']}', style: TextStyle(fontWeight: FontWeight.w700, color: primary))),
                    CommonGridColumn(label: 'Amount', sortKey: 'amount', width: 120, cellBuilder: (p) => Text(formatInr(p['amount'] as num?), style: const TextStyle(fontWeight: FontWeight.w700))),
                    CommonGridColumn(label: 'Gateway', sortKey: 'gateway', width: 120, cellBuilder: (p) => _tag('${p['gateway']}'.toUpperCase(), const Color(0xFF3B82F6))),
                    CommonGridColumn(label: 'Reference / Payment ID', sortKey: 'gateway_payment_id', width: 210, cellBuilder: (p) => Text('${p['gateway_payment_id'] ?? p['idempotency_key']}', style: GoogleFonts.jetBrainsMono(fontSize: 11.5))),
                    CommonGridColumn(label: 'Webhook', sortKey: 'webhook_verified', width: 110, cellBuilder: (p) => _tag(p['webhook_verified'] == true ? 'VERIFIED' : 'MANUAL', p['webhook_verified'] == true ? const Color(0xFF10B981) : const Color(0xFF64748B))),
                    CommonGridColumn(label: 'Status', sortKey: 'status', width: 115, cellBuilder: (p) => PlatformStatusBadge('${p['status']}')),
                  ],
                  mobileCardBuilder: (ctx, p) => PlatformSectionCard(
                    title: '${p['institute_name']} • ${formatInr(p['amount'] as num?)}',
                    subtitle: '${p['gateway']} • ${p['gateway_payment_id'] ?? p['idempotency_key']}',
                    trailing: [PlatformStatusBadge('${p['status']}')],
                    child: const SizedBox.shrink(),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _tag(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.13),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Text(text, style: GoogleFonts.dmSans(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
      );
}
