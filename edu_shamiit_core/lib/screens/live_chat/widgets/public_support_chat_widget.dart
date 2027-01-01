import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../../config/app_config.dart';
import '../../../utils/date_formatter.dart';
import '../../../utils/page_visibility_service.dart';
import '../../../widgets/dropdowns/dropdowns.dart';
import '../models/live_chat_models.dart';
import '../services/live_chat_api_service.dart';
import 'chat_rich_text.dart';

class PublicSupportChatWidget extends StatefulWidget {
  final String currentPath;
  final bool previewMode;
  final bool forceExpanded;
  final Map<String, dynamic>? overrideConfig;

  const PublicSupportChatWidget({
    super.key,
    this.currentPath = '/',
    this.previewMode = false,
    this.forceExpanded = false,
    this.overrideConfig,
  });

  @override
  State<PublicSupportChatWidget> createState() => _PublicSupportChatWidgetState();
}

class _PublicSupportChatWidgetState extends State<PublicSupportChatWidget> {
  final _msgCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  // Optional handover/enquiry identity fields
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _mobileCtrl = TextEditingController();

  bool _isExpanded = false;
  bool _showTooltip = false;
  bool _loadingBootstrap = true;
  bool _sending = false;
  bool _uploading = false;
  int _activeTab = 0; // 0=AI Assistant, 1=Live Agent, 2=My Chats

  String? _sessionToken;
  String? _conversationId;
  String _conversationRef = '';
  String _handoverStatus = 'AI_ACTIVE';
  String _mode = 'HYBRID';
  String _selectedCat = 'GENERAL';
  int _unreadCount = 0;

  Map<String, dynamic> _bootstrap = {};
  List<Map<String, dynamic>> _prevChats = [];
  List<Map<String, dynamic>> _categories = [];
  List<LiveChatMessage> _messages = [];
  final List<Map<String, dynamic>> _pendingAttachments = [];

  bool _showIdentityPrompt = false;
  bool _showEnquiryForm = false;
  String? _preChatError;
  String? _sessionError;
  bool _preChatSubmitted = false;
  String? _convertedEnquiryRef;

  String _ringStatus = 'NONE';
  Map<String, dynamic> _liveAvailability = {};

  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSub;
  Timer? _wsPingTimer;
  Timer? _wsReconnectTimer;
  Timer? _fallbackPoll;

  bool get _needsPreChat =>
      !widget.previewMode &&
      !_preChatSubmitted &&
      (_nameCtrl.text.trim().isEmpty ||
          (_emailCtrl.text.trim().isEmpty && _mobileCtrl.text.trim().isEmpty));

  @override
  void initState() {
    super.initState();
    _isExpanded = widget.forceExpanded;
    _initBootstrap();
  }

