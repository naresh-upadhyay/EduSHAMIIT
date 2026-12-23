import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/config/app_config.dart';
import '../../providers/message_queue_provider.dart';
import '../../services/message_queue_api_service.dart';
import '../../../../../utils/date_formatter.dart';

class ComposeMessageDialog extends ConsumerStatefulWidget {
  final String? initialChannel;
  final String? initialMessageType;

  const ComposeMessageDialog({
    super.key,
    this.initialChannel,
    this.initialMessageType,
  });

  @override
  ConsumerState<ComposeMessageDialog> createState() =>
      _ComposeMessageDialogState();
}

class _ComposeMessageDialogState extends ConsumerState<ComposeMessageDialog> {
  int _step =
      0; // 0: Channel, 1: Audience, 2: Content, 3: Preview & Vars, 4: Delivery Mode

  late String _channel;
  late String _messageType;
  String _audienceType = 'STUDENT';
  String? _targetClass;
  String? _targetSection;
  String? _targetDepartment;
  String? _campusId;
  final Set<String> _selectedUserIds = {};
  List<Map<String, dynamic>> _previewedRecipients = [];
  int _resolvedCount = 0;
  bool _loadingRecipients = false;

  final _titleCtrl = TextEditingController();
  final _subjectCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController();
  final _htmlCtrl = TextEditingController();
  final _deepLinkCtrl = TextEditingController();
  final _rateCtrl = TextEditingController(text: '100');

