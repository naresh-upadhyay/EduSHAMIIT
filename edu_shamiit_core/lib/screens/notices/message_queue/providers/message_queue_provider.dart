import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../models/message_queue_models.dart';
import '../services/message_queue_api_service.dart';

class MessageQueueState {
  final MessageQueueKpis kpis;
  final List<ChannelStatModel> channelStats;
  final List<MessageQueueItem> items;
  final List<DeliveryRuleModel> rules;
  final List<ChannelConfigModel> channelConfigs;
  final List<RecurringScheduleModel> schedules;
  final Map<String, List<LookupOption>> lookups;
  final List<Map<String, dynamic>> campuses;
  final List<Map<String, dynamic>> classes;
  final List<Map<String, dynamic>> sections;
  final List<Map<String, dynamic>> templates;
  final List<Map<String, dynamic>> smsGatewaySims;
  final List<String> dynamicVariables;

  // Active Filters (Default status is PENDING_QUEUE so Delivered messages are hidden until filtered!)
  final String activeChannel; // ALL, EMAIL, SMS, WHATSAPP, IN_APP, PUSH, OTHER
  final String statusFilter; // PENDING_QUEUE, ALL, QUEUED, SCHEDULED, IN_PROGRESS, DELIVERED_ALL, FAILED_OR_DLQ, etc.
  final String recipientTypeFilter;
  final String messageTypeFilter;
  final String priorityFilter;
  final String scheduleModeFilter;
  final String frequencyFilter;
  final String? campusIdFilter;
  final String? classFilter;
  final String? sectionFilter;
  final String? departmentFilter;
  final String searchQuery;
  final DateTime? fromDate;
  final DateTime? toDate;

  // Sorting & Pagination
  final String sortBy;
  final String sortOrder;
  final int page;
  final int pageSize;
  final int totalItems;
  final int totalPages;

  // Config Panel Selection (Per-Message-Type & Per-Channel)
  final String configMessageType;
  final String configChannel;

  // UI State
  final bool isLoading;
  final bool isConfigSaving;
  final String? error;
  final Set<String> selectedIds;
  final Set<String> visibleColumns;
  final int autoRefreshSeconds; // 0 = off, 5, 15, 30, 60

  const MessageQueueState({
    this.kpis = const MessageQueueKpis(),
    this.channelStats = const [],
    this.items = const [],
    this.rules = const [],
    this.channelConfigs = const [],
    this.schedules = const [],
    this.lookups = const {},
    this.campuses = const [],
    this.classes = const [],
    this.sections = const [],
    this.templates = const [],
    this.smsGatewaySims = const [],
    this.dynamicVariables = const [],
    this.activeChannel = 'ALL',
    this.statusFilter = 'PENDING_QUEUE',
    this.recipientTypeFilter = 'ALL',
    this.messageTypeFilter = 'ALL',
    this.priorityFilter = 'ALL',
    this.scheduleModeFilter = 'ALL',
    this.frequencyFilter = 'ALL',
    this.campusIdFilter,
    this.classFilter,
    this.sectionFilter,
    this.departmentFilter,
    this.searchQuery = '',
    this.fromDate,
    this.toDate,
    this.sortBy = 'created_at',
    this.sortOrder = 'DESC',
    this.page = 1,
    this.pageSize = 10,
    this.totalItems = 0,
    this.totalPages = 1,
    this.configMessageType = 'DEFAULT',
    this.configChannel = 'ALL',
    this.isLoading = false,
    this.isConfigSaving = false,
    this.error,
    this.selectedIds = const {},
    this.visibleColumns = const {
      'queue_code',
      'channel',
      'message_title',
      'message_body',
      'recipient',
      'scheduled_at',
      'frequency',
      'priority',
      'status',
      'attempts',
      'actions',
    },
    this.autoRefreshSeconds = 15,
  });

  DeliveryRuleModel get activeConfigRule {
    return rules.where((r) => r.messageType == configMessageType && r.channel == configChannel).firstOrNull ??
        rules.where((r) => r.messageType == configMessageType && r.channel == 'ALL').firstOrNull ??
        rules.where((r) => r.messageType == 'DEFAULT' && r.channel == 'ALL').firstOrNull ??
        DeliveryRuleModel(messageType: configMessageType, channel: configChannel);
  }