  @override
  void didUpdateWidget(covariant PublicSupportChatWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.forceExpanded && !_isExpanded) {
      setState(() => _isExpanded = true);
    }
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _wsPingTimer?.cancel();
    _wsReconnectTimer?.cancel();
    _wsChannel?.sink.close();
    _fallbackPoll?.cancel();
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _mobileCtrl.dispose();
    super.dispose();
  }

  Map<String, dynamic> get _availabilityMap {
    if (_liveAvailability.isNotEmpty) return _liveAvailability;
    if (_bootstrap['availability'] is Map) {
      return Map<String, dynamic>.from(_bootstrap['availability'] as Map);
    }
    return _opsCfg;
  }

  void _syncRingState({String? ringStatus, dynamic ringExpiresRaw, dynamic availability}) {
    if (availability is Map) {
      _liveAvailability = Map<String, dynamic>.from(availability);
    }
    if (ringStatus != null) {
      _ringStatus = ringStatus;
    }
  }

  Future<void> _initBootstrap() async {
    try {
      final token = await LiveChatApiService.instance.getStoredSessionToken();
      final res = await LiveChatApiService.instance.fetchPublicBootstrap(
        sessionToken: token,
        sourcePage: widget.currentPath,
      );
      if (!mounted) return;
      final v = res['visitor'] is Map ? Map<String, dynamic>.from(res['visitor']) : <String, dynamic>{};
      final prevs = (res['previous_conversations'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      final cats = (res['categories'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      final hasIdentity = (v['full_name']?.toString().trim().isNotEmpty ?? false) &&
          ((v['email']?.toString().trim().isNotEmpty ?? false) || (v['mobile_number']?.toString().trim().isNotEmpty ?? false));
      final validToken = (token != null && token.isNotEmpty && v.isNotEmpty) ? token : null;
      if (token != null && token.isNotEmpty && v.isEmpty) {
        unawaited(LiveChatApiService.instance.clearStoredSessionToken());
      }
      setState(() {
        _sessionToken = validToken;
        _sessionError = null;
        _bootstrap = res;
        _prevChats = prevs;
        _categories = cats;
        _nameCtrl.text = v['full_name']?.toString() ?? '';
        _emailCtrl.text = v['email']?.toString() ?? '';
        _mobileCtrl.text = v['mobile_number']?.toString() ?? '';
        _preChatSubmitted = hasIdentity;
        _loadingBootstrap = false;
      });
      if (_isExpanded && !widget.previewMode && !_needsPreChat && prevs.isNotEmpty && _conversationId == null) {
        await _ensureConversation(convId: prevs.first['id']?.toString());
      }
    } catch (_) {
      if (mounted) setState(() => _loadingBootstrap = false);
    }
  }

  Map<String, dynamic> get _cfg {
    if (widget.overrideConfig != null) return widget.overrideConfig!;
    return (_bootstrap['config'] is Map ? Map<String, dynamic>.from(_bootstrap['config']) : {});
  }

  Map<String, dynamic> get _widgetCfg => (_cfg['widget'] is Map ? Map<String, dynamic>.from(_cfg['widget']) : {});
  Map<String, dynamic> get _aiCfg => (_cfg['ai'] is Map ? Map<String, dynamic>.from(_cfg['ai']) : {});
  Map<String, dynamic> get _opsCfg => (_cfg['operations'] is Map ? Map<String, dynamic>.from(_cfg['operations']) : {});

  bool get _shouldRenderForRoute {
    if (widget.previewMode) return true;
    if (_widgetCfg['enabled'] == false) return false;
    final excluded = (_widgetCfg['excluded_routes'] as List? ?? const ['/admin', '/login', '/forgot-password', '/reset-password'])
        .map((e) => e.toString())
        .toList();
    for (final ex in excluded) {
      if (ex.isNotEmpty && widget.currentPath.startsWith(ex)) return false;
    }
    return true;
  }

  Future<void> _ensureConversation({String? convId, bool forceNew = false, String? mode}) async {
    if (widget.previewMode) return;
    if (_needsPreChat) return;
    try {
      if (mounted) setState(() => _sessionError = null);
      Map<String, dynamic> res;
      try {
        res = await LiveChatApiService.instance.startOrResumeConversation(
          sessionToken: _sessionToken,
          conversationId: convId,
          mode: mode ?? _mode,
          categoryCode: _selectedCat,
          sourcePage: widget.currentPath,
          fullName: _nameCtrl.text.trim().isNotEmpty ? _nameCtrl.text.trim() : null,
          email: _emailCtrl.text.trim().isNotEmpty ? _emailCtrl.text.trim() : null,
          mobileNumber: _mobileCtrl.text.trim().isNotEmpty ? _mobileCtrl.text.trim() : null,
          forceNew: forceNew,
        );
      } catch (firstErr) {
        // Recover automatically if a stale or cross-tenant session token was cached
        if (_sessionToken != null && _sessionToken!.isNotEmpty) {
          await LiveChatApiService.instance.clearStoredSessionToken();
          _sessionToken = null;
          res = await LiveChatApiService.instance.startOrResumeConversation(
            sessionToken: null,
            conversationId: null,
            mode: mode ?? _mode,
            categoryCode: _selectedCat,
            sourcePage: widget.currentPath,
            fullName: _nameCtrl.text.trim().isNotEmpty ? _nameCtrl.text.trim() : null,
            email: _emailCtrl.text.trim().isNotEmpty ? _emailCtrl.text.trim() : null,
            mobileNumber: _mobileCtrl.text.trim().isNotEmpty ? _mobileCtrl.text.trim() : null,
            forceNew: forceNew,
          );
        } else {
          rethrow;
        }
      }
      if (!mounted) return;
      final conv = Map<String, dynamic>.from(res['conversation'] as Map);
      final msgs = (res['messages'] as List? ?? []).whereType<Map>().map((e) => LiveChatMessage.fromJson(Map<String, dynamic>.from(e))).toList();
      setState(() {
        _sessionError = null;
        _sessionToken = res['session_token']?.toString() ?? _sessionToken;
        _conversationId = conv['id']?.toString();
        _conversationRef = conv['reference_number']?.toString() ?? '';
        _handoverStatus = conv['handover_status']?.toString() ?? 'AI_ACTIVE';
        _mode = conv['mode']?.toString() ?? 'HYBRID';
        _messages = msgs;
        _unreadCount = 0;
      });
      _connectWebSocket();
      _startFallbackPolling();
      _scrollToBottom();
    } catch (e) {
      if (mounted) {
        setState(() {
          _sessionError = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  void _connectWebSocket() {
    if (widget.previewMode || _conversationId == null || _sessionToken == null) return;
    _wsSub?.cancel();
    _wsPingTimer?.cancel();
    try { _wsChannel?.sink.close(); } catch (_) {}

    try {
      final wsUrl = LiveChatApiService.instance.buildWsUrl(
        '/api/ws/live-chat/$_conversationId',
        {'session_token': _sessionToken!},
      );
      _wsChannel = WebSocketChannel.connect(Uri.parse(wsUrl));
      _wsPingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        try {
          _wsChannel?.sink.add(jsonEncode({'type': 'ping'}));
        } catch (_) {}
      });
      _wsSub = _wsChannel!.stream.listen(
        (raw) {
          final ev = jsonDecode(raw.toString()) as Map<String, dynamic>;
          final type = ev['type']?.toString();
          if (type == 'new_message' && ev['message'] is Map) {
            final msg = LiveChatMessage.fromJson(Map<String, dynamic>.from(ev['message']));
            if (mounted && !_messages.any((m) => m.id == msg.id)) {
              setState(() {
                _messages.add(msg);
                if (!_isExpanded) _unreadCount += 1;
              });
              _scrollToBottom();
            }
          } else if (type == 'agent_joined') {
            final msg = ev['message'] is Map ? LiveChatMessage.fromJson(Map<String, dynamic>.from(ev['message'])) : null;
            if (mounted) {
              setState(() {
                _handoverStatus = 'AGENT_JOINED';
                _syncRingState(ringStatus: 'ACCEPTED');
                if (msg != null && !_messages.any((m) => m.id == msg.id)) _messages.add(msg);
              });
              _scrollToBottom();
            }
          } else if (type == 'handover_status' && ev['data'] is Map) {
            final d = Map<String, dynamic>.from(ev['data']);
            if (mounted) {
              final nextStatus = d['handover_status']?.toString() ?? _handoverStatus;
              setState(() {
                _handoverStatus = nextStatus;
                _mode = d['mode']?.toString() ?? _mode;
                _syncRingState(
                  ringStatus: d['ring_status']?.toString(),
                  ringExpiresRaw: d['ring_expires_at'],
                  availability: d['availability'],
                );
                if (nextStatus == 'AI_ACTIVE') _activeTab = 0;
              });
            }
          }
        },
        onError: (_) {
          _wsSub = null;
          _wsPingTimer?.cancel();
          _wsReconnectTimer?.cancel();
          if (mounted) {
            _wsReconnectTimer = Timer(const Duration(seconds: 3), _connectWebSocket);
          }
        },
        onDone: () {
          _wsSub = null;
          _wsPingTimer?.cancel();
          _wsReconnectTimer?.cancel();
          if (mounted) {
            _wsReconnectTimer = Timer(const Duration(seconds: 3), _connectWebSocket);
          }
        },
      );
    } catch (_) {
      _wsSub = null;
      _wsReconnectTimer?.cancel();
      if (mounted) {
        _wsReconnectTimer = Timer(const Duration(seconds: 3), _connectWebSocket);
      }
    }
  }

  void _startFallbackPolling() {
    _fallbackPoll?.cancel();
    _fallbackPoll = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (!mounted ||
          _conversationId == null ||
          _sessionToken == null ||
          widget.previewMode ||
          _wsSub != null ||
          !PageVisibilityService.instance.isVisible) {
        return;
      }
      try {
        final res = await LiveChatApiService.instance.fetchPublicMessages(_conversationId!, _sessionToken!);
        final msgs = (res['messages'] as List? ?? []).whereType<Map>().map((e) => LiveChatMessage.fromJson(Map<String, dynamic>.from(e))).toList();
        final conv = res['conversation'] as Map? ?? {};
        if (!mounted) return;
        final prevLen = _messages.length;
        final newStatus = conv['handover_status']?.toString() ?? _handoverStatus;
        final newRingStatus = conv['ring_status']?.toString() ?? _ringStatus;
        final hasNew = msgs.length != prevLen ||
            newStatus != _handoverStatus ||
            newRingStatus != _ringStatus ||
            res['availability'] != null ||
            (msgs.isNotEmpty && _messages.isNotEmpty && msgs.last.id != _messages.last.id);
        if (hasNew) {
          setState(() {
            if (msgs.length > prevLen && !_isExpanded) {
              _unreadCount += (msgs.length - prevLen);
            }
            _messages = msgs;
            _handoverStatus = newStatus;
            _mode = conv['mode']?.toString() ?? _mode;
            _syncRingState(
              ringStatus: newRingStatus,
              ringExpiresRaw: conv['ring_expires_at'],
              availability: res['availability'],
            );
            if (newStatus == 'AI_ACTIVE' && _activeTab == 1) _activeTab = 0;
          });
          if (_isExpanded && msgs.length > prevLen) {
            _scrollToBottom();
          }
        }
      } catch (_) {}
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _sendText([String? overrideText]) async {
    final txt = (overrideText ?? _msgCtrl.text).trim();
    if (txt.isEmpty || _sending) return;
    if (widget.previewMode) {
      setState(() {
        _messages.add(LiveChatMessage(id: DateTime.now().toIso8601String(), senderType: 'VISITOR', senderName: 'Visitor', bodyText: txt, createdAt: DateTime.now().toIso8601String()));
      });
      _msgCtrl.clear();
      return;
    }

    if (_conversationId == null) {
      await _ensureConversation();
    }
    if (_conversationId == null || _sessionToken == null) return;

    if (overrideText == null) _msgCtrl.clear();
    final cid = 'c_${DateTime.now().microsecondsSinceEpoch}';
    setState(() => _sending = true);

    try {
      final res = await LiveChatApiService.instance.sendPublicMessage(
        conversationId: _conversationId!,
        sessionToken: _sessionToken!,
        text: txt,
        language: _widgetCfg['language']?.toString() ?? 'English',
        clientMsgId: cid,
        attachmentIds: _pendingAttachments.map((a) => a['id'].toString()).toList(),
      );
      if (!mounted) return;
      final visMsg = res['visitor_message'] is Map ? LiveChatMessage.fromJson(Map<String, dynamic>.from(res['visitor_message'])) : null;
      final aiMsg = res['ai_message'] is Map ? LiveChatMessage.fromJson(Map<String, dynamic>.from(res['ai_message'])) : null;
      setState(() {
        _pendingAttachments.clear();
        if (visMsg != null && !_messages.any((m) => m.id == visMsg.id)) _messages.add(visMsg);
        if (aiMsg != null && !_messages.any((m) => m.id == aiMsg.id)) _messages.add(aiMsg);
        _sending = false;
      });
      _scrollToBottom();
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
      }
    }
  }

  Future<void> _pickAttachment() async {
    if (widget.previewMode) return;
    if (_conversationId == null) await _ensureConversation();
    if (_sessionToken == null) return;

    final res = await FilePicker.platform.pickFiles(
      withData: true,
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'doc', 'docx'],
    );
    if (res == null || res.files.isEmpty || res.files.first.bytes == null) return;
    setState(() => _uploading = true);
    try {
      final f = res.files.first;
      final up = await LiveChatApiService.instance.uploadPublicAttachment(
        f.bytes!,
        f.name,
        _sessionToken!,
        conversationId: _conversationId,
      );
      if (mounted && up['attachment'] is Map) {
        setState(() => _pendingAttachments.add(Map<String, dynamic>.from(up['attachment'])));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _triggerHumanHandover() async {
    if (widget.previewMode) return;
    if (_conversationId == null) await _ensureConversation();
    if (_conversationId == null || _sessionToken == null) return;

    final avail = _availabilityMap;
    final supportAvailable = avail.containsKey('support_available')
        ? avail['support_available'] == true
        : (_opsCfg['live_chat_online'] != false &&
            (avail['availability_status'] == null || avail['availability_status'] == 'ONLINE'));

    final needIdentity = supportAvailable &&
        (_widgetCfg['identity_collection']?.toString() ?? 'BEFORE_HANDOVER') == 'BEFORE_HANDOVER' &&
        (_nameCtrl.text.trim().isEmpty ||
            (_emailCtrl.text.trim().isEmpty && _mobileCtrl.text.trim().isEmpty));
    if (needIdentity && !_showIdentityPrompt) {
      setState(() => _showIdentityPrompt = true);
      return;
    }

    setState(() {
      _sending = true;
      _showIdentityPrompt = false;
    });
    try {
      final res = await LiveChatApiService.instance.requestHumanHandover(
        conversationId: _conversationId!,
        sessionToken: _sessionToken!,
        fullName: _nameCtrl.text.trim().isNotEmpty ? _nameCtrl.text.trim() : null,
        email: _emailCtrl.text.trim().isNotEmpty ? _emailCtrl.text.trim() : null,
        mobileNumber: _mobileCtrl.text.trim().isNotEmpty ? _mobileCtrl.text.trim() : null,
        categoryCode: _selectedCat,
      );
      if (!mounted) return;
      setState(() {
        _handoverStatus = res['handover_status']?.toString() ?? 'WAITING_FOR_AGENT';
        _activeTab = 1;
        _syncRingState(
          ringStatus: res['ring_status']?.toString() ?? (res['support_available'] == true ? 'RINGING' : 'NONE'),
          ringExpiresRaw: res['ring_expires_at'],
          availability: res['availability'],
        );
        if (res['system_message'] != null) {
          _messages.add(LiveChatMessage(
            id: 'sys_${DateTime.now().microsecondsSinceEpoch}',
            senderType: 'SYSTEM',
            senderName: 'System',
            bodyText: res['system_message'].toString(),
            createdAt: DateTime.now().toIso8601String(),
          ));
        }
        if (res['support_available'] == false) {
          _showEnquiryForm = true;
        }
        _sending = false;
      });
      _scrollToBottom();
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()), backgroundColor: Colors.red));
      }
    }
  }

  Future<void> _submitFormalEnquiryFromChat() async {
    if (_conversationId == null || _sessionToken == null) return;
    if (_nameCtrl.text.trim().isEmpty || _emailCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Name and email are required to log a formal enquiry.'), backgroundColor: Colors.orange));
      return;
    }
    setState(() => _sending = true);
    try {
      final res = await LiveChatApiService.instance.publicConvertToEnquiry(
        conversationId: _conversationId!,
        sessionToken: _sessionToken!,
        fullName: _nameCtrl.text.trim(),
        email: _emailCtrl.text.trim(),
        mobileNumber: _mobileCtrl.text.trim().isNotEmpty ? _mobileCtrl.text.trim() : null,
        categoryCode: _selectedCat,
      );
      if (!mounted) return;
      setState(() {
        _convertedEnquiryRef = res['reference_number']?.toString();
        _showEnquiryForm = false;
        _sending = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()), backgroundColor: Colors.red));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loadingBootstrap && !widget.previewMode) {
      return const SizedBox.shrink();
    }
    if (!_shouldRenderForRoute) {
      return const SizedBox.shrink();
    }

    final size = MediaQuery.sizeOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final viewPadding = MediaQuery.paddingOf(context);
    final isMobile = size.width < 600;
    final primaryHex = (_widgetCfg['primary_color']?.toString() ?? '#4F46E5').replaceAll('#', '');
    final primary = Color(int.tryParse('FF$primaryHex', radix: 16) ?? 0xFF4F46E5);

    if (!_isExpanded) {
      return _buildFloatingLauncher(primary);
    }

    final safeScreenH = size.height < 220.0 ? 220.0 : size.height;
    final availableHeight =
        (size.height - viewInsets.bottom - viewPadding.top - viewPadding.bottom - 36)
            .clamp(220.0, safeScreenH)
            .toDouble();
    final maxW = (size.width - 24) < 280.0 ? 280.0 : (size.width - 24);
    final panelWidth = (isMobile ? size.width - 24 : 400.0).clamp(280.0, maxW).toDouble();
    final targetHeight = isMobile ? size.height * 0.78 : 600.0;
    final panelHeight = targetHeight.clamp(220.0, availableHeight < 220.0 ? 220.0 : availableHeight).toDouble();

    return Material(
      color: Colors.transparent,
      elevation: 16,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        width: panelWidth,
        height: panelHeight,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF111827) : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: primary.withValues(alpha: 0.25)),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.24), blurRadius: 28, offset: const Offset(0, 12))],
        ),
        child: Column(
          children: [
            _buildHeader(primary),
            if (!_needsPreChat) _buildModeTabs(primary),
            Expanded(
              child: _needsPreChat
                  ? _buildPreChatContactGate(primary)
                  : (_activeTab == 2 ? _buildMyChatsTab(primary) : _buildChatThread(primary)),
            ),
            if (!_needsPreChat && _activeTab != 2) _buildBottomComposer(primary),
          ],
        ),
      ),
    );
  }

  Widget _buildFloatingLauncher(Color primary) {
    return Material(
      type: MaterialType.transparency,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
        if (_showTooltip)
          GestureDetector(
            onTap: () {
              setState(() {
                _isExpanded = true;
                _sessionError = null;
              });
              if (_conversationId == null && !widget.previewMode && !_needsPreChat) _ensureConversation();
            },
            child: Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.14), blurRadius: 14)],
                border: Border.all(color: primary.withValues(alpha: 0.2)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _widgetCfg['button_text']?.toString() ?? 'Need help? Chat with EduAI!',
                    style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w600, color: const Color(0xFF0F172A)),
                  ),
                  const SizedBox(width: 6),
                  InkWell(
                    onTap: () => setState(() => _showTooltip = false),
                    child: const Icon(Icons.close, size: 14, color: Colors.grey),
                  ),
                ],
              ),
            ),
          ),
        Stack(
          clipBehavior: Clip.none,
          children: [
            FloatingActionButton(
              heroTag: 'public_live_chat_${widget.previewMode ? 'preview' : 'launcher'}_${identityHashCode(this)}',
              backgroundColor: primary,
              onPressed: () {
                setState(() {
                  _isExpanded = true;
                  _sessionError = null;
                });
                if (_conversationId == null && !widget.previewMode && !_needsPreChat) _ensureConversation();
              },
              child: const Icon(Icons.chat_bubble_rounded, color: Colors.white, size: 26),
            ),
            const Positioned(
              right: 2,
              bottom: 2,
              child: CircleAvatar(radius: 6, backgroundColor: Colors.white, child: CircleAvatar(radius: 4.5, backgroundColor: Color(0xFF10B981))),
            ),
            if (_unreadCount > 0)
              Positioned(
                right: -2,
                top: -4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: const BoxDecoration(color: Colors.redAccent, shape: BoxShape.circle),
                  child: Text('$_unreadCount', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                ),
              ),
          ],
        ),
      ],
      ),
    );
  }

  Widget _buildHeader(Color primary) {
    final avail = _availabilityMap;
    final availStatus = avail['availability_status']?.toString() ?? '';
    final isHoliday = avail['is_holiday'] == true || availStatus == 'HOLIDAY';
    final holidayName = avail['holiday_name']?.toString() ?? '';
    final agentsOnline = avail.containsKey('support_available')
        ? avail['support_available'] == true
        : (_opsCfg['live_chat_online'] != false && !isHoliday && availStatus != 'OUTSIDE_HOURS' && availStatus != 'OFFLINE');
    final instMap = _bootstrap['institution'] is Map ? _bootstrap['institution'] as Map : null;
    final logoUrl = instMap?['logo_url']?.toString();
    final assistantName = _aiCfg['assistant_name']?.toString() ?? 'EduAI';

    String subtitleText;
    if (isHoliday) {
      subtitleText = holidayName.isNotEmpty
          ? 'Holiday ($holidayName) • $assistantName Active 24/7'
          : 'Support Holiday • $assistantName Active 24/7';
    } else if (availStatus == 'OUTSIDE_HOURS') {
      subtitleText = 'Agents Outside Hours • $assistantName Active 24/7';
    } else if (!agentsOnline) {
      subtitleText = _widgetCfg['offline_message']?.toString() ?? 'Agents Offline • $assistantName Active';
    } else {
      subtitleText = _widgetCfg['online_message']?.toString() ?? 'Online • $assistantName + Real Agent';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [primary, primary.withValues(alpha: 0.85)]),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 19,
            backgroundColor: Colors.white.withValues(alpha: 0.2),
            child: (logoUrl != null && logoUrl.isNotEmpty)
                ? ClipOval(child: Image.network(AppConfig.resolveUrl(logoUrl), width: 32, height: 32, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.smart_toy_outlined, color: Colors.white)))
                : const Icon(Icons.smart_toy_outlined, color: Colors.white, size: 22),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_widgetCfg['title']?.toString() ?? "Need Help? Let's Chat!", style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                Row(
                  children: [
                    Container(width: 7, height: 7, decoration: BoxDecoration(color: agentsOnline ? const Color(0xFF34D399) : Colors.amber, shape: BoxShape.circle)),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        subtitleText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(color: Colors.white.withValues(alpha: 0.92), fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (!widget.previewMode)
            IconButton(
              tooltip: 'Minimize',
              icon: const Icon(Icons.remove, color: Colors.white, size: 20),
              onPressed: () => setState(() => _isExpanded = false),
            ),
          if (!widget.previewMode)
            IconButton(
              tooltip: 'Close',
              icon: const Icon(Icons.close, color: Colors.white, size: 20),
              onPressed: () => setState(() => _isExpanded = false),
            ),
        ],
      ),
    );
  }

  Widget _buildModeTabs(Color primary) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1F2937) : const Color(0xFFF8FAFC),
        border: Border(bottom: BorderSide(color: isDark ? Colors.white12 : const Color(0xFFE2E8F0))),
      ),
      child: Row(
        children: [
          _tabItem(0, Icons.auto_awesome, _aiCfg['assistant_name']?.toString() ?? 'AI Assistant', primary),
          _tabItem(1, Icons.headset_mic_outlined, 'Live Agent', primary),
          _tabItem(2, Icons.history, 'My Chats', primary),
        ],
      ),
    );
  }

  Widget _tabItem(int idx, IconData icon, String label, Color primary) {
    final active = _activeTab == idx;
    return Expanded(
      child: InkWell(
        onTap: () {
          setState(() => _activeTab = idx);
          if (idx == 1 && !widget.previewMode) {
            final avail = _availabilityMap;
            final availStatus = avail['availability_status']?.toString() ?? '';
            final isUnavailable = avail['support_available'] == false ||
                avail['is_holiday'] == true ||
                availStatus == 'HOLIDAY' ||
                availStatus == 'OUTSIDE_HOURS' ||
                availStatus == 'OFFLINE' ||
                _opsCfg['live_chat_online'] == false;
            if (isUnavailable) {
              setState(() => _showIdentityPrompt = false);
            } else if (_handoverStatus == 'AI_ACTIVE' || _handoverStatus == 'AGENT_HANDED_BACK') {
              setState(() => _showIdentityPrompt = true);
            }
          }
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: active ? primary : Colors.transparent, width: 2.5)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 14, color: active ? primary : Colors.grey),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(fontSize: 11.5, fontWeight: active ? FontWeight.bold : FontWeight.w500, color: active ? primary : Colors.grey),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChatThread(Color primary) {
    final topics = (_widgetCfg['quick_topics'] as List? ?? []).whereType<Map>().map((e) => LiveChatQuickAction.fromJson(Map<String, dynamic>.from(e))).toList();

    return ListView(
      controller: _scrollCtrl,
      padding: const EdgeInsets.all(14),
      children: [
        if (_sessionError != null)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.redAccent.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.redAccent.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline, size: 16, color: Colors.redAccent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _sessionError!,
                    style: GoogleFonts.dmSans(fontSize: 11.5, color: Colors.redAccent),
                  ),
                ),
                TextButton(
                  onPressed: () => _ensureConversation(forceNew: true),
                  child: const Text('Retry', style: TextStyle(fontSize: 11.5)),
                ),
              ],
            ),
          ),
        if (_conversationRef.isNotEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text('Ref: $_conversationRef • $_handoverStatus', style: GoogleFonts.dmSans(fontSize: 10.5, color: Colors.grey)),
            ),
          ),

        // Quick Topics Card when fresh/preview
        if (_messages.length <= 1 && topics.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF1F2937) : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_personalizedWelcomeMessage(), style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                ...topics.map((t) => Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: InkWell(
                        onTap: () {
                          if (t.category != null) _selectedCat = t.category!;
                          _sendText(t.prompt ?? t.label);
                        },
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF111827) : Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: primary.withValues(alpha: 0.18)),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.auto_awesome_outlined, size: 14, color: primary),
                              const SizedBox(width: 8),
                              Expanded(child: Text(t.label, style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w500))),
                            ],
                          ),
                        ),
                      ),
                    )),
              ],
            ),
          ),

        ..._messages.map((m) => _buildMessageBubble(m, primary)),

        if (_activeTab == 1 &&
            (_availabilityMap['support_available'] == false ||
                _availabilityMap['is_holiday'] == true ||
                _availabilityMap['availability_status'] == 'HOLIDAY' ||
                _availabilityMap['availability_status'] == 'OUTSIDE_HOURS' ||
                _opsCfg['live_chat_online'] == false))
          _buildScheduleUnavailableBanner(primary),

        if (_sending)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: primary.withValues(alpha: 0.25)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: primary)),
                    const SizedBox(width: 8),
                    Text('${_aiCfg['assistant_name'] ?? 'AI Assistant'} is thinking...', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: primary)),
                  ],
                ),
              ),
            ),
          ),

        if (_activeTab == 1 &&
            !_showIdentityPrompt &&
            (_handoverStatus == 'AI_ACTIVE' || _handoverStatus == 'AGENT_HANDED_BACK') &&
            !(_availabilityMap['support_available'] == false ||
                _availabilityMap['is_holiday'] == true ||
                _availabilityMap['availability_status'] == 'HOLIDAY' ||
                _availabilityMap['availability_status'] == 'OUTSIDE_HOURS' ||
                _opsCfg['live_chat_online'] == false))
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: primary.withValues(alpha: 0.25)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Real Human Support', style: GoogleFonts.outfit(fontSize: 13.5, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(
                  'Have a complex query or need agent assistance? Request a real support agent now and EduAI will assist you in the meantime.',
                  style: GoogleFonts.dmSans(fontSize: 11.5, color: Colors.grey),
                ),
                const SizedBox(height: 10),
                ElevatedButton.icon(
                  onPressed: _sending ? null : _triggerHumanHandover,
                  icon: const Icon(Icons.headset_mic_outlined, size: 16),
                  label: const Text('Request Real Agent'),
                  style: ElevatedButton.styleFrom(backgroundColor: primary, foregroundColor: Colors.white),
                ),
              ],
            ),
          ),

        if (_showIdentityPrompt) _buildIdentityHandoverCard(primary),
        if (_showEnquiryForm || _convertedEnquiryRef != null) _buildOfflineEnquiryCard(primary),
      ],
    );
  }

  String _personalizeGreetingText(String text) {
    final visitorName = _nameCtrl.text.trim();
    if (visitorName.isEmpty) return text;
    return text.replaceAll(
      RegExp(r'\b(Hi|Hello|Hey)\s+there\b', caseSensitive: false),
      'Hi $visitorName',
    );
  }

  String _personalizedWelcomeMessage() {
    final visitorName = _nameCtrl.text.trim();
    final raw = (_widgetCfg['welcome_message']?.toString() ?? '').trim();
    if (visitorName.isEmpty) {
      return raw.isNotEmpty ? raw : 'Hi there! I can help you with:';
    }
    if (raw.isEmpty) {
      return 'Hi $visitorName! I can help you with:';
    }
    final replaced = _personalizeGreetingText(raw);
    if (replaced != raw) return replaced;
    if (raw.toLowerCase().contains(visitorName.toLowerCase())) return raw;
    return 'Hi $visitorName! $raw';
  }

  Widget _buildScheduleUnavailableBanner(Color primary) {
    final avail = _availabilityMap;
    final availStatus = avail['availability_status']?.toString() ?? '';
    final isHoliday = avail['is_holiday'] == true || availStatus == 'HOLIDAY';
    final holidayName = avail['holiday_name']?.toString() ?? '';
    final reason = avail['availability_reason']?.toString() ??
        (isHoliday
            ? 'Today is a holiday${holidayName.isNotEmpty ? " ($holidayName)" : ""}. Human agents are away, so EduAI Assistant is helping you 24/7!'
            : 'Live support agents are currently unavailable. EduAI Assistant is here 24/7 to help you!');
    final hours = avail['today_hours_text']?.toString() ?? '';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.amber.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.amber.shade700.withValues(alpha: 0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(isHoliday ? Icons.celebration_outlined : Icons.schedule_outlined, size: 18, color: Colors.amber.shade800),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHoliday
                      ? 'Support Holiday${holidayName.isNotEmpty ? " — $holidayName" : ""}'
                      : 'Human Agent Hours Notice',
                  style: GoogleFonts.outfit(fontSize: 12.5, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                ),
                const SizedBox(height: 2),
                Text(reason, style: GoogleFonts.dmSans(fontSize: 11.5)),
                if (hours.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text('Support Hours: $hours', style: GoogleFonts.dmSans(fontSize: 10.5, color: Colors.grey.shade700)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageBubble(LiveChatMessage m, Color primary) {
    final isVisitor = m.senderType.toUpperCase() == 'VISITOR';
    final isSystem = m.senderType.toUpperCase() == 'SYSTEM';
    final isAi = m.senderType.toUpperCase() == 'AI';
    final timeStr = DateFormatter.formatTime(m.createdAt, fallback: '');

    if (isSystem) {
      final isConnectingMsg = m.bodyText.contains('Wait for agent acceptance') ||
          m.bodyText.startsWith('Connecting you to support agent');
      final sysText = isConnectingMsg
          ? (_handoverStatus == 'AGENT_JOINED'
              ? 'Support agent connected'
              : 'Agents will be available soon. In the meantime, if you have any questions, you can ask me!')
          : m.bodyText;
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(color: primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
          child: Text(sysText, textAlign: TextAlign.center, style: GoogleFonts.dmSans(fontSize: 11, color: primary, fontWeight: FontWeight.w600)),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: isVisitor ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: isVisitor ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              if (!isVisitor) ...[
                CircleAvatar(
                  radius: 12,
                  backgroundColor: isAi ? primary.withValues(alpha: 0.16) : Colors.teal.withValues(alpha: 0.16),
                  child: Icon(isAi ? Icons.smart_toy_outlined : Icons.support_agent, size: 14, color: isAi ? primary : Colors.teal),
                ),
                const SizedBox(width: 6),
                Text(
                  '${(!isAi && m.senderName.contains('@')) ? 'Support Agent' : m.senderName}${isAi ? ' (AI Assistant)' : ' (Support Agent)'}',
                  style: GoogleFonts.dmSans(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.grey),
                ),
              ],
            ],
          ),
          const SizedBox(height: 3),
          Container(
            constraints: const BoxConstraints(maxWidth: 310),
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: isVisitor ? primary : (Theme.of(context).brightness == Brightness.dark ? const Color(0xFF1F2937) : const Color(0xFFF1F5F9)),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ChatRichText(
                  text: isAi ? _personalizeGreetingText(m.bodyText) : m.bodyText,
                  baseStyle: GoogleFonts.dmSans(fontSize: 12.5, color: isVisitor ? Colors.white : null, height: 1.42),
                  accentColor: isVisitor ? Colors.white : primary,
                ),
                if (m.attachments.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  ...m.attachments.map((a) => Text('📎 ${a['original_filename']}', style: TextStyle(fontSize: 11, color: isVisitor ? Colors.white70 : primary))),
                ],
                if (!isVisitor && (m.quickActions.isNotEmpty || isAi)) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ...m.quickActions.map((qa) {
                        final isDark = Theme.of(context).brightness == Brightness.dark;
                        final route = qa.route?.trim() ?? '';
                        final isHandoverAction = route == '__handover__' ||
                            qa.label.toLowerCase().contains('real agent') ||
                            qa.label.toLowerCase().contains('request agent');
                        if (isHandoverAction && _handoverStatus == 'AGENT_JOINED') {
                          return const SizedBox.shrink();
                        }
                        return Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: _sending
                                ? null
                                : () {
                                    if (qa.category != null && qa.category!.trim().isNotEmpty) {
                                      _selectedCat = qa.category!.trim();
                                    }
                                    if (isHandoverAction) {
                                      _triggerHumanHandover();
                                      return;
                                    }
                                    if (!widget.previewMode &&
                                        route.isNotEmpty &&
                                        !route.startsWith('/#')) {
                                      try {
                                        context.go(route);
                                        return;
                                      } catch (_) {}
                                    }
                                    final promptText = (qa.prompt?.trim().isNotEmpty == true)
                                        ? qa.prompt!.trim()
                                        : qa.label.trim();
                                    if (promptText.isNotEmpty) {
                                      if (_activeTab != 0) setState(() => _activeTab = 0);
                                      _sendText(promptText);
                                    }
                                  },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                              decoration: isHandoverAction
                                  ? BoxDecoration(color: primary, borderRadius: BorderRadius.circular(8))
                                  : BoxDecoration(
                                      color: isDark ? primary.withValues(alpha: 0.24) : primary.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: isDark
                                            ? const Color(0xFF818CF8).withValues(alpha: 0.45)
                                            : primary.withValues(alpha: 0.25),
                                      ),
                                    ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (isHandoverAction) ...[
                                    const Icon(Icons.headset_mic_outlined, size: 13, color: Colors.white),
                                    const SizedBox(width: 5),
                                  ],
                                  Text(
                                    qa.label,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: isHandoverAction
                                          ? Colors.white
                                          : (isDark ? const Color(0xFFC7D2FE) : primary),
                                      fontWeight: isHandoverAction ? FontWeight.bold : FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                      if (isAi &&
                          !['WAITING_FOR_AGENT', 'AGENT_ASSIGNED', 'CONNECTING', 'AGENT_JOINED'].contains(_handoverStatus) &&
                          !m.quickActions.any((qa) =>
                              (qa.route?.trim() ?? '') == '__handover__' ||
                              qa.label.toLowerCase().contains('real agent') ||
                              qa.label.toLowerCase().contains('request agent')))
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: _sending ? null : _triggerHumanHandover,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                              decoration: BoxDecoration(color: primary, borderRadius: BorderRadius.circular(8)),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.headset_mic_outlined, size: 13, color: Colors.white),
                                  SizedBox(width: 5),
                                  Text('Request Real Agent', style: TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.bold)),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Row(
            mainAxisAlignment: isVisitor ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              Text(timeStr, style: const TextStyle(fontSize: 10, color: Colors.grey)),
              if (isAi && !widget.previewMode && _conversationId != null && _sessionToken != null) ...[
                const SizedBox(width: 8),
                InkWell(
                  onTap: () => LiveChatApiService.instance.submitPublicFeedback(conversationId: _conversationId!, sessionToken: _sessionToken!, messageId: m.id, feedback: 'HELPFUL'),
                  child: Icon(Icons.thumb_up_alt_outlined, size: 13, color: m.feedback == 'HELPFUL' ? Colors.green : Colors.grey),
                ),
                const SizedBox(width: 6),
                InkWell(
                  onTap: () => LiveChatApiService.instance.submitPublicFeedback(conversationId: _conversationId!, sessionToken: _sessionToken!, messageId: m.id, feedback: 'NOT_HELPFUL'),
                  child: Icon(Icons.thumb_down_alt_outlined, size: 13, color: m.feedback == 'NOT_HELPFUL' ? Colors.redAccent : Colors.grey),
                ),
                const SizedBox(width: 6),
                InkWell(
                  onTap: () => Clipboard.setData(ClipboardData(text: m.bodyText)),
                  child: const Icon(Icons.copy, size: 12, color: Colors.grey),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPreChatContactGate(Color primary) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: primary.withValues(alpha: 0.2)),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: primary.withValues(alpha: 0.16),
                  child: Icon(Icons.waving_hand_outlined, size: 18, color: primary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Before we begin, please tell us your name and phone number or email address.',
                    style: GoogleFonts.dmSans(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _nameCtrl,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              isDense: true,
              labelText: 'Full Name *',
              hintText: 'Enter your name',
              prefixIcon: const Icon(Icons.person_outline, size: 18),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _mobileCtrl,
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              isDense: true,
              labelText: 'Phone Number *',
              hintText: 'e.g. 9876543210 (or provide Email below)',
              prefixIcon: const Icon(Icons.phone_outlined, size: 18),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submitPreChatContact(),
            decoration: InputDecoration(
              isDense: true,
              labelText: 'Email Address',
              hintText: 'you@example.com',
              prefixIcon: const Icon(Icons.email_outlined, size: 18),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          if (_preChatError != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.redAccent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.redAccent.withValues(alpha: 0.4)),
              ),
              child: Text(_preChatError!, style: const TextStyle(fontSize: 11.5, color: Colors.redAccent, fontWeight: FontWeight.w600)),
            ),
          ],
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: _sending ? null : _submitPreChatContact,
            icon: _sending
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.chat_bubble_outline, size: 17),
            label: Text(_sending ? 'Starting Chat...' : 'Start Chat'),
            style: ElevatedButton.styleFrom(
              backgroundColor: primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _submitPreChatContact() async {
    final name = _nameCtrl.text.trim();
    final phone = _mobileCtrl.text.trim();
    final email = _emailCtrl.text.trim();

    if (name.isEmpty) {
      setState(() => _preChatError = 'Please enter your full name.');
      return;
    }
    if (phone.isEmpty && email.isEmpty) {
      setState(() => _preChatError = 'Please enter your phone number or email address.');
      return;
    }
    if (phone.isNotEmpty && phone.replaceAll(RegExp(r'\D'), '').length < 7) {
      setState(() => _preChatError = 'Please enter a valid phone number.');
      return;
    }
    if (email.isNotEmpty && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() => _preChatError = 'Please enter a valid email address.');
      return;
    }

    setState(() {
      _preChatError = null;
      _sending = true;
      _preChatSubmitted = true;
    });
    await _ensureConversation();
    if (mounted) setState(() => _sending = false);
  }

  Widget _buildIdentityHandoverCard(Color primary) {
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: primary.withValues(alpha: 0.3))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Connect with a Human Support Agent', style: GoogleFonts.outfit(fontSize: 13.5, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          TextField(controller: _nameCtrl, decoration: const InputDecoration(isDense: true, hintText: 'Your Full Name *', border: OutlineInputBorder())),
          const SizedBox(height: 6),
          TextField(controller: _emailCtrl, decoration: const InputDecoration(isDense: true, hintText: 'Your Email *', border: OutlineInputBorder())),
          const SizedBox(height: 6),
          TextField(controller: _mobileCtrl, decoration: const InputDecoration(isDense: true, hintText: 'Mobile (optional)', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          Row(
            children: [
              TextButton(onPressed: () => setState(() => _showIdentityPrompt = false), child: const Text('Cancel')),
              const Spacer(),
              ElevatedButton(
                onPressed: _triggerHumanHandover,
                style: ElevatedButton.styleFrom(backgroundColor: primary, foregroundColor: Colors.white),
                child: const Text('Request Real Agent'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOfflineEnquiryCard(Color primary) {
    if (_convertedEnquiryRef != null) {
      return Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Colors.green.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.green)),
        child: Text('Enquiry created cleanly! Reference: $_convertedEnquiryRef. Our team will email updates soon.', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
      );
    }
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.amber.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.amber)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Leave a Formal Enquiry (Transcript Attached)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          if (_categories.isNotEmpty)
            AppSearchableDropdownFormField<String>.fromMenuItems(
              value: _categories.any((c) => (c['code'] ?? c['value_code'] ?? '').toString() == _selectedCat)
                  ? _selectedCat
                  : (_categories.first['code'] ?? _categories.first['value_code'] ?? 'GENERAL').toString(),
              initialValue: _categories.any((c) => (c['code'] ?? c['value_code'] ?? '').toString() == _selectedCat)
                  ? _selectedCat
                  : (_categories.first['code'] ?? _categories.first['value_code'] ?? 'GENERAL').toString(),
              isDense: true,
              items: _categories.map((c) {
                final code = (c['code'] ?? c['value_code'] ?? 'GENERAL').toString();
                final label = (c['label'] ?? c['value_name'] ?? c['name'] ?? code).toString();
                return DropdownMenuItem(value: code, child: Text(label, style: const TextStyle(fontSize: 12)));
              }).toList(),
              onChanged: (v) => setState(() => _selectedCat = v ?? 'GENERAL'),
              decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'Enquiry Category'),
            ),
          const SizedBox(height: 6),
          ElevatedButton(
            onPressed: _sending ? null : _submitFormalEnquiryFromChat,
            style: ElevatedButton.styleFrom(backgroundColor: primary, foregroundColor: Colors.white),
            child: const Text('Create Enquiry & Get Reference'),
          ),
        ],
      ),
    );
  }

  Widget _buildMyChatsTab(Color primary) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        ElevatedButton.icon(
          onPressed: () {
            setState(() => _activeTab = 0);
            _ensureConversation(forceNew: true);
          },
          icon: const Icon(Icons.add_comment_outlined, size: 16),
          label: const Text('Start New Conversation'),
          style: ElevatedButton.styleFrom(backgroundColor: primary, foregroundColor: Colors.white),
        ),
        const SizedBox(height: 12),
        if (_prevChats.isEmpty)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No previous conversations yet.')))
        else
          ..._prevChats.map((c) => Card(
                child: ListTile(
                  title: Text(c['reference_number']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  subtitle: Text('${c['status']} • ${c['last_message_preview'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    setState(() => _activeTab = 0);
                    _ensureConversation(convId: c['id']?.toString());
                  },
                ),
              )),
      ],
    );
  }

  Widget _buildBottomComposer(Color primary) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final assistantName = _aiCfg['assistant_name']?.toString() ?? 'EduAI';
    final isWaitingForHuman = ['WAITING_FOR_AGENT', 'AGENT_ASSIGNED', 'CONNECTING'].contains(_handoverStatus);
    final avail = _availabilityMap;
    final availStatus = avail['availability_status']?.toString() ?? '';
    final agentsOnline = avail.containsKey('support_available')
        ? avail['support_available'] == true
        : (_opsCfg['live_chat_online'] != false &&
            avail['is_holiday'] != true &&
            availStatus != 'HOLIDAY' &&
            availStatus != 'OUTSIDE_HOURS');

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1F2937) : Colors.white,
        border: Border(top: BorderSide(color: isDark ? Colors.white12 : const Color(0xFFE2E8F0))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isWaitingForHuman)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 7),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: primary.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  Icon(Icons.support_agent_outlined, size: 15, color: primary),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      'Agents will be available soon. In the meantime, if you have any questions, you can ask me!',
                      style: GoogleFonts.dmSans(fontSize: 11, fontWeight: FontWeight.w600, color: primary),
                    ),
                  ),
                ],
              ),
            ),
          if (_pendingAttachments.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Wrap(
                spacing: 6,
                children: _pendingAttachments.map((a) => Chip(label: Text(a['original_filename'].toString(), style: const TextStyle(fontSize: 10.5)), visualDensity: VisualDensity.compact)).toList(),
              ),
            ),
          Row(
            children: [
              IconButton(
                tooltip: 'Attach File (PDF/Image/DOC)',
                icon: _uploading ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.add_circle_outline, size: 20),
                onPressed: _uploading ? null : _pickAttachment,
              ),
              Expanded(
                child: TextField(
                  controller: _msgCtrl,
                  onSubmitted: (_) => _sendText(),
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'Type your message...',
                    border: InputBorder.none,
                  ),
                ),
              ),
              CircleAvatar(
                radius: 17,
                backgroundColor: primary,
                child: IconButton(
                  icon: const Icon(Icons.send, color: Colors.white, size: 16),
                  onPressed: _sending ? null : () => _sendText(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  _handoverStatus == 'AGENT_JOINED'
                      ? 'Support agent joined conversation'
                      : (isWaitingForHuman
                          ? 'Agents will be available soon • Ask $assistantName anytime'
                          : '$assistantName Assistant is active'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(fontSize: 10.5, color: Colors.grey),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: _handoverStatus == 'AGENT_JOINED' ? null : _triggerHumanHandover,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _handoverStatus == 'AGENT_JOINED'
                          ? Icons.verified_user_outlined
                          : Icons.headset_mic_outlined,
                      size: 13,
                      color: _handoverStatus == 'AGENT_JOINED' ? Colors.green : primary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _handoverStatus == 'AGENT_JOINED'
                          ? 'Human Agent Live'
                          : (isWaitingForHuman
                              ? 'Agent Requested'
                              : (agentsOnline ? 'Request Real Agent' : 'Leave Enquiry / Schedule')),
                      style: GoogleFonts.dmSans(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: _handoverStatus == 'AGENT_JOINED' ? Colors.green : primary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