  String _priority = 'NORMAL';
  String? _selectedTemplateId;
  String _deliveryMode =
      'INSTANT'; // INSTANT, SCHEDULED, RECURRING, DRAFT, AWAITING_APPROVAL
  DateTime _scheduledDate = DateTime.now().add(const Duration(minutes: 30));
  TimeOfDay _scheduledTime = TimeOfDay.now();
  String _recurringFreq = 'WEEKLY';
  final String _rateInterval = 'MINUTE';
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _channel = widget.initialChannel ?? 'EMAIL';
    _messageType = widget.initialMessageType ?? 'GENERAL_BROADCAST';
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _refreshAudiencePreview());
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _subjectCtrl.dispose();
    _bodyCtrl.dispose();
    _htmlCtrl.dispose();
    _deepLinkCtrl.dispose();
    _rateCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshAudiencePreview({String? search}) async {
    setState(() => _loadingRecipients = true);
    try {
      final res = await MessageQueueApiService.instance.previewRecipients({
        'audience_type': _audienceType,
        'channel': _channel,
        if (_selectedUserIds.isNotEmpty)
          'target_user_ids': _selectedUserIds.toList(),
        if (_targetClass != null && _targetClass!.isNotEmpty)
          'target_class': _targetClass,
        if (_targetSection != null && _targetSection!.isNotEmpty)
          'target_section': _targetSection,
        if (_targetDepartment != null && _targetDepartment!.isNotEmpty)
          'target_department': _targetDepartment,
        if (_campusId != null && _campusId!.isNotEmpty) 'campus_id': _campusId,
        if (search != null && search.isNotEmpty) 'search': search,
        'limit': 250,
      });
      if (mounted) {
        setState(() {
          _resolvedCount = (res['total_count'] as num?)?.toInt() ?? 0;
          _previewedRecipients =
              List<Map<String, dynamic>>.from(res['recipients'] ?? []);
          _loadingRecipients = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingRecipients = false);
    }
  }

  int _smsSegments(String body) {
    if (body.isEmpty) return 0;
    final ascii = body.codeUnits.every((c) => c <= 127);
    final limit = ascii ? 160 : 70;
    final concatLimit = ascii ? 153 : 67;
    if (body.length <= limit) return 1;
    return ((body.length + concatLimit - 1) ~/ concatLimit);
  }

  String _renderSamplePreview(String text, Map<String, dynamic>? sample) {
    if (sample == null) return text;
    var out = text;
    final vars = {
      'student_name': sample['full_name'] ?? 'Student',
      'parent_name': sample['parent_name'] ?? sample['full_name'] ?? 'Parent',
      'teacher_name': sample['full_name'] ?? 'Teacher',
      'class_name': sample['class_name'] ?? 'Class 10',
      'section_name': sample['section_name'] ?? 'A',
      'admission_number': sample['admission_number'] ?? 'ADM-001',
      'institution_name': 'EduSHAMIIT Academy',
      'campus_name': 'Main Campus',
      'academic_year': '2026-2027',
      'fee_amount': '4,500.00',
      'due_date': DateFormatter.formatDate(
          DateTime.now().add(const Duration(days: 10))),
      'exam_name': 'Term-1 Examination',
      'result_link': AppConfig.buildPortalUrl('/results'),
    };
    vars.forEach((k, v) {
      out = out.replaceAll('{{$k}}', v.toString());
    });
    return out;
  }

  Future<void> _submit() async {
    if (_titleCtrl.text.trim().isEmpty || _bodyCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Message title and body are required.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final schedDt = DateTime(
        _scheduledDate.year,
        _scheduledDate.month,
        _scheduledDate.day,
        _scheduledTime.hour,
        _scheduledTime.minute,
      );

      if (_deliveryMode == 'RECURRING') {
        final res = await MessageQueueApiService.instance.createSchedule({
          'channel': _channel,
          'message_type': _messageType,
          'title': _titleCtrl.text.trim(),
          'email_subject': _subjectCtrl.text.trim().isEmpty
              ? _titleCtrl.text.trim()
              : _subjectCtrl.text.trim(),
          'message_body': _bodyCtrl.text.trim(),
          if (_htmlCtrl.text.trim().isNotEmpty)
            'html_body': _htmlCtrl.text.trim(),
          'frequency': _recurringFreq,
          'start_at': schedDt.toUtc().toIso8601String(),
          'send_rate': int.tryParse(_rateCtrl.text.trim()) ?? 100,
          'rate_interval': _rateInterval,
          'priority': _priority,
          'audience_filter': {
            'audience_type': _audienceType,
            if (_targetClass != null) 'target_class': _targetClass,
            if (_targetSection != null) 'target_section': _targetSection,
            if (_targetDepartment != null)
              'target_department': _targetDepartment,
            if (_selectedUserIds.isNotEmpty)
              'target_user_ids': _selectedUserIds.toList(),
          },
        });
        if (!mounted) return;
        setState(() => _submitting = false);
        if (res['success'] == true) {
          Navigator.pop(context);
          ref.read(messageQueueProvider.notifier).refreshAll();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Recurring schedule created!'),
                backgroundColor: Color(0xFF10B981)),
          );
        } else {
          setState(() => _error = res['error']?.toString() ??
              'Failed to create recurring schedule');
        }
        return;
      }

      final payload = <String, dynamic>{
        'channel': _channel,
        'message_type': _messageType,
        'message_title': _titleCtrl.text.trim(),
        'email_subject': _subjectCtrl.text.trim().isEmpty
            ? _titleCtrl.text.trim()
            : _subjectCtrl.text.trim(),
        'message_body': _bodyCtrl.text.trim(),
        if (_htmlCtrl.text.trim().isNotEmpty)
          'html_body': _htmlCtrl.text.trim(),
        if (_selectedTemplateId != null) 'template_id': _selectedTemplateId,
        if (_deepLinkCtrl.text.trim().isNotEmpty)
          'deep_link': _deepLinkCtrl.text.trim(),
        if (_campusId != null) 'campus_id': _campusId,
        'audience_type': _audienceType,
        if (_selectedUserIds.isNotEmpty)
          'target_user_ids': _selectedUserIds.toList(),
        if (_targetClass != null) 'target_class': _targetClass,
        if (_targetSection != null) 'target_section': _targetSection,
        if (_targetDepartment != null) 'target_department': _targetDepartment,
        'priority': _priority,
        'schedule_mode': _deliveryMode == 'SCHEDULED' ? 'SCHEDULED' : 'INSTANT',
        if (_deliveryMode == 'SCHEDULED')
          'scheduled_at': schedDt.toUtc().toIso8601String(),
        if (_deliveryMode == 'DRAFT' || _deliveryMode == 'AWAITING_APPROVAL')
          'status': _deliveryMode,
      };

      final res =
          await MessageQueueApiService.instance.enqueueMessages(payload);
      if (!mounted) return;
      setState(() => _submitting = false);
      if (res['success'] == true) {
        Navigator.pop(context);
        ref.read(messageQueueProvider.notifier).refreshAll();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Queued ${res['queued_count'] ?? 0} message(s)${(res['suppressed_count'] ?? 0) > 0 ? ' (${res['suppressed_count']} suppressed)' : ''}'),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
      } else {
        setState(
            () => _error = res['error']?.toString() ?? 'Failed to enqueue');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(messageQueueProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final channels = state.lookups['COMM_CHANNEL'] ?? [];
    final audienceTypes = state.lookups['COMM_AUDIENCE_TYPE'] ?? [];
    final msgTypes = state.lookups['COMM_MESSAGE_TYPE'] ?? [];
    final priorities = state.lookups['COMM_PRIORITY'] ?? [];
    final frequencies = state.lookups['COMM_FREQUENCY'] ?? [];

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxWidth: 820,
            maxHeight: MediaQuery.of(context).size.height * 0.90),
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 12, 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.send_rounded,
                        color: Theme.of(context).colorScheme.primary, size: 20),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Compose Outbound Message',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w800)),
                        Text('Step-by-step multi-channel message orchestration',
                            style: TextStyle(
                                fontSize: 12, color: Color(0xFF64748B))),
                      ],
                    ),
                  ),
                  IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            const Divider(height: 1),

            // Stepper Strip
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _stepChip(0, '1. Channel'),
                    _stepChip(1, '2. Audience ($_resolvedCount)'),
                    _stepChip(2, '3. Content'),
                    _stepChip(3, '4. Variables & Preview'),
                    _stepChip(4, '5. Delivery Mode'),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),

            // Step Content
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_error != null) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color:
                              const Color(0xFFEF4444).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(_error!,
                            style: const TextStyle(
                                color: Color(0xFFEF4444), fontSize: 12)),
                      ),
                    ],
                    if (_step == 0) ...[
                      const Text('Select Communication Channel',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: channels.map((c) {
                          final cfg = state.channelConfigs
                              .where((cc) => cc.channel == c.code)
                              .firstOrNull;
                          final enabled = cfg?.isEnabled ?? true;
                          final selected = _channel == c.code;
                          return ChoiceChip(
                            label: Text(
                                '${c.label}${!enabled ? " (Disabled)" : ""}'),
                            selected: selected,
                            onSelected: enabled
                                ? (_) {
                                    setState(() => _channel = c.code);
                                    _refreshAudiencePreview();
                                  }
                                : null,
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                          'Message Category / Type (Determines Rate-Limit Rule)',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        initialValue:
                            msgTypes.any((m) => m.code == _messageType)
                                ? _messageType
                                : (msgTypes.isNotEmpty
                                    ? msgTypes.first.code
                                    : 'DEFAULT'),
                        decoration:
                            const InputDecoration(border: OutlineInputBorder()),
                        items: msgTypes
                            .map((m) => DropdownMenuItem(
                                value: m.code, child: Text(m.label)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _messageType = v);
                        },
                      ),
                    ] else if (_step == 1) ...[
                      const Text(
                          'Select Target Audience (Resolved Live from User Directory)',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: audienceTypes
                                      .any((a) => a.code == _audienceType)
                                  ? _audienceType
                                  : (audienceTypes.isNotEmpty
                                      ? audienceTypes.first.code
                                      : 'STUDENT'),
                              decoration: const InputDecoration(
                                  labelText: 'Audience Type',
                                  border: OutlineInputBorder()),
                              items: audienceTypes
                                  .map((a) => DropdownMenuItem(
                                      value: a.code, child: Text(a.label)))
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() {
                                    _audienceType = v;
                                    _selectedUserIds.clear();
                                  });
                                  _refreshAudiencePreview();
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          if (state.classes.isNotEmpty)
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: _targetClass,
                                decoration: const InputDecoration(
                                    labelText: 'Class (Optional)',
                                    border: OutlineInputBorder()),
                                items: [
                                  const DropdownMenuItem(
                                      value: null, child: Text('All Classes')),
                                  ...state.classes.map((c) => DropdownMenuItem(
                                      value: c['name']?.toString(),
                                      child:
                                          Text(c['name']?.toString() ?? ''))),
                                ],
                                onChanged: (v) {
                                  setState(() => _targetClass = v);
                                  _refreshAudiencePreview();
                                },
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        decoration: const InputDecoration(
                          labelText:
                              'Search specific students, parents, teachers, or staff...',
                          prefixIcon: Icon(Icons.search_rounded),
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (q) => _refreshAudiencePreview(search: q),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Matched Recipients: $_resolvedCount${_selectedUserIds.isNotEmpty ? ' (${_selectedUserIds.length} manually selected)' : ' (All matched)'}',
                            style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Theme.of(context).colorScheme.primary),
                          ),
                          if (_selectedUserIds.isNotEmpty)
                            TextButton(
                              onPressed: () {
                                setState(() => _selectedUserIds.clear());
                                _refreshAudiencePreview();
                              },
                              child: const Text('Clear Selection'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (_loadingRecipients)
                        const Center(
                            child: Padding(
                                padding: EdgeInsets.all(20),
                                child: CircularProgressIndicator()))
                      else
                        Container(
                          height: 220,
                          decoration: BoxDecoration(
                            border: Border.all(
                                color: isDark
                                    ? const Color(0xFF334155)
                                    : const Color(0xFFE2E8F0)),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: ListView.builder(
                            itemCount: _previewedRecipients.length,
                            itemBuilder: (_, idx) {
                              final r = _previewedRecipients[idx];
                              final uid = r['user_id']?.toString() ?? '';
                              final checked = _selectedUserIds.contains(uid);
                              return CheckboxListTile(
                                dense: true,
                                value: checked,
                                title: Text(
                                    '${r['full_name']} (${r['recipient_type']})',
                                    style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600)),
                                subtitle: Text(
                                    '${r['masked_contact']} • ${r['class_name'] ?? ''} ${r['department'] ?? ''}',
                                    style: const TextStyle(fontSize: 11)),
                                onChanged: (v) {
                                  setState(() {
                                    if (v == true) {
                                      _selectedUserIds.add(uid);
                                    } else {
                                      _selectedUserIds.remove(uid);
                                    }
                                  });
                                },
                              );
                            },
                          ),
                        ),
                    ] else if (_step == 2) ...[
                      if (state.templates.isNotEmpty) ...[
                        DropdownButtonFormField<String>(
                          initialValue: _selectedTemplateId,
                          decoration: const InputDecoration(
                              labelText: 'Load Message Template (Optional)',
                              border: OutlineInputBorder()),
                          items: [
                            const DropdownMenuItem(
                                value: null, child: Text('Custom Message')),
                            ...state.templates.map((t) => DropdownMenuItem(
                                value: t['id']?.toString(),
                                child: Text(
                                    '${t['template_name']} (${t['channel']})'))),
                          ],
                          onChanged: (tid) {
                            setState(() {
                              _selectedTemplateId = tid;
                              final tpl = state.templates
                                  .where((t) => t['id']?.toString() == tid)
                                  .firstOrNull;
                              if (tpl != null) {
                                _titleCtrl.text =
                                    tpl['template_name']?.toString() ?? '';
                                _subjectCtrl.text =
                                    tpl['subject']?.toString() ?? '';
                                _bodyCtrl.text = tpl['body']?.toString() ?? '';
                              }
                            });
                          },
                        ),
                        const SizedBox(height: 12),
                      ],
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: TextField(
                              controller: _titleCtrl,
                              decoration: const InputDecoration(
                                  labelText: 'Message Title *',
                                  border: OutlineInputBorder()),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue:
                                  priorities.any((p) => p.code == _priority)
                                      ? _priority
                                      : 'NORMAL',
                              decoration: const InputDecoration(
                                  labelText: 'Priority',
                                  border: OutlineInputBorder()),
                              items: priorities
                                  .map((p) => DropdownMenuItem(
                                      value: p.code, child: Text(p.label)))
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) setState(() => _priority = v);
                              },
                            ),
                          ),
                        ],
                      ),
                      if (_channel == 'EMAIL') ...[
                        const SizedBox(height: 12),
                        TextField(
                          controller: _subjectCtrl,
                          decoration: const InputDecoration(
                              labelText: 'Email Subject',
                              border: OutlineInputBorder()),
                        ),
                      ],
                      const SizedBox(height: 12),
                      TextField(
                        controller: _bodyCtrl,
                        maxLines: 5,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Message Body *',
                          hintText:
                              'Use dynamic variables like {{student_name}}, {{fee_amount}}, {{due_date}}...',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      if (_channel == 'SMS') ...[
                        const SizedBox(height: 6),
                        Text(
                          'SMS Length: ${_bodyCtrl.text.length} chars • Estimated Segments: ${_smsSegments(_bodyCtrl.text)}',
                          style: const TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF64748B),
                              fontWeight: FontWeight.w600),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: state.dynamicVariables.map((v) {
                          return ActionChip(
                            label:
                                Text(v, style: const TextStyle(fontSize: 11)),
                            onPressed: () {
                              setState(() {
                                _bodyCtrl.text =
                                    '${_bodyCtrl.text} $v'.trimLeft();
                              });
                            },
                          );
                        }).toList(),
                      ),
                    ] else if (_step == 3) ...[
                      const Text('Sample Recipient Message Preview',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF0F172A)
                              : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: isDark
                                  ? const Color(0xFF334155)
                                  : const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Title: ${_renderSamplePreview(_titleCtrl.text, _previewedRecipients.firstOrNull)}',
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w700),
                            ),
                            const Divider(height: 16),
                            Text(
                              _renderSamplePreview(_bodyCtrl.text,
                                  _previewedRecipients.firstOrNull),
                              style: const TextStyle(fontSize: 13, height: 1.5),
                            ),
                          ],
                        ),
                      ),
                    ] else if (_step == 4) ...[
                      const Text('Select Delivery Mode',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _modeChip('INSTANT', 'Send Immediately'),
                          _modeChip('SCHEDULED', 'Schedule Once'),
                          _modeChip('RECURRING', 'Recurring Schedule'),
                          _modeChip('DRAFT', 'Save as Draft'),
                          _modeChip('AWAITING_APPROVAL', 'Submit for Approval'),
                        ],
                      ),
                      if (_deliveryMode == 'SCHEDULED' ||
                          _deliveryMode == 'RECURRING') ...[
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.calendar_today_outlined,
                                    size: 16),
                                label: Text(DateFormatter.formatDate(_scheduledDate)),
                                onPressed: () async {
                                  final d = await showDatePicker(
                                    context: context,
                                    initialDate: _scheduledDate,
                                    firstDate: DateTime.now(),
                                    lastDate: DateTime.now()
                                        .add(const Duration(days: 365)),
                                  );
                                  if (d != null) {
                                    setState(() => _scheduledDate = d);
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.access_time_rounded,
                                    size: 16),
                                label: Text(_scheduledTime.format(context)),
                                onPressed: () async {
                                  final t = await showTimePicker(
                                      context: context,
                                      initialTime: _scheduledTime);
                                  if (t != null) {
                                    setState(() => _scheduledTime = t);
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (_deliveryMode == 'RECURRING') ...[
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          initialValue:
                              frequencies.any((f) => f.code == _recurringFreq)
                                  ? _recurringFreq
                                  : 'WEEKLY',
                          decoration: const InputDecoration(
                              labelText: 'Recurrence Frequency',
                              border: OutlineInputBorder()),
                          items: frequencies
                              .map((f) => DropdownMenuItem(
                                  value: f.code, child: Text(f.label)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setState(() => _recurringFreq = v);
                          },
                        ),
                      ],
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.3)),
                        ),
                        child: Text(
                          'Summary: $_channel • $_messageType • ${_selectedUserIds.isNotEmpty ? _selectedUserIds.length : _resolvedCount} recipient(s) • Mode: $_deliveryMode • Priority: $_priority',
                          style: const TextStyle(
                              fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1),

            // Footer Navigation
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: _step > 0
                        ? () => setState(() => _step--)
                        : () => Navigator.pop(context),
                    child: Text(_step > 0 ? 'Back' : 'Cancel'),
                  ),
                  if (_step < 4)
                    ElevatedButton(
                      onPressed: () => setState(() => _step++),
                      style: ElevatedButton.styleFrom(
                          backgroundColor:
                              Theme.of(context).colorScheme.primary,
                          foregroundColor: Colors.white),
                      child: const Text('Next'),
                    )
                  else
                    ElevatedButton.icon(
                      onPressed: _submitting ? null : _submit,
                      icon: const Icon(Icons.check_rounded, size: 17),
                      label: Text(
                          _submitting ? 'Submitting...' : 'Confirm & Submit'),
                      style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          foregroundColor: Colors.white),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepChip(int idx, String label) {
    final active = _step == idx;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: () => setState(() => _step = idx),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: active
                ? Theme.of(context).colorScheme.primary
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color: active
                    ? Theme.of(context).colorScheme.primary
                    : const Color(0xFFCBD5E1)),
          ),
          child: Text(
            label,
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: active ? Colors.white : null),
          ),
        ),
      ),
    );
  }

  Widget _modeChip(String mode, String label) {
    return ChoiceChip(
      label: Text(label),
      selected: _deliveryMode == mode,
      onSelected: (_) => setState(() => _deliveryMode = mode),
    );
  }
}
