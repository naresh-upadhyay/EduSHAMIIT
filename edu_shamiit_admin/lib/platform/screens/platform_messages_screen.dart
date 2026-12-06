import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';
import '../platform_widgets.dart';

class PlatformMessagesScreen extends ConsumerStatefulWidget {
  const PlatformMessagesScreen({super.key});

  @override
  ConsumerState<PlatformMessagesScreen> createState() =>
      _PlatformMessagesScreenState();
}

class _PlatformMessagesScreenState
    extends ConsumerState<PlatformMessagesScreen> {
  bool _loading = true;
  bool _sending = false;
  bool _mobileInThread = false;
  List<Map<String, dynamic>> _threads = [];
  List<Map<String, dynamic>> _messages = [];
  String? _selectedThreadId;
  final _composerCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadThreads();
  }

  @override
  void dispose() {
    _composerCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadThreads({bool selectFirstIfNone = true}) async {
    setState(() => _loading = true);
    try {
      final res = await ApiService().get('/platform/messages/threads', useCache: false);
      if (res['success'] == true && res['data'] is List) {
        final raw = (res['data'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        if (mounted) {
          setState(() {
            _threads = raw;
            if (_selectedThreadId == null && selectFirstIfNone && raw.isNotEmpty) {
              _selectedThreadId = '${raw.first['id']}';
            }
            _loading = false;
          });
        }
        if (_selectedThreadId != null) {
          await _loadMessages(_selectedThreadId!);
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

  Future<void> _loadMessages(String threadId) async {
    try {
      final res = await ApiService().get('/platform/messages/threads/$threadId', useCache: false);
      if (res['success'] == true && res['data'] is List) {
        if (mounted) {
          setState(() {
            _messages = (res['data'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _sendMessage() async {
    final text = _composerCtrl.text.trim();
    if (text.isEmpty || _selectedThreadId == null || _sending) return;
    setState(() => _sending = true);
    try {
      await ApiService().post('/platform/messages/threads/$_selectedThreadId/send', {'content': text});
      _composerCtrl.clear();
      await _loadMessages(_selectedThreadId!);
      await _loadThreads(selectFirstIfNone: false);
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _newThreadDialog() async {
    List<Map<String, dynamic>> staff = [];
    try {
      final res = await ApiService().get('/platform/users', useCache: false);
      if (res['success'] == true && res['data'] is List) {
        staff = (res['data'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
    } catch (_) {}

    if (!mounted) return;
    final titleCtrl = TextEditingController();
    final msgCtrl = TextEditingController();
    final selectedIds = <String>{};
    final myId = ref.read(platformAuthProvider).user?['id']?.toString();
    final peers = staff.where((u) => '${u['id']}' != myId).toList();

    final created = await showDialog<String?>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: const Text('Start Internal Team Thread'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Thread Subject')),
                  const SizedBox(height: 10),
                  const Text('Select Platform Team Members:', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                  const SizedBox(height: 6),
                  if (peers.isEmpty)
                    const Text('No other platform staff found. Note: threads can include yourself for private notes.', style: TextStyle(fontSize: 12))
                  else
                    ...peers.map((u) {
                      final uid = '${u['id']}';
                      return CheckboxListTile(
                        dense: true,
                        value: selectedIds.contains(uid),
                        title: Text('${u['full_name'] ?? u['email']}'),
                        subtitle: Text('${u['email']}'),
                        onChanged: (chk) => setS(() {
                          if (chk == true) {
                            selectedIds.add(uid);
                          } else {
                            selectedIds.remove(uid);
                          }
                        }),
                      );
                    }),
                  const SizedBox(height: 10),
                  TextField(controller: msgCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Initial Message *')),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                try {
                  final participantList = selectedIds.isNotEmpty ? selectedIds.toList() : (myId != null ? [myId] : <String>[]);
                  final res = await ApiService().post('/platform/messages/threads', {
                    'participant_ids': participantList,
                    'title': titleCtrl.text.trim(),
                    'initial_message': msgCtrl.text.trim(),
                  });
                  final tid = (res['data'] is Map) ? (res['data']['thread_id'] ?? res['data']['id'])?.toString() : null;
                  if (ctx.mounted) Navigator.pop(ctx, tid);
                } catch (e) {
                  if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                }
              },
              child: const Text('Create Thread'),
            ),
          ],
        ),
      ),
    );
    if (created != null) {
      setState(() {
        _selectedThreadId = created;
        _mobileInThread = true;
      });
      _loadThreads(selectFirstIfNone: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final myId = ref.watch(platformAuthProvider).user?['id']?.toString();
    final activeThread = _threads.cast<Map<String, dynamic>?>().firstWhere(
          (t) => '${t?['id']}' == _selectedThreadId,
          orElse: () => null,
        );

    return LayoutBuilder(builder: (ctx, constraints) {
      final wide = constraints.maxWidth >= 800;
      final isMobileChatFull = !wide && _mobileInThread && _selectedThreadId != null;

      return Padding(
        padding: EdgeInsets.all(isMobileChatFull ? 8 : (wide ? 20 : 12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!isMobileChatFull) ...[
              PlatformPageHeader(
                eyebrow: 'Internal Operations Comms',
                title: 'Platform Team Direct Messages',
                subtitle: 'Secure channel between Platform Owners, Support Engineers, Billing Ops, and Security Officers.',
                icon: Icons.forum_rounded,
                isLoading: _loading,
                onRefresh: () => _loadThreads(),
                actions: [
                  PlatformPageHeader.primaryButton(
                    onPressed: _newThreadDialog,
                    icon: Icons.add_comment_rounded,
                    label: 'New Thread',
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Expanded(
              child: LayoutBuilder(builder: (ctx, c) {
                final paneH = (c.maxHeight - 90).clamp(220.0, 560.0);
                final listWidget = _threads.isEmpty
                    ? PlatformEmptyState(
                        title: 'No Message Threads',
                        subtitle: 'Start an internal platform thread.',
                        icon: Icons.chat_bubble_outline,
                        action: PlatformPageHeader.primaryButton(onPressed: _newThreadDialog, icon: Icons.add, label: 'New Thread'),
                      )
                    : ListView.separated(
                        itemCount: _threads.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, idx) {
                          final t = _threads[idx];
                          final id = '${t['id']}';
                          final selected = id == _selectedThreadId;
                          return ListTile(
                            dense: true,
                            selected: wide && selected,
                            selectedTileColor: cs.primary.withValues(alpha: 0.1),
                            leading: CircleAvatar(
                              radius: 16,
                              backgroundColor: cs.primary.withValues(alpha: 0.14),
                              child: Icon(Icons.group_outlined, size: 16, color: cs.primary),
                            ),
                            title: Text('${t['title'] ?? 'Direct Thread'}', style: TextStyle(fontWeight: FontWeight.w700, color: (wide && selected) ? cs.primary : null)),
                            subtitle: Text('${t['last_message'] ?? 'No messages yet'}', maxLines: 1, overflow: TextOverflow.ellipsis),
                            trailing: wide ? null : const Icon(Icons.chevron_right_rounded, size: 18),
                            onTap: () {
                              setState(() {
                                _selectedThreadId = id;
                                if (!wide) _mobileInThread = true;
                              });
                              _loadMessages(id);
                            },
                          );
                        },
                      );

                final listPane = PlatformSectionCard(
                  title: 'Conversations (${_threads.length})',
                  child: wide
                      ? SizedBox(height: paneH, child: listWidget)
                      : SizedBox(height: (c.maxHeight - 82).clamp(240.0, 900.0), child: listWidget),
                );

                final chatContent = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isMobileChatFull) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                        decoration: BoxDecoration(
                          border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: 0.4))),
                        ),
                        child: Row(
                          children: [
                            IconButton(
                              icon: const Icon(Icons.arrow_back_rounded),
                              tooltip: 'Back to conversations',
                              onPressed: () => setState(() => _mobileInThread = false),
                            ),
                            CircleAvatar(
                              radius: 16,
                              backgroundColor: cs.primary.withValues(alpha: 0.14),
                              child: Icon(Icons.group_outlined, size: 16, color: cs.primary),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                activeThread == null ? 'Conversation' : '${activeThread['title'] ?? 'Direct Conversation'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.outfit(fontSize: 15.5, fontWeight: FontWeight.w700),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.refresh_rounded, size: 20),
                              tooltip: 'Refresh messages',
                              onPressed: () => _selectedThreadId != null ? _loadMessages(_selectedThreadId!) : null,
                            ),
                          ],
                        ),
                      ),
                    ],
                    Expanded(
                      child: _messages.isEmpty
                          ? const Center(child: Text('No messages in this thread yet. Say hello below!'))
                          : ListView.builder(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              itemCount: _messages.length,
                              itemBuilder: (_, idx) {
                                final m = _messages[idx];
                                final isMe = '${m['sender_id']}' == myId;
                                return Align(
                                  alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                                  child: Container(
                                    margin: const EdgeInsets.symmetric(vertical: 4),
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                    constraints: BoxConstraints(maxWidth: wide ? 460 : constraints.maxWidth * 0.78),
                                    decoration: BoxDecoration(
                                      color: isMe ? cs.primary : Theme.of(context).scaffoldBackgroundColor,
                                      borderRadius: BorderRadius.circular(14),
                                      border: isMe ? null : Border.all(color: Theme.of(context).dividerColor.withValues(alpha: 0.5)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${m['sender_name'] ?? m['sender_email'] ?? 'Staff'}',
                                          style: GoogleFonts.dmSans(fontSize: 10.5, fontWeight: FontWeight.w700, color: isMe ? Colors.white70 : cs.primary),
                                        ),
                                        const SizedBox(height: 3),
                                        Text('${m['content']}', style: TextStyle(fontSize: 13, color: isMe ? Colors.white : null)),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _composerCtrl,
                              decoration: const InputDecoration(hintText: 'Write a message to platform team...', isDense: true),
                              onSubmitted: (_) => _sendMessage(),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            onPressed: _sending ? null : _sendMessage,
                            icon: const Icon(Icons.send_rounded, size: 16),
                            label: const Text('Send'),
                          ),
                        ],
                      ),
                    ),
                  ],
                );

                if (wide) {
                  final chatPane = PlatformSectionCard(
                    title: activeThread == null ? 'Select a Conversation' : '${activeThread['title'] ?? 'Direct Conversation'}',
                    child: SizedBox(height: paneH, child: chatContent),
                  );
                  return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(flex: 4, child: listPane), const SizedBox(width: 16), Expanded(flex: 7, child: chatPane)]);
                }

                if (isMobileChatFull) {
                  return Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context).cardColor,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Theme.of(context).dividerColor.withValues(alpha: 0.4)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: chatContent,
                  );
                }

                return listPane;
              }),
            ),
          ],
        ),
      );
    });
  }
}
