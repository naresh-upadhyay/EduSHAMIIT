import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';


import '../platform_providers.dart';

import 'platform_compliance_dialogs.dart';

class PlatformComplianceScreen extends ConsumerStatefulWidget {
  final int initialTab;
  const PlatformComplianceScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<PlatformComplianceScreen> createState() =>
      _PlatformComplianceScreenState();
}

class _PlatformComplianceScreenState
    extends ConsumerState<PlatformComplianceScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  bool _loading = true;
  String? _error;

  Map<String, dynamic> _kpis = {};
  List<Map<String, dynamic>> _agreements = [];
  List<Map<String, dynamic>> _acceptances = [];
  List<Map<String, dynamic>> _instituteMatrix = [];
  List<Map<String, dynamic>> _dpdpRequests = [];
  List<Map<String, dynamic>> _deletionRequests = [];
  List<Map<String, dynamic>> _retention = [];
  List<Map<String, dynamic>> _retentionExecutions = [];
  List<Map<String, dynamic>> _breaches = [];
  List<Map<String, dynamic>> _subprocessors = [];
  List<Map<String, dynamic>> _ropaRecords = [];
  Map<String, dynamic> _grievanceOfficer = {};
  List<Map<String, dynamic>> _institutes = [];

  // Selection & sub-view state
  String? _selectedAgreementId;
  String? _selectedVersionId;
  int _acceptanceView = 0; // 0: Matrix, 1: Signed Ledger
  int _gridResetVer = 0;
  int _dpdpView = 0; // 0: DSARs, 1: Erasure Queue
  int _retentionView = 0; // 0: Breaches (72h), 1: Retention Policies, 2: Execution History
  int _govView = 0; // 0: Sub-processors, 1: RoPA

  static const _tabRoutes = [
    '/platform/compliance/documents',
    '/platform/compliance/agreements',
    '/platform/compliance/data-requests',
    '/platform/compliance/retention',
    '/platform/compliance/governance',
  ];

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(
      length: _tabRoutes.length,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, _tabRoutes.length - 1),
    );
    _load();
  }

  @override
  void didUpdateWidget(PlatformComplianceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      _tabCtrl.animateTo(widget.initialTab.clamp(0, _tabRoutes.length - 1));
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
      final res = await ApiService().get('/platform/compliance', useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        final d = res['data'] as Map;
        final ags = _mapList(d['agreements']);
        String? nextAgId = _selectedAgreementId;
        if (ags.isEmpty) {
          nextAgId = null;
        } else if (nextAgId == null || !ags.any((a) => '${a['id']}' == nextAgId)) {
          nextAgId = '${ags.first['id']}';
        }
        setState(() {
          _kpis = Map<String, dynamic>.from(d['kpis'] as Map? ?? {});
          _agreements = ags;
          _acceptances = _mapList(d['acceptances']);
          _instituteMatrix = _mapList(d['institute_compliance_matrix']);
          _dpdpRequests = _mapList(d['data_access_requests']);
          _deletionRequests = _mapList(d['data_deletion_requests']);
          _retention = _mapList(d['retention_policies']);
          _retentionExecutions = _mapList(d['retention_executions']);
          _breaches = _mapList(d['breach_incidents']);
          _subprocessors = _mapList(d['subprocessors']);
          _ropaRecords = _mapList(d['ropa_records']);
          _grievanceOfficer = Map<String, dynamic>.from(d['grievance_officer'] as Map? ?? {});
          _institutes = _mapList(d['institutes']);
          _selectedAgreementId = nextAgId;
          _selectedVersionId = null;
          _loading = false;
        });
      } else {
        setState(() {
          _loading = false;
          _error = 'Unexpected compliance payload received.';
        });
      }
    } catch (e) {
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _exportCsvPack(String section) async {
    try {
      final buf = StringBuffer();
      buf.writeln('EduSHAMIIT Platform Legal, DPDP Act 2023 & Governance Compliance Export');
      buf.writeln('Score,${_kpis['compliance_score'] ?? 0}%');
      buf.writeln('Institute Acceptance Rate,${_kpis['institute_acceptance_rate'] ?? 0}%');
      buf.writeln('DPDP Open Requests,${_kpis['dpdp_open_count'] ?? 0}');
      buf.writeln('72h Urgent Breaches,${_kpis['breaches_72h_urgent_count'] ?? 0}');
      buf.writeln('');
      buf.writeln('INSTITUTE COMPLIANCE MATRIX');
      buf.writeln('Institute,Code,Owner Email,Status,Accepted,Required,Pending');
      for (final m in _instituteMatrix) {
        buf.writeln('"${m['institute_name']}","${m['institute_code']}","${m['owner_email']}","${m['compliance_status']}",${m['accepted_mandatory_count']},${m['total_mandatory_count']},${m['pending_count']}');
      }
      buf.writeln('');
      buf.writeln('DPDP DATA RIGHTS (DSAR)');
      buf.writeln('Code,Institute,Subject Email,Subject Type,Right,Guardian Verification,Status,Days Left');
      for (final r in _dpdpRequests) {
        buf.writeln('"${r['request_code']}","${r['institute_name']}","${r['subject_email']}","${r['subject_type']}","${r['request_type']}","${r['guardian_verification_status']}","${r['status']}",${r['days_remaining']}');
      }
      downloadFile(buf.toString(), 'edushamiit_dpdp_compliance_$section.csv');
      if (mounted) showPlatformToast(context, 'Compliance audit CSV downloaded.');
    } catch (e) {
      if (mounted) showPlatformToast(context, 'Export failed: $e', isError: true);
    }
  }

  Future<void> _sendReminder(String instituteId, String instituteName, {String? agreementId}) async {
    try {
      final res = await ApiService().post('/platform/compliance/acceptances/remind', {
        'institute_id': instituteId,
        if (agreementId != null) 'agreement_id': agreementId,
      });
      final cnt = res['data']?['missing_count'] ?? 0;
      if (mounted) {
        showPlatformToast(
          context,
          cnt == 0
              ? '$instituteName is already compliant with current agreements.'
              : 'DPDP compliance reminder dispatched to $instituteName ($cnt pending doc(s)).',
        );
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _executeRetention(Map<String, dynamic> policy, {required bool dryRun}) async {
    if (!dryRun) {
      final confirm = await showPlatformConfirmDialog(
        context,
        title: 'Execute Retention Sweep (${policy['policy_code']})',
        message: 'Enforce ${policy['post_expiry_action']} policy on eligible records older than ${policy['retention_days']} days under legal basis "${policy['legal_basis']}"?',
        confirmLabel: 'Execute Sweep',
      );
      if (!confirm) return;
    }
    try {
      final res = await ApiService().post(
        '/platform/compliance/retention-policies/${policy['id']}/execute',
        {'dry_run': dryRun},
      );
      if (mounted) {
        showPlatformToast(context, '${res['data']?['summary'] ?? 'Execution recorded.'}');
      }
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _notifySubprocessorChange(Map<String, dynamic> sp) async {
    final confirm = await showPlatformConfirmDialog(
      context,
      title: 'Dispatch ${sp['notice_period_days']}-Day Sub-processor Notice',
      message: 'Notify all active institutes of upcoming sub-processor change / review for ${sp['vendor_name']} (${sp['data_region']}) per DPDP DPA Section 8?',
      confirmLabel: 'Send Notice',
      confirmColor: Theme.of(context).colorScheme.primary,
    );
    if (!confirm) return;
    try {
      await ApiService().post('/platform/compliance/subprocessors/${sp['id']}/notify-change', {});
      if (mounted) showPlatformToast(context, 'Sub-processor notice sent to active institutes.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _deleteResource(String title, String message, String endpoint) async {
    final ok = await showPlatformConfirmDialog(context, title: title, message: message, confirmLabel: 'Delete');
    if (!ok) return;
    try {
      await ApiService().delete(endpoint);
      if (mounted) {
        setState(() => _gridResetVer++);
        showPlatformToast(context, '$title completed.');
      }
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _bulkComplianceAction(
    String entity,
    String action,
    List<Map<String, dynamic>> selected, {
    String idField = 'id',
  }) async {
    if (selected.isEmpty) return;
    if (action == 'delete') {
      final ok = await showPlatformConfirmDialog(
        context,
        title: 'Delete ${selected.length} Record(s)?',
        message: 'Permanently delete the selected compliance records?',
        confirmLabel: 'Delete Selected',
        confirmColor: const Color(0xFFEF4444),
      );
      if (!ok) return;
    }
    try {
      await ApiService().post('/platform/compliance/bulk-action', {
        'entity': entity,
        'action': action,
        'ids': selected.map((e) => e[idField] ?? e['id']).toList(),
      });
      if (mounted) {
        setState(() => _gridResetVer++);
        showPlatformToast(context, 'Updated ${selected.length} item(s).');
      }
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  static const _tabPermKeys = [
    'platform.compliance.screen.main.tab.documents.view',
    'platform.compliance.screen.main.tab.agreements.view',
    'platform.compliance.screen.main.tab.data_requests.view',
    'platform.compliance.screen.main.tab.retention.view',
    'platform.compliance.screen.main.tab.governance.view',
  ];

  @override
  Widget build(BuildContext context) {
    final lookups = ref.watch(platformLookupsProvider);
    final pAuth = ref.watch(platformAuthProvider);
    final canCreate = pAuth.canCreate('platform.compliance.screen.main');
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final urgentBreaches = (_kpis['breaches_72h_urgent_count'] as num?)?.toInt() ?? 0;

    final visibleIndices = [
      for (int i = 0; i < _tabPermKeys.length; i++)
        if (pAuth.canViewTab(_tabPermKeys[i])) i,
    ];
    if (visibleIndices.isEmpty) {
      return const PlatformEmptyState(
        title: 'Access Restricted',
        subtitle: 'No Legal & Compliance tabs are enabled for your role.',
        icon: Icons.lock_outline_rounded,
      );
    }
    final activeOrigIdx = visibleIndices.contains(_tabCtrl.index)
        ? _tabCtrl.index
        : visibleIndices.first;
    final initialVisiblePos = visibleIndices.indexOf(activeOrigIdx);

    return DefaultTabController(
      key: ValueKey('compliance_${visibleIndices.join("_")}_$initialVisiblePos'),
      length: visibleIndices.length,
      initialIndex: initialVisiblePos >= 0 ? initialVisiblePos : 0,
      child: Builder(builder: (tabCtx) {
        final tabController = DefaultTabController.of(tabCtx);
        const allTabItems = [
          PlatformTabItem('Legal Documents & Versions'),
          PlatformTabItem('Institute Acceptances'),
          PlatformTabItem('DPDP & Data Rights'),
          PlatformTabItem('Retention & 72h Breaches'),
          PlatformTabItem('Sub-processors, RoPA & DPO'),
        ];
        final allTabViews = [
          _buildDocumentsTab(lookups, isDark, primary),
          _buildAcceptancesTab(lookups, isDark, primary),
          _buildDpdpTab(lookups, isDark, primary),
          _buildRetentionAndBreachTab(lookups, isDark, primary),
          _buildGovernanceTab(lookups, isDark, primary),
        ];

        return PlatformTabbedScaffold(
          loading: _loading && _kpis.isEmpty,
          error: _kpis.isEmpty ? _error : null,
          onRetry: _load,
          headerWidgets: [
                PlatformPageHeader(
                  eyebrow: 'INDIA DPDP ACT 2023 & SAAS GOVERNANCE',
                  title: 'Legal, Agreements & DPDP Compliance',
                  subtitle:
                      'Clickwrap legal versioning, institute compliance coverage, DPDP data rights & verifiable guardian consent, 72-hr DPBI breach SLA, retention, RoPA & sub-processors.',
                  icon: Icons.gavel_rounded,
                  onRefresh: _load,
                  isLoading: _loading,
                  actions: [
                    PlatformPageHeader.secondaryButton(
                      context: context,
                      onPressed: () => _exportCsvPack('overview'),
                      icon: Icons.download_rounded,
                      label: 'Export Trust CSV',
                    ),
                    if (canCreate)
                      PlatformPageHeader.secondaryButton(
                        context: context,
                        onPressed: () async {
                          if (await showBreachIncidentDialog(context,
                              lookups: lookups, institutes: _institutes)) {
                            await _load();
                          }
                        },
                        icon: Icons.warning_amber_rounded,
                        label: 'Log Incident',
                      ),
                    if (canCreate)
                      PlatformPageHeader.primaryButton(
                        onPressed: () async {
                          if (await showDpdpRequestDialog(context,
                              lookups: lookups, institutes: _institutes)) {
                            await _load();
                          }
                        },
                        icon: Icons.privacy_tip_rounded,
                        label: 'New DSAR',
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                _buildKpiStrip(context, primary, isDark),
                if (urgentBreaches > 0) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDC2626).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color:
                              const Color(0xFFDC2626).withValues(alpha: 0.45)),
                    ),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Icon(Icons.timer_outlined,
                            color: Color(0xFFDC2626), size: 20),
                        Text(
                          'ACTION REQUIRED (DPDP Sec. 8(6)): $urgentBreaches open incident(s) require Data Protection Board of India (DPBI) & Data Principal notification within the mandatory 72-hour SLA window.',
                          style: GoogleFonts.dmSans(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFFB91C1C)),
                        ),
                        TextButton(
                          onPressed: () =>
                              context.go('/platform/compliance/retention'),
                          child: const Text('Inspect 72h Desk →'),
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
          if (pos >= 0 && pos < visibleIndices.length) {
            final orig = visibleIndices[pos];
            if (_tabCtrl.index != orig) _tabCtrl.animateTo(orig);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) context.go(_tabRoutes[orig]);
            });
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

  Widget _buildKpiStrip(BuildContext context, Color primary, bool isDark) {
    final score = (_kpis['compliance_score'] as num?)?.toInt() ?? 0;
    final acceptanceRate = (_kpis['institute_acceptance_rate'] as num?)?.toDouble() ?? 0.0;
    final acceptedPairs = (_kpis['accepted_pairs'] as num?)?.toInt() ?? 0;
    final requiredPairs = (_kpis['total_required_pairs'] as num?)?.toInt() ?? 0;
    final dpdpOpen = (_kpis['dpdp_open_count'] as num?)?.toInt() ?? 0;
    final dpdpOverdue = (_kpis['dpdp_overdue_count'] as num?)?.toInt() ?? 0;
    final minorsPending = (_kpis['dpdp_minors_pending_consent'] as num?)?.toInt() ?? 0;
    final openBreaches = (_kpis['open_breaches_count'] as num?)?.toInt() ?? 0;
    final urgent72h = (_kpis['breaches_72h_urgent_count'] as num?)?.toInt() ?? 0;
    final subCount = (_kpis['active_subprocessors_count'] as num?)?.toInt() ?? 0;
    final ropaCount = (_kpis['active_ropa_count'] as num?)?.toInt() ?? 0;
    final retCount = (_kpis['active_retention_count'] as num?)?.toInt() ?? 0;

    final scoreColor = score >= 85
        ? const Color(0xFF10B981)
        : score >= 65
            ? const Color(0xFFF59E0B)
            : const Color(0xFFEF4444);

    return LayoutBuilder(
      builder: (ctx, c) {
        final cols = c.maxWidth >= 1150
            ? 5
            : c.maxWidth >= 720
                ? 3
                : 1;
        final width = cols == 1 ? c.maxWidth : (c.maxWidth - (cols - 1) * 12) / cols;
        return Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            SizedBox(
              width: width,
              child: PlatformKpiCard(
                label: 'DPDP Readiness Score',
                value: '$score / 100',
                sublabel: '${_kpis['active_agreements_count'] ?? 0} active agreements',
                icon: Icons.verified_user_rounded,
                color: scoreColor,
              ),
            ),
            SizedBox(
              width: width,
              child: PlatformKpiCard(
                label: 'Institute Acceptance Rate',
                value: '${acceptanceRate.toStringAsFixed(1)}%',
                sublabel: '$acceptedPairs / $requiredPairs mandatory sign-offs',
                icon: Icons.fact_check_rounded,
                color: primary,
              ),
            ),
            SizedBox(
              width: width,
              child: PlatformKpiCard(
                label: 'DPDP Data Rights (30d)',
                value: '$dpdpOpen Open',
                sublabel: '$dpdpOverdue overdue • $minorsPending minor consent',
                icon: Icons.privacy_tip_rounded,
                color: dpdpOverdue > 0 ? const Color(0xFFEF4444) : const Color(0xFF3B82F6),
              ),
            ),
            SizedBox(
              width: width,
              child: PlatformKpiCard(
                label: '72-Hr Breach SLA',
                value: '$openBreaches Active',
                sublabel: urgent72h > 0 ? '$urgent72h DPBI SLA urgent' : '0 DPBI SLA overdue',
                icon: Icons.shield_outlined,
                color: urgent72h > 0 ? const Color(0xFFEF4444) : const Color(0xFF10B981),
              ),
            ),
            SizedBox(
              width: width,
              child: PlatformKpiCard(
                label: 'Trust & RoPA Registry',
                value: '$subCount Vendors',
                sublabel: '$ropaCount RoPA • $retCount retention rules',
                icon: Icons.account_tree_rounded,
                color: const Color(0xFF8B5CF6),
              ),
            ),
          ],
        );
      },
    );
  }

  // --------------------------------------------------------------------------
  // TAB 0: Legal Documents & Version Control (Split Master-Detail)
  // --------------------------------------------------------------------------
  Widget _buildDocumentsTab(PlatformLookupsState lookups, bool isDark, Color primary) {
    Map<String, dynamic>? selected;
    for (final a in _agreements) {
      if ('${a['id']}' == _selectedAgreementId) {
        selected = a;
        break;
      }
    }
    selected ??= _agreements.isNotEmpty ? _agreements.first : null;

    final grid = CommonGrid<Map<String, dynamic>>(
      title: 'Platform Legal Documents & Agreements',
      items: _agreements,
      itemKey: (a) => '${a['id'] ?? a['code']}',
      enableSelection: ref.watch(platformAuthProvider).canDelete('platform.compliance.screen.main'),
      selectionResetVersion: _gridResetVer,
      onRefresh: _load,
      bulkActions: (bCtx, selected) => [
        if (ref.watch(platformAuthProvider).canDelete('platform.compliance.screen.main'))
          PlatformPageHeader.primaryButton(
            onPressed: () => _bulkComplianceAction('agreements', 'delete', selected),
            icon: Icons.delete_outline,
            label: 'Delete (${selected.length})',
            color: const Color(0xFFEF4444),
          ),
      ],
      searchMatcher: (a) => '${a['code']} ${a['title']} ${a['agreement_type']} ${a['summary']}',
      extraCommandActions: [
        if (ref.watch(platformAuthProvider).canCreate('platform.compliance.screen.main'))
          PlatformPageHeader.primaryButton(
            onPressed: () async {
              if (await showAgreementUpsertDialog(context, lookups: lookups)) {
                await _load();
              }
            },
            icon: Icons.add_rounded,
            label: 'New Agreement',
          ),
      ],
      filters: [
        CommonGridFilter<Map<String, dynamic>>(
          label: 'Mandatory',
          options: const ['Mandatory Only', 'Optional Only'],
          filterFn: (a, opt) => opt == 'Mandatory Only' ? a['is_mandatory'] == true : a['is_mandatory'] != true,
        ),
        CommonGridFilter<Map<String, dynamic>>(
          label: 'Status',
          options: const ['active', 'draft', 'archived'],
          filterFn: (a, opt) => '${a['status']}'.toLowerCase() == opt,
        ),
      ],
      columns: [
        CommonGridColumn(
          label: 'Agreement Title',
          width: 240,
          compare: (a, b) => '${a['title']}'.compareTo('${b['title']}'),
          cellBuilder: (a) {
            final isSel = '${a['id']}' == '${selected?['id']}';
            return InkWell(
              onTap: () => setState(() {
                _selectedAgreementId = '${a['id']}';
                _selectedVersionId = null;
              }),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${a['title']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(
                      fontWeight: FontWeight.w700,
                      color: isSel ? primary : null,
                    ),
                  ),
                  Text(
                    '${a['code']} • ${a['agreement_type']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(fontSize: 11, color: Colors.grey),
                  ),
                ],
              ),
            );
          },
        ),
        CommonGridColumn(
          label: 'Version',
          width: 100,
          cellBuilder: (a) {
            final cur = a['current_version'] as Map<String, dynamic>?;
            return _pill('v${cur?['version_number'] ?? '1.0.0'}', primary);
          },
        ),
        CommonGridColumn(
          label: 'Coverage',
          width: 115,
          cellBuilder: (a) => Text(
            '${a['acceptances_count'] ?? 0} signed / ${a['pending_institutes_count'] ?? 0} pending',
            style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
        CommonGridColumn(
          label: 'Status',
          width: 105,
          cellBuilder: (a) => PlatformStatusBadge('${a['status'] ?? 'active'}'),
        ),
        CommonGridColumn(
          label: 'Actions',
          width: 195,
          cellBuilder: (a) => Wrap(
            spacing: 2,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                tooltip: 'Inspect Version Text',
                constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                padding: EdgeInsets.zero,
                icon: Icon(Icons.visibility_outlined, size: 17, color: primary),
                onPressed: () => setState(() {
                  _selectedAgreementId = '${a['id']}';
                  _selectedVersionId = null;
                }),
              ),
              if (ref.watch(platformAuthProvider).canUpdate('platform.compliance.screen.main')) ...[
                IconButton(
                  tooltip: 'Publish New Version',
                  constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.publish_rounded, size: 17),
                  onPressed: () async {
                    if (await showPublishVersionDialog(context, a)) {
                      await _load();
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Edit Metadata',
                  constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.edit_outlined, size: 17),
                  onPressed: () async {
                    if (await showAgreementUpsertDialog(context, lookups: lookups, existing: a)) {
                      await _load();
                    }
                  },
                ),
              ],
              if (ref.watch(platformAuthProvider).canDelete('platform.compliance.screen.main'))
                IconButton(
                  tooltip: 'Delete Agreement',
                  constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.delete_outline, size: 17, color: Color(0xFFEF4444)),
                  onPressed: () => _deleteResource(
                    'Delete Legal Agreement',
                    'Permanently delete ${a['title']} and its version history?',
                    '/platform/compliance/agreements/${a['id']}',
                  ),
                ),
            ],
          ),
        ),
      ],
      mobileCardBuilder: (ctx, a) => PlatformSectionCard(
        title: '${a['title']}',
        subtitle: '${a['code']} • ${a['summary'] ?? ''}',
        trailing: [PlatformStatusBadge('${a['status'] ?? 'active'}')],
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            PlatformPageHeader.secondaryButton(
              context: ctx,
              onPressed: () => setState(() {
                _selectedAgreementId = '${a['id']}';
                _selectedVersionId = null;
              }),
              icon: Icons.visibility_outlined,
              label: 'View Text',
            ),
            if (ref.watch(platformAuthProvider).isRootPlatformOwner)
              PlatformPageHeader.primaryButton(
                onPressed: () async {
                  if (await showPublishVersionDialog(context, a)) await _load();
                },
                icon: Icons.publish_rounded,
                label: 'Publish Version',
              ),
          ],
        ),
      ),
    );

    final inspector = _buildAgreementInspector(selected, isDark, primary);

    return LayoutBuilder(
      builder: (ctx, constraints) {
        if (constraints.maxWidth < 1050) {
          return SingleChildScrollView(
            child: Column(
              children: [
                SizedBox(height: 440, child: grid),
                const SizedBox(height: 12),
                inspector,
              ],
            ),
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 6, child: grid),
            const SizedBox(width: 14),
            Expanded(
              flex: 5,
              child: SingleChildScrollView(child: inspector),
            ),
          ],
        );
      },
    );
  }

  Widget _buildAgreementInspector(Map<String, dynamic>? ag, bool isDark, Color primary) {
    if (ag == null) {
      return const PlatformEmptyState(
        title: 'No Agreement Selected',
        subtitle: 'Create a legal agreement or pick one from the left table to inspect its version history and full DPDP clauses.',
      );
    }
    final versions = _mapList(ag['versions']);
    Map<String, dynamic>? activeVer;
    if (_selectedVersionId != null) {
      for (final v in versions) {
        if ('${v['id']}' == _selectedVersionId) {
          activeVer = v;
          break;
        }
      }
    }
    activeVer ??= versions.isNotEmpty ? versions.first : null;

    return PlatformSectionCard(
      title: '${ag['title']}',
      subtitle: '${ag['code']} • ${ag['is_mandatory'] == true ? 'Mandatory Institute Acceptance' : 'Informational / Optional'}',
      trailing: [
        PlatformPageHeader.primaryButton(
          onPressed: () async {
            if (await showPublishVersionDialog(context, ag)) await _load();
          },
          icon: Icons.publish_rounded,
          label: 'Publish Version',
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (versions.isNotEmpty) ...[
            Text('Published Version History (${versions.length})', style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: versions.map((v) {
                final isSelected = '${v['id']}' == '${activeVer?['id']}';
                return ChoiceChip(
                  selected: isSelected,
                  label: Text('v${v['version_number']}${v['is_current'] == true ? ' (Current)' : ''}'),
                  onSelected: (_) => setState(() => _selectedVersionId = '${v['id']}'),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
          ],
          if (activeVer != null) ...[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _pill('${activeVer['jurisdiction'] ?? 'India (DPDP Act 2023)'}', const Color(0xFF3B82F6)),
                _pill('Effective: ${'${activeVer['effective_from'] ?? ''}'.split('T').first}', const Color(0xFF64748B)),
              ],
            ),
            if ('${activeVer['change_summary'] ?? ''}'.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Change Note: ${activeVer['change_summary']}',
                style: GoogleFonts.dmSans(fontSize: 12, fontStyle: FontStyle.italic, color: primary),
              ),
            ],
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 220, maxHeight: 360),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF111827) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  '${activeVer['content_markdown'] ?? ''}',
                  style: GoogleFonts.dmSans(fontSize: 13, height: 1.55),
                ),
              ),
            ),
          ] else
            const PlatformEmptyState(
              title: 'No Published Version Yet',
              subtitle: 'Publish an initial version so subscribing institutes can accept it.',
            ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // TAB 1: Institute Acceptances & Readiness Matrix
  // --------------------------------------------------------------------------
  Widget _buildAcceptancesTab(PlatformLookupsState lookups, bool isDark, Color primary) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              selected: _acceptanceView == 0,
              label: Text('Institute Readiness Matrix (${_instituteMatrix.length})'),
              onSelected: (_) => setState(() => _acceptanceView = 0),
            ),
            ChoiceChip(
              selected: _acceptanceView == 1,
              label: Text('Signed Execution Ledger (${_acceptances.length})'),
              onSelected: (_) => setState(() => _acceptanceView = 1),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _acceptanceView == 0
              ? CommonGrid<Map<String, dynamic>>(
                  title: 'Institute Mandatory Agreement Readiness',
                  items: _instituteMatrix,
                  enableSelection: true,
                  onRefresh: _load,
                  searchMatcher: (m) => '${m['institute_name']} ${m['institute_code']} ${m['owner_email']} ${m['compliance_status']}',
                  extraCommandActions: [
                    PlatformPageHeader.primaryButton(
                      onPressed: () async {
                        if (await showRecordAcceptanceDialog(context, institutes: _institutes, agreements: _agreements)) {
                          await _load();
                        }
                      },
                      icon: Icons.verified_rounded,
                      label: 'Record Sign-Off',
                    ),
                  ],
                  bulkActions: (ctx, selected) => [
                    PlatformPageHeader.primaryButton(
                      onPressed: () async {
                        int count = 0;
                        for (final m in selected) {
                          if ('${m['compliance_status']}' != 'compliant') {
                            await ApiService().post('/platform/compliance/acceptances/remind', {'institute_id': m['institute_id']});
                            count++;
                          }
                        }
                        if (mounted) showPlatformToast(context, 'Sent reminders to $count non-compliant institute(s).');
                      },
                      icon: Icons.notifications_active_rounded,
                      label: 'Send Bulk Reminders',
                    ),
                  ],
                  filters: [
                    CommonGridFilter<Map<String, dynamic>>(
                      label: 'Status',
                      options: const ['compliant', 'outdated', 'pending'],
                      filterFn: (m, opt) => '${m['compliance_status']}'.toLowerCase() == opt,
                    ),
                  ],
                  columns: [
                    CommonGridColumn(
                      label: 'Institute',
                      width: 220,
                      compare: (a, b) => '${a['institute_name']}'.compareTo('${b['institute_name']}'),
                      cellBuilder: (m) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('${m['institute_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.dmSans(fontWeight: FontWeight.w700)),
                          Text('${m['institute_code']} • ${m['owner_email']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.dmSans(fontSize: 11, color: Colors.grey)),
                        ],
                      ),
                    ),
                    CommonGridColumn(
                      label: 'Compliance Status',
                      width: 135,
                      cellBuilder: (m) {
                        final s = '${m['compliance_status']}'.toLowerCase();
                        return PlatformStatusBadge(s == 'compliant' ? 'verified' : s);
                      },
                    ),
                    CommonGridColumn(
                      label: 'Mandatory Signed',
                      width: 145,
                      cellBuilder: (m) {
                        final acc = (m['accepted_mandatory_count'] as num?)?.toInt() ?? 0;
                        final tot = (m['total_mandatory_count'] as num?)?.toInt() ?? 1;
                        final ratio = tot > 0 ? (acc / tot).clamp(0.0, 1.0) : 1.0;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('$acc / $tot signed', style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: ratio,
                                minHeight: 5,
                                color: ratio >= 1 ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    CommonGridColumn(
                      label: 'Missing / Outdated Docs',
                      width: 240,
                      cellBuilder: (m) {
                        final missing = _mapList(m['missing_agreements']);
                        if (missing.isEmpty) {
                          return Text('All mandatory versions signed', style: GoogleFonts.dmSans(fontSize: 12, color: const Color(0xFF10B981), fontWeight: FontWeight.w600));
                        }
                        return Text(
                          missing.map((x) => '${x['code']} v${x['version_number']}').join(', '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(fontSize: 11.5, color: const Color(0xFFF59E0B), fontWeight: FontWeight.w600),
                        );
                      },
                    ),
                    CommonGridColumn(
                      label: 'Actions',
                      width: 235,
                      cellBuilder: (m) => Wrap(
                        spacing: 2,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          TextButton.icon(
                            onPressed: () => _sendReminder('${m['institute_id']}', '${m['institute_name']}'),
                            icon: const Icon(Icons.send_rounded, size: 15),
                            label: const Text('Remind'),
                          ),
                          TextButton.icon(
                            onPressed: () async {
                              if (await showRecordAcceptanceDialog(context, institutes: _institutes, agreements: _agreements, preselectedInstituteId: '${m['institute_id']}')) {
                                await _load();
                              }
                            },
                            icon: const Icon(Icons.check_rounded, size: 15),
                            label: const Text('Sign'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  mobileCardBuilder: (ctx, m) => PlatformSectionCard(
                    title: '${m['institute_name']}',
                    subtitle: '${m['owner_email']} • Signed ${m['accepted_mandatory_count']}/${m['total_mandatory_count']}',
                    trailing: [PlatformStatusBadge('${m['compliance_status']}' == 'compliant' ? 'verified' : '${m['compliance_status']}')],
                    child: Wrap(
                      spacing: 8,
                      children: [
                        PlatformPageHeader.secondaryButton(
                          context: ctx,
                          onPressed: () => _sendReminder('${m['institute_id']}', '${m['institute_name']}'),
                          icon: Icons.send_rounded,
                          label: 'Send Reminder',
                        ),
                      ],
                    ),
                  ),
                )
              : CommonGrid<Map<String, dynamic>>(
                  title: 'Cryptographic & Audit Execution Ledger',
                  items: _acceptances,
                  onRefresh: _load,
                  searchMatcher: (ac) => '${ac['institute_name']} ${ac['agreement_title']} ${ac['accepted_by_name']} ${ac['accepted_by_email']}',
                  extraCommandActions: [
                    PlatformPageHeader.primaryButton(
                      onPressed: () async {
                        if (await showRecordAcceptanceDialog(context, institutes: _institutes, agreements: _agreements)) {
                          await _load();
                        }
                      },
                      icon: Icons.verified_rounded,
                      label: 'Record Sign-Off',
                    ),
                  ],
                  columns: [
                    CommonGridColumn(label: 'Institute', width: 200, cellBuilder: (ac) => Text('${ac['institute_name']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                    CommonGridColumn(label: 'Agreement', width: 210, cellBuilder: (ac) => Text('${ac['agreement_title']}')),
                    CommonGridColumn(label: 'Version', width: 110, cellBuilder: (ac) => _pill('v${ac['version_number']}', ac['is_current_version'] == true ? const Color(0xFF10B981) : const Color(0xFFF59E0B))),
                    CommonGridColumn(
                      label: 'Authorized Signer',
                      width: 210,
                      cellBuilder: (ac) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('${ac['accepted_by_name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text('${ac['accepted_by_email']} (${ac['accepted_by_role']})', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                        ],
                      ),
                    ),
                    CommonGridColumn(label: 'IP Address', width: 130, cellBuilder: (ac) => Text('${ac['ip_address'] ?? '-'}')),
                    CommonGridColumn(label: 'Signed At', width: 130, cellBuilder: (ac) => Text('${ac['accepted_at'] ?? ''}'.split('T').first)),
                  ],
                  mobileCardBuilder: (ctx, ac) => PlatformSectionCard(
                    title: '${ac['institute_name']} • ${ac['agreement_title']}',
                    subtitle: 'v${ac['version_number']} signed by ${ac['accepted_by_name']} (${ac['accepted_at'] ?? ''})'.split('T').first,
                    child: Text('Email: ${ac['accepted_by_email']} • IP: ${ac['ip_address']}'),
                  ),
                ),
        ),
      ],
    );
  }

  // --------------------------------------------------------------------------
  // TAB 2: DPDP & Data Rights (DSAR 30d SLA + Guardian Consent + Deletion Queue)
  // --------------------------------------------------------------------------
  Widget _buildDpdpTab(PlatformLookupsState lookups, bool isDark, Color primary) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              selected: _dpdpView == 0,
              label: Text('Data Principal Requests / DSAR (${_dpdpRequests.length})'),
              onSelected: (_) => setState(() => _dpdpView = 0),
            ),
            ChoiceChip(
              selected: _dpdpView == 1,
              label: Text('Account & Tenant Erasure Queue (${_deletionRequests.length})'),
              onSelected: (_) => setState(() => _dpdpView = 1),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _dpdpView == 0
              ? CommonGrid<Map<String, dynamic>>(
                  title: 'DPDP Data Principal Rights & Verifiable Parental Consent (30-Day SLA)',
                  items: _dpdpRequests,
                  itemKey: (r) => '${r['id'] ?? r['request_code']}',
                  enableSelection: true,
                  selectionResetVersion: _gridResetVer,
                  onRefresh: _load,
                  bulkActions: (bCtx, selected) => [
                    PlatformPageHeader.primaryButton(
                      onPressed: () => _bulkComplianceAction('dpdp_requests', 'delete', selected),
                      icon: Icons.delete_outline,
                      label: 'Delete (${selected.length})',
                      color: const Color(0xFFEF4444),
                    ),
                  ],
                  searchMatcher: (r) => '${r['request_code']} ${r['subject_email']} ${r['institute_name']} ${r['request_type']} ${r['status']}',
                  extraCommandActions: [
                    PlatformPageHeader.primaryButton(
                      onPressed: () async {
                        if (await showDpdpRequestDialog(context, lookups: lookups, institutes: _institutes)) {
                          await _load();
                        }
                      },
                      icon: Icons.add_rounded,
                      label: 'New DSAR Request',
                    ),
                  ],
                  filters: [
                    CommonGridFilter<Map<String, dynamic>>(
                      label: 'Right',
                      options: const ['access', 'correction', 'portability', 'consent_withdrawal', 'erasure'],
                      filterFn: (r, opt) => '${r['request_type']}'.toLowerCase() == opt,
                    ),
                    CommonGridFilter<Map<String, dynamic>>(
                      label: 'Status',
                      options: const ['submitted', 'verifying', 'in_progress', 'completed', 'rejected'],
                      filterFn: (r, opt) => '${r['status']}'.toLowerCase() == opt,
                    ),
                  ],
                  columns: [
                    CommonGridColumn(label: 'Code', width: 115, cellBuilder: (r) => Text('${r['request_code']}', style: GoogleFonts.jetBrainsMono(fontWeight: FontWeight.w700, fontSize: 12))),
                    CommonGridColumn(
                      label: 'Data Principal',
                      width: 225,
                      cellBuilder: (r) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('${r['subject_email']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text('${r['institute_name']} • ${'${r['subject_type']}'.toUpperCase()}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                        ],
                      ),
                    ),
                    CommonGridColumn(label: 'Right Type', width: 135, cellBuilder: (r) => _pill('${r['request_type']}'.toUpperCase(), const Color(0xFF3B82F6))),
                    CommonGridColumn(
                      label: 'Guardian Consent (Sec. 9)',
                      width: 170,
                      cellBuilder: (r) {
                        final g = '${r['guardian_verification_status'] ?? 'not_required'}';
                        final col = g == 'verified'
                            ? const Color(0xFF10B981)
                            : g == 'pending'
                                ? const Color(0xFFF59E0B)
                                : g == 'rejected'
                                    ? const Color(0xFFEF4444)
                                    : const Color(0xFF64748B);
                        return _pill(g.replaceAll('_', ' ').toUpperCase(), col);
                      },
                    ),
                    CommonGridColumn(
                      label: '30-Day SLA',
                      width: 115,
                      cellBuilder: (r) {
                        final st = '${r['status']}'.toLowerCase();
                        if (st == 'completed' || st == 'rejected') return _pill('CLOSED', const Color(0xFF10B981));
                        final days = (r['days_remaining'] as num?)?.toInt() ?? 0;
                        final overdue = r['is_overdue'] == true || days < 0;
                        return _pill(
                          overdue ? 'OVERDUE (${days.abs()}d)' : '${days}d left',
                          overdue ? const Color(0xFFEF4444) : (days <= 7 ? const Color(0xFFF59E0B) : const Color(0xFF10B981)),
                        );
                      },
                    ),
                    CommonGridColumn(label: 'Status', width: 120, cellBuilder: (r) => PlatformStatusBadge('${r['status']}')),
                    CommonGridColumn(
                      label: 'Actions',
                      width: 150,
                      cellBuilder: (r) => Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (ref.watch(platformAuthProvider).canUpdate('platform.compliance.screen.main'))
                            TextButton(
                              onPressed: () async {
                                if (await showDpdpRequestDialog(context, lookups: lookups, institutes: _institutes, existing: r)) {
                                  await _load();
                                }
                              },
                              child: const Text('Process'),
                            ),
                          if (ref.watch(platformAuthProvider).canDelete('platform.compliance.screen.main'))
                            IconButton(
                              tooltip: 'Delete DSAR',
                              icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFEF4444)),
                              onPressed: () => _deleteResource(
                                'Delete DPDP Request',
                                'Remove request ${r['request_code']} from DPDP ledger?',
                                '/platform/compliance/dpdp-requests/${r['id']}',
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  mobileCardBuilder: (ctx, r) => PlatformSectionCard(
                    title: '${r['request_code']} • ${r['subject_email']}',
                    subtitle: '${r['institute_name']} • Guardian: ${r['guardian_verification_status']}',
                    trailing: [PlatformStatusBadge('${r['status']}')],
                    child: PlatformPageHeader.primaryButton(
                      onPressed: () async {
                        if (await showDpdpRequestDialog(context, lookups: lookups, institutes: _institutes, existing: r)) {
                          await _load();
                        }
                      },
                      icon: Icons.edit_rounded,
                      label: 'Verify & Update',
                    ),
                  ),
                )
              : CommonGrid<Map<String, dynamic>>(
                  title: 'Data Deletion & Right-to-Erasure Queue',
                  items: _deletionRequests,
                  onRefresh: _load,
                  searchMatcher: (d) => '${d['request_code']} ${d['institute_name']} ${d['target_email']} ${d['requester_email']}',
                  extraCommandActions: [
                    ShamiitRouteLink(
                      route: '/platform/data-management/deletions',
                      onTapOverride: () => context.go('/platform/data-management/deletions'),
                      child: PlatformPageHeader.secondaryButton(
                        context: context,
                        onPressed: () => context.go('/platform/data-management/deletions'),
                        icon: Icons.open_in_new_rounded,
                        label: 'Open Erasure Runner',
                      ),
                    ),
                  ],
                  columns: [
                    CommonGridColumn(label: 'Code', width: 120, cellBuilder: (d) => Text('${d['request_code']}', style: GoogleFonts.jetBrainsMono(fontWeight: FontWeight.w700, fontSize: 12))),
                    CommonGridColumn(label: 'Institute', width: 200, cellBuilder: (d) => Text('${d['institute_name']}')),
                    CommonGridColumn(label: 'Scope', width: 120, cellBuilder: (d) => _pill('${d['target_scope']}'.toUpperCase(), const Color(0xFF8B5CF6))),
                    CommonGridColumn(label: 'Target', width: 200, cellBuilder: (d) => Text('${d['target_email'] ?? d['requester_email']}')),
                    CommonGridColumn(
                      label: 'Legal Hold',
                      width: 140,
                      cellBuilder: (d) => d['legal_retention_exception'] == true
                          ? _pill('LEGAL HOLD', const Color(0xFFF59E0B))
                          : Text('Clear', style: GoogleFonts.dmSans(fontSize: 12, color: const Color(0xFF10B981))),
                    ),
                    CommonGridColumn(label: 'Status', width: 140, cellBuilder: (d) => PlatformStatusBadge('${d['status']}')),
                  ],
                  mobileCardBuilder: (ctx, d) => PlatformSectionCard(
                    title: '${d['request_code']} • ${d['institute_name']}',
                    subtitle: 'Target: ${d['target_email'] ?? d['requester_email']}',
                    trailing: [PlatformStatusBadge('${d['status']}')],
                    child: Text('${d['reason'] ?? ''}'),
                  ),
                ),
        ),
      ],
    );
  }

  // --------------------------------------------------------------------------
  // TAB 3: Retention Policies & 72-Hr Breach Response
  // --------------------------------------------------------------------------
  Widget _buildRetentionAndBreachTab(PlatformLookupsState lookups, bool isDark, Color primary) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              selected: _retentionView == 0,
              label: Text('72-Hr Breach Incidents (${_breaches.length})'),
              onSelected: (_) => setState(() => _retentionView = 0),
            ),
            ChoiceChip(
              selected: _retentionView == 1,
              label: Text('Retention Policies (${_retention.length})'),
              onSelected: (_) => setState(() => _retentionView = 1),
            ),
            ChoiceChip(
              selected: _retentionView == 2,
              label: Text('Execution Logs (${_retentionExecutions.length})'),
              onSelected: (_) => setState(() => _retentionView = 2),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _retentionView == 0
              ? CommonGrid<Map<String, dynamic>>(
                  title: 'Personal Data Breach Register & 72-Hour DPBI Notification SLA',
                  items: _breaches,
                  itemKey: (b) => '${b['id'] ?? b['incident_code']}',
                  enableSelection: true,
                  selectionResetVersion: _gridResetVer,
                  onRefresh: _load,
                  bulkActions: (bCtx, selected) => [
                    PlatformPageHeader.primaryButton(
                      onPressed: () => _bulkComplianceAction('breach_incidents', 'delete', selected),
                      icon: Icons.delete_outline,
                      label: 'Delete (${selected.length})',
                      color: const Color(0xFFEF4444),
                    ),
                  ],
                  searchMatcher: (b) => '${b['incident_code']} ${b['title']} ${b['severity']} ${b['status']} ${b['summary']}',
                  extraCommandActions: [
                    PlatformPageHeader.primaryButton(
                      onPressed: () async {
                        if (await showBreachIncidentDialog(context, lookups: lookups, institutes: _institutes)) {
                          await _load();
                        }
                      },
                      icon: Icons.add_alert_rounded,
                      label: 'Log Breach Incident',
                      color: const Color(0xFFDC2626),
                    ),
                  ],
                  columns: [
                    CommonGridColumn(label: 'Incident', width: 225, cellBuilder: (b) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('${b['incident_code']} • ${b['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text('${b['affected_institutes_count'] ?? 0} institutes • ${b['affected_records_estimate'] ?? 0} est. records', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                      ],
                    )),
                    CommonGridColumn(label: 'Severity', width: 105, cellBuilder: (b) => PlatformStatusBadge('${b['severity']}')),
                    CommonGridColumn(
                      label: '72-Hr DPBI SLA',
                      width: 145,
                      cellBuilder: (b) {
                        if (b['dpdp_board_notified_at'] != null) {
                          return _pill('DPBI NOTIFIED', const Color(0xFF10B981));
                        }
                        if (b['dpbi_sla_overdue'] == true) {
                          return _pill('72H SLA OVERDUE', const Color(0xFFEF4444));
                        }
                        final left = b['hours_to_72h_deadline'];
                        return _pill(left != null ? '${left}h TO DEADLINE' : 'CLOSED', left != null ? const Color(0xFFF59E0B) : const Color(0xFF64748B));
                      },
                    ),
                    CommonGridColumn(
                      label: 'Minor Data',
                      width: 100,
                      cellBuilder: (b) => b['includes_children_data'] == true
                          ? _pill('YES (<18)', const Color(0xFFEF4444))
                          : const Text('No', style: TextStyle(fontSize: 12)),
                    ),
                    CommonGridColumn(label: 'Status', width: 125, cellBuilder: (b) => PlatformStatusBadge('${b['status']}')),
                    CommonGridColumn(
                      label: 'Actions',
                      width: 140,
                      cellBuilder: (b) => Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (ref.watch(platformAuthProvider).canUpdate('platform.compliance.screen.main'))
                            IconButton(
                              tooltip: 'Manage / Escalate',
                              icon: Icon(Icons.edit_outlined, size: 18, color: primary),
                              onPressed: () async {
                                if (await showBreachIncidentDialog(context, lookups: lookups, institutes: _institutes, existing: b)) {
                                  await _load();
                                }
                              },
                            ),
                          if (ref.watch(platformAuthProvider).canDelete('platform.compliance.screen.main'))
                            IconButton(
                              tooltip: 'Delete Incident',
                              icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFEF4444)),
                              onPressed: () => _deleteResource(
                                'Delete Breach Incident',
                                'Remove ${b['incident_code']} from breach register?',
                                '/platform/compliance/breach-incidents/${b['id']}',
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  mobileCardBuilder: (ctx, b) => PlatformSectionCard(
                    title: '${b['incident_code']} • ${b['title']}',
                    subtitle: 'Severity: ${b['severity']} • Records: ${b['affected_records_estimate'] ?? 0}',
                    trailing: [PlatformStatusBadge('${b['status']}')],
                    child: PlatformPageHeader.primaryButton(
                      onPressed: () async {
                        if (await showBreachIncidentDialog(context, lookups: lookups, institutes: _institutes, existing: b)) await _load();
                      },
                      icon: Icons.shield_rounded,
                      label: 'Manage Incident',
                    ),
                  ),
                )
              : _retentionView == 1
                  ? CommonGrid<Map<String, dynamic>>(
                      title: 'Automated Data Retention & Minimization Schedules',
                      items: _retention,
                      itemKey: (rp) => '${rp['id'] ?? rp['policy_code']}',
                      enableSelection: true,
                      selectionResetVersion: _gridResetVer,
                      onRefresh: _load,
                      bulkActions: (bCtx, selected) => [
                        PlatformPageHeader.primaryButton(
                          onPressed: () => _bulkComplianceAction('retention_policies', 'delete', selected),
                          icon: Icons.delete_outline,
                          label: 'Delete (${selected.length})',
                          color: const Color(0xFFEF4444),
                        ),
                      ],
                      searchMatcher: (rp) => '${rp['policy_code']} ${rp['data_category']} ${rp['legal_basis']} ${rp['post_expiry_action']}',
                      extraCommandActions: [
                        if (ref.watch(platformAuthProvider).isRootPlatformOwner)
                          PlatformPageHeader.primaryButton(
                            onPressed: () async {
                              if (await showRetentionPolicyDialog(context, lookups: lookups)) {
                                await _load();
                              }
                            },
                            icon: Icons.add_rounded,
                            label: 'New Retention Policy',
                          ),
                      ],
                      columns: [
                        CommonGridColumn(label: 'Code', width: 170, cellBuilder: (rp) => Text('${rp['policy_code']}', style: GoogleFonts.jetBrainsMono(fontWeight: FontWeight.w700, fontSize: 12))),
                        CommonGridColumn(
                          label: 'Category & Legal Basis',
                          width: 260,
                          cellBuilder: (rp) => Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('${rp['data_category']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text('${rp['legal_basis']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                            ],
                          ),
                        ),
                        CommonGridColumn(label: 'Window', width: 105, cellBuilder: (rp) => Text('${rp['retention_days']} days', style: const TextStyle(fontWeight: FontWeight.w600))),
                        CommonGridColumn(label: 'Expiry Action', width: 125, cellBuilder: (rp) => _pill('${rp['post_expiry_action']}'.toUpperCase(), const Color(0xFF8B5CF6))),
                        CommonGridColumn(label: 'Minors', width: 85, cellBuilder: (rp) => rp['applies_to_minors'] == true ? _pill('YES', const Color(0xFFF59E0B)) : const Text('No')),
                        CommonGridColumn(label: 'Status', width: 95, cellBuilder: (rp) => PlatformStatusBadge(rp['is_active'] == true ? 'active' : 'suspended')),
                        CommonGridColumn(
                          label: 'Actions',
                          width: 220,
                          cellBuilder: (rp) => Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (ref.watch(platformAuthProvider).canUpdate('platform.compliance.screen.main')) ...[
                                IconButton(
                                  tooltip: 'Run Dry-Run Scan',
                                  icon: Icon(Icons.play_circle_outline_rounded, size: 19, color: primary),
                                  onPressed: () => _executeRetention(rp, dryRun: true),
                                ),
                                IconButton(
                                  tooltip: 'Enforce Policy Sweep',
                                  icon: const Icon(Icons.bolt_rounded, size: 19, color: Color(0xFFF59E0B)),
                                  onPressed: () => _executeRetention(rp, dryRun: false),
                                ),
                                IconButton(
                                  tooltip: 'Edit Policy',
                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                  onPressed: () async {
                                    if (await showRetentionPolicyDialog(context, lookups: lookups, existing: rp)) {
                                      await _load();
                                    }
                                  },
                                ),
                              ],
                              if (ref.watch(platformAuthProvider).canDelete('platform.compliance.screen.main'))
                                IconButton(
                                  tooltip: 'Delete Policy',
                                  icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFEF4444)),
                                  onPressed: () => _deleteResource(
                                    'Delete Retention Policy',
                                    'Delete ${rp['policy_code']} schedule?',
                                    '/platform/compliance/retention-policies/${rp['id']}',
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                      mobileCardBuilder: (ctx, rp) => PlatformSectionCard(
                        title: '${rp['policy_code']} • ${rp['data_category']}',
                        subtitle: '${rp['retention_days']} days • Action: ${rp['post_expiry_action']}',
                        trailing: [PlatformStatusBadge(rp['is_active'] == true ? 'active' : 'suspended')],
                        child: PlatformPageHeader.secondaryButton(
                          context: ctx,
                          onPressed: () => _executeRetention(rp, dryRun: true),
                          icon: Icons.play_arrow_rounded,
                          label: 'Dry-Run Scan',
                        ),
                      ),
                    )
                  : CommonGrid<Map<String, dynamic>>(
                      title: 'Retention Sweep Execution Audit Log',
                      items: _retentionExecutions,
                      onRefresh: _load,
                      columns: [
                        CommonGridColumn(label: 'Policy', width: 180, cellBuilder: (re) => Text('${re['policy_code']}', style: GoogleFonts.jetBrainsMono(fontWeight: FontWeight.w700))),
                        CommonGridColumn(label: 'Mode', width: 115, cellBuilder: (re) => _pill(re['dry_run'] == true ? 'DRY RUN' : 'ENFORCED', re['dry_run'] == true ? const Color(0xFF3B82F6) : const Color(0xFF10B981))),
                        CommonGridColumn(label: 'Affected', width: 100, cellBuilder: (re) => Text('${re['affected_records_count'] ?? 0}')),
                        CommonGridColumn(label: 'Summary', width: 380, cellBuilder: (re) => Text('${re['execution_summary']}')),
                        CommonGridColumn(label: 'Executed At', width: 160, cellBuilder: (re) => Text('${re['executed_at'] ?? ''}'.split('T').first)),
                      ],
                      mobileCardBuilder: (ctx, re) => PlatformSectionCard(
                        title: '${re['policy_code']}',
                        subtitle: '${re['execution_summary']}',
                        child: Text('Records: ${re['affected_records_count'] ?? 0}'),
                      ),
                    ),
        ),
      ],
    );
  }

  // --------------------------------------------------------------------------
  // TAB 4: Sub-processors, RoPA & DPO Governance
  // --------------------------------------------------------------------------
  Widget _buildGovernanceTab(PlatformLookupsState lookups, bool isDark, Color primary) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PlatformSectionCard(
          title: 'DPO & Grievance Redressal Officer (DPDP Act Sec. 13)',
          subtitle: '${_grievanceOfficer['officer_name'] ?? 'Unassigned'} • ${_grievanceOfficer['email'] ?? 'dpo@edushamiit.in'} • ${_grievanceOfficer['phone'] ?? ''}',
          trailing: [
            _pill('DPBI SLA: ${_grievanceOfficer['breach_sla_hours'] ?? 72}h', const Color(0xFF10B981)),
            _pill('DSAR SLA: ${_grievanceOfficer['dsar_sla_days'] ?? 30}d', const Color(0xFF3B82F6)),
            _pill('Minor <${_grievanceOfficer['minor_age_threshold'] ?? 18}', const Color(0xFFF59E0B)),
            PlatformPageHeader.secondaryButton(
              context: context,
              onPressed: () async {
                if (await showGrievanceOfficerDialog(context, _grievanceOfficer)) {
                  await _load();
                }
              },
              icon: Icons.edit_outlined,
              label: 'Edit DPO Config',
            ),
          ],
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (_grievanceOfficer['child_profiling_blocked'] != false)
                _pill('Zero Child Behavioral Profiling Enforced', const Color(0xFF10B981)),
              if (_grievanceOfficer['iso27001_certified'] != false)
                _pill('ISO/IEC 27001 Certified', const Color(0xFF3B82F6)),
              if (_grievanceOfficer['soc2_type2_attested'] != false)
                _pill('SOC 2 Type II Attested', const Color(0xFF8B5CF6)),
              if ('${_grievanceOfficer['office_address'] ?? ''}'.isNotEmpty)
                Text('Office: ${_grievanceOfficer['office_address']}', style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              selected: _govView == 0,
              label: Text('Authorized Sub-processors (${_subprocessors.length})'),
              onSelected: (_) => setState(() => _govView = 0),
            ),
            ChoiceChip(
              selected: _govView == 1,
              label: Text('Record of Processing Activities / RoPA (${_ropaRecords.length})'),
              onSelected: (_) => setState(() => _govView = 1),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _govView == 0
              ? CommonGrid<Map<String, dynamic>>(
                  title: 'Third-Party Sub-processor Registry (DPDP DPA Sec. 8)',
                  items: _subprocessors,
                  itemKey: (sp) => '${sp['id'] ?? sp['vendor_name']}',
                  enableSelection: true,
                  selectionResetVersion: _gridResetVer,
                  onRefresh: _load,
                  bulkActions: (bCtx, selected) => [
                    PlatformPageHeader.primaryButton(
                      onPressed: () => _bulkComplianceAction('subprocessors', 'delete', selected),
                      icon: Icons.delete_outline,
                      label: 'Delete (${selected.length})',
                      color: const Color(0xFFEF4444),
                    ),
                  ],
                  searchMatcher: (sp) => '${sp['vendor_name']} ${sp['service_purpose']} ${sp['data_region']} ${sp['certifications']}',
                  extraCommandActions: [
                    if (ref.watch(platformAuthProvider).isRootPlatformOwner)
                      PlatformPageHeader.primaryButton(
                        onPressed: () async {
                          if (await showSubprocessorDialog(context, lookups: lookups)) {
                            await _load();
                          }
                        },
                        icon: Icons.add_rounded,
                        label: 'Add Sub-processor',
                      ),
                  ],
                  columns: [
                    CommonGridColumn(
                      label: 'Vendor',
                      width: 210,
                      cellBuilder: (sp) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('${sp['vendor_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text('${sp['service_purpose']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                        ],
                      ),
                    ),
                    CommonGridColumn(label: 'Data Region', width: 165, cellBuilder: (sp) => Text('${sp['data_region']}')),
                    CommonGridColumn(label: 'Certifications', width: 170, cellBuilder: (sp) => Text('${sp['certifications']}')),
                    CommonGridColumn(label: 'Risk', width: 100, cellBuilder: (sp) => PlatformStatusBadge('${sp['risk_level']}')),
                    CommonGridColumn(label: 'Status', width: 110, cellBuilder: (sp) => PlatformStatusBadge('${sp['status']}')),
                    CommonGridColumn(
                      label: 'Actions',
                      width: 235,
                      cellBuilder: (sp) => Wrap(
                        spacing: 2,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (ref.watch(platformAuthProvider).canUpdate('platform.compliance.screen.main') ||
                              ref.watch(platformAuthProvider).canDelete('platform.compliance.screen.main')) ...[
                            if (ref.watch(platformAuthProvider).canUpdate('platform.compliance.screen.main')) ...[
                              TextButton.icon(
                                onPressed: () => _notifySubprocessorChange(sp),
                                icon: const Icon(Icons.campaign_rounded, size: 15),
                                label: Text('${sp['notice_period_days'] ?? 30}d Notice'),
                              ),
                              IconButton(
                                tooltip: 'Edit Vendor',
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                onPressed: () async {
                                  if (await showSubprocessorDialog(context, lookups: lookups, existing: sp)) {
                                    await _load();
                                  }
                                },
                              ),
                            ],
                            if (ref.watch(platformAuthProvider).canDelete('platform.compliance.screen.main'))
                              IconButton(
                                tooltip: 'Delete Vendor',
                                icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFEF4444)),
                                onPressed: () => _deleteResource(
                                  'Remove Sub-processor',
                                  'Remove ${sp['vendor_name']} from sub-processor registry?',
                                  '/platform/compliance/subprocessors/${sp['id']}',
                                ),
                              ),
                          ] else
                            const Text('Read-only', style: TextStyle(fontSize: 11, color: Colors.grey)),
                        ],
                      ),
                    ),
                  ],
                  mobileCardBuilder: (ctx, sp) => PlatformSectionCard(
                    title: '${sp['vendor_name']}',
                    subtitle: '${sp['data_region']} • ${sp['certifications']}',
                    trailing: [PlatformStatusBadge('${sp['status']}')],
                    child: Text('${sp['service_purpose']}'),
                  ),
                )
              : CommonGrid<Map<String, dynamic>>(
                  title: 'Record of Processing Activities (RoPA • Fiduciary & Processor Inventory)',
                  items: _ropaRecords,
                  onRefresh: _load,
                  searchMatcher: (r) => '${r['activity_code']} ${r['activity_name']} ${r['platform_role']} ${r['personal_data_categories']}',
                  extraCommandActions: [
                    if (ref.watch(platformAuthProvider).canCreate('platform.compliance.screen.main'))
                      PlatformPageHeader.primaryButton(
                        onPressed: () async {
                          if (await showRopaEntryDialog(context, lookups: lookups)) {
                            await _load();
                          }
                        },
                        icon: Icons.add_rounded,
                        label: 'Add RoPA Entry',
                      ),
                  ],
                  columns: [
                    CommonGridColumn(label: 'Code', width: 105, cellBuilder: (r) => Text('${r['activity_code']}', style: GoogleFonts.jetBrainsMono(fontWeight: FontWeight.w700, fontSize: 12))),
                    CommonGridColumn(
                      label: 'Processing Activity',
                      width: 240,
                      cellBuilder: (r) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('${r['activity_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text('${r['personal_data_categories']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                        ],
                      ),
                    ),
                    CommonGridColumn(label: 'DPDP Role', width: 145, cellBuilder: (r) => _pill('${r['platform_role']}'.replaceAll('_', ' ').toUpperCase(), const Color(0xFF3B82F6))),
                    CommonGridColumn(
                      label: 'Minor Consent',
                      width: 125,
                      cellBuilder: (r) => r['processes_children_data'] == true
                          ? _pill(r['parental_consent_required'] == true ? 'SEC 9 GUARDED' : 'MINORS DATA', const Color(0xFFF59E0B))
                          : const Text('Adults Only', style: TextStyle(fontSize: 12)),
                    ),
                    CommonGridColumn(label: 'Residency', width: 165, cellBuilder: (r) => Text('${r['cross_border_transfer'] ?? 'India Only'}')),
                    CommonGridColumn(
                      label: 'Actions',
                      width: 115,
                      cellBuilder: (r) => Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (ref.watch(platformAuthProvider).canUpdate('platform.compliance.screen.main'))
                            IconButton(
                              tooltip: 'Edit RoPA Entry',
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              onPressed: () async {
                                if (await showRopaEntryDialog(context, lookups: lookups, existing: r)) {
                                  await _load();
                                }
                              },
                            ),
                          if (ref.watch(platformAuthProvider).canDelete('platform.compliance.screen.main'))
                            IconButton(
                              tooltip: 'Delete RoPA Entry',
                              icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFEF4444)),
                              onPressed: () => _deleteResource(
                                'Delete RoPA Entry',
                                'Remove ${r['activity_code']} (${r['activity_name']})?',
                                '/platform/compliance/ropa/${r['id']}',
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  mobileCardBuilder: (ctx, r) => PlatformSectionCard(
                    title: '${r['activity_code']} • ${r['activity_name']}',
                    subtitle: '${r['platform_role']} • ${r['personal_data_categories']}',
                    child: Text('${r['purpose_of_processing']}'),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _pill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: GoogleFonts.dmSans(fontSize: 10.5, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}