  MessageQueueState copyWith({
    MessageQueueKpis? kpis,
    List<ChannelStatModel>? channelStats,
    List<MessageQueueItem>? items,
    List<DeliveryRuleModel>? rules,
    List<ChannelConfigModel>? channelConfigs,
    List<RecurringScheduleModel>? schedules,
    Map<String, List<LookupOption>>? lookups,
    List<Map<String, dynamic>>? campuses,
    List<Map<String, dynamic>>? classes,
    List<Map<String, dynamic>>? sections,
    List<Map<String, dynamic>>? templates,
    List<Map<String, dynamic>>? smsGatewaySims,
    List<String>? dynamicVariables,
    String? activeChannel,
    String? statusFilter,
    String? recipientTypeFilter,
    String? messageTypeFilter,
    String? priorityFilter,
    String? scheduleModeFilter,
    String? frequencyFilter,
    String? campusIdFilter,
    String? classFilter,
    String? sectionFilter,
    String? departmentFilter,
    String? searchQuery,
    DateTime? fromDate,
    DateTime? toDate,
    bool clearCampus = false,
    bool clearClass = false,
    bool clearSection = false,
    bool clearDepartment = false,
    bool clearDates = false,
    String? sortBy,
    String? sortOrder,
    int? page,
    int? pageSize,
    int? totalItems,
    int? totalPages,
    String? configMessageType,
    String? configChannel,
    bool? isLoading,
    bool? isConfigSaving,
    String? error,
    bool clearError = false,
    Set<String>? selectedIds,
    Set<String>? visibleColumns,
    int? autoRefreshSeconds,
  }) {
    return MessageQueueState(
      kpis: kpis ?? this.kpis,
      channelStats: channelStats ?? this.channelStats,
      items: items ?? this.items,
      rules: rules ?? this.rules,
      channelConfigs: channelConfigs ?? this.channelConfigs,
      schedules: schedules ?? this.schedules,
      lookups: lookups ?? this.lookups,
      campuses: campuses ?? this.campuses,
      classes: classes ?? this.classes,
      sections: sections ?? this.sections,
      templates: templates ?? this.templates,
      smsGatewaySims: smsGatewaySims ?? this.smsGatewaySims,
      dynamicVariables: dynamicVariables ?? this.dynamicVariables,
      activeChannel: activeChannel ?? this.activeChannel,
      statusFilter: statusFilter ?? this.statusFilter,
      recipientTypeFilter: recipientTypeFilter ?? this.recipientTypeFilter,
      messageTypeFilter: messageTypeFilter ?? this.messageTypeFilter,
      priorityFilter: priorityFilter ?? this.priorityFilter,
      scheduleModeFilter: scheduleModeFilter ?? this.scheduleModeFilter,
      frequencyFilter: frequencyFilter ?? this.frequencyFilter,
      campusIdFilter: clearCampus ? null : (campusIdFilter ?? this.campusIdFilter),
      classFilter: clearClass ? null : (classFilter ?? this.classFilter),
      sectionFilter: clearSection ? null : (sectionFilter ?? this.sectionFilter),
      departmentFilter: clearDepartment ? null : (departmentFilter ?? this.departmentFilter),
      searchQuery: searchQuery ?? this.searchQuery,
      fromDate: clearDates ? null : (fromDate ?? this.fromDate),
      toDate: clearDates ? null : (toDate ?? this.toDate),
      sortBy: sortBy ?? this.sortBy,
      sortOrder: sortOrder ?? this.sortOrder,
      page: page ?? this.page,
      pageSize: pageSize ?? this.pageSize,
      totalItems: totalItems ?? this.totalItems,
      totalPages: totalPages ?? this.totalPages,
      configMessageType: configMessageType ?? this.configMessageType,
      configChannel: configChannel ?? this.configChannel,
      isLoading: isLoading ?? this.isLoading,
      isConfigSaving: isConfigSaving ?? this.isConfigSaving,
      error: clearError ? null : (error ?? this.error),
      selectedIds: selectedIds ?? this.selectedIds,
      visibleColumns: visibleColumns ?? this.visibleColumns,
      autoRefreshSeconds: autoRefreshSeconds ?? this.autoRefreshSeconds,
    );
  }
}

class MessageQueueNotifier extends StateNotifier<MessageQueueState> {
  final MessageQueueApiService _api = MessageQueueApiService.instance;
  Timer? _autoTimer;
  Timer? _searchDebounce;
  WebSocketChannel? _ws;
  StreamSubscription? _wsSub;

  MessageQueueNotifier() : super(const MessageQueueState());

  Future<void> init({String? instituteId}) async {
    await Future.wait([
      loadMetadata(),
      refreshAll(),
      loadConfiguration(),
    ]);
    _startAutoRefresh();
    _connectWs(instituteId: instituteId);
  }

  void _startAutoRefresh() {
    _autoTimer?.cancel();
    if (state.autoRefreshSeconds > 0) {
      _autoTimer = Timer.periodic(Duration(seconds: state.autoRefreshSeconds), (_) {
        fetchDashboard();
        fetchMessages(silent: true);
      });
    }
  }

