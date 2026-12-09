import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import '../models/broadcast_models.dart';
import '../providers/broadcast_provider.dart';

class ScheduleBroadcastDialog extends StatefulWidget {
  final BroadcastProvider provider;
  final ScheduledBroadcastItem? existing;

  const ScheduleBroadcastDialog({
    super.key,
    required this.provider,
    this.existing,
  });

  @override
  State<ScheduleBroadcastDialog> createState() =>
      _ScheduleBroadcastDialogState();
}

class _ScheduleBroadcastDialogState extends State<ScheduleBroadcastDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _descController;
  late final TextEditingController _classSubjectController;
  late DateTime _selectedDate;
  late TimeOfDay _selectedTime;
  late String _selectedPlatform;
  late String _selectedPrivacy;
  late String _selectedQuality;
  String? _selectedSessionId;
  bool _isSubmitting = false;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _titleController = TextEditingController(text: e?.title ?? '');
    _descController = TextEditingController(text: e?.description ?? '');
    _classSubjectController = TextEditingController(
      text: (e?.classSubject != null && e!.classSubject.isNotEmpty)
          ? e.classSubject
          : 'Class 10 - Mathematics',
    );
    DateTime parsed = DateTime.now().add(const Duration(days: 1));
    if (e?.scheduledIso != null && e!.scheduledIso!.isNotEmpty) {
      final dt = DateTime.tryParse(e.scheduledIso!);
      if (dt != null) parsed = dt.toLocal();
    }
    _selectedDate = parsed;
    _selectedTime = e != null
        ? TimeOfDay(hour: parsed.hour, minute: parsed.minute)
        : const TimeOfDay(hour: 10, minute: 0);
    _selectedPlatform = e?.platform ?? 'youtube';
    _selectedPrivacy = e?.privacy ?? 'Public';
    _selectedQuality = e?.quality ?? '1080p (Full HD)';
    _selectedSessionId = e?.sessionId;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    _classSubjectController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSubmitting = true);
    final dt = DateTime(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day,
      _selectedTime.hour,
      _selectedTime.minute,
    );

    bool success;
    if (_isEdit) {
      success = await widget.provider.updateScheduledBroadcast(
        widget.existing!.id,
        title: _titleController.text.trim(),
        description: _descController.text.trim(),
        classSubject: _classSubjectController.text.trim(),
        scheduledTime: dt.toIso8601String(),
        platform: _selectedPlatform,
        privacy: _selectedPrivacy,
        quality: _selectedQuality,
      );
    } else {
      success = await widget.provider.scheduleBroadcast(
        title: _titleController.text.trim(),
        description: _descController.text.trim(),
        classSubject: _classSubjectController.text.trim(),
        scheduledTime: dt.toIso8601String(),
        platform: _selectedPlatform,
        privacy: _selectedPrivacy,
        quality: _selectedQuality,
        sessionId: _selectedSessionId,
      );
    }

    if (mounted) {
      setState(() => _isSubmitting = false);
      if (success) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isEdit
                ? 'Scheduled broadcast updated!'
                : 'Broadcast scheduled successfully!'),
            backgroundColor: const Color(0xFF16A34A),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to save scheduled broadcast.'),
            backgroundColor: Color(0xFFDC2626),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sessions = widget.provider.overview?.liveSessions ?? [];

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Row(
                          children: [
                            Icon(Icons.calendar_month,
                                color: theme.colorScheme.primary),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                _isEdit
                                    ? 'Edit Scheduled Broadcast'
                                    : 'Schedule Live Broadcast',
                                style: const TextStyle(
                                    fontSize: 18, fontWeight: FontWeight.bold),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const Divider(height: 24),
                  if (!_isEdit && sessions.isNotEmpty) ...[
                    const Text('Link Existing Live Class (Optional)',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
                    const SizedBox(height: 6),
                    AppSearchableDropdownFormField<String>.fromMenuItems(
                      initialValue:
                          (_selectedSessionId != null &&
                                  sessions.any((s) => s.id == _selectedSessionId))
                              ? _selectedSessionId
                              : '__none__',
                      items: [
                        const DropdownMenuItem<String>(
                          value: '__none__',
                          child: Text('Standalone Broadcast'),
                        ),
                        ...sessions.map(
                          (s) => DropdownMenuItem<String>(
                            value: s.id,
                            child: Text(s.displayLabel,
                                overflow: TextOverflow.ellipsis),
                          ),
                        ),
                      ],
                      onChanged: (v) {
                        setState(() {
                          _selectedSessionId = v == '__none__' ? null : v;
                          final s = sessions
                              .where((x) => x.id == _selectedSessionId)
                              .firstOrNull;
                          if (s != null) {
                            if (_titleController.text.trim().isEmpty) {
                              _titleController.text = s.title;
                            }
                            if (s.subject.isNotEmpty) {
                              _classSubjectController.text =
                                  s.className.isNotEmpty
                                      ? '${s.className} - ${s.subject}'
                                      : s.subject;
                            }
                          }
                        });
                      },
                      decoration: InputDecoration(
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  const Text('Stream Title *',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _titleController,
                    decoration: InputDecoration(
                      hintText:
                          'e.g. Class 10 - Mathematics: Quadratic Equations',
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'Title is required'
                        : null,
                  ),
                  const SizedBox(height: 14),
                  const Text('Class & Subject *',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _classSubjectController,
                    decoration: InputDecoration(
                      hintText: 'e.g. Class 10 - A : Mathematics',
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'Class/Subject required'
                        : null,
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Date',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 13)),
                            const SizedBox(height: 6),
                            InkWell(
                              onTap: () async {
                                final d = await showDatePicker(
                                  context: context,
                                  initialDate: _selectedDate,
                                  firstDate: DateTime.now()
                                      .subtract(const Duration(days: 1)),
                                  lastDate: DateTime.now()
                                      .add(const Duration(days: 365)),
                                );
                                if (d != null) {
                                  setState(() => _selectedDate = d);
                                }
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  border: Border.all(
                                      color: theme.colorScheme.outlineVariant),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                        '${_selectedDate.day.toString().padLeft(2, '0')}/${_selectedDate.month.toString().padLeft(2, '0')}/${_selectedDate.year}'),
                                    const Icon(Icons.calendar_today,
                                        size: 16, color: Colors.grey),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Time',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 13)),
                            const SizedBox(height: 6),
                            InkWell(
                              onTap: () async {
                                final t = await showTimePicker(
                                  context: context,
                                  initialTime: _selectedTime,
                                );
                                if (t != null) {
                                  setState(() => _selectedTime = t);
                                }
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  border: Border.all(
                                      color: theme.colorScheme.outlineVariant),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(_selectedTime.format(context)),
                                    const Icon(Icons.access_time,
                                        size: 16, color: Colors.grey),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Platform',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 13)),
                            const SizedBox(height: 6),
                            AppSearchableDropdownFormField<String>.fromMenuItems(
                              initialValue: _selectedPlatform,
                              items: const [
                                DropdownMenuItem(
                                    value: 'youtube',
                                    child: Text('YouTube Live')),
                                DropdownMenuItem(
                                    value: 'facebook',
                                    child: Text('Facebook Live')),
                                DropdownMenuItem(
                                    value: 'teams',
                                    child: Text('Microsoft Teams')),
                                DropdownMenuItem(
                                    value: 'zoom', child: Text('Zoom Webinar')),
                                DropdownMenuItem(
                                    value: 'custom_rtmp',
                                    child: Text('Custom RTMP')),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _selectedPlatform = v);
                                }
                              },
                              decoration: InputDecoration(
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8)),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Privacy',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 13)),
                            const SizedBox(height: 6),
                            AppSearchableDropdownFormField<String>.fromMenuItems(
                              initialValue: _selectedPrivacy,
                              items: const [
                                DropdownMenuItem(
                                    value: 'Public', child: Text('Public')),
                                DropdownMenuItem(
                                    value: 'Unlisted', child: Text('Unlisted')),
                                DropdownMenuItem(
                                    value: 'Private', child: Text('Private')),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _selectedPrivacy = v);
                                }
                              },
                              decoration: InputDecoration(
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8)),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text('Stream Quality',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 6),
                  AppSearchableDropdownFormField<String>.fromMenuItems(
                    initialValue: _selectedQuality,
                    items: const [
                      DropdownMenuItem(
                          value: '1080p (Full HD)',
                          child: Text('1080p (Full HD)')),
                      DropdownMenuItem(
                          value: '720p (HD)', child: Text('720p (HD)')),
                      DropdownMenuItem(
                          value: '480p (SD)', child: Text('480p (SD)')),
                      DropdownMenuItem(
                          value: '4K (Ultra HD)', child: Text('4K (Ultra HD)')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _selectedQuality = v);
                    },
                    decoration: InputDecoration(
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text('Description (Optional)',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _descController,
                    maxLines: 2,
                    decoration: InputDecoration(
                      hintText:
                          'Provide details about topics and prerequisites...',
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 12),
                      ElevatedButton(
                        onPressed: _isSubmitting ? null : _submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: theme.colorScheme.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 12),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                        ),
                        child: _isSubmitting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : Text(_isEdit
                                ? 'Save Changes'
                                : 'Schedule Broadcast'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
