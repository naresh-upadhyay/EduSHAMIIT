import 'dart:async';
import 'dart:convert';
import 'dart:math' show min;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

class LiveChatSupportScreen extends ConsumerStatefulWidget {
  final int initialTab;
  final String? initialConversationId;
  final String basePath;
  final String? contactQueriesRoute;
  const LiveChatSupportScreen({
    super.key,
    this.initialTab = 0,
    this.initialConversationId,
    this.basePath = '/admin/live-chat',
    this.contactQueriesRoute = '/admin/contact-queries',
  });

  @override
  ConsumerState<LiveChatSupportScreen> createState() =>
      _LiveChatSupportScreenState();
}

class _LiveChatSupportScreenState extends ConsumerState<LiveChatSupportScreen> {
  static const List<String> _sectionLabels = [
    'Conversations',
    'Visitors',
    'AI Assistant',
    'Agents & Teams',
    'Automation',
    'Reports',
    'Widget & Setup',
    'Auto Assignment',
    'Canned Responses',
    'Knowledge Base',
    'Settings',
    'Audit Log',
  ];

  static const List<IconData> _sectionIcons = [
    Icons.chat_bubble_outline_rounded,
    Icons.people_outline_rounded,
    Icons.auto_awesome_rounded,
    Icons.support_agent_rounded,
    Icons.bolt_rounded,
    Icons.insights_rounded,
    Icons.widgets_outlined,
    Icons.alt_route_rounded,
    Icons.quickreply_outlined,
    Icons.auto_stories_outlined,
    Icons.tune_rounded,
    Icons.history_rounded,
  ];

