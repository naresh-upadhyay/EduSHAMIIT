import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../widgets/dropdowns/dropdowns.dart';
import '../models/ra_models.dart';
import '../services/ra_api_service.dart';
import 'ra_shared_components.dart';

import 'package:edu_shamiit_core/services/system_lookup_service.dart';
/// Shared Enterprise Student & Parent Portal View for Published Results,
/// Report Card Downloads, Revaluation Requests, and Remedial Progress.
class RaStudentParentPortalView extends ConsumerStatefulWidget {
  const RaStudentParentPortalView({super.key});

  @override
  ConsumerState<RaStudentParentPortalView> createState() => _RaStudentParentPortalViewState();
}

class _RaStudentParentPortalViewState extends ConsumerState<RaStudentParentPortalView> {
  bool _isLoading = true;
  String? _error;
  String? _selectedWardId;
  Map<String, dynamic> _data = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String? studentId}) async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final res = await RaApiService.instance.getStudentPortalOverview(studentId: studentId ?? _selectedWardId);
      if (mounted) {
        setState(() {
          _data = res;
          _selectedWardId = (res['student_id'] ?? studentId)?.toString();
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _openRequestRevaluationDialog(RaResultRecord result) async {
    String subName = result.subjectBreakdown.isNotEmpty ? (result.subjectBreakdown.first['subject_name'] ?? 'Mathematics').toString() : 'Mathematics';
    String reqType = 'REVALUATION';
    final reasonCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: const Text('Submit Revaluation / Rechecking Request'),
          content: SizedBox(
            width: math.min(420, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppSearchableDropdown<String>(
                    label: 'Subject',
                    value: subName,
                    items: result.subjectBreakdown.map((s) => (s['subject_name'] ?? '').toString()).toList(),
                    itemLabel: (s) => s,
                    onChanged: (v) {
                      if (v != null) setD(() => subName = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  AppSearchableDropdown<String>(
                    label: 'Request Type',
                    value: reqType,
                    items: SystemLookupService.instance.cachedCodes('REVALUATION_TYPE', platformMode: false, fallback: const ['REVALUATION', 'RECHECKING', 'APPEAL']),
                    itemLabel: (v) => v,
                    onChanged: (v) {
                      if (v != null) setD(() => reqType = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: reasonCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Explain reason / discrepancy *', border: OutlineInputBorder())),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (reasonCtrl.text.trim().length < 3) return;
                final subRow = result.subjectBreakdown.where((s) => s['subject_name'] == subName).firstOrNull;
                try {
                  await RaApiService.instance.submitRevaluation({
                    'student_id': result.studentId,
                    'result_id': result.id,
                    'academic_year': result.academicYear,
                    'term_code': result.termCode,
                    'class_name': result.className,
                    'section_name': result.sectionName,
                    'subject_name': subName,
                    'request_type': reqType,
                    'original_marks': double.tryParse('${subRow?['obtained_marks'] ?? 0}') ?? 0,
                    'max_marks': double.tryParse('${subRow?['max_marks'] ?? 100}') ?? 100,
                    'reason': reasonCtrl.text.trim(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Revaluation request submitted! Check Fee Portal if applicable.'), backgroundColor: RaPalette.emerald),
                    );
                  }
                  await _load();
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()), backgroundColor: RaPalette.rose));
                  }
                }
              },
              child: const Text('Submit'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    if (_isLoading) {
      return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
    }
    if (_error != null) {
      return RaSectionCard(
        title: 'Official Published Results Portal',
        icon: Icons.error_outline,
        iconColor: RaPalette.rose,
        child: Text(_error!, style: const TextStyle(color: RaPalette.rose)),
      );
    }

    final wards = (_data['wards'] as List? ?? []).whereType<Map>().toList();
    final published = (_data['published_results'] as List? ?? []).whereType<Map>().map((e) => RaResultRecord.fromJson(Map<String, dynamic>.from(e))).toList();
    final revals = (_data['revaluations'] as List? ?? []).whereType<Map>().toList();
    final remedial = (_data['remedial'] as List? ?? []).whereType<Map>().toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (wards.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: AppSearchableDropdown<String>(
              label: 'Select Linked Ward / Child',
              value: _selectedWardId,
              items: wards.map((w) => w['id'].toString()).toList(),
              itemLabel: (id) {
                final w = wards.firstWhere((e) => e['id'].toString() == id);
                return '${w['name']} (${w['class_name']})';
              },
              onChanged: (v) {
                if (v != null) _load(studentId: v);
              },
            ),
          ),

        RaSectionCard(
          title: 'Official Published Report Cards (${published.length})',
          icon: Icons.verified_rounded,
          iconColor: RaPalette.emerald,
          child: published.isEmpty
              ? Text('No published results available for your account yet.', style: RaFonts.inter(color: t.textMuted))
              : Column(
                  children: published.map((r) {
                    return Card(
                      color: t.inputFill,
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              alignment: WrapAlignment.spaceBetween,
                              children: [
                                Text('${r.academicYear} • ${r.termCode} (${r.className}) — Version v${r.currentVersionNo}', style: RaFonts.poppins(fontWeight: FontWeight.w700)),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    RaStatusChip('${r.percentage}% (${r.grade})'),
                                    RaStatusChip(r.resultStatus),
                                    OutlinedButton.icon(
                                      onPressed: () => _openRequestRevaluationDialog(r),
                                      icon: const Icon(Icons.gavel_rounded, size: 15),
                                      label: const Text('Revaluation'),
                                    ),
                                    ElevatedButton.icon(
                                      onPressed: () async {
                                        final bytes = await RaApiService.instance.downloadBytes('/results/${r.id}/report-card.pdf');
                                        await raSaveAndOpenBytes('report_card_${r.termCode}.pdf', bytes);
                                      },
                                      icon: const Icon(Icons.picture_as_pdf_rounded, size: 15, color: Colors.white),
                                      label: const Text('PDF Report Card', style: TextStyle(color: Colors.white)),
                                      style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: r.subjectBreakdown.map((s) {
                                return Chip(
                                  label: Text('${s['subject_name']}: ${s['obtained_marks']}/${s['max_marks']} (${s['grade']})', style: const TextStyle(fontSize: 11.5)),
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
        ),
        if (revals.isNotEmpty) ...[
          const SizedBox(height: 12),
          RaSectionCard(
            title: 'My Revaluation & Appeal Requests (${revals.length})',
            icon: Icons.sync_problem_rounded,
            iconColor: RaPalette.purple,
            child: Column(
              children: revals.map((rv) => ListTile(
                    dense: true,
                    title: Text('${rv['request_no']} — ${rv['subject_name']} (${rv['request_type']})'),
                    subtitle: Text('Orig: ${rv['original_marks']} → Rev: ${rv['revised_marks'] ?? '—'} • Fee: ${rv['payment_status']}'),
                    trailing: RaStatusChip('${rv['status']}'),
                  )).toList(),
            ),
          ),
        ],
        if (remedial.isNotEmpty) ...[
          const SizedBox(height: 12),
          RaSectionCard(
            title: 'Improvement & Remedial Progress (${remedial.length})',
            icon: Icons.trending_up_rounded,
            iconColor: RaPalette.amber,
            child: Column(
              children: remedial.map((rm) => ListTile(
                    dense: true,
                    title: Text('${rm['program_title']} — ${rm['subject_name']}'),
                    subtitle: Text('Sessions: ${rm['sessions_attended']}/${rm['sessions_total']} • Original: ${rm['original_marks'] ?? '-'} • Improved: ${rm['improved_marks'] ?? '-'}'),
                    trailing: RaStatusChip('${rm['status']}'),
                  )).toList(),
            ),
          ),
        ],
      ],
    );
  }
}
