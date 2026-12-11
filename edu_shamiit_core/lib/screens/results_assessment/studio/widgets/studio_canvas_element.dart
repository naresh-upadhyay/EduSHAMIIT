import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../widgets/ra_shared_components.dart';

/// Shared live visual component renderer for the Studio Canvas, Theme Live Preview,
/// and Library Thumbnails. Guarantees 1:1 visual parity with ReportLab PDF output.
class StudioCanvasElementWidget extends StatelessWidget {
  final Map<String, dynamic> component;
  final Map<String, dynamic> detail;
  final Map<String, dynamic> resolvedFields;
  final bool isEditingInline;
  final TextEditingController? inlineController;
  final VoidCallback? onInlineSubmit;

  const StudioCanvasElementWidget({
    super.key,
    required this.component,
    required this.detail,
    required this.resolvedFields,
    this.isEditingInline = false,
    this.inlineController,
    this.onInlineSubmit,
  });

  Color _hex(dynamic raw, Color fallback) {
    final rawStr = '${raw ?? ''}'.trim().toLowerCase();
    if (rawStr == 'transparent' || rawStr == 'none') return Colors.transparent;
    final s = rawStr.replaceFirst('#', '');
    if (s.length == 6) {
      final v = int.tryParse('FF$s', radix: 16);
      if (v != null) return Color(v);
    }
    return fallback;
  }

  String _resolveText() {
    final binding = component['data_binding'] is Map ? Map<String, dynamic>.from(component['data_binding'] as Map) : const <String, dynamic>{};
    final props = component['props'] is Map ? Map<String, dynamic>.from(component['props'] as Map) : const <String, dynamic>{};
    final field = '${binding['field'] ?? ''}'.trim();
    final fallback = '${binding['fallback'] ?? '-'}';
    final prefix = '${props['text'] ?? ''}'.trim();

    String bound = '';
    if (field.isNotEmpty) {
      bound = '${resolvedFields[field] ?? ''}'.trim();
      if (bound.isEmpty) bound = fallback;
    }
    if (prefix.isNotEmpty && bound.isNotEmpty && !isEditingInline) {
      return '$prefix $bound';
    }
    return bound.isNotEmpty ? bound : (prefix.isNotEmpty ? prefix : '${component['title'] ?? 'Text'}');
  }