  void setAutoRefreshSeconds(int seconds) {
    state = state.copyWith(autoRefreshSeconds: seconds);
    _startAutoRefresh();
  }

  Future<void> _connectWs({String? instituteId}) async {
    await _wsSub?.cancel();
    await _ws?.sink.close();
    _ws = await _api.connectWebSocket(instituteId: instituteId);
    if (_ws != null) {
      _wsSub = _ws!.stream.listen((event) {
        try {
          final data = event is String ? jsonDecode(event) : event;
          if (data is Map && (data['type'] == 'QUEUE_UPDATED' || data['type'] == 'QUEUE_STATUS_CHANGED')) {
            fetchDashboard();
            fetchMessages(silent: true);
          }
        } catch (_) {}
      }, onError: (_) {}, onDone: () {});
    }
  }

  Future<void> loadMetadata() async {
    try {
      final res = await _api.getMetadata();
      if (res['success'] == true) {
        final rawLookups = res['lookups'] as Map<String, dynamic>? ?? {};
        final parsed = <String, List<LookupOption>>{};
        for (final entry in rawLookups.entries) {
          final list = (entry.value as List<dynamic>? ?? []);
          parsed[entry.key] = list.map((e) => LookupOption.fromJson(Map<String, dynamic>.from(e as Map))).toList();
        }
        state = state.copyWith(
          lookups: parsed,
          campuses: List<Map<String, dynamic>>.from(res['campuses'] ?? []),
          classes: List<Map<String, dynamic>>.from(res['classes'] ?? []),
          sections: List<Map<String, dynamic>>.from(res['sections'] ?? []),
          templates: List<Map<String, dynamic>>.from(res['templates'] ?? []),
          smsGatewaySims: List<Map<String, dynamic>>.from(res['sms_gateway_sims'] ?? []),
          dynamicVariables: List<String>.from(res['dynamic_variables'] ?? []),
        );
      }
    } catch (_) {}
  }

  Future<void> refreshAll() async {
    await Future.wait([
      fetchDashboard(),
      fetchMessages(),
    ]);
  }

