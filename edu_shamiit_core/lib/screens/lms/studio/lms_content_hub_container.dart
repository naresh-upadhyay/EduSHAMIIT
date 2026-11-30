import 'package:flutter/material.dart';
import '../widgets/lms_palette.dart';
import 'lms_content_library_view.dart';
import 'lms_paper_builder_view.dart';
import 'lms_question_bank_view.dart';

/// Unified Content Management Hub matching Screenshots 1, 3, and 4:
/// Sub-tabs: [Content Library] | [Question Bank] | [Paper / Quiz Builder]
class StudioContentLibraryQbPaperHub extends StatefulWidget {
  final Map<String, dynamic> filters;
  final String courseRoutePrefix;
  final int initialHubMode; // 0: Content Library, 1: Question Bank, 2: Paper / Quiz Builder
  final VoidCallback? onDataChanged;

  const StudioContentLibraryQbPaperHub({
    super.key,
    required this.filters,
    this.courseRoutePrefix = '/teacher/lms/courses',
    this.initialHubMode = 0,
    this.onDataChanged,
  });

  @override
  State<StudioContentLibraryQbPaperHub> createState() => _StudioContentLibraryQbPaperHubState();
}

class _StudioContentLibraryQbPaperHubState extends State<StudioContentLibraryQbPaperHub> {
  late int _hubMode;

  @override
  void initState() {
    super.initState();
    _hubMode = widget.initialHubMode.clamp(0, 2);
  }

  @override
  void didUpdateWidget(covariant StudioContentLibraryQbPaperHub oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialHubMode != widget.initialHubMode) {
      _hubMode = widget.initialHubMode.clamp(0, 2);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    const tabs = [
      (Icons.folder_copy_outlined, 'Content Library'),
      (Icons.quiz_outlined, 'Question Bank'),
      (Icons.design_services_outlined, 'Paper / Quiz Builder'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: tabs.asMap().entries.map((e) {
            final idx = e.key;
            final t = e.value;
            final active = _hubMode == idx;
            return InkWell(
              onTap: () => setState(() => _hubMode = idx),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: active ? p.primary : p.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: active ? p.primary : p.border),
                  boxShadow: active
                      ? [BoxShadow(color: p.primary.withValues(alpha: 0.25), blurRadius: 8, offset: const Offset(0, 2))]
                      : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(t.$1, size: 17, color: active ? Colors.white : p.primary),
                    const SizedBox(width: 8),
                    Text(
                      t.$2,
                      style: TextStyle(color: active ? Colors.white : p.text, fontWeight: FontWeight.w800, fontSize: 13),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 14),
        if (_hubMode == 0)
          StudioContentLibraryV2View(
            filters: widget.filters,
            courseRoutePrefix: widget.courseRoutePrefix,
            onDataChanged: widget.onDataChanged,
          )
        else if (_hubMode == 1)
          StudioQuestionBankV2View(
            filters: widget.filters,
            onDataChanged: widget.onDataChanged,
          )
        else
          StudioPaperQuizBuilderView(
            filters: widget.filters,
            onDataChanged: widget.onDataChanged,
          ),
      ],
    );
  }
}