  @override
  Widget build(BuildContext context) {
    final type = '${component['type'] ?? 'text'}';
    final style = component['style'] is Map ? Map<String, dynamic>.from(component['style'] as Map) : const <String, dynamic>{};
    final props = component['props'] is Map ? Map<String, dynamic>.from(component['props'] as Map) : const <String, dynamic>{};

    final bgCol = _hex(style['background_color'], Colors.white);
    final pCol = _hex(style['background_color'] ?? style['primary_color'], const Color(0xFF1D4ED8));
    final aCol = _hex(style['accent_color'], const Color(0xFF0EA5E9));
    final tCol = _hex(style['text_color'], const Color(0xFF0F172A));
    final bCol = _hex(style['border_color'], const Color(0xFFCBD5E1));
    final bWidth = (style['border_width'] as num?)?.toDouble() ?? 1.0;
    final bRad = (style['border_radius'] as num?)?.toDouble() ?? 6.0;
    final opacity = ((style['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.1, 1.0);

    final institute = detail['institute'] is Map ? Map<String, dynamic>.from(detail['institute'] as Map) : const <String, dynamic>{};
    final res = detail['result'] is Map ? Map<String, dynamic>.from(detail['result'] as Map) : const <String, dynamic>{};
    final mat = detail['marksheet_matrix'] is Map ? Map<String, dynamic>.from(detail['marksheet_matrix'] as Map) : const <String, dynamic>{};

    Widget body;
    if (type == 'institution_banner' || type == 'decorative_banner') {
      final instName = '${institute['name'] ?? 'EduSHAMIIT Institution'}';
      final board = '${institute['board'] ?? 'CBSE'}';
      final addr = '${institute['address'] ?? ''}';
      final heading = '${props['report_heading'] ?? 'REPORT CARD'}';
      final subHeading = '${props['sub_heading'] ?? ''}'.trim();
      final effectiveSub = subHeading.isNotEmpty ? subHeading : 'Academic Year: ${res['academic_year'] ?? '2026-27'}   |   Term Result';
      final isRibbonWave = style['wave_style'] == 'modern_ribbon' || style['wave_banner'] == true;
      body = ClipRRect(
        borderRadius: BorderRadius.circular(bRad),
        child: isRibbonWave
            ? Stack(
                fit: StackFit.expand,
                children: [
                  Container(color: Colors.white),
                  CustomPaint(painter: _WaveRibbonBannerPainter(primaryColor: pCol, accentColor: aCol)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                    child: Row(
                      children: [
                        if (props['show_logo'] != false)
                          Container(
                            width: 54,
                            height: 54,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(color: aCol, width: 2.5),
                              boxShadow: [BoxShadow(color: pCol.withValues(alpha: 0.16), blurRadius: 8)],
                            ),
                            alignment: Alignment.center,
                            child: Icon(Icons.school_rounded, color: pCol, size: 28),
                          ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.center,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 460),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    instName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: RaFonts.poppins(fontSize: 18, fontWeight: FontWeight.w800, color: const Color(0xFF0F172A)),
                                  ),
                                  if (props['show_affiliation'] != false)
                                    Text(
                                      'Affiliated to $board${addr.isNotEmpty ? ' • $addr' : ''}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(fontSize: 9.5, color: Color(0xFF475569), fontWeight: FontWeight.w600),
                                    ),
                                  const SizedBox(height: 5),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(colors: [pCol, Color.lerp(pCol, aCol, 0.25) ?? pCol]),
                                      borderRadius: BorderRadius.circular(16),
                                      boxShadow: [BoxShadow(color: pCol.withValues(alpha: 0.25), blurRadius: 6, offset: const Offset(0, 2))],
                                    ),
                                    child: Text(heading, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: 0.8)),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    effectiveSub,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 9.8, fontWeight: FontWeight.w700, color: Color(0xFF1E293B)),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (props['show_qr'] != false)
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                              boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 6)],
                            ),
                            child: QrImageView(data: 'EDUSHAMIIT:${res['id'] ?? 'PREVIEW'}', size: 46, padding: EdgeInsets.zero),
                          ),
                      ],
                    ),
                  ),
                ],
              )
            : Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [pCol, Color.lerp(pCol, aCol, 0.35) ?? pCol], begin: Alignment.topLeft, end: Alignment.bottomRight),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Row(
                  children: [
                    if (props['show_logo'] != false)
                      Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: aCol, width: 2.5)),
                        alignment: Alignment.center,
                        child: Icon(Icons.school_rounded, color: pCol, size: 26),
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.center,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 460),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(instName, maxLines: 1, overflow: TextOverflow.ellipsis, style: RaFonts.poppins(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white)),
                              if (props['show_affiliation'] != false)
                                Text(
                                  'Affiliated to $board${addr.isNotEmpty ? ' • $addr' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 9.5, color: Colors.white70),
                                ),
                              const SizedBox(height: 5),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 3),
                                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                                child: Text(heading, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: pCol, letterSpacing: 0.6)),
                              ),
                              const SizedBox(height: 4),
                              Text(effectiveSub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: Colors.white)),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (props['show_qr'] != false)
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
                        child: QrImageView(data: 'EDUSHAMIIT:${res['id'] ?? 'PREVIEW'}', size: 44, padding: EdgeInsets.zero),
                      ),
                  ],
                ),
              ),
      );
    } else if (type == 'student_photo' || type == 'image') {
      final rawUrl = '${props['image_url'] ?? res['avatar_url'] ?? ''}'.trim();
      final resolvedUrl = AppConfig.resolveUrl(rawUrl);
      final isCircle = '${props['shape'] ?? ''}' == 'circle';
      body = Container(
        decoration: BoxDecoration(
          color: bgCol,
          shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: isCircle ? null : BorderRadius.circular(bRad),
          border: Border.all(color: bCol, width: bWidth),
        ),
        clipBehavior: Clip.antiAlias,
        child: resolvedUrl.isNotEmpty
            ? Image.network(resolvedUrl, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _photoPlaceholder(type))
            : _photoPlaceholder(type),
      );
    } else if (type == 'student_info') {
      final attStr = '${resolvedFields['attendance.summary'] ?? '-'}';
      body = Container(
        decoration: BoxDecoration(color: bgCol, borderRadius: BorderRadius.circular(bRad), border: Border.all(color: bCol, width: bWidth)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _kvRow('Student Name:', '${res['student_name'] ?? 'Student'}', 'Roll No.:', '${res['roll_number'] ?? '-'}', tCol),
            _kvRow(
              'Admission No.:',
              '${res['admission_number'] ?? '-'}',
              props['show_dob'] != false ? 'Gender / DOB:' : 'Gender:',
              props['show_dob'] != false
                  ? '${res['gender'] ?? '-'} • ${'${res['date_of_birth'] ?? '-'}'.split('T').first}'
                  : '${res['gender'] ?? '-'}',
              tCol,
            ),
            _kvRow('Class / Section:', '${res['class_name'] ?? ''} - ${res['section_name'] ?? ''}', 'Board:', '${institute['board'] ?? 'CBSE'}', tCol),
            _kvRow(
              props['show_parent'] != false ? 'Parent / Guardian:' : 'Session:',
              props['show_parent'] != false ? '${res['father_name'] ?? '-'}' : '${res['academic_year'] ?? '2026-27'}',
              'Attendance:',
              props['show_attendance'] != false ? attStr : '-',
              tCol,
            ),
          ],
        ),
      );
    } else if (type == 'subject_table') {
      final hdrCol = _hex(style['header_color'], const Color(0xFF0D47A1));
      final rowCol = _hex(style['row_color'], Colors.white);
      final altCol = _hex(style['alt_row_color'], const Color(0xFFF8FAFC));
      final rows = (mat['rows'] as List? ?? []).whereType<Map>().toList();
      final showAssessCols = props['show_assessment_columns'] != false;
      final activeCols = showAssessCols
          ? (mat['columns'] as List? ?? [])
              .whereType<Map>()
              .where((c) => (double.tryParse('${c['weightage_pct'] ?? 0}') ?? 0) > 0)
              .take(6)
              .toList()
          : const <Map>[];
      final hasGrace = mat['has_grace'] == true || rows.any((r) => (double.tryParse('${r['grace_marks'] ?? 0}') ?? 0) > 0);
      final showGraceCol = hasGrace && props['show_grace_if_given'] != false;
      final showCredits = props['show_credits'] == true;
      final showMaxObt = props['show_max_obtained'] != false;
      final showPct = props['show_percentage'] == true;
      final showGrade = props['show_grade'] != false;
      final showGp = props['show_grade_point'] != false;
      final showTotal = props['show_total_row'] != false;
      final tableStyle = '${props['table_style'] ?? 'Modern (Striped)'}';
      final denseFont = activeCols.length >= 3 ? 8.3 : 9.2;

      body = Container(
        decoration: BoxDecoration(
          color: rowCol,
          borderRadius: BorderRadius.circular(bRad),
          border: Border.all(color: bCol, width: tableStyle == 'Minimal Clean' ? 0.5 : bWidth),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: hdrCol,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                children: [
                  SizedBox(width: 26, child: Text('S.No', style: TextStyle(color: Colors.white, fontSize: denseFont, fontWeight: FontWeight.w700), textAlign: TextAlign.center)),
                  Expanded(flex: 3, child: Text(showCredits ? 'Course / Subject' : 'Subject', style: TextStyle(color: Colors.white, fontSize: denseFont, fontWeight: FontWeight.w700))),
                  if (showCredits) SizedBox(width: 34, child: Text('Cr', style: TextStyle(color: Colors.white, fontSize: denseFont, fontWeight: FontWeight.w700), textAlign: TextAlign.center)),
                  ...activeCols.map((ac) => Expanded(
                        flex: 2,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('${ac['label'] ?? ac['type_code']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontSize: denseFont - 0.5, fontWeight: FontWeight.w700), textAlign: TextAlign.center),
                            Text('(${ac['weightage_pct'] ?? 0}%)', style: const TextStyle(color: Colors.white70, fontSize: 7.2, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
                          ],
                        ),
                      )),
                  if (showMaxObt) ...[
                    Expanded(child: Text('Max', style: TextStyle(color: Colors.white, fontSize: denseFont, fontWeight: FontWeight.w700), textAlign: TextAlign.center)),
                    Expanded(child: Text('Obt', style: TextStyle(color: Colors.white, fontSize: denseFont, fontWeight: FontWeight.w700), textAlign: TextAlign.center)),
                  ],
                  if (showGraceCol) Expanded(child: Text('Grace', style: TextStyle(color: Colors.white, fontSize: denseFont, fontWeight: FontWeight.w700), textAlign: TextAlign.center)),
                  if (showPct) Expanded(child: Text('%', style: TextStyle(color: Colors.white, fontSize: denseFont, fontWeight: FontWeight.w700), textAlign: TextAlign.center)),
                  if (showGrade) Expanded(child: Text('Grade', style: TextStyle(color: Colors.white, fontSize: denseFont, fontWeight: FontWeight.w700), textAlign: TextAlign.center)),
                  if (showGp) SizedBox(width: 34, child: Text('GP', style: TextStyle(color: Colors.white, fontSize: denseFont, fontWeight: FontWeight.w700), textAlign: TextAlign.center)),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                physics: const NeverScrollableScrollPhysics(),
                itemCount: rows.length,
                itemBuilder: (_, idx) {
                  final r = rows[idx];
                  final rMax = double.tryParse('${r['raw_max'] ?? 0}') ?? 0;
                  final rObt = double.tryParse('${r['raw_obtained'] ?? 0}') ?? 0;
                  final gVal = double.tryParse('${r['grace_marks'] ?? 0}') ?? 0;
                  final cellsMap = r['cells'] is Map ? Map<String, dynamic>.from(r['cells'] as Map) : const <String, dynamic>{};
                  return Container(
                    decoration: BoxDecoration(
                      color: (tableStyle == 'Modern (Striped)' && idx.isOdd) ? altCol : rowCol,
                      border: Border(bottom: BorderSide(color: const Color(0xFFE2E8F0), width: tableStyle == 'Classic Academic Grid' ? 0.9 : 0.5)),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4.5),
                    child: Row(
                      children: [
                        SizedBox(width: 26, child: Text('${idx + 1}', style: TextStyle(fontSize: denseFont, color: Colors.black87), textAlign: TextAlign.center)),
                        Expanded(flex: 3, child: Text('${r['subject_name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: denseFont, fontWeight: FontWeight.w600, color: Colors.black87))),
                        if (showCredits) SizedBox(width: 34, child: Text('${r['credits'] ?? 4}', style: TextStyle(fontSize: denseFont, color: Colors.black87), textAlign: TextAlign.center)),
                        ...activeCols.map((ac) {
                          final tc = '${ac['type_code']}';
                          final cd = cellsMap[tc] is Map ? Map<String, dynamic>.from(cellsMap[tc] as Map) : null;
                          final cMax = double.tryParse('${cd?['raw_max'] ?? 0}') ?? 0;
                          final cObt = double.tryParse('${cd?['raw_obtained'] ?? 0}') ?? 0;
                          return Expanded(
                            flex: 2,
                            child: Text(
                              cMax > 0 ? '${cObt.toStringAsFixed(cObt.truncateToDouble() == cObt ? 0 : 1)}/${cMax.toStringAsFixed(0)}' : '-',
                              style: TextStyle(fontSize: denseFont - 0.3, color: cMax > 0 ? Colors.black87 : Colors.black38, fontWeight: cMax > 0 ? FontWeight.w600 : FontWeight.w400),
                              textAlign: TextAlign.center,
                            ),
                          );
                        }),
                        if (showMaxObt) ...[
                          Expanded(child: Text(rMax > 0 ? rMax.toStringAsFixed(0) : '-', style: TextStyle(fontSize: denseFont, color: Colors.black87), textAlign: TextAlign.center)),
                          Expanded(child: Text(rMax > 0 ? rObt.toStringAsFixed(rObt.truncateToDouble() == rObt ? 0 : 1) : '-', style: TextStyle(fontSize: denseFont, fontWeight: FontWeight.w700, color: Colors.black87), textAlign: TextAlign.center)),
                        ],
                        if (showGraceCol) Expanded(child: Text(gVal > 0 ? '+${gVal.toStringAsFixed(0)}' : '-', style: TextStyle(fontSize: denseFont, fontWeight: gVal > 0 ? FontWeight.w700 : FontWeight.w400, color: gVal > 0 ? const Color(0xFFB45309) : Colors.black54), textAlign: TextAlign.center)),
                        if (showPct) Expanded(child: Text(rMax > 0 && r['percentage'] != null ? '${r['percentage']}%' : '-', style: TextStyle(fontSize: denseFont, color: Colors.black87), textAlign: TextAlign.center)),
                        if (showGrade) Expanded(child: Text(rMax > 0 ? '${r['grade'] ?? '-'}' : '-', style: TextStyle(fontSize: denseFont, fontWeight: FontWeight.w700, color: Colors.black87), textAlign: TextAlign.center)),
                        if (showGp) SizedBox(width: 34, child: Text(rMax > 0 ? '${r['grade_point'] ?? 0}' : '-', style: TextStyle(fontSize: denseFont, color: Colors.black87), textAlign: TextAlign.center)),
                      ],
                    ),
                  );
                },
              ),
            ),
            if (showTotal)
              Builder(builder: (_) {
                final evalRows = rows.where((r) => (double.tryParse('${r['raw_max'] ?? 0}') ?? 0) > 0).toList();
                final sumMax = evalRows.fold<double>(0, (s, r) => s + (double.tryParse('${r['raw_max'] ?? 0}') ?? 0));
                final sumObt = evalRows.fold<double>(0, (s, r) => s + (double.tryParse('${r['raw_obtained'] ?? 0}') ?? 0));
                return Container(
                  color: hdrCol.withValues(alpha: 0.12),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5.5),
                  child: Row(
                    children: [
                      const SizedBox(width: 26),
                      Expanded(flex: 3, child: Text('Aggregate / Total', style: TextStyle(fontSize: denseFont, fontWeight: FontWeight.w800, color: const Color(0xFF0F172A)))),
                      if (showCredits) SizedBox(width: 34, child: Text('${evalRows.fold<int>(0, (s, r) => s + (int.tryParse('${r['credits'] ?? 4}') ?? 4))}', style: TextStyle(fontSize: denseFont, fontWeight: FontWeight.w700), textAlign: TextAlign.center)),
                      ...activeCols.map((ac) {
                        final tc = '${ac['type_code']}';
                        double cO = 0, cM = 0;
                        for (final r in evalRows) {
                          final cm = r['cells'] is Map ? (r['cells'] as Map)[tc] : null;
                          if (cm is Map) {
                            cM += double.tryParse('${cm['raw_max'] ?? 0}') ?? 0;
                            cO += double.tryParse('${cm['raw_obtained'] ?? 0}') ?? 0;
                          }
                        }
                        return Expanded(flex: 2, child: Text(cM > 0 ? '${cO.toStringAsFixed(0)}/${cM.toStringAsFixed(0)}' : '-', style: TextStyle(fontSize: denseFont - 0.3, fontWeight: FontWeight.w700, color: const Color(0xFF0F172A)), textAlign: TextAlign.center));
                      }),
                      if (showMaxObt) ...[
                        Expanded(child: Text(sumMax > 0 ? sumMax.toStringAsFixed(0) : '-', style: TextStyle(fontSize: denseFont, fontWeight: FontWeight.w800, color: const Color(0xFF0F172A)), textAlign: TextAlign.center)),
                        Expanded(child: Text(sumMax > 0 ? sumObt.toStringAsFixed(sumObt.truncateToDouble() == sumObt ? 0 : 1) : '-', style: TextStyle(fontSize: denseFont, fontWeight: FontWeight.w800, color: const Color(0xFF0F172A)), textAlign: TextAlign.center)),
                      ],
                      if (showGraceCol) Expanded(child: Text('+${mat['total_grace_marks'] ?? 0}', style: TextStyle(fontSize: denseFont, fontWeight: FontWeight.w800, color: const Color(0xFFB45309)), textAlign: TextAlign.center)),
                      if (showPct) Expanded(child: Text('${res['percentage'] ?? 0}%', style: TextStyle(fontSize: denseFont, fontWeight: FontWeight.w800, color: const Color(0xFF0F172A)), textAlign: TextAlign.center)),
                      if (showGrade) Expanded(child: Text('${res['grade'] ?? '-'}', style: TextStyle(fontSize: denseFont, fontWeight: FontWeight.w800, color: const Color(0xFF0F172A)), textAlign: TextAlign.center)),
                      if (showGp) SizedBox(width: 34, child: Text('${res['cgpa'] ?? '-'}', style: TextStyle(fontSize: denseFont, fontWeight: FontWeight.w800, color: const Color(0xFF0F172A)), textAlign: TextAlign.center)),
                    ],
                  ),
                );
              }),
          ],
        ),
      );
    } else if (type.startsWith('summary_')) {
      final lbl = '${props['label'] ?? component['title'] ?? 'Metric'}';
      final rawVal = _resolveText();
      final unit = '${props['unit'] ?? ''}'.trim();
      final val = (unit.isNotEmpty && rawVal != '-') ? '$rawVal$unit' : rawVal;
      final IconData iconData = type == 'summary_percentage'
          ? Icons.pie_chart_rounded
          : type == 'summary_gpa'
              ? Icons.workspace_premium_rounded
              : type == 'summary_result_status'
                  ? Icons.check_circle_rounded
                  : Icons.emoji_events_rounded;
      body = Container(
        decoration: BoxDecoration(
          color: bgCol,
          borderRadius: BorderRadius.circular(bRad),
          border: Border.all(color: bCol, width: bWidth),
          boxShadow: [BoxShadow(color: aCol.withValues(alpha: 0.08), blurRadius: 6, offset: const Offset(0, 2))],
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: aCol.withValues(alpha: 0.14), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: Icon(iconData, color: aCol, size: 19),
            ),
            const SizedBox(width: 9),
            Flexible(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(lbl, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: Color(0xFF475569))),
                  Text(val, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: tCol)),
                ],
              ),
            ),
          ],
        ),
      );
    } else if (type == 'teacher_remarks' || type == 'principal_remarks' || type == 'remarks_box') {
      final heading = '${props['heading'] ?? component['title'] ?? 'Remarks'}';
      final txt = _resolveText();
      body = Container(
        decoration: BoxDecoration(color: bgCol, borderRadius: BorderRadius.circular(bRad), border: Border.all(color: bCol, width: bWidth)),
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(type == 'principal_remarks' ? Icons.verified_user_rounded : Icons.chat_bubble_outline_rounded, size: 13.5, color: const Color(0xFF1D4ED8)),
                const SizedBox(width: 6),
                Expanded(child: Text(heading, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF1E3A8A)))),
              ],
            ),
            const SizedBox(height: 4),
            Expanded(child: Text(txt, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.5, color: tCol, height: 1.3))),
          ],
        ),
      );
    } else if (type == 'signature_block') {
      final showParent = props['show_parent_signature'] == true;
      body = Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          _sigCol('${props['left_label'] ?? 'Class Teacher'}', aCol),
          if (props['center_seal'] != false)
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: aCol.withValues(alpha: 0.05),
                border: Border.all(color: aCol, width: 2.0),
              ),
              padding: const EdgeInsets.all(4),
              child: Container(
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: aCol.withValues(alpha: 0.65), width: 1.0)),
                alignment: Alignment.center,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.shield_outlined, size: 15, color: aCol),
                    const SizedBox(height: 1),
                    Text(
                      '${institute['name'] ?? 'OFFICIAL'}'.split(' ').first.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 7.2, fontWeight: FontWeight.w800, color: aCol, letterSpacing: 0.5),
                    ),
                    Text('VERIFIED', style: TextStyle(fontSize: 6.0, fontWeight: FontWeight.w700, color: aCol.withValues(alpha: 0.85))),
                  ],
                ),
              ),
            ),
          _sigCol('${props['right_label'] ?? 'Principal'}', aCol),
          if (showParent) _sigCol('${props['parent_label'] ?? 'Parent / Guardian'}', aCol),
        ],
      );
    } else if (type == 'chart_subject_bar') {
      final rows = (mat['rows'] as List? ?? []).whereType<Map>().take(7).toList();
      body = Container(
        decoration: BoxDecoration(color: bgCol, borderRadius: BorderRadius.circular(bRad), border: Border.all(color: bCol, width: bWidth)),
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${props['chart_title'] ?? 'Subject Performance Comparison'}', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: tCol)),
            const SizedBox(height: 8),
            Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('No subject marks available for chart preview', style: TextStyle(fontSize: 10)))
                  : BarChart(
                      BarChartData(
                        maxY: 100,
                        barGroups: List.generate(rows.length, (i) {
                          final pct = double.tryParse('${rows[i]['percentage'] ?? 0}') ?? 0;
                          final avg = double.tryParse('${rows[i]['class_avg_pct'] ?? pct}') ?? pct;
                          final highest = double.tryParse('${rows[i]['class_highest_pct'] ?? pct}') ?? pct;
                          return BarChartGroupData(x: i, barRods: [
                            if (props['show_highest'] != false) BarChartRodData(toY: highest, color: Theme.of(context).colorScheme.primary, width: 8),
                            if (props['show_average'] != false) BarChartRodData(toY: avg, color: Colors.amber, width: 8),
                            BarChartRodData(toY: pct, color: pCol, width: 10),
                          ]);
                        }),
                        titlesData: FlTitlesData(
                          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              getTitlesWidget: (v, _) {
                                final idx = v.toInt();
                                if (idx < 0 || idx >= rows.length) return const SizedBox.shrink();
                                return Text('${rows[idx]['subject_name']}'.substring(0, ('${rows[idx]['subject_name']}'.length).clamp(0, 6)), style: const TextStyle(fontSize: 8, color: Colors.black87));
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      );
    } else if (type == 'co_scholastic_table') {
      final hdrCol = _hex(style['header_color'], pCol);
      final traitsRaw = (props['traits'] as List? ?? []);
      final traits = traitsRaw.isNotEmpty
          ? traitsRaw.whereType<Map>().toList()
          : const [
              {'name': 'Work Education', 'grade': 'A'},
              {'name': 'Art & Creative Education', 'grade': 'A'},
              {'name': 'Health & Physical Education', 'grade': 'A'},
              {'name': 'Discipline & Punctuality', 'grade': 'A'},
            ];
      body = Container(
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(bRad), border: Border.all(color: bCol, width: bWidth)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: hdrCol,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Text('${props['heading'] ?? 'PART II : CO-SCHOLASTIC AREAS'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 8.8, fontWeight: FontWeight.w700, color: Colors.white)),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: List.generate((traits.length / 2).ceil(), (rIdx) {
                    final i1 = rIdx * 2;
                    final i2 = i1 + 1;
                    final t1 = traits[i1];
                    final t2 = i2 < traits.length ? traits[i2] : null;
                    return Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Expanded(child: Text('${t1['name'] ?? '-'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 8.6, color: Color(0xFF1E293B), fontWeight: FontWeight.w600))),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(color: hdrCol.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(4)),
                                child: Text('${t1['grade'] ?? 'A'}', style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: hdrCol)),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: t2 == null
                              ? const SizedBox.shrink()
                              : Row(
                                  children: [
                                    Expanded(child: Text('${t2['name'] ?? '-'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 8.6, color: Color(0xFF1E293B), fontWeight: FontWeight.w600))),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                      decoration: BoxDecoration(color: hdrCol.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(4)),
                                      child: Text('${t2['grade'] ?? 'A'}', style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: hdrCol)),
                                    ),
                                  ],
                                ),
                        ),
                      ],
                    );
                  }),
                ),
              ),
            ),
          ],
        ),
      );
    } else if (type == 'attendance_card') {
      final hdrCol = _hex(style['header_color'], pCol);
      final att = detail['attendance'] is Map ? Map<String, dynamic>.from(detail['attendance'] as Map) : const <String, dynamic>{};
      final tot = '${att['total_days'] ?? '-'}';
      final pres = '${att['present_days'] ?? '-'}';
      final abs = '${att['absent_days'] ?? '-'}';
      final pct = '${att['percentage'] ?? res['attendance_pct'] ?? '-'}%';
      body = Container(
        decoration: BoxDecoration(color: bgCol, borderRadius: BorderRadius.circular(bRad), border: Border.all(color: bCol, width: bWidth)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: hdrCol,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Text('${props['heading'] ?? 'ATTENDANCE & PROMOTION RECORD'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 8.8, fontWeight: FontWeight.w700, color: Colors.white)),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    if (props['show_working'] != false) _attRow('Working Days', tot),
                    if (props['show_present'] != false) _attRow('Present Days', pres),
                    if (props['show_absent'] != false) _attRow('Days Absent', abs),
                    _attRow('Attendance %', pct, bold: true, valColor: hdrCol),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    } else if (type == 'grading_scale_table') {
      final hdrCol = _hex(style['header_color'], pCol);
      final isCbcs = '${props['preset'] ?? ''}' == 'CBCS_10';
      final scaleItems = isCbcs
          ? const ['O (90-100): 10', 'A+ (80-89): 9', 'A (70-79): 8', 'B+ (60-69): 7', 'B (50-59): 6', 'C (40-49): 5', 'F (<40): 0']
          : const ['A1: 91-100', 'A2: 81-90', 'B1: 71-80', 'B2: 61-70', 'C1: 51-60', 'C2: 41-50', 'D: 33-40 | E: <33'];
      body = Container(
        decoration: BoxDecoration(color: bgCol, borderRadius: BorderRadius.circular(bRad), border: Border.all(color: bCol, width: bWidth)),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Container(
              width: 155,
              height: double.infinity,
              color: hdrCol,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              alignment: Alignment.centerLeft,
              child: Text('${props['heading'] ?? 'Grading Scale Key'}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 8.5, fontWeight: FontWeight.w700)),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 3,
                  alignment: WrapAlignment.spaceEvenly,
                  children: scaleItems.map((it) => Text(it, style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)))).toList(),
                ),
              ),
            ),
          ],
        ),
      );
    } else if (type == 'verification_qr') {
      body = Center(child: QrImageView(data: _resolveText(), padding: EdgeInsets.zero));
    } else if (type == 'barcode') {
      body = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: Colors.white, border: Border.all(color: bCol)),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: List.generate(22, (i) => Container(width: i.isEven ? 2.5 : 1.2, color: Colors.black87)),
              ),
            ),
            Text(_resolveText(), style: const TextStyle(fontSize: 8, letterSpacing: 1.5, color: Colors.black87)),
          ],
        ),
      );
    } else if (type == 'divider') {
      body = Center(child: Container(height: bWidth.clamp(1, 6), color: bCol));
    } else {
      final fs = (style['font_size'] as num?)?.toDouble() ?? 11.0;
      final fw = style['font_weight'] == 'bold' ? FontWeight.w700 : FontWeight.w400;
      final ital = style['italic'] == true ? FontStyle.italic : FontStyle.normal;
      final dec = style['underline'] == true ? TextDecoration.underline : TextDecoration.none;
      final alignStr = '${style['align'] ?? 'left'}';
      final tAlign = alignStr == 'center' ? TextAlign.center : (alignStr == 'right' ? TextAlign.right : TextAlign.left);

      body = Container(
        decoration: BoxDecoration(
          color: bgCol,
          borderRadius: BorderRadius.circular(bRad),
          border: bWidth > 0 ? Border.all(color: bCol, width: bWidth) : null,
        ),
        padding: EdgeInsets.all((style['padding'] as num?)?.toDouble() ?? 6),
        alignment: alignStr == 'center' ? Alignment.center : (alignStr == 'right' ? Alignment.centerRight : Alignment.centerLeft),
        child: isEditingInline && inlineController != null
            ? TextField(
                controller: inlineController,
                autofocus: true,
                maxLines: null,
                onSubmitted: (_) => onInlineSubmit?.call(),
                style: TextStyle(fontSize: fs, fontWeight: fw, fontStyle: ital, decoration: dec, color: tCol),
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  fillColor: Colors.transparent,
                  contentPadding: EdgeInsets.zero,
                ),
              )
            : Text(
                _resolveText(),
                textAlign: tAlign,
                style: TextStyle(fontSize: fs, fontWeight: fw, fontStyle: ital, decoration: dec, color: tCol, height: (style['line_height'] as num?)?.toDouble() ?? 1.25),
              ),
      );
    }

    return Opacity(opacity: opacity, child: body);
  }

  Widget _attRow(String label, String val, {bool bold = false, Color valColor = const Color(0xFF0F172A)}) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(fontSize: 8.6, fontWeight: bold ? FontWeight.w700 : FontWeight.w500, color: const Color(0xFF475569))),
          Text(val, style: TextStyle(fontSize: 8.8, fontWeight: FontWeight.w700, color: valColor)),
        ],
      );

  Widget _photoPlaceholder(String type) => Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(type == 'student_photo' ? Icons.person_rounded : Icons.image_outlined, size: 36, color: Colors.black38),
            Text(type == 'student_photo' ? 'Photo' : 'Logo', style: const TextStyle(fontSize: 9, color: Colors.black45)),
          ],
        ),
      );

  Widget _kvRow(String k1, String v1, String k2, String v2, Color tCol) {
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Text('$k1 ', style: const TextStyle(fontSize: 9.5, color: Colors.black54, fontWeight: FontWeight.w600)),
              Expanded(child: Text(v1, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.5, color: tCol, fontWeight: FontWeight.w700))),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Row(
            children: [
              Text('$k2 ', style: const TextStyle(fontSize: 9.5, color: Colors.black54, fontWeight: FontWeight.w600)),
              Expanded(child: Text(v2, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.5, color: tCol, fontWeight: FontWeight.w700))),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sigCol(String label, Color accent) => Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          const SizedBox(
            width: 118,
            height: 24,
            child: CustomPaint(painter: _SignatureFlourishPainter(color: Color(0xFF334155))),
          ),
          Container(width: 120, height: 1.1, color: const Color(0xFF475569)),
          const SizedBox(height: 4),
          Text(label, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
        ],
      );
}