  Future<void> _openKbQuickInsertDialog() async {
    final searchCtrl = TextEditingController();
    List<Map<String, dynamic>> articles = [];
    bool loading = true;
    bool initialized = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          Future<void> load([String q = '']) async {
            setDlgState(() => loading = true);
            try {
              final query = q.trim();
              final res =
                  await LiveChatApiService.instance.fetchKnowledgeBase();
              final rawList = (res['data'] as List? ?? [])
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList();
              final lower = query.toLowerCase();
              final filtered = lower.isEmpty
                  ? rawList
                  : rawList.where((a) {
                      final hay = '${a['title'] ?? ''} ${a['content'] ?? ''} ${a['category'] ?? ''}'.toLowerCase();
                      return hay.contains(lower);
                    }).toList();
              if (ctx.mounted) {
                setDlgState(() {
                  articles = filtered;
                  loading = false;
                });
              }
            } catch (_) {
              if (ctx.mounted) setDlgState(() => loading = false);
            }
          }

          if (!initialized) {
            initialized = true;
            Future.microtask(() => load());
          }

          return AlertDialog(
            insetPadding: const ResponsiveInsetPadding(),
            title: const Row(
              children: [
                Icon(Icons.auto_stories_outlined, size: 20),
                SizedBox(width: 8),
                Text('Insert From Knowledge Base'),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560, maxHeight: 440),
              child: SizedBox(
                width: double.maxFinite,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: searchCtrl,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'Search verified KB articles...',
                        prefixIcon: const Icon(Icons.search, size: 18),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.arrow_forward, size: 18),
                          onPressed: () => load(searchCtrl.text),
                        ),
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: load,
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: loading
                          ? const Center(child: CircularProgressIndicator())
                          : articles.isEmpty
                              ? const Center(
                                  child: Text(
                                    'No matching articles in your Knowledge Base.',
                                    style: TextStyle(color: Colors.grey),
                                  ),
                                )
                              : ListView.separated(
                                  itemCount: articles.length,
                                  separatorBuilder: (_, __) =>
                                      const Divider(height: 1),
                                  itemBuilder: (_, idx) {
                                    final a = articles[idx];
                                    final title =
                                        a['title']?.toString() ?? 'Article';
                                    final cat =
                                        a['category']?.toString() ?? 'General';
                                    final content =
                                        (a['summary']?.toString().trim().isNotEmpty ==
                                                true
                                            ? a['summary'].toString().trim()
                                            : a['content']?.toString().trim() ??
                                                '');
                                    final full =
                                        a['content']?.toString().trim() ?? '';
                                    return ListTile(
                                      dense: true,
                                      title: Text(
                                        title,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13),
                                      ),
                                      subtitle: Text(
                                        '$cat • ${content.length > 130 ? '${content.substring(0, 130)}...' : content}',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 11.5),
                                      ),
                                      trailing: TextButton(
                                        onPressed: () {
                                          final existing = _replyCtrl.text.trim();
                                          final snippet = full.isNotEmpty
                                              ? full
                                              : content;
                                          _replyCtrl.text = existing.isEmpty
                                              ? snippet
                                              : '$existing\n\n$snippet';
                                          Navigator.pop(ctx);
                                        },
                                        child: const Text('Insert'),
                                      ),
                                    );
                                  },
                                ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
            ],
          );
        },
      ),
    );
    searchCtrl.dispose();
  }

  final GlobalKey<ScaffoldState> _chatScaffoldKey = GlobalKey<ScaffoldState>();
  int _activeSection = 0;
  bool _mobileShowChat = false;
  bool _loadingInbox = true;
  bool _loadingDetail = false;
  bool _sending = false;
  bool _loadingAiSuggest = false;

  LiveChatKpis _kpis = const LiveChatKpis();
  List<LiveChatConversationSummary> _convs = [];
  int _total = 0;
  int _page = 1;
  String _inboxTab =
      'ALL'; // ALL, OPEN, NEW, WAITING, ASSIGNED_TO_ME, UNASSIGNED, AI_HANDLED, AGENT_HANDLED, RESOLVED
  final _searchCtrl = TextEditingController();

  // Detail state
  String? _selectedConvId;
  String? _detailError;
  Map<String, dynamic>? _detailConv;
  Map<String, dynamic>? _detailVisitor;
  List<LiveChatMessage> _messages = [];
  List<Map<String, dynamic>> _prevConvs = [];
  List<Map<String, dynamic>> _relatedEnquiries = [];
  int _rightSubTab = 0; // 0 = Details, 1 = History & Enquiries

  // Composer state
  bool _isInternalNote = false;
  final _replyCtrl = TextEditingController();

  // Lookups
  List<Map<String, dynamic>> _staff = [];
  List<Map<String, dynamic>> _categories = [];
  List<Map<String, dynamic>> _departments = [];
  List<Map<String, dynamic>> _priorities = [];
  List<Map<String, dynamic>> _statuses = [];
  List<Map<String, dynamic>> _aiModels = [];
  List<Map<String, dynamic>> _cannedResponses = [];
  bool _liveChatOnline = true;

  StreamSubscription? _inboxWsSub;
  dynamic _inboxWsChannel;
  StreamSubscription? _convWsSub;
  dynamic _convWsChannel;
  String? _convWsId;
  Timer? _wsPingTimer;
  Timer? _syncTimer;
  Timer? _inboxReconnectTimer;
  Timer? _convReconnectTimer;
  StreamSubscription<TabSyncEvent>? _tabSyncSub;

  @override
  void initState() {
    super.initState();
    _activeSection = widget.initialTab.clamp(0, _sectionLabels.length - 1);
    _bootstrap();
    _startRealtimeSync();
    _tabSyncSub = listenTabSyncForPath(widget.basePath, (tab) {
      if (!mounted) return;
      final idx = tab.clamp(0, _sectionLabels.length - 1);
      if (_activeSection != idx) {
        setState(() => _activeSection = idx);
      }
    });
  }

  @override
  void didUpdateWidget(covariant LiveChatSupportScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      setState(() => _activeSection =
          widget.initialTab.clamp(0, _sectionLabels.length - 1));
    }
    if (widget.initialConversationId != oldWidget.initialConversationId &&
        widget.initialConversationId != null &&
        widget.initialConversationId!.isNotEmpty) {
      _selectConversation(widget.initialConversationId!);
    }
  }

  @override
  void dispose() {
    _tabSyncSub?.cancel();
    _wsPingTimer?.cancel();
    _syncTimer?.cancel();
    _inboxReconnectTimer?.cancel();
    _convReconnectTimer?.cancel();
    _inboxWsSub?.cancel();
    try {
      _inboxWsChannel?.sink?.close();
    } catch (_) {}
    _convWsSub?.cancel();
    try {
      _convWsChannel?.sink?.close();
    } catch (_) {}
    _searchCtrl.dispose();
    _replyCtrl.dispose();
    super.dispose();
  }

  void _switchSection(int idx) {
    setState(() => _activeSection = idx);
    updateTabUrl(widget.basePath, idx);
    dispatchTabChanged();
  }

  Future<void> _bootstrap() async {
    await Future.wait([_loadLookups(), _loadCanned(), _loadOnlineStatus()]);
    await _fetchInbox();
    _connectInboxWs();
  }

  void _startRealtimeSync() {
    _wsPingTimer?.cancel();
    _wsPingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      try {
        _inboxWsChannel?.sink?.add(jsonEncode({'type': 'ping'}));
      } catch (_) {}
      try {
        _convWsChannel?.sink?.add(jsonEncode({'type': 'ping'}));
      } catch (_) {}
    });
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted ||
          _activeSection != 0 ||
          !PageVisibilityService.instance.isVisible) {
        return;
      }
      if (_inboxWsSub != null &&
          (_detailConv == null || _convWsSub != null)) {
        return;
      }
      _fetchInbox(silent: true);
      final cid = _detailConv?['id']?.toString();
      if (cid != null && cid.isNotEmpty) {
        _selectConversation(cid, silent: true);
      }
    });
  }

  Future<void> _connectInboxWs() async {
    if (!mounted) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = ApiService.isPlatformMode
          ? (prefs.getString('platform_auth_token') ??
              prefs.getString('auth_token'))
          : (prefs.getString('auth_token') ??
              prefs.getString('platform_auth_token'));
      if (token == null || token.isEmpty || !mounted) return;
      _inboxWsSub?.cancel();
      try {
        _inboxWsChannel?.sink?.close();
      } catch (_) {}
      final channel = LiveChatApiService.instance.connectAdminInboxWs(token);
      _inboxWsChannel = channel;
      _inboxWsSub = channel.stream.listen(
        (raw) {
          final ev = jsonDecode(raw.toString()) as Map<String, dynamic>;
          if (ev['type'] == 'inbox_refresh' && mounted) {
            _fetchInbox(silent: true);
            if (_detailConv != null &&
                ev['conversation_id']?.toString() ==
                    _detailConv!['id']?.toString()) {
              _selectConversation(_detailConv!['id'].toString(), silent: true);
            }
          }
        },
        onError: (_) {
          _inboxWsSub = null;
          _inboxReconnectTimer?.cancel();
          if (mounted)
            _inboxReconnectTimer =
                Timer(const Duration(seconds: 3), _connectInboxWs);
        },
        onDone: () {
          _inboxWsSub = null;
          _inboxReconnectTimer?.cancel();
          if (mounted)
            _inboxReconnectTimer =
                Timer(const Duration(seconds: 3), _connectInboxWs);
        },
      );
    } catch (_) {}
  }

  Future<void> _connectConvWs(String convId) async {
    if (!mounted || _convWsId == convId && _convWsSub != null) return;
    _convWsId = convId;
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = ApiService.isPlatformMode
          ? (prefs.getString('platform_auth_token') ??
              prefs.getString('auth_token'))
          : (prefs.getString('auth_token') ??
              prefs.getString('platform_auth_token'));
      if (token == null || token.isEmpty || !mounted) return;
      _convWsSub?.cancel();
      try {
        _convWsChannel?.sink?.close();
      } catch (_) {}
      final channel =
          LiveChatApiService.instance.connectAdminConversationWs(convId, token);
      _convWsChannel = channel;
      _convWsSub = channel.stream.listen(
        (raw) {
          if (!mounted || _detailConv?['id']?.toString() != convId) return;
          final ev = jsonDecode(raw.toString()) as Map<String, dynamic>;
          final type = ev['type']?.toString();
          if (type == 'new_message' && ev['message'] is Map) {
            final msg = LiveChatMessage.fromJson(
                Map<String, dynamic>.from(ev['message']));
            if (!_messages.any((m) => m.id == msg.id)) {
              setState(() => _messages.add(msg));
            }
          } else if (type == 'agent_joined' || type == 'handover_status') {
            _selectConversation(convId, silent: true);
          }
        },
        onError: (_) {
          _convWsSub = null;
          _convReconnectTimer?.cancel();
          if (mounted && _detailConv?['id']?.toString() == convId) {
            _convReconnectTimer =
                Timer(const Duration(seconds: 3), () => _connectConvWs(convId));
          }
        },
        onDone: () {
          _convWsSub = null;
          _convReconnectTimer?.cancel();
          if (mounted && _detailConv?['id']?.toString() == convId) {
            _convReconnectTimer =
                Timer(const Duration(seconds: 3), () => _connectConvWs(convId));
          }
        },
      );
    } catch (_) {}
  }

  Future<void> _loadOnlineStatus() async {
    try {
      final cfg = await LiveChatApiService.instance.fetchConfig();
      final ops = (cfg['published_config']?['operations'] as Map?) ?? {};
      if (mounted)
        setState(() => _liveChatOnline = ops['live_chat_online'] != false);
    } catch (_) {}
  }

  Future<void> _loadLookups() async {
    try {
      final res = await LiveChatApiService.instance.fetchAdminLookups();
      if (!mounted) return;
      List<Map<String, dynamic>> parseList(dynamic v) => (v as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      setState(() {
        _staff = parseList(res['staff']);
        _categories = parseList(res['categories']);
        _departments = parseList(res['departments']);
        _priorities = parseList(res['priorities']);
        _statuses = parseList(res['statuses']);
        _aiModels = parseList(res['ai_models']);
      });
    } catch (_) {}
  }

  Future<void> _loadCanned() async {
    try {
      final res = await LiveChatApiService.instance.fetchCannedResponses();
      if (mounted) {
        setState(() => _cannedResponses = (res['data'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList());
      }
    } catch (_) {}
  }

  Future<void> _fetchInbox({bool silent = false}) async {
    if (!silent) setState(() => _loadingInbox = true);
    try {
      final res = await LiveChatApiService.instance.fetchInbox(
        tab: _inboxTab,
        search: _searchCtrl.text,
        page: _page,
      );
      if (!mounted) return;
      final list = (res['data'] as List? ?? [])
          .whereType<Map>()
          .map((e) => LiveChatConversationSummary.fromJson(
              Map<String, dynamic>.from(e)))
          .toList();
      setState(() {
        _kpis = LiveChatKpis.fromJson(
            res['kpis'] is Map ? Map<String, dynamic>.from(res['kpis']) : null);
        _convs = list;
        _total = (res['total'] as num?)?.toInt() ?? list.length;
        _loadingInbox = false;
      });
      final targetInitId = widget.initialConversationId;
      if (targetInitId != null &&
          targetInitId.isNotEmpty &&
          _detailConv == null) {
        await _selectConversation(targetInitId);
      } else if (list.isNotEmpty &&
          (_detailConv == null ||
              !list.any((c) => c.id == _detailConv!['id']?.toString()))) {
        await _selectConversation(list.first.id);
      }
    } catch (_) {
      if (mounted) setState(() => _loadingInbox = false);
    }
  }

  Future<void> _selectConversation(String id, {bool silent = false}) async {
    _selectedConvId = id;
    if (!silent) {
      setState(() {
        _loadingDetail = true;
        _detailError = null;
      });
    }
    try {
      final res = await LiveChatApiService.instance.fetchDetail(id);
      if (!mounted) return;
      final convMap = res['conversation'];
      final visMap = res['visitor'];
      if (convMap is! Map || visMap is! Map) {
        throw Exception(
            res['detail']?.toString() ?? res['error']?.toString() ?? 'Invalid conversation response');
      }
      setState(() {
        _detailError = null;
        _detailConv = Map<String, dynamic>.from(convMap);
        _detailVisitor = Map<String, dynamic>.from(visMap);
        _messages = (res['messages'] as List? ?? [])
            .whereType<Map>()
            .map((e) => LiveChatMessage.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        _prevConvs = (res['previous_conversations'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _relatedEnquiries = (res['related_enquiries'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loadingDetail = false;
      });
      _connectConvWs(id);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingDetail = false;
          _detailError = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _sendReply({bool resolve = false}) async {
    if (_detailConv == null) return;
    final txt = _replyCtrl.text.trim();
    if (txt.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await LiveChatApiService.instance
          .sendAgentReplyOrNote(_detailConv!['id'].toString(), {
        'body_text': txt,
        'is_internal': _isInternalNote,
        'mark_resolved': resolve && !_isInternalNote,
      });
      _replyCtrl.clear();
      await _selectConversation(_detailConv!['id'].toString(), silent: true);
      await _fetchInbox(silent: true);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed: $e'), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _runAiSuggest() async {
    if (_detailConv == null) return;
    setState(() => _loadingAiSuggest = true);
    try {
      final res = await LiveChatApiService.instance
          .fetchAiSuggestion(_detailConv!['id'].toString());
      if (mounted && res['suggested_reply'] != null) {
        setState(() {
          _isInternalNote = false;
          _replyCtrl.text = res['suggested_reply'].toString();
        });
      }
    } finally {
      if (mounted) setState(() => _loadingAiSuggest = false);
    }
  }

  Future<void> _handoverChatToAi(String convId) async {
    final reasonCtrl = TextEditingController();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: const Text('Handover Chat to AI Assistant'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Transfer this conversation back to EduAI so automated AI replies resume for the visitor.',
                    style: TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: reasonCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Handover Note (optional)',
                      hintText:
                          'e.g. Issue resolved, returning to AI for follow-ups',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.smart_toy_outlined, size: 16),
            label: const Text('Handover to AI'),
            style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Colors.white),
          ),
        ],
      ),
    );
    final note = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (confirm != true || !mounted) return;
    try {
      await LiveChatApiService.instance.handoverToAi(convId, reason: note);
      await _selectConversation(convId, silent: true);
      await _fetchInbox(silent: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Conversation handed over to AI Assistant.'),
              backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Handover failed: $e'),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _convertToEnquiry() async {
    if (_detailConv == null || _detailVisitor == null) return;
    final emailCtrl =
        TextEditingController(text: _detailVisitor!['email']?.toString() ?? '');
    final nameCtrl = TextEditingController(
        text: _detailVisitor!['full_name']?.toString() ?? '');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: const Text('Convert Conversation to Contact Enquiry'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Visitor Name *',
                          border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  TextField(
                      controller: emailCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Visitor Email *',
                          border: OutlineInputBorder())),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (emailCtrl.text.trim().isEmpty) return;
              final res = await LiveChatApiService.instance
                  .adminConvertToEnquiry(_detailConv!['id'].toString(), {
                'full_name': nameCtrl.text.trim(),
                'email': emailCtrl.text.trim(),
              });
              if (ctx.mounted) Navigator.pop(ctx);
              await _selectConversation(_detailConv!['id'].toString(),
                  silent: true);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text('Linked Enquiry: ${res['reference_number']}'),
                    backgroundColor: Colors.green));
              }
            },
            child: const Text('Create & Link Enquiry'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final kbOpen = MediaQuery.viewInsetsOf(context).bottom > 40;
    final isMobileChatMode =
        screenWidth < 900 && _activeSection == 0 && _mobileShowChat;
    final isMobileInboxMode =
        screenWidth < 900 && _activeSection == 0 && !_mobileShowChat;

    return Scaffold(
      key: _chatScaffoldKey,
      backgroundColor:
          isDark ? const Color(0xFF0B0E1A) : const Color(0xFFF4F6FA),
      endDrawer: screenWidth < 1200 && _activeSection == 0 && _detailConv != null
          ? Drawer(
              width: min(340.0, screenWidth * 0.88),
              child: SafeArea(
                child: _buildRightDetailsPanel(),
              ),
            )
          : null,
      body: SafeArea(
        child: isMobileChatMode
            ? Padding(
                padding: const EdgeInsets.all(8),
                child: _buildCentralWorkspace(isMobileFullScreen: true),
              )
            : isMobileInboxMode
                ? Padding(
                    padding: EdgeInsets.fromLTRB(
                        12, kbOpen ? 6 : 10, 12, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!kbOpen) ...[
                          _buildHeader(compact: true),
                          const SizedBox(height: 8),
                          _buildSectionTabs(isDark),
                          const SizedBox(height: 8),
                        ],
                        Expanded(child: _buildLeftConversationsList()),
                      ],
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildHeader(),
                        const SizedBox(height: 14),
                        _buildKpiStrip(isDark),
                        const SizedBox(height: 14),
                        _buildSectionTabs(isDark),
                        const SizedBox(height: 16),
                        _buildActiveView(),
                      ],
                    ),
                  ),
      ),
    );
  }

  Widget _buildHeader({bool compact = false}) {
    if (compact) {
      return Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.forum_outlined,
                color: Colors.white, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Live Chat & AI Support',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.outfit(
                  fontSize: 17, fontWeight: FontWeight.bold),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: (_liveChatOnline ? Colors.green : Colors.orange)
                  .withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 4,
                  backgroundColor:
                      _liveChatOnline ? Colors.green : Colors.orange,
                ),
                const SizedBox(width: 5),
                Text(
                  _liveChatOnline ? 'Online' : 'Offline',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: _liveChatOnline
                        ? Colors.green.shade700
                        : Colors.orange.shade800,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Chat Settings',
            icon: const Icon(Icons.settings_outlined, size: 20),
            onPressed: () => _switchSection(10),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: LiveChatRingService.instance.isMuted,
            builder: (_, muted, __) => IconButton(
              tooltip: muted ? 'Unmute Incoming Ring' : 'Mute Incoming Ring',
              icon: Icon(
                muted
                    ? Icons.notifications_off_outlined
                    : Icons.notifications_active_outlined,
                size: 20,
                color: muted ? Colors.grey : Theme.of(context).colorScheme.primary,
              ),
              onPressed: LiveChatRingService.instance.toggleMute,
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'More actions',
            onSelected: (f) {
              if (f == 'preview') {
                _switchSection(6);
              } else {
                LiveChatApiService.instance
                    .exportConversations(format: f, tab: _inboxTab)
                    .catchError((e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Export failed: $e')),
                    );
                  }
                  return '';
                });
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'preview', child: Text('Preview Widget')),
              PopupMenuItem(value: 'csv', child: Text('Export CSV')),
              PopupMenuItem(value: 'xlsx', child: Text('Export Excel (.xlsx)')),
            ],
          ),
        ],
      );
    }

    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 10,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Theme.of(context).colorScheme.primary,
                    Theme.of(context).colorScheme.primary.withValues(alpha: 0.78),
                  ],
                ),
                borderRadius: BorderRadius.circular(13),
                boxShadow: [
                  BoxShadow(
                    color: Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.24),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: const Icon(Icons.forum_outlined,
                  color: Colors.white, size: 22),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      ApiService.isPlatformMode
                          ? 'Partner Live Chat & AI Concierge'
                          : 'Live Chat & AI Support',
                      style: GoogleFonts.outfit(
                          fontSize: 22, fontWeight: FontWeight.bold)),
                  Text(
                      ApiService.isPlatformMode
                          ? 'Manage partner portal live chat, AI automation, support advisors, handovers & knowledge base.'
                          : 'Manage website live chat, EduAI admissions & student support, advisors, handovers & knowledge base.',
                      style:
                          GoogleFonts.dmSans(fontSize: 12.5, color: Colors.grey)),
                ],
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: (_liveChatOnline ? Colors.green : Colors.orange)
                    .withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: (_liveChatOnline ? Colors.green : Colors.orange)
                      .withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                      radius: 4.5,
                      backgroundColor:
                          _liveChatOnline ? Colors.green : Colors.orange),
                  const SizedBox(width: 6),
                  Text(
                      _liveChatOnline
                          ? 'Live Chat: Online'
                          : 'Live Chat: Offline',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _liveChatOnline
                              ? Colors.green.shade700
                              : Colors.orange.shade800)),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                color: (_inboxWsChannel != null ? Colors.indigo : Colors.grey)
                    .withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _inboxWsChannel != null ? Icons.bolt_rounded : Icons.sync,
                    size: 13,
                    color: _inboxWsChannel != null
                        ? Colors.indigo
                        : Colors.grey.shade600,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _inboxWsChannel != null ? 'Realtime' : 'Syncing',
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: _inboxWsChannel != null
                            ? Colors.indigo
                            : Colors.grey.shade600),
                  ),
                ],
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: LiveChatRingService.instance.isMuted,
              builder: (_, muted, __) => OutlinedButton.icon(
                onPressed: LiveChatRingService.instance.toggleMute,
                icon: Icon(
                  muted
                      ? Icons.notifications_off_outlined
                      : Icons.notifications_active_outlined,
                  size: 15,
                  color: muted ? Colors.grey : Colors.amber.shade700,
                ),
                label: Text(muted ? 'Muted' : 'Ring On',
                    style: const TextStyle(fontSize: 12)),
              ),
            ),
            OutlinedButton.icon(
                onPressed: () => _switchSection(6),
                icon: const Icon(Icons.preview_outlined, size: 16),
                label: const Text('Preview Widget')),
            PopupMenuButton<String>(
              onSelected: (f) => LiveChatApiService.instance
                  .exportConversations(format: f, tab: _inboxTab)
                  .catchError((e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Export failed: $e')),
                  );
                }
                return '';
              }),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'csv', child: Text('Export CSV')),
                PopupMenuItem(
                    value: 'xlsx', child: Text('Export Excel (.xlsx)')),
              ],
              child:
                  const OutlinedButton(onPressed: null, child: Text('Export')),
            ),
            ElevatedButton.icon(
              onPressed: () => _switchSection(10),
              icon: const Icon(Icons.settings_outlined, size: 16),
              label: const Text('Chat Settings'),
              style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Colors.white),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildKpiStrip(bool isDark) {
    Widget card(String label, String value, IconData icon, Color accent,
        String tabKey) {
      final active = _inboxTab == tabKey && _activeSection == 0;
      return InkWell(
        onTap: () {
          if (_activeSection != 0) _switchSection(0);
          setState(() {
            _inboxTab = tabKey;
            _page = 1;
          });
          _fetchInbox();
        },
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 175,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: active
                ? accent.withValues(alpha: isDark ? 0.16 : 0.06)
                : (isDark ? const Color(0xFF15192B) : Colors.white),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
                width: active ? 1.5 : 1,
                color: active
                    ? accent
                    : (isDark ? Colors.white12 : const Color(0xFFE2E8F0))),
            boxShadow: active
                ? [
                    BoxShadow(
                        color: accent.withValues(alpha: 0.15),
                        blurRadius: 10,
                        offset: const Offset(0, 3))
                  ]
                : null,
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(9)),
                child: Icon(icon, size: 18, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(value,
                        style: GoogleFonts.outfit(
                            fontSize: 17, fontWeight: FontWeight.bold)),
                    Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            const TextStyle(fontSize: 11, color: Colors.grey)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        card('Total Conversations', '${_kpis.totalConversations}',
            Icons.chat_outlined, Theme.of(context).colorScheme.primary, 'ALL'),
        card('Handled by Agents', '${_kpis.handledByAgents}',
            Icons.headset_mic_outlined, Colors.green, 'AGENT_HANDLED'),
        card('Handled by AI', '${_kpis.handledByAi}', Icons.smart_toy_outlined,
            Colors.blue, 'AI_HANDLED'),
        card('Active Visitors', '${_kpis.activeVisitors}', Icons.people_outline,
            Colors.pink, 'OPEN'),
        card('Waiting in Queue', '${_kpis.waitingInQueue}',
            Icons.hourglass_bottom_outlined, Colors.orange, 'WAITING'),
        card('Resolution Rate', '${_kpis.resolutionRatePct}%',
            Icons.check_circle_outline, Colors.teal, 'RESOLVED'),
        card('Avg First Response', '${_kpis.avgFirstResponseSeconds}s',
            Icons.timer_outlined, Colors.indigo, 'ALL'),
        card('User Satisfaction', '${_kpis.avgCsat}/5', Icons.star_outline,
            Colors.amber.shade700, 'ALL'),
      ],
    );
  }

  Widget _buildSectionTabs(bool isDark) {
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF15192B) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: List.generate(_sectionLabels.length, (i) {
            final active = _activeSection == i;
            final primary = Theme.of(context).colorScheme.primary;
            final icon = _sectionIcons[i];
            final badgeCount = i == 0 ? _kpis.waitingInQueue : 0;
            return Padding(
              padding: const EdgeInsets.only(right: 6),
              child: InkWell(
                onTap: () => _switchSection(i),
                borderRadius: BorderRadius.circular(10),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                  decoration: BoxDecoration(
                    color: active
                        ? primary
                        : (isDark
                            ? const Color(0xFF1E243B)
                            : const Color(0xFFF8FAFC)),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: active
                            ? primary
                            : (isDark
                                ? Colors.white10
                                : const Color(0xFFE2E8F0))),
                    boxShadow: active
                        ? [
                            BoxShadow(
                                color: primary.withValues(alpha: 0.25),
                                blurRadius: 8,
                                offset: const Offset(0, 2))
                          ]
                        : null,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon,
                          size: 14,
                          color: active
                              ? Colors.white
                              : (isDark
                                  ? Colors.white70
                                  : const Color(0xFF475569))),
                      const SizedBox(width: 6),
                      Text(
                        _sectionLabels[i],
                        style: GoogleFonts.dmSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: active
                                ? Colors.white
                                : (isDark
                                    ? Colors.white70
                                    : const Color(0xFF334155))),
                      ),
                      if (badgeCount > 0) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: active ? Colors.white : Colors.orange,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$badgeCount',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: active ? primary : Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  Widget _buildActiveView() {
    switch (_activeSection) {
      case 1:
        return LiveChatVisitorsSubtab(onOpenConversation: (cid) {
          _switchSection(0);
          _selectConversation(cid);
        });
      case 2:
        return LiveChatAiAssistantSubtab(
            aiModels: _aiModels, onConfigChanged: _loadOnlineStatus);
      case 3:
        return const LiveChatAgentsTeamsSubtab();
      case 4:
        return const LiveChatAutomationSubtab();
      case 5:
        return const LiveChatReportsSubtab();
      case 6:
        return LiveChatWidgetSetupSubtab(onPublished: _loadOnlineStatus);
      case 7:
        return LiveChatAutoAssignmentSubtab(
          categories: _categories,
          departments: _departments,
          onChanged: _loadOnlineStatus,
        );
      case 8:
        return LiveChatCannedResponsesSubtab(onChanged: _loadCanned);
      case 9:
        return LiveChatKnowledgeBaseSubtab(
          portalScope: ApiService.isPlatformMode ? 'partner' : 'institute',
        );
      case 10:
        return LiveChatSettingsSubtab(onChanged: _loadOnlineStatus);
      case 11:
        return const LiveChatAuditLogSubtab();
      default:
        return _buildThreePanelInbox();
    }
  }

  Widget _buildThreePanelInbox() {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isWide = screenWidth >= 1200;
    final isTablet = screenWidth >= 900 && screenWidth < 1200;
    final leftList = _buildLeftConversationsList();
    final centerChat = _buildCentralWorkspace();
    final rightMeta = _buildRightDetailsPanel();

    if (isWide) {
      return SizedBox(
        height: 680,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 310, child: leftList),
            const SizedBox(width: 12),
            Expanded(flex: 5, child: centerChat),
            const SizedBox(width: 12),
            SizedBox(width: 310, child: rightMeta),
          ],
        ),
      );
    }
    if (isTablet) {
      return SizedBox(
        height: 640,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 290, child: leftList),
            const SizedBox(width: 12),
            Expanded(child: centerChat),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: 360, child: leftList),
        const SizedBox(height: 12),
        SizedBox(height: 520, child: centerChat),
        const SizedBox(height: 12),
        rightMeta,
      ],
    );
  }

  Widget _panelBox({required Widget child}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF15192B) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }

  Widget _buildLeftConversationsList() {
    final tabs = [
      ('ALL', 'All'),
      ('OPEN', 'Open'),
      ('WAITING', 'Waiting'),
      ('ASSIGNED_TO_ME', 'Mine'),
      ('AI_HANDLED', 'AI'),
      ('RESOLVED', 'Resolved'),
    ];
    return _panelBox(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: tabs.map((t) {
                      final active = _inboxTab == t.$1;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(t.$2,
                              style: TextStyle(
                                  fontSize: 11,
                                  color: active ? Colors.white : null)),
                          selected: active,
                          selectedColor: Theme.of(context).colorScheme.primary,
                          onSelected: (_) {
                            setState(() {
                              _inboxTab = t.$1;
                              _page = 1;
                            });
                            _fetchInbox();
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _searchCtrl,
                  onSubmitted: (_) => _fetchInbox(),
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.search, size: 17),
                    hintText: 'Search visitor, CHT ref, text...',
                    suffixIcon: IconButton(
                        icon: const Icon(Icons.refresh, size: 16),
                        onPressed: _fetchInbox),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _loadingInbox
                ? const Center(child: CircularProgressIndicator())
                : _convs.isEmpty
                    ? const Center(
                        child: Text('No conversations found.',
                            style: TextStyle(color: Colors.grey)))
                    : ListView.separated(
                        itemCount: _convs.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final c = _convs[i];
                          final selected =
                              (_selectedConvId ?? _detailConv?['id']?.toString()) == c.id;
                          return ListTile(
                            selected: selected,
                            selectedTileColor: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.1),
                            onTap: () {
                              if (MediaQuery.sizeOf(context).width < 900) {
                                setState(() => _mobileShowChat = true);
                              }
                              _selectConversation(c.id);
                            },
                            leading: CircleAvatar(
                              radius: 17,
                              backgroundColor: Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.18),
                              child: Text(
                                  c.visitorName.isNotEmpty
                                      ? c.visitorName[0].toUpperCase()
                                      : 'V',
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary)),
                            ),
                            title: Row(
                              children: [
                                Expanded(
                                    child: Text(c.visitorName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13))),
                                if (c.unreadAgentCount > 0)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 1),
                                    decoration: BoxDecoration(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                        borderRadius: BorderRadius.circular(8)),
                                    child: Text('${c.unreadAgentCount}',
                                        style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold)),
                                  ),
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(c.lastMessagePreview ?? c.referenceNumber,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11.5)),
                                const SizedBox(height: 3),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                        c.agentHandled
                                            ? 'Live Agent'
                                            : 'AI Handled',
                                        style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                            color: c.agentHandled
                                                ? Colors.teal
                                                : Colors.blue)),
                                    Text(c.status,
                                        style: const TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.grey)),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('$_total total',
                    style: const TextStyle(fontSize: 11, color: Colors.grey)),
                Row(children: [
                  IconButton(
                      icon: const Icon(Icons.chevron_left, size: 18),
                      onPressed: _page > 1
                          ? () {
                              _page--;
                              _fetchInbox();
                            }
                          : null),
                  Text('$_page',
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.bold)),
                  IconButton(
                      icon: const Icon(Icons.chevron_right, size: 18),
                      onPressed: (_page * 15) < _total
                          ? () {
                              _page++;
                              _fetchInbox();
                            }
                          : null),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCentralWorkspace({bool isMobileFullScreen = false}) {
    if (_loadingDetail) {
      return _panelBox(child: const Center(child: CircularProgressIndicator()));
    }
    if (_detailConv == null) {
      if (_detailError != null && _selectedConvId != null) {
        return _panelBox(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline,
                      size: 36, color: Colors.redAccent),
                  const SizedBox(height: 10),
                  Text('Failed to load conversation',
                      style: GoogleFonts.outfit(
                          fontSize: 15, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Text(_detailError!,
                      textAlign: TextAlign.center,
                      style:
                          const TextStyle(fontSize: 12, color: Colors.grey)),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    onPressed: () => _selectConversation(_selectedConvId!),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        );
      }
      return _panelBox(
          child: const Center(
              child: Text('Select a conversation from the left panel')));
    }
    final conv = _detailConv!;
    final handover = conv['handover_status']?.toString() ?? 'AI_ACTIVE';
    final status = conv['status']?.toString() ?? 'Open';
    final perm = ref.watch(permissionProvider);
    final canHandoverAi = perm.isLoaded
        ? perm.hasAnyPermission(const [
            'live_chat.feature.ai_handover',
            'live_chat.feature.reply',
            'live_chat.screen.main.update',
          ])
        : true;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final showDrawerButton = isMobileFullScreen || screenWidth < 1200;

    return _panelBox(
      child: Column(
        children: [
          // Header
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: isMobileFullScreen ? 8 : 14,
              vertical: isMobileFullScreen ? 6 : 10,
            ),
            child: Row(
              children: [
                if (isMobileFullScreen)
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    tooltip: 'Back to Inbox',
                    onPressed: () => setState(() => _mobileShowChat = false),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _detailVisitor?['full_name']?.toString() ?? 'Visitor',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.outfit(
                            fontSize: 15.5, fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '${conv['reference_number']} • $handover • ${conv['assigned_agent_name'] ?? 'Unassigned'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 11, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
                if (isMobileFullScreen) ...[
                  if (handover == 'WAITING_FOR_AGENT' ||
                      handover == 'AGENT_ASSIGNED')
                    IconButton(
                      tooltip: 'Join Chat',
                      icon: const Icon(Icons.check_circle, color: Colors.teal),
                      onPressed: () async {
                        await LiveChatApiService.instance
                            .acceptHandover(conv['id'].toString());
                        await _selectConversation(conv['id'].toString(),
                            silent: true);
                        await _fetchInbox(silent: true);
                      },
                    ),
                  IconButton(
                    tooltip: 'Visitor Details & History',
                    icon: const Icon(Icons.info_outline_rounded),
                    onPressed: () =>
                        _chatScaffoldKey.currentState?.openEndDrawer(),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Chat actions',
                    onSelected: (action) async {
                      if (action == 'handover') {
                        await _handoverChatToAi(conv['id'].toString());
                      } else if (action == 'resolve') {
                        await LiveChatApiService.instance.updateStatus(
                            conv['id'].toString(), {'status': 'Resolved'});
                        await _selectConversation(conv['id'].toString(),
                            silent: true);
                        await _fetchInbox(silent: true);
                      }
                    },
                    itemBuilder: (_) => [
                      if (canHandoverAi &&
                          status != 'Closed' &&
                          (handover != 'AI_ACTIVE' ||
                              conv['mode'] == 'LIVE_AGENT' ||
                              conv['mode'] == 'human'))
                        const PopupMenuItem(
                          value: 'handover',
                          child: Row(
                            children: [
                              Icon(Icons.smart_toy_outlined, size: 16),
                              SizedBox(width: 8),
                              Text('Handover to AI'),
                            ],
                          ),
                        ),
                      const PopupMenuItem(
                        value: 'resolve',
                        child: Row(
                          children: [
                            Icon(Icons.check_circle_outline, size: 16),
                            SizedBox(width: 8),
                            Text('Resolve'),
                          ],
                        ),
                      ),
                    ],
                  ),
                ] else ...[
                  Flexible(
                    flex: 0,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (handover == 'WAITING_FOR_AGENT' ||
                            handover == 'AGENT_ASSIGNED')
                          ElevatedButton.icon(
                            onPressed: () async {
                              await LiveChatApiService.instance
                                  .acceptHandover(conv['id'].toString());
                              await _selectConversation(conv['id'].toString(),
                                  silent: true);
                              await _fetchInbox(silent: true);
                            },
                            icon: const Icon(Icons.check, size: 15),
                            label: const Text('Join Chat',
                                style: TextStyle(fontSize: 12)),
                            style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.teal,
                                foregroundColor: Colors.white),
                          ),
                        if (canHandoverAi &&
                            status != 'Closed' &&
                            (handover != 'AI_ACTIVE' ||
                                conv['mode'] == 'LIVE_AGENT' ||
                                conv['mode'] == 'human'))
                          OutlinedButton.icon(
                            onPressed: () =>
                                _handoverChatToAi(conv['id'].toString()),
                            icon: const Icon(Icons.smart_toy_outlined, size: 15),
                            label: const Text('Handover to AI',
                                style: TextStyle(fontSize: 12)),
                          ),
                        ElevatedButton.icon(
                          onPressed: () async {
                            await LiveChatApiService.instance.updateStatus(
                                conv['id'].toString(), {'status': 'Resolved'});
                            await _selectConversation(conv['id'].toString(),
                                silent: true);
                            await _fetchInbox(silent: true);
                          },
                          icon: const Icon(Icons.check_circle_outline, size: 15),
                          label: const Text('Resolve',
                              style: TextStyle(fontSize: 12)),
                          style: ElevatedButton.styleFrom(
                              backgroundColor:
                                  Theme.of(context).colorScheme.primary,
                              foregroundColor: Colors.white),
                        ),
                        if (showDrawerButton)
                          IconButton(
                            tooltip: 'Visitor Details & History',
                            icon: const Icon(Icons.info_outline_rounded),
                            onPressed: () =>
                                _chatScaffoldKey.currentState?.openEndDrawer(),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          if (handover == 'WAITING_FOR_AGENT')
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.12),
                border: Border(
                  bottom: BorderSide(
                      color: Colors.orange.withValues(alpha: 0.3)),
                ),
              ),
              child: Row(
                children: [
                  const Icon(Icons.notifications_active_rounded,
                      size: 16, color: Colors.orange),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Visitor requested a human advisor — AI keeps engaging until you join.',
                      style: TextStyle(
                          fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      await LiveChatApiService.instance
                          .acceptHandover(conv['id'].toString());
                      await _selectConversation(conv['id'].toString(),
                          silent: true);
                      await _fetchInbox(silent: true);
                    },
                    icon: const Icon(Icons.check, size: 14),
                    label: const Text('Join Now',
                        style: TextStyle(fontSize: 11.5)),
                  ),
                ],
              ),
            ),
          // Timeline Messages
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(14),
              children: [
                if (conv['ai_summary'] is Map)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                        color: Colors.blue.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: Colors.blue.withValues(alpha: 0.35))),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                                conv['ai_summary_verified'] == true
                                    ? 'Handover Summary (Verified)'
                                    : 'AI Handover Summary (Unverified)',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 12)),
                            TextButton(
                              onPressed: () async {
                                await LiveChatApiService.instance.updateSummary(
                                    conv['id'].toString(),
                                    Map<String, dynamic>.from(
                                        conv['ai_summary']));
                                _selectConversation(conv['id'].toString(),
                                    silent: true);
                              },
                              child: const Text('Verify',
                                  style: TextStyle(fontSize: 11.5)),
                            ),
                          ],
                        ),
                        Text(conv['ai_summary']['summary']?.toString() ?? '',
                            style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                  ),
                ..._messages.map((m) {
                  final timeStr = DateFormatter.formatTime(m.createdAt, fallback: '');
                  final senderTypeUpper = m.senderType.toUpperCase();
                  final isVis = senderTypeUpper == 'VISITOR';
                  final isSys = senderTypeUpper == 'SYSTEM' && !m.isInternal;
                  if (isSys) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                            '${m.bodyText}${timeStr.isNotEmpty ? ' • $timeStr' : ''}',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.grey)),
                      ),
                    );
                  }
                  return Align(
                    alignment:
                        isVis ? Alignment.centerLeft : Alignment.centerRight,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      constraints: const BoxConstraints(maxWidth: 420),
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: m.isInternal
                            ? Colors.amber.withValues(alpha: 0.16)
                            : isVis
                                ? (Theme.of(context).brightness ==
                                        Brightness.dark
                                    ? Colors.white10
                                    : const Color(0xFFF1F5F9))
                                : Theme.of(context)
                                    .colorScheme
                                    .primary
                                    .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                        border: m.isInternal
                            ? Border.all(color: Colors.amber)
                            : null,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Flexible(
                                child: Builder(builder: (_) {
                                  final safeName = (!isVis &&
                                          m.senderName.contains('@'))
                                      ? (conv['assigned_agent_name']
                                                  ?.toString()
                                                  .isNotEmpty ==
                                              true
                                          ? conv['assigned_agent_name'].toString()
                                          : 'Support Agent')
                                      : m.senderName;
                                  return Text(
                                      '$safeName${m.isInternal ? ' (Private Internal Note)' : ' (${m.senderType})'}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold));
                                }),
                              ),
                              const SizedBox(width: 8),
                              Text(timeStr,
                                  style: const TextStyle(
                                      fontSize: 10, color: Colors.grey)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(m.bodyText,
                              style: const TextStyle(fontSize: 12.5)),
                        ],
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
          const Divider(height: 1),
          // Composer: Reply vs Internal Note + AI Suggest + Canned Response
          Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                        label: const Text('Reply',
                            style: TextStyle(fontSize: 11.5)),
                        selected: !_isInternalNote,
                        onSelected: (_) =>
                            setState(() => _isInternalNote = false)),
                    ChoiceChip(
                        label: const Text('Internal Note',
                            style: TextStyle(fontSize: 11.5)),
                        selected: _isInternalNote,
                        selectedColor: Colors.amber,
                        onSelected: (_) =>
                            setState(() => _isInternalNote = true)),
                    if (_cannedResponses.isNotEmpty)
                      PopupMenuButton<Map<String, dynamic>>(
                        onSelected: (c) {
                          var txt = c['body']?.toString() ?? '';
                          txt = txt
                              .replaceAll(
                                  '{{visitor_name}}',
                                  _detailVisitor?['full_name']?.toString() ??
                                      'Visitor')
                              .replaceAll('{{conversation_reference}}',
                                  conv['reference_number']?.toString() ?? '');
                          _replyCtrl.text = txt;
                        },
                        itemBuilder: (_) => _cannedResponses
                            .map((c) => PopupMenuItem(
                                value: c,
                                child: Text(
                                    '${c['subject']} - ${c['template_name']}')))
                            .toList(),
                        child: const Chip(
                            avatar: Icon(Icons.bolt, size: 14),
                            label:
                                Text('Canned', style: TextStyle(fontSize: 11))),
                      ),
                    OutlinedButton.icon(
                      onPressed: _openKbQuickInsertDialog,
                      icon: const Icon(Icons.auto_stories_outlined, size: 14),
                      label: const Text('Insert KB',
                          style: TextStyle(fontSize: 11.5)),
                    ),
                    OutlinedButton.icon(
                      onPressed: _loadingAiSuggest ? null : _runAiSuggest,
                      icon: _loadingAiSuggest
                          ? const SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.auto_awesome, size: 14),
                      label: const Text('AI Suggest',
                          style: TextStyle(fontSize: 11.5)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _replyCtrl,
                        maxLines: 3,
                        minLines: 2,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: _isInternalNote
                              ? 'Write private internal staff note (never visible to visitor)...'
                              : 'Type reply to visitor...',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      children: [
                        ElevatedButton.icon(
                          onPressed: _sending
                              ? null
                              : () => _sendReply(resolve: false),
                          icon: const Icon(Icons.send, size: 15),
                          label: const Text('Send'),
                          style: ElevatedButton.styleFrom(
                              backgroundColor:
                                  Theme.of(context).colorScheme.primary,
                              foregroundColor: Colors.white),
                        ),
                        const SizedBox(height: 6),
                        if (!_isInternalNote)
                          OutlinedButton(
                            onPressed: _sending
                                ? null
                                : () => _sendReply(resolve: true),
                            child: const Text('Send & Resolve',
                                style: TextStyle(fontSize: 10.5)),
                          ),
                      ],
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

  Widget _buildRightDetailsPanel() {
    if (_detailConv == null || _detailVisitor == null) {
      return _panelBox(
          child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(_detailError != null
                  ? 'Unable to load details.'
                  : 'Select a conversation to view details')));
    }
    final conv = _detailConv!;
    final vis = _detailVisitor!;
    return _panelBox(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                    child: TextButton(
                        onPressed: () => setState(() => _rightSubTab = 0),
                        child: Text('Details',
                            style: TextStyle(
                                fontWeight: _rightSubTab == 0
                                    ? FontWeight.bold
                                    : FontWeight.normal)))),
                Expanded(
                    child: TextButton(
                        onPressed: () => setState(() => _rightSubTab = 1),
                        child: Text('History (${_prevConvs.length})',
                            style: TextStyle(
                                fontWeight: _rightSubTab == 1
                                    ? FontWeight.bold
                                    : FontWeight.normal)))),
              ],
            ),
            const Divider(height: 8),
            Expanded(
              child: _rightSubTab == 0
                  ? ListView(
                      children: [
                        Text(vis['full_name']?.toString() ?? 'Visitor',
                            style: GoogleFonts.outfit(
                                fontSize: 14.5, fontWeight: FontWeight.bold)),
                        if (vis['email'] != null)
                          Text('Email: ${vis['email']}',
                              style: const TextStyle(
                                  fontSize: 11.5, color: Colors.grey)),
                        if (vis['mobile_number'] != null)
                          Text('Mobile: ${vis['mobile_number']}',
                              style: const TextStyle(
                                  fontSize: 11.5, color: Colors.grey)),
                        Text('Source Page: ${conv['source_page'] ?? '/'}',
                            style: const TextStyle(
                                fontSize: 11.5, color: Colors.grey)),
                        const SizedBox(height: 10),
                        if (_staff.isNotEmpty)
                          AppSearchableDropdown<String>.fromMenuItems(
                            value: conv['assigned_agent_id']?.toString() ?? '',
                            label: 'Assigned Agent',
                            items: [
                              const DropdownMenuItem(
                                  value: '', child: Text('Unassigned')),
                              ..._staff.map((s) => DropdownMenuItem(
                                  value: s['id'].toString(),
                                  child: Text(s['full_name'].toString()))),
                            ],
                            onChanged: (v) async {
                              await LiveChatApiService.instance
                                  .assignConversation(conv['id'].toString(), {
                                'assigned_agent_id':
                                    (v == null || v.isEmpty) ? null : v
                              });
                              _selectConversation(conv['id'].toString(),
                                  silent: true);
                              _fetchInbox(silent: true);
                            },
                          ),
                        const SizedBox(height: 8),
                        if (_categories.isNotEmpty)
                          Builder(builder: (_) {
                            final catVals = _categories
                                .map((c) => (c['code'] ?? c['value_code'] ?? '')
                                    .toString())
                                .where((v) => v.isNotEmpty)
                                .toList();
                            final rawCat =
                                conv['category_code']?.toString() ?? '';
                            final matchCat = catVals.firstWhere(
                              (v) => v.toLowerCase() == rawCat.toLowerCase(),
                              orElse: () => catVals.first,
                            );
                            return AppSearchableDropdown<String>.fromMenuItems(
                              value: matchCat,
                              label: 'Enquiry Category',
                              items: _categories.map((c) {
                                final code =
                                    (c['code'] ?? c['value_code'] ?? '')
                                        .toString();
                                final label = (c['label'] ??
                                        c['value_name'] ??
                                        c['name'] ??
                                        code)
                                    .toString();
                                return DropdownMenuItem(
                                    value: code, child: Text(label));
                              }).toList(),
                              onChanged: (v) async {
                                if (v != null && v.isNotEmpty) {
                                  await LiveChatApiService.instance
                                      .updateStatus(conv['id'].toString(),
                                          {'category_code': v});
                                  _selectConversation(conv['id'].toString(),
                                      silent: true);
                                }
                              },
                            );
                          }),
                        const SizedBox(height: 8),
                        if (_departments.isNotEmpty)
                          Builder(builder: (_) {
                            final deptVals = _departments
                                .map((d) => d['code'].toString())
                                .where((v) => v.isNotEmpty)
                                .toList();
                            final rawDept =
                                conv['department_code']?.toString() ?? '';
                            final matchDept = deptVals.firstWhere(
                              (v) => v.toLowerCase() == rawDept.toLowerCase(),
                              orElse: () => deptVals.isNotEmpty
                                  ? deptVals.first
                                  : 'GENERAL',
                            );
                            return AppSearchableDropdown<String>.fromMenuItems(
                              value: matchDept,
                              label: 'Department',
                              items: _departments
                                  .map((d) => DropdownMenuItem(
                                      value: d['code'].toString(),
                                      child: Text(
                                          (d['name'] ?? d['label'] ?? d['code'])
                                              .toString())))
                                  .toList(),
                              onChanged: (v) async {
                                if (v != null && v.isNotEmpty) {
                                  await LiveChatApiService.instance
                                      .updateStatus(conv['id'].toString(),
                                          {'department_code': v});
                                  _selectConversation(conv['id'].toString(),
                                      silent: true);
                                }
                              },
                            );
                          }),
                        const SizedBox(height: 8),
                        if (_priorities.isNotEmpty)
                          Builder(builder: (_) {
                            final prioLabels = _priorities
                                .map((p) => (p['label'] ??
                                        p['value_name'] ??
                                        p['name'] ??
                                        p['code'] ??
                                        '')
                                    .toString())
                                .where((v) => v.isNotEmpty)
                                .toList();
                            final rawPrio =
                                conv['priority']?.toString() ?? 'Medium';
                            final matchPrio = prioLabels.firstWhere(
                              (v) => v.toLowerCase() == rawPrio.toLowerCase(),
                              orElse: () => prioLabels.first,
                            );
                            return AppSearchableDropdown<String>.fromMenuItems(
                              value: matchPrio,
                              label: 'Priority',
                              items: _priorities.map((p) {
                                final lbl = (p['label'] ??
                                        p['value_name'] ??
                                        p['name'] ??
                                        p['code'] ??
                                        '')
                                    .toString();
                                return DropdownMenuItem(
                                    value: lbl, child: Text(lbl));
                              }).toList(),
                              onChanged: (v) async {
                                if (v != null && v.isNotEmpty) {
                                  await LiveChatApiService.instance
                                      .updateStatus(conv['id'].toString(),
                                          {'priority': v});
                                  _selectConversation(conv['id'].toString(),
                                      silent: true);
                                }
                              },
                            );
                          }),
                        const SizedBox(height: 8),
                        if (_statuses.isNotEmpty)
                          Builder(builder: (_) {
                            final stLabels = _statuses
                                .map((s) => (s['label'] ??
                                        s['value_name'] ??
                                        s['name'] ??
                                        s['code'] ??
                                        '')
                                    .toString())
                                .where((v) => v.isNotEmpty)
                                .toList();
                            final rawSt = conv['status']?.toString() ?? 'Open';
                            final matchSt = stLabels.firstWhere(
                              (v) => v.toLowerCase() == rawSt.toLowerCase(),
                              orElse: () => stLabels.first,
                            );
                            return AppSearchableDropdown<String>.fromMenuItems(
                              value: matchSt,
                              label: 'Status',
                              items: _statuses.map((s) {
                                final lbl = (s['label'] ??
                                        s['value_name'] ??
                                        s['name'] ??
                                        s['code'] ??
                                        '')
                                    .toString();
                                return DropdownMenuItem(
                                    value: lbl, child: Text(lbl));
                              }).toList(),
                              onChanged: (v) async {
                                if (v != null && v.isNotEmpty) {
                                  await LiveChatApiService.instance
                                      .updateStatus(
                                          conv['id'].toString(), {'status': v});
                                  _selectConversation(conv['id'].toString(),
                                      silent: true);
                                  _fetchInbox(silent: true);
                                }
                              },
                            );
                          }),
                        const Divider(height: 20),
                        Text('Contact Management Integration',
                            style: GoogleFonts.outfit(
                                fontSize: 13, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 6),
                        if (conv['linked_contact_query_id'] != null &&
                            widget.contactQueriesRoute != null &&
                            widget.contactQueriesRoute!.isNotEmpty)
                          OutlinedButton.icon(
                            onPressed: () =>
                                context.go(widget.contactQueriesRoute!),
                            icon: const Icon(Icons.link, size: 15),
                            label: const Text('View Linked Enquiry'),
                          )
                        else if (conv['linked_contact_query_id'] == null)
                          ElevatedButton.icon(
                            onPressed: _convertToEnquiry,
                            icon: const Icon(Icons.forward_to_inbox, size: 15),
                            label: const Text('Create Formal Enquiry',
                                style: TextStyle(fontSize: 12)),
                            style: ElevatedButton.styleFrom(
                                backgroundColor:
                                    Theme.of(context).colorScheme.primary,
                                foregroundColor: Colors.white),
                          ),
                      ],
                    )
                  : ListView(
                      children: [
                        Text('Previous Conversations (${_prevConvs.length})',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 12)),
                        ..._prevConvs.map((pc) => ListTile(
                            dense: true,
                            title: Text(pc['reference_number'].toString()),
                            subtitle: Text(pc['status'].toString()),
                            onTap: () =>
                                _selectConversation(pc['id'].toString()))),
                        const Divider(),
                        Text(
                            'Related Contact Enquiries (${_relatedEnquiries.length})',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 12)),
                        ..._relatedEnquiries.map((re) => ListTile(
                            dense: true,
                            title: Text(
                                '${re['reference_number']} • ${re['status']}'),
                            subtitle: Text(re['subject'].toString()))),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
