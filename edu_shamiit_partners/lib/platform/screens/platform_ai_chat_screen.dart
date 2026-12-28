import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:url_launcher/url_launcher.dart';


class PlatformAiChatScreen extends ConsumerStatefulWidget {
  const PlatformAiChatScreen({super.key});

  @override
  ConsumerState<PlatformAiChatScreen> createState() =>
      _PlatformAiChatScreenState();
}

class _PlatformAiChatScreenState extends ConsumerState<PlatformAiChatScreen> {
  bool _loading = true;
  bool _sending = false;
  List<Map<String, dynamic>> _conversations = [];
  List<Map<String, dynamic>> _messages = [];
  String? _activeConvId;
  final _promptCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadConversations();
  }

  @override
  void dispose() {
    _promptCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadConversations() async {
    setState(() => _loading = true);
    try {
      final res = await ApiService().get('/platform/ai-chat/conversations', useCache: false);
      if (res['success'] == true && res['data'] is List) {
        final raw = (res['data'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        if (mounted) {
          setState(() {
            _conversations = raw;
            if (_activeConvId == null && raw.isNotEmpty) {
              _activeConvId = '${raw.first['id']}';
            }
            _loading = false;
          });
        }
        if (_activeConvId != null) {
          await _loadMessages(_activeConvId!);
        }
      } else {
        if (mounted) setState(() => _loading = false);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showPlatformToast(context, e.toString(), isError: true);
      }
    }
  }

  Future<void> _loadMessages(String convId) async {
    try {
      final res = await ApiService().get('/platform/ai-chat/conversations/$convId', useCache: false);
      if (res['success'] == true && res['data'] is List) {
        if (mounted) {
          setState(() {
            _messages = (res['data'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _sendPrompt([String? quickPrompt]) async {
    final text = (quickPrompt ?? _promptCtrl.text).trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final res = await ApiService().post('/platform/ai-chat/send', {
        if (_activeConvId != null) 'conversation_id': _activeConvId,
        'message': text,
      });
      _promptCtrl.clear();
      if (res['success'] == true && res['data'] is Map) {
        final cid = res['data']['conversation_id']?.toString();
        if (cid != null) {
          _activeConvId = cid;
        }
      }
      await _loadConversations();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _deleteConversation(String cid) async {
    try {
      await ApiService().delete('/platform/ai-chat/conversations/$cid');
      if (_activeConvId == cid) {
        _activeConvId = null;
        _messages = [];
      }
      await _loadConversations();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const quickPrompts = [
      'Summarize my current MRR, active institutes, and open tickets',
      'Which AI providers are configured in my Vault right now?',
      'Which open support tickets need urgent attention?',
      'Where do I update API keys or manage user roles?',
    ];

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlatformPageHeader(
            eyebrow: 'SaaS Telemetry Copilot',
            title: 'Platform Intelligence AI Chat',
            subtitle: 'Ask executive questions about institute growth, recurring revenue, SLA alerts, and governance—grounded in live aggregate telemetry with zero student PII exposure.',
            icon: Icons.auto_awesome_rounded,
            isLoading: _loading || _sending,
            onRefresh: _loadConversations,
            actions: [
              PlatformPageHeader.primaryButton(
                onPressed: () => setState(() {
                  _activeConvId = null;
                  _messages = [];
                }),
                icon: Icons.add_circle_outline,
                label: 'New Chat',
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: LayoutBuilder(builder: (ctx, c) {
              final wide = c.maxWidth >= 820;
              final paneH = (c.maxHeight - 95).clamp(220.0, 560.0);
              final sidebar = PlatformSectionCard(
                title: 'Sessions (${_conversations.length})',
                child: SizedBox(
                  height: wide ? paneH : 180,
                  child: _conversations.isEmpty
                      ? const Center(child: Text('Start a new telemetry chat.'))
                      : ListView.separated(
                          itemCount: _conversations.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, idx) {
                            final conv = _conversations[idx];
                            final id = '${conv['id']}';
                            final selected = id == _activeConvId;
                            return ListTile(
                              dense: true,
                              selected: selected,
                              selectedTileColor: cs.primary.withValues(alpha: 0.1),
                              title: Text('${conv['title'] ?? 'Telemetry Session'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: selected ? cs.primary : null)),
                              subtitle: Text('${conv['message_count'] ?? 0} msgs'),
                              trailing: IconButton(
                                icon: const Icon(Icons.delete_outline, size: 16),
                                onPressed: () => _deleteConversation(id),
                              ),
                              onTap: () {
                                setState(() => _activeConvId = id);
                                _loadMessages(id);
                              },
                            );
                          },
                        ),
                ),
              );

              final chatArea = PlatformSectionCard(
                title: 'AI Copilot Workspace',
                subtitle: 'Zero Student PII • Aggregate SaaS Metrics Grounding',
                child: SizedBox(
                  height: wide ? paneH - 22 : 360,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: quickPrompts.map((qp) => ActionChip(
                          avatar: Icon(Icons.bolt_rounded, size: 15, color: cs.primary),
                          label: Text(qp, style: const TextStyle(fontSize: 11.5)),
                          onPressed: _sending ? null : () => _sendPrompt(qp),
                        )).toList(),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: _messages.isEmpty
                            ? Center(
                                child: Text(
                                  'Pick a quick telemetry prompt above or ask a SaaS operations question below.',
                                  style: GoogleFonts.dmSans(fontSize: 13),
                                ),
                              )
                            : ListView.builder(
                                itemCount: _messages.length,
                                itemBuilder: (_, idx) {
                                  final m = _messages[idx];
                                  final isUser = '${m['role']}' == 'user';
                                  return Align(
                                    alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                                    child: Container(
                                      margin: const EdgeInsets.symmetric(vertical: 5),
                                      padding: const EdgeInsets.all(14),
                                      constraints: const BoxConstraints(maxWidth: 560),
                                      decoration: BoxDecoration(
                                        color: isUser ? cs.primary : Theme.of(context).scaffoldBackgroundColor,
                                        borderRadius: BorderRadius.circular(14),
                                        border: isUser ? null : Border.all(color: cs.primary.withValues(alpha: 0.25)),
                                      ),
                                      child: isUser
                                          ? SelectableText(
                                              '${m['content']}',
                                              style: GoogleFonts.dmSans(fontSize: 13, height: 1.45, color: Colors.white),
                                            )
                                          : MarkdownBody(
                                              data: '${m['content'] ?? ''}',
                                              selectable: true,
                                              styleSheet: MarkdownStyleSheet(
                                                p: GoogleFonts.dmSans(fontSize: 13, height: 1.5, color: cs.onSurface),
                                                strong: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w700, color: cs.onSurface),
                                                listBullet: GoogleFonts.dmSans(fontSize: 13, color: cs.onSurface),
                                                a: GoogleFonts.dmSans(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w700,
                                                  color: cs.primary,
                                                  decoration: TextDecoration.underline,
                                                ),
                                              ),
                                              onTapLink: (_, href, __) async {
                                                if (href == null || href.isEmpty) return;
                                                if (href.startsWith('/')) {
                                                  context.go(href);
                                                } else {
                                                  final uri = Uri.tryParse(href);
                                                  if (uri != null && await canLaunchUrl(uri)) {
                                                    await launchUrl(uri);
                                                  }
                                                }
                                              },
                                            ),
                                    ),
                                  );
                                },
                              ),
                      ),
                      const Divider(),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _promptCtrl,
                              decoration: const InputDecoration(hintText: 'Ask Platform AI about MRR, tenant health, compliance...', isDense: true),
                              onSubmitted: (_) => _sendPrompt(),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            onPressed: _sending ? null : () => _sendPrompt(),
                            icon: _sending
                                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.auto_awesome, size: 16),
                            label: const Text('Ask AI'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );

              if (wide) {
                return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(flex: 3, child: sidebar), const SizedBox(width: 16), Expanded(flex: 8, child: chatArea)]);
              }
              return SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [sidebar, const SizedBox(height: 16), chatArea]));
            }),
          ),
        ],
      ),
    );
  }
}