/// Sleek double-wave institutional banner ribbon matching the reference studio design.
class _WaveRibbonBannerPainter extends CustomPainter {
  final Color primaryColor;
  final Color accentColor;
  const _WaveRibbonBannerPainter({required this.primaryColor, required this.accentColor});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Soft sky translucent backdrop wave on top-left
    final skyPaint = Paint()..color = primaryColor.withValues(alpha: 0.14);
    final skyLeft = Path()
      ..moveTo(0, 0)
      ..lineTo(w * 0.42, 0)
      ..quadraticBezierTo(w * 0.22, h * 0.22, 0, h * 0.88)
      ..close();
    canvas.drawPath(skyLeft, skyPaint);

    // Deep primary wave top-left
    final deepLeftPaint = Paint()
      ..shader = LinearGradient(
        colors: [primaryColor, Color.lerp(primaryColor, accentColor, 0.25) ?? primaryColor],
      ).createShader(Rect.fromLTWH(0, 0, w * 0.35, h));
    final deepLeft = Path()
      ..moveTo(0, 0)
      ..lineTo(w * 0.31, 0)
      ..quadraticBezierTo(w * 0.16, h * 0.32, 0, h * 0.62)
      ..close();
    canvas.drawPath(deepLeft, deepLeftPaint);

    // Golden/Amber sweeping ribbon edge on top-left
    final goldPaint = Paint()
      ..color = accentColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2;
    final goldArcLeft = Path()
      ..moveTo(0, h * 0.68)
      ..quadraticBezierTo(w * 0.18, h * 0.35, w * 0.34, 0);
    canvas.drawPath(goldArcLeft, goldPaint);

