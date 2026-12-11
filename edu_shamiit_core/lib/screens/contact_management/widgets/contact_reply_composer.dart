import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/contact_models.dart';
import '../services/contact_api_service.dart';
import '../../../utils/date_formatter.dart';

class ContactReplyComposer extends StatefulWidget {
  final ContactQueryItem query;
  final List<Map<String, dynamic>> templates;
  final String staffName;
  final VoidCallback onSent;

  const ContactReplyComposer({
    super.key,
    required this.query,
    required this.templates,
    required this.staffName,
    required this.onSent,
  });

  @override
  State<ContactReplyComposer> createState() => _ContactReplyComposerState();
}

class _ContactReplyComposerState extends State<ContactReplyComposer> {
  final _ctrl = TextEditingController();
  bool _isSending = false;
  bool _isUploading = false;
  bool _isForward = false;
  bool _isScheduled = false;
  DateTime? _scheduledAt;
  final _forwardToCtrl = TextEditingController();
  final List<ContactAttachmentItem> _attachments = [];
  String? _selectedTemplateId;

  @override
  void initState() {
    super.initState();
    _loadDraft();
  }

  @override
  void didUpdateWidget(covariant ContactReplyComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query.id != widget.query.id) {
      _attachments.clear();
      _selectedTemplateId = null;
      _isForward = false;
      _isScheduled = false;
      _loadDraft();
    }
  }

  void _loadDraft() {
    _ctrl.text = widget.query.draftReply ?? '';
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _forwardToCtrl.dispose();
    super.dispose();
  }

  void _wrapSelection(String prefix, String suffix, {String fallbackText = 'text'}) {
    final text = _ctrl.text;
    final sel = _ctrl.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final selected = start < end ? text.substring(start, end) : fallbackText;
    final replaced = '$prefix$selected$suffix';
    _ctrl.value = TextEditingValue(
      text: text.replaceRange(start, end, replaced),
      selection: TextSelection.collapsed(offset: start + replaced.length),
    );
  }

  void _prefixLines(String prefix) {
    final text = _ctrl.text;
    final sel = _ctrl.selection;
    final pos = sel.isValid ? sel.start : text.length;
    final insertion = (pos == 0 || text.substring(0, pos).endsWith('\n')) ? prefix : '\n$prefix';
    _ctrl.value = TextEditingValue(
      text: text.replaceRange(pos, pos, insertion),
      selection: TextSelection.collapsed(offset: pos + insertion.length),
    );
  }

  void _clearFormatting() {
    final cleaned = _ctrl.text
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('**', '')
        .replaceAll('__', '');
    _ctrl.text = cleaned;
  }

  void _insertLinkDialog() {
    final urlCtrl = TextEditingController();
    final labelCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Insert Link'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: labelCtrl, decoration: const InputDecoration(labelText: 'Link Text')),
            const SizedBox(height: 10),
            TextField(controller: urlCtrl, decoration: const InputDecoration(labelText: 'URL (https://...)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              final url = urlCtrl.text.trim();
              final label = labelCtrl.text.trim().isEmpty ? url : labelCtrl.text.trim();
              if (url.isNotEmpty) {
                _ctrl.text = '${_ctrl.text} <a href="$url">$label</a> ';
              }
              Navigator.pop(ctx);
            },
            child: const Text('Insert'),
          ),
        ],
      ),
    );
  }

  void _applyTemplate(Map<String, dynamic> tpl) {
    final body = tpl['body']?.toString() ?? '';
    final vars = {
      'visitor_name': widget.query.fullName,
      'enquiry_reference': widget.query.referenceNumber,
      'enquiry_subject': widget.query.subject,
      'institution_name': 'EduSHAMIIT',
      'campus_name': widget.query.campusName ?? 'Main Campus',
      'assigned_staff': widget.query.assigneeDisplay ?? widget.staffName,
      'support_email': 'support@instituteerp.com',
      'support_phone': '+91 98765 43210',
    };
    var rendered = body;
    vars.forEach((k, v) {
      rendered = rendered.replaceAll('{{$k}}', v);
    });
    setState(() {
      _selectedTemplateId = tpl['id']?.toString();
      _ctrl.text = rendered;
    });
  }

  Future<void> _attachFile() async {
    final res = await FilePicker.platform.pickFiles(
      withData: true,
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'doc', 'docx'],
    );
    if (res == null || res.files.isEmpty || res.files.first.bytes == null) return;
    setState(() => _isUploading = true);
    try {
      final f = res.files.first;
      final att = await ContactApiService.instance.uploadAdminAttachment(widget.query.id, f.bytes!, f.name);
      if (mounted) setState(() => _attachments.add(att));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Upload failed: $e'), backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  Future<void> _send({required String entryType, String? targetStatus}) async {
    final raw = _ctrl.text.trim();
    if (raw.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please type your reply before sending.'), backgroundColor: Colors.orange));
      return;
    }
    if (entryType == 'FORWARD' && _forwardToCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please enter recipient email to forward to.'), backgroundColor: Colors.orange));
      return;
    }

    setState(() => _isSending = true);
    try {
      final htmlBody = raw.contains('<') ? raw : '<p>${raw.replaceAll('\n', '<br/>')}</p>';
      await ContactApiService.instance.postReplyOrNote(widget.query.id, {
        'entry_type': (_isScheduled && entryType == 'REPLY') ? 'SCHEDULED_REPLY' : entryType,
        'body_html': htmlBody,
        'body_text': raw.replaceAll(RegExp(r'<[^>]+>'), ''),
        if (entryType == 'FORWARD') 'recipient_email': _forwardToCtrl.text.trim(),
        if (targetStatus != null) 'target_status': targetStatus,
        if (_isScheduled && _scheduledAt != null) 'scheduled_at': _scheduledAt!.toUtc().toIso8601String(),
        if (_selectedTemplateId != null) 'template_id': _selectedTemplateId,
        'attachment_ids': _attachments.map((a) => a.id).toList(),
      });
      if (!mounted) return;
      if (entryType != 'DRAFT') {
        _ctrl.clear();
        _attachments.clear();
        _isForward = false;
        _isScheduled = false;
      }
      widget.onSent();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(entryType == 'DRAFT' ? 'Draft saved' : 'Message queued & timeline updated'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed: $e'), backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final surface = isDark ? const Color(0xFF0F172A) : Colors.white;
    final muted = isDark ? Colors.white60 : const Color(0xFF64748B);

    return Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_isForward)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
              child: TextField(
                controller: _forwardToCtrl,
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.forward_to_inbox, size: 16),
                  hintText: 'Forward to email address...',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          // Formatting Toolbar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC),
              border: Border(bottom: BorderSide(color: borderColor)),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
            ),
            child: Wrap(
              spacing: 2,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _fmtBtn(Icons.format_bold, 'Bold', () => _wrapSelection('<b>', '</b>')),
                _fmtBtn(Icons.format_italic, 'Italic', () => _wrapSelection('<i>', '</i>')),
                _fmtBtn(Icons.format_underline, 'Underline', () => _wrapSelection('<u>', '</u>')),
                _fmtBtn(Icons.format_strikethrough, 'Strikethrough', () => _wrapSelection('<s>', '</s>')),
                _fmtBtn(Icons.format_list_bulleted, 'Bullet list', () => _prefixLines('• ')),
                _fmtBtn(Icons.format_list_numbered, 'Numbered list', () => _prefixLines('1. ')),
                _fmtBtn(Icons.link, 'Insert Link', _insertLinkDialog),
                _fmtBtn(Icons.format_clear, 'Clear Formatting', _clearFormatting),
                if (widget.templates.isNotEmpty)
                  PopupMenuButton<Map<String, dynamic>>(
                    tooltip: 'Insert Template',
                    onSelected: _applyTemplate,
                    itemBuilder: (_) => widget.templates
                        .map((t) => PopupMenuItem(
                              value: t,
                              child: Text(t['template_name']?.toString() ?? 'Template', style: const TextStyle(fontSize: 12.5)),
                            ))
                        .toList(),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.article_outlined, size: 15, color: muted),
                          const SizedBox(width: 3),
                          Text('Template', style: GoogleFonts.dmSans(fontSize: 11, color: muted, fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ),
                _fmtBtn(Icons.draw_outlined, 'Insert Signature', () {
                  _ctrl.text = '${_ctrl.text}\n\nRegards,\n${widget.staffName}\nSupport Team';
                }),
              ],
            ),
          ),
          TextField(
            controller: _ctrl,
            maxLines: 5,
            minLines: 3,
            style: GoogleFonts.dmSans(fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Type your reply here...',
              hintStyle: GoogleFonts.dmSans(fontSize: 12.5, color: muted),
              border: InputBorder.none,
              contentPadding: const EdgeInsets.all(12),
            ),
          ),
          if (_attachments.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Wrap(
                spacing: 6,
                children: _attachments
                    .map((a) => Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(a.originalFilename, style: const TextStyle(fontSize: 11)),
                          onDeleted: () => setState(() => _attachments.removeWhere((x) => x.id == a.id)),
                        ))
                    .toList(),
              ),
            ),
          if (_isScheduled)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Row(
                children: [
                  Icon(Icons.schedule, size: 15, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 6),
                  Text(
                    _scheduledAt == null ? 'Not selected (tap Pick Time)' : 'Scheduled: ${DateFormatter.formatDateTime(_scheduledAt!)}',
                    style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600),
                  ),
                  TextButton(
                    onPressed: () async {
                      final d = await showDatePicker(context: context, initialDate: DateTime.now(), firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 60)));
                      if (d == null || !context.mounted) return;
                      final t = await showTimePicker(context: context, initialTime: TimeOfDay.now());
                      if (t == null || !mounted) return;
                      setState(() => _scheduledAt = DateTime(d.year, d.month, d.day, t.hour, t.minute));
                    },
                    child: const Text('Pick Time', style: TextStyle(fontSize: 11.5)),
                  ),
                ],
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: borderColor))),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _isUploading ? null : _attachFile,
                      icon: _isUploading ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.attach_file, size: 14),
                      label: const Text('Attach File', style: TextStyle(fontSize: 11.5)),
                      style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: 'Save Draft',
                      icon: const Icon(Icons.save_outlined, size: 18),
                      onPressed: _isSending ? null : () => _send(entryType: 'DRAFT'),
                    ),
                    IconButton(
                      tooltip: 'Toggle Forward',
                      icon: Icon(Icons.forward_to_inbox, size: 18, color: _isForward ? Theme.of(context).colorScheme.primary : null),
                      onPressed: () => setState(() => _isForward = !_isForward),
                    ),
                    IconButton(
                      tooltip: 'Schedule Reply',
                      icon: Icon(Icons.schedule_send_outlined, size: 18, color: _isScheduled ? Theme.of(context).colorScheme.primary : null),
                      onPressed: () => setState(() => _isScheduled = !_isScheduled),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OutlinedButton(
                      onPressed: _isSending ? null : () => _send(entryType: _isForward ? 'FORWARD' : 'REPLY', targetStatus: 'Resolved'),
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.green, visualDensity: VisualDensity.compact),
                      child: const Text('Send & Resolve', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                    ),
                    const SizedBox(width: 6),
                    ElevatedButton.icon(
                      onPressed: _isSending ? null : () => _send(entryType: _isForward ? 'FORWARD' : 'REPLY'),
                      icon: _isSending ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.send, size: 14),
                      label: Text(_isForward ? 'Forward' : (_isScheduled ? 'Schedule' : 'Send Reply'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                      style: ElevatedButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.primary, foregroundColor: Colors.white),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _fmtBtn(IconData icon, String tooltip, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Tooltip(
        message: tooltip,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(icon, size: 16),
        ),
      ),
    );
  }
}