  Future<void> fetchDashboard() async {
    try {
      final res = await _api.getDashboard(channel: state.activeChannel);
      if (res['success'] == true) {
        final kpis = MessageQueueKpis.fromJson(Map<String, dynamic>.from(res['kpis'] ?? {}));
        final chans = (res['channels'] as List<dynamic>? ?? [])
            .map((e) => ChannelStatModel.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        state = state.copyWith(kpis: kpis, channelStats: chans);
      }
    } catch (_) {}
  }

  Future<void> fetchMessages({bool silent = false}) async {
    if (!silent) {
      state = state.copyWith(isLoading: true, clearError: true);
    }
    try {
      final res = await _api.listMessages(
        channel: state.activeChannel,
        status: state.statusFilter,
        recipientType: state.recipientTypeFilter,
        messageType: state.messageTypeFilter,
        priority: state.priorityFilter,
        scheduleMode: state.scheduleModeFilter,
        frequency: state.frequencyFilter,
        campusId: state.campusIdFilter,
        className: state.classFilter,
        sectionName: state.sectionFilter,
        department: state.departmentFilter,
        search: state.searchQuery,
        fromDate: state.fromDate,
        toDate: state.toDate,
        sortBy: state.sortBy,
        sortOrder: state.sortOrder,
        page: state.page,
        pageSize: state.pageSize,
      );
      if (res['success'] == true) {
        final items = (res['items'] as List<dynamic>? ?? [])
            .map((e) => MessageQueueItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        state = state.copyWith(
          items: items,
          page: (res['page'] as num?)?.toInt() ?? state.page,
          pageSize: (res['page_size'] as num?)?.toInt() ?? state.pageSize,
          totalItems: (res['total_items'] as num?)?.toInt() ?? items.length,
          totalPages: (res['total_pages'] as num?)?.toInt() ?? 1,
          isLoading: false,
        );
      } else {
        state = state.copyWith(isLoading: false, error: res['detail']?.toString() ?? 'Failed to fetch queue');
      }
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  Future<void> loadConfiguration() async {
    try {
      final res = await _api.getConfiguration();
      if (res['success'] == true) {
        final rules = (res['rules'] as List<dynamic>? ?? [])
            .map((e) => DeliveryRuleModel.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        final channels = (res['channels'] as List<dynamic>? ?? [])
            .map((e) => ChannelConfigModel.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        state = state.copyWith(rules: rules, channelConfigs: channels);
      }
    } catch (_) {}
  }

  Future<void> loadSchedules() async {
    try {
      final list = await _api.listSchedules();
      state = state.copyWith(schedules: list);
    } catch (_) {}
  }

  void setChannel(String channel) {
    state = state.copyWith(activeChannel: channel, page: 1, selectedIds: {});
    refreshAll();
  }

  void setStatusFilter(String status) {
    state = state.copyWith(statusFilter: status, page: 1, selectedIds: {});
    fetchMessages();
  }

  void applyKpiFilter(String status) {
    state = state.copyWith(statusFilter: status, page: 1, selectedIds: {});
    fetchMessages();
  }

  void setSearchQuery(String query) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      state = state.copyWith(searchQuery: query.trim(), page: 1);
      fetchMessages();
    });
  }

  void setFilter({
    String? recipientType,
    String? messageType,
    String? priority,
    String? scheduleMode,
    String? frequency,
    String? campusId,
    String? className,
    String? sectionName,
    String? department,
    bool clearCampus = false,
    bool clearClass = false,
    bool clearSection = false,
    bool clearDepartment = false,
  }) {
    state = state.copyWith(
      recipientTypeFilter: recipientType,
      messageTypeFilter: messageType,
      priorityFilter: priority,
      scheduleModeFilter: scheduleMode,
      frequencyFilter: frequency,
      campusIdFilter: campusId,
      classFilter: className,
      sectionFilter: sectionName,
      departmentFilter: department,
      clearCampus: clearCampus,
      clearClass: clearClass,
      clearSection: clearSection,
      clearDepartment: clearDepartment,
      page: 1,
      selectedIds: {},
    );
    fetchMessages();
  }

  void setDateRange(DateTime? from, DateTime? to) {
    if (from == null && to == null) {
      state = state.copyWith(clearDates: true, page: 1);
    } else {
      state = state.copyWith(fromDate: from, toDate: to, page: 1);
    }
    fetchMessages();
  }

  void resetFilters() {
    state = state.copyWith(
      statusFilter: 'PENDING_QUEUE',
      recipientTypeFilter: 'ALL',
      messageTypeFilter: 'ALL',
      priorityFilter: 'ALL',
      scheduleModeFilter: 'ALL',
      frequencyFilter: 'ALL',
      clearCampus: true,
      clearClass: true,
      clearSection: true,
      clearDepartment: true,
      clearDates: true,
      searchQuery: '',
      page: 1,
      selectedIds: {},
    );
    fetchMessages();
  }

  void setSorting(String column) {
    final nextOrder = (state.sortBy == column && state.sortOrder == 'DESC') ? 'ASC' : 'DESC';
    state = state.copyWith(sortBy: column, sortOrder: nextOrder, page: 1);
    fetchMessages();
  }

  void setPage(int page) {
    state = state.copyWith(page: page);
    fetchMessages();
  }

  void setPageSize(int size) {
    state = state.copyWith(pageSize: size, page: 1);
    fetchMessages();
  }

  void toggleSelection(String id) {
    final next = Set<String>.from(state.selectedIds);
    if (next.contains(id)) {
      next.remove(id);
    } else {
      next.add(id);
    }
    state = state.copyWith(selectedIds: next);
  }

  void toggleSelectAll(bool selectAll) {
    if (selectAll) {
      state = state.copyWith(selectedIds: state.items.map((e) => e.id).toSet());
    } else {
      state = state.copyWith(selectedIds: {});
    }
  }

  void toggleColumnVisibility(String col) {
    final next = Set<String>.from(state.visibleColumns);
    if (next.contains(col)) {
      if (next.length > 2) next.remove(col);
    } else {
      next.add(col);
    }
    state = state.copyWith(visibleColumns: next);
  }

  void setConfigScope({String? messageType, String? channel}) {
    state = state.copyWith(
      configMessageType: messageType ?? state.configMessageType,
      configChannel: channel ?? state.configChannel,
    );
  }

  Future<bool> saveDeliveryRule(DeliveryRuleModel rule) async {
    state = state.copyWith(isConfigSaving: true);
    try {
      final res = await _api.saveConfiguration(rule: rule);
      await loadConfiguration();
      state = state.copyWith(isConfigSaving: false);
      return res['success'] == true;
    } catch (_) {
      state = state.copyWith(isConfigSaving: false);
      return false;
    }
  }

  Future<bool> toggleChannelEnabled(String channel, bool enabled) async {
    try {
      final res = await _api.saveConfiguration(channelConfig: {'channel': channel, 'is_enabled': enabled});
      await Future.wait([loadConfiguration(), fetchDashboard()]);
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _searchDebounce?.cancel();
    _wsSub?.cancel();
    _ws?.sink.close();
    super.dispose();
  }
}

final messageQueueProvider = StateNotifierProvider<MessageQueueNotifier, MessageQueueState>((ref) {
  return MessageQueueNotifier();
});