    // Top-right sweeping wave + gold underline
    final deepRight = Path()
      ..moveTo(w * 0.68, 0)
      ..lineTo(w, 0)
      ..lineTo(w, h * 0.62)
      ..quadraticBezierTo(w * 0.86, h * 0.24, w * 0.68, 0)
      ..close();
    canvas.drawPath(deepRight, Paint()..color = primaryColor.withValues(alpha: 0.90));

    final goldArcRight = Path()
      ..moveTo(w * 0.64, 0)
      ..quadraticBezierTo(w * 0.84, h * 0.28, w, h * 0.70);
    canvas.drawPath(goldArcRight, goldPaint);
  }

  @override
  bool shouldRepaint(covariant _WaveRibbonBannerPainter oldDelegate) =>
      oldDelegate.primaryColor != primaryColor || oldDelegate.accentColor != accentColor;
}

/// Renders a crisp double-wave footer ribbon at the bottom of Report Cards.
class StudioWavePageFooterPainter extends CustomPainter {
  final Color primaryColor;
  final Color accentColor;
  const StudioWavePageFooterPainter({required this.primaryColor, required this.accentColor});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final gold = Paint()
      ..color = accentColor.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0;
    final ribbon = Path()
      ..moveTo(0, h * 0.42)
      ..cubicTo(w * 0.28, h * 0.95, w * 0.68, h * 0.05, w, h * 0.48);
    canvas.drawPath(ribbon, gold);

    final wave = Path()
      ..moveTo(0, h * 0.60)
      ..cubicTo(w * 0.30, h, w * 0.68, h * 0.18, w, h * 0.54)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(wave, Paint()..color = primaryColor);
  }

  @override
  bool shouldRepaint(covariant StudioWavePageFooterPainter oldDelegate) =>
      oldDelegate.primaryColor != primaryColor || oldDelegate.accentColor != accentColor;
}

class _SignatureFlourishPainter extends CustomPainter {
  final Color color;
  const _SignatureFlourishPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    final path = Path()
      ..moveTo(14, size.height * 0.78)
      ..cubicTo(size.width * 0.22, size.height * 0.10, size.width * 0.34, size.height * 0.95, size.width * 0.48, size.height * 0.45)
      ..cubicTo(size.width * 0.56, size.height * 0.22, size.width * 0.66, size.height * 0.82, size.width * 0.88, size.height * 0.55);
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
