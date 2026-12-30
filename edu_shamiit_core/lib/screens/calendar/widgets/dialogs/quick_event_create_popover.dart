import 'dart:async';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/theme/responsive_dialog_padding.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import '../../../classes/services/academic_lookup_helper.dart';
import '../../../../utils/date_formatter.dart';

class QuickEventCreatePopover extends StatefulWidget {
  final DateTime selectedDate;
  final int hour;
  final FutureOr<dynamic> Function(
      String title, String type, DateTime start, DateTime end) onSave;
  final VoidCallback onMoreOptions;

  const QuickEventCreatePopover({
    super.key,
    required this.selectedDate,
    required this.hour,
    required this.onSave,
    required this.onMoreOptions,
  });

  @override
  State<QuickEventCreatePopover> createState() =>
      _QuickEventCreatePopoverState();
}

class _QuickEventCreatePopoverState extends State<QuickEventCreatePopover> {
  final _titleController = TextEditingController();
  String _selectedType = 'Meeting';
  List<Map<String, dynamic>> _categories = [];
  bool _isSaving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _fetchCategories();
  }

  Future<void> _fetchCategories() async {
    try {
      final items = await AcademicLookupHelper.instance
          .getActiveLookup('CALENDAR_CATEGORY', forceRefresh: true);
      if (items.isNotEmpty && mounted) {
        final loaded = items
            .map((i) => {'code': i.code, 'name': i.label, 'label': i.label})
            .toList();
        setState(() {
          _categories = loaded;
          final curLower = _selectedType.toLowerCase();
          final hasMatch = loaded.any((c) =>
              (c['name']?.toString().toLowerCase() == curLower) ||
              (c['code']?.toString().toLowerCase() == curLower));
          if (!hasMatch && loaded.isNotEmpty) {
            _selectedType = loaded.first['name']?.toString() ?? _selectedType;
          }
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primaryColor = theme.primaryColor;

    final start = DateTime(widget.selectedDate.year, widget.selectedDate.month,
        widget.selectedDate.day, widget.hour, 0);
    final end = start.add(const Duration(hours: 1));

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
      ),
      insetPadding: const ResponsiveInsetPadding(),
      child: Container(
        constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width < 600
                ? MediaQuery.sizeOf(context).width - 32
                : 360),
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.add_circle_outline_rounded,
                      color: primaryColor, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    'New Schedule',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: Icon(Icons.close_rounded,
                        size: 18,
                        color: isDark
                            ? const Color(0xFF94A3B8)
                            : const Color(0xFF64748B)),
                    onPressed: () => Navigator.pop(context),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Title
              TextField(
                controller: _titleController,
                autofocus: true,
                style: TextStyle(
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                    fontSize: 14),
                cursorColor: primaryColor,
                decoration: InputDecoration(
                  hintText: 'Add title (e.g. Team Meeting)',
                  hintStyle: TextStyle(
                      color: isDark
                          ? const Color(0xFF64748B)
                          : const Color(0xFF94A3B8),
                      fontSize: 14),
                  filled: true,
                  fillColor: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(
                        color: isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFE2E8F0)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(
                        color: isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFE2E8F0)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: primaryColor, width: 1.5),
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
              ),
              const SizedBox(height: 12),

              // Time & Date summary
              Row(
                children: [
                  Icon(Icons.access_time_rounded,
                      size: 16,
                      color: isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${DateFormatter.formatWallShortDate(start)} • ${DateFormatter.formatWallTime(start)} – ${DateFormatter.formatWallTime(end)}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: isDark
                            ? const Color(0xFFCBD5E1)
                            : const Color(0xFF334155),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Type selector
              Builder(
                builder: (context) {
                  final List<Map<String, dynamic>> list = _categories.isNotEmpty
                      ? _categories
                      : (ApiService.isPlatformMode
                          ? const [
                              {'code': 'meeting', 'name': 'Partner Meeting', 'label': 'Partner Meeting'},
                              {'code': 'onboarding', 'name': 'Institute Onboarding', 'label': 'Institute Onboarding'},
                              {'code': 'operations', 'name': 'Partner Operations', 'label': 'Partner Operations'},
                              {'code': 'review', 'name': 'Partner Business Review', 'label': 'Partner Business Review'},
                              {'code': 'billing', 'name': 'Billing & Renewal', 'label': 'Billing & Renewal'},
                              {'code': 'support', 'name': 'SLA & Support Escalation', 'label': 'SLA & Support Escalation'},
                              {'code': 'demo', 'name': 'Product Demo / Sales', 'label': 'Product Demo / Sales'},
                              {'code': 'training', 'name': 'Enablement & Training', 'label': 'Enablement & Training'},
                              {'code': 'compliance', 'name': 'DPDP & Compliance Audit', 'label': 'DPDP & Compliance Audit'},
                              {'code': 'release', 'name': 'Platform Release', 'label': 'Platform Release'},
                              {'code': 'maintenance', 'name': 'Maintenance Window', 'label': 'Maintenance Window'},
                              {'code': 'task', 'name': 'Action Task', 'label': 'Action Task'},
                              {'code': 'event', 'name': 'Partner Event', 'label': 'Partner Event'},
                              {'code': 'reminder', 'name': 'Follow-up Reminder', 'label': 'Follow-up Reminder'},
                              {'code': 'holiday', 'name': 'Company Holiday', 'label': 'Company Holiday'},
                              {'code': 'personal', 'name': 'Personal', 'label': 'Personal'},
                            ]
                          : const [
                              {'name': 'Academic', 'label': 'Academic'},
                              {'name': 'Event', 'label': 'Event'},
                              {'name': 'Holiday', 'label': 'Holiday'},
                              {'name': 'Meeting', 'label': 'Meeting'},
                              {'name': 'Examination', 'label': 'Examination'},
                              {'name': 'Reminder', 'label': 'Reminder'},
                              {'name': 'Personal', 'label': 'Personal'},
                              {'name': 'Task', 'label': 'Task'},
                              {'name': 'Class', 'label': 'Class'},
                              {'name': 'Training', 'label': 'Training'},
                              {'name': 'Trip', 'label': 'Trip (Transport)'},
                              {'name': 'Leave', 'label': 'Leave'},
                              {'name': 'General', 'label': 'General'},
                              {'name': 'Sports', 'label': 'Sports'},
                              {'name': 'Anniversary', 'label': 'Anniversary'},
                            ]);
                  final map = <String, String>{};
                  for (final c in list) {
                    final name =
                        c['name']?.toString() ?? c['label']?.toString() ?? '';
                    final label = c['label']?.toString() ?? name;
                    if (name.isNotEmpty) map[name] = label;
                  }
                  String current = _selectedType;
                  String match = map.keys.firstWhere(
                      (k) => k.toLowerCase() == current.toLowerCase(),
                      orElse: () => '');
                  if (match.isEmpty) {
                    for (final c in list) {
                      if ((c['code']?.toString() ?? '').toLowerCase() ==
                          current.toLowerCase()) {
                        match = c['name']?.toString() ?? '';
                        break;
                      }
                    }
                  }
                  if (match.isNotEmpty) {
                    current = match;
                  } else if (map.isNotEmpty) {
                    current = map.keys.first;
                  } else {
                    map[current] = current;
                  }
                  return AppSearchableDropdownFormField<String>.fromMenuItems(
                    key: ValueKey('quick_type_$current'),
                    initialValue: current,
                    dropdownColor:
                        isDark ? const Color(0xFF1E293B) : Colors.white,
                    iconEnabledColor: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B),
                    style: TextStyle(
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                        fontSize: 14),
                    decoration: InputDecoration(
                      labelText: 'Schedule Type',
                      labelStyle: TextStyle(
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                          fontSize: 13),
                      floatingLabelStyle: TextStyle(
                          color: primaryColor,
                          fontSize: 13,
                          fontWeight: FontWeight.w600),
                      filled: true,
                      fillColor: isDark
                          ? const Color(0xFF0F172A)
                          : const Color(0xFFF8FAFC),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(
                            color: isDark
                                ? const Color(0xFF334155)
                                : const Color(0xFFE2E8F0)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(
                            color: isDark
                                ? const Color(0xFF334155)
                                : const Color(0xFFE2E8F0)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: primaryColor, width: 1.5),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                    ),
                    items: map.entries
                        .map((e) => DropdownMenuItem(
                              value: e.key,
                              child: Text(
                                e.value,
                                style: TextStyle(
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A)),
                              ),
                            ))
                        .toList(),
                    onChanged: (val) {
                      if (val != null) setState(() => _selectedType = val);
                    },
                  );
                },
              ),
              const SizedBox(height: 16),

              if (_errorText != null) ...[
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: const Color(0xFFEF4444).withValues(alpha: 0.4)),
                  ),
                  child: Text(
                    _errorText!,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFEF4444),
                    ),
                  ),
                ),
              ],

              // Actions
              Row(
                children: [
                  TextButton(
                    onPressed: _isSaving
                        ? null
                        : () {
                            Navigator.pop(context);
                            widget.onMoreOptions();
                          },
                    child: Text(
                      'More Options',
                      style: TextStyle(
                          fontWeight: FontWeight.w700, color: primaryColor),
                    ),
                  ),
                  const Spacer(),
                  ElevatedButton(
                    onPressed: _isSaving
                        ? null
                        : () async {
                            final title = _titleController.text.trim();
                            if (title.isEmpty) {
                              setState(() =>
                                  _errorText = 'Please enter a schedule title');
                              return;
                            }
                            setState(() {
                              _isSaving = true;
                              _errorText = null;
                            });
                            try {
                              final navigator = Navigator.of(context);
                              final result = await widget.onSave(
                                  title, _selectedType, start, end);
                              if (!mounted) return;
                              if (result is Map && result['success'] == false) {
                                setState(() {
                                  _isSaving = false;
                                  _errorText = (result['error'] ??
                                          'Failed to save schedule')
                                      .toString();
                                });
                                return;
                              }
                              navigator.pop();
                            } catch (e) {
                              if (!mounted) return;
                              setState(() {
                                _isSaving = false;
                                _errorText = e
                                    .toString()
                                    .replaceFirst('Exception: ', '');
                              });
                            }
                          },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: primaryColor,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                    child: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Save',
                            style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
