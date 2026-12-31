class LiveChatQuickAction {
  final String label;
  final String? prompt;
  final String? route;
  final String? category;

  const LiveChatQuickAction({
    required this.label,
    this.prompt,
    this.route,
    this.category,
  });

  factory LiveChatQuickAction.fromJson(Map<String, dynamic> json) {
    return LiveChatQuickAction(
      label: (json['label'] ?? '').toString(),
      prompt: json['prompt']?.toString(),
      route: json['route']?.toString(),
      category: json['category']?.toString(),
    );
  }
}

class LiveChatMessage {
  final String id;
  final String senderType; // VISITOR, AI, AGENT, SYSTEM
  final bool isInternal;
  final String senderName;
  final String bodyText;
  final String? bodyHtml;
  final List<Map<String, dynamic>> attachments;
  final List<LiveChatQuickAction> quickActions;
  final List<Map<String, dynamic>> knowledgeSources;
  final String? aiModel;
  final String? feedback;
  final String createdAt;

  const LiveChatMessage({
    required this.id,
    required this.senderType,
    this.isInternal = false,
    required this.senderName,
    required this.bodyText,
    this.bodyHtml,
    this.attachments = const [],
    this.quickActions = const [],
    this.knowledgeSources = const [],
    this.aiModel,
    this.feedback,
    required this.createdAt,
  });

  factory LiveChatMessage.fromJson(Map<String, dynamic> json) {
    return LiveChatMessage(
      id: (json['id'] ?? '').toString(),
      senderType: (json['sender_type'] ?? 'VISITOR').toString().trim().toUpperCase(),
      isInternal: json['is_internal'] == true,
      senderName: (json['sender_name'] ?? 'Visitor').toString(),
      bodyText: (json['body_text'] ?? '').toString(),
      bodyHtml: json['body_html']?.toString(),
      attachments: (json['attachments'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(),
      quickActions: (json['quick_actions'] as List? ?? []).whereType<Map>().map((e) => LiveChatQuickAction.fromJson(Map<String, dynamic>.from(e))).toList(),
      knowledgeSources: (json['knowledge_sources'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(),
      aiModel: json['ai_model']?.toString(),
      feedback: json['feedback']?.toString(),
      createdAt: (json['created_at'] ?? '').toString(),
    );
  }
}

class LiveChatConversationSummary {
  final String id;
  final String referenceNumber;
  final String visitorId;
  final String visitorName;
  final String? visitorEmail;
  final String? visitorMobile;
  final bool visitorOnline;
  final String mode;
  final String status;
  final String handoverStatus;
  final String priority;
  final String categoryCode;
  final String departmentCode;
  final String? assignedAgentId;
  final String? assignedAgentName;
  final String? assignedTeamName;
  final bool aiHandled;
  final bool agentHandled;
  final int unreadAgentCount;
  final String? lastMessagePreview;
  final String lastActivityAt;
  final String slaStatus;
  final String? linkedContactQueryId;
  final String createdAt;

  const LiveChatConversationSummary({
    required this.id,
    required this.referenceNumber,
    required this.visitorId,
    required this.visitorName,
    this.visitorEmail,
    this.visitorMobile,
    this.visitorOnline = false,
    required this.mode,
    required this.status,
    required this.handoverStatus,
    required this.priority,
    required this.categoryCode,
    required this.departmentCode,
    this.assignedAgentId,
    this.assignedAgentName,
    this.assignedTeamName,
    this.aiHandled = true,
    this.agentHandled = false,
    this.unreadAgentCount = 0,
    this.lastMessagePreview,
    required this.lastActivityAt,
    this.slaStatus = 'On Track',
    this.linkedContactQueryId,
    required this.createdAt,
  });

  factory LiveChatConversationSummary.fromJson(Map<String, dynamic> json) {
    return LiveChatConversationSummary(
      id: (json['id'] ?? '').toString(),
      referenceNumber: (json['reference_number'] ?? '').toString(),
      visitorId: (json['visitor_id'] ?? '').toString(),
      visitorName: (json['visitor_name'] ?? 'Visitor').toString(),
      visitorEmail: json['visitor_email']?.toString(),
      visitorMobile: json['visitor_mobile']?.toString(),
      visitorOnline: json['visitor_online'] == true,
      mode: (json['mode'] ?? 'HYBRID').toString(),
      status: (json['status'] ?? 'Open').toString(),
      handoverStatus: (json['handover_status'] ?? 'AI_ACTIVE').toString(),
      priority: (json['priority'] ?? 'Medium').toString(),
      categoryCode: (json['category_code'] ?? 'GENERAL').toString(),
      departmentCode: (json['department_code'] ?? 'GENERAL').toString(),
      assignedAgentId: json['assigned_agent_id']?.toString(),
      assignedAgentName: json['assigned_agent_name']?.toString(),
      assignedTeamName: json['assigned_team_name']?.toString(),
      aiHandled: json['ai_handled'] != false,
      agentHandled: json['agent_handled'] == true,
      unreadAgentCount: (json['unread_agent_count'] as num?)?.toInt() ?? 0,
      lastMessagePreview: json['last_message_preview']?.toString(),
      lastActivityAt: (json['last_activity_at'] ?? json['created_at'] ?? '').toString(),
      slaStatus: (json['sla_status'] ?? 'On Track').toString(),
      linkedContactQueryId: json['linked_contact_query_id']?.toString(),
      createdAt: (json['created_at'] ?? '').toString(),
    );
  }
}

class LiveChatKpis {
  final int totalConversations;
  final int handledByAgents;
  final int handledByAi;
  final int activeVisitors;
  final int waitingInQueue;
  final double resolutionRatePct;
  final int avgFirstResponseSeconds;
  final double avgCsat;

  const LiveChatKpis({
    this.totalConversations = 0,
    this.handledByAgents = 0,
    this.handledByAi = 0,
    this.activeVisitors = 0,
    this.waitingInQueue = 0,
    this.resolutionRatePct = 100.0,
    this.avgFirstResponseSeconds = 0,
    this.avgCsat = 0.0,
  });

  factory LiveChatKpis.fromJson(Map<String, dynamic>? json) {
    final m = json ?? const {};
    return LiveChatKpis(
      totalConversations: (m['total_conversations'] as num?)?.toInt() ?? 0,
      handledByAgents: (m['handled_by_agents'] as num?)?.toInt() ?? 0,
      handledByAi: (m['handled_by_ai'] as num?)?.toInt() ?? 0,
      activeVisitors: (m['active_visitors'] as num?)?.toInt() ?? 0,
      waitingInQueue: (m['waiting_in_queue'] as num?)?.toInt() ?? 0,
      resolutionRatePct: (m['resolution_rate_pct'] as num?)?.toDouble() ?? 100.0,
      avgFirstResponseSeconds: (m['avg_first_response_seconds'] as num?)?.toInt() ?? 0,
      avgCsat: (m['avg_csat'] as num?)?.toDouble() ?? 0.0,
    );
  }
}
