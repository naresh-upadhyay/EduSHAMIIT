class LookupOption {
  final String code;
  final String label;
  final String? description;

  const LookupOption({
    required this.code,
    required this.label,
    this.description,
  });

  factory LookupOption.fromJson(Map<String, dynamic> json) {
    return LookupOption(
      code: (json['code'] ?? json['value_code'] ?? '').toString(),
      label: (json['label'] ?? json['value_name'] ?? json['name'] ?? json['code'] ?? '').toString(),
      description: json['description']?.toString(),
    );
  }
}

class MessageQueueKpis {
  final int totalQueued;
  final int pendingOnly;
  final int delivered;
  final int scheduled;
  final int inProgress;
  final int failed;
  final int deadLetter;
  final int cancelled;
  final int drafts;
  final int suppressed;
  final int totalAll;
  final double deliverySuccessPct;

  const MessageQueueKpis({
    this.totalQueued = 0,
    this.pendingOnly = 0,
    this.delivered = 0,
    this.scheduled = 0,
    this.inProgress = 0,
    this.failed = 0,
    this.deadLetter = 0,
    this.cancelled = 0,
    this.drafts = 0,
    this.suppressed = 0,
    this.totalAll = 0,
    this.deliverySuccessPct = 100.0,
  });

  factory MessageQueueKpis.fromJson(Map<String, dynamic> json) {
    return MessageQueueKpis(
      totalQueued: (json['total_queued'] as num?)?.toInt() ?? 0,
      pendingOnly: (json['pending_only'] as num?)?.toInt() ?? 0,
      delivered: (json['delivered'] as num?)?.toInt() ?? 0,
      scheduled: (json['scheduled'] as num?)?.toInt() ?? 0,
      inProgress: (json['in_progress'] as num?)?.toInt() ?? 0,
      failed: (json['failed'] as num?)?.toInt() ?? 0,
      deadLetter: (json['dead_letter'] as num?)?.toInt() ?? 0,
      cancelled: (json['cancelled'] as num?)?.toInt() ?? 0,
      drafts: (json['drafts'] as num?)?.toInt() ?? 0,
      suppressed: (json['suppressed'] as num?)?.toInt() ?? 0,
      totalAll: (json['total_all'] as num?)?.toInt() ?? 0,
      deliverySuccessPct: (json['delivery_success_pct'] as num?)?.toDouble() ?? 100.0,
    );
  }
}

class ChannelConfigModel {
  final String channel;
  final String providerCode;
  final String providerName;
  final String? senderIdentity;
  final bool isEnabled;
  final bool isConfigured;
  final String connectionStatus;
  final int rateLimitCount;
  final String rateLimitInterval;
  final int dailyQuota;
  final int monthlyQuota;
  final double dailyBudget;
  final double monthlyBudget;
  final double costPerUnit;
  final String? smsGatewayDeviceId;
  final int? smsGatewaySubscriptionId;
  final String? smtpHost;
  final int? smtpPort;
  final String? smtpEncryption;
  final String? smtpUser;
  final String? senderName;
  final String? replyToEmail;

  const ChannelConfigModel({
    required this.channel,
    this.providerCode = '',
    this.providerName = '',
    this.senderIdentity,
    this.isEnabled = true,
    this.isConfigured = false,
    this.connectionStatus = 'NOT_CONFIGURED',
    this.rateLimitCount = 60,
    this.rateLimitInterval = 'MINUTE',
    this.dailyQuota = 5000,
    this.monthlyQuota = 100000,
    this.dailyBudget = 500,
    this.monthlyBudget = 10000,
    this.costPerUnit = 0,
    this.smsGatewayDeviceId,
    this.smsGatewaySubscriptionId,
    this.smtpHost,
    this.smtpPort,
    this.smtpEncryption,
    this.smtpUser,
    this.senderName,
    this.replyToEmail,
  });

  factory ChannelConfigModel.fromJson(Map<String, dynamic> json) {
    return ChannelConfigModel(
      channel: (json['channel'] ?? 'EMAIL').toString(),
      providerCode: (json['provider_code'] ?? '').toString(),
      providerName: (json['provider_name'] ?? '').toString(),
      senderIdentity: json['sender_identity']?.toString(),
      isEnabled: json['is_enabled'] != false,
      isConfigured: json['is_configured'] == true,
      connectionStatus: (json['connection_status'] ?? 'NOT_CONFIGURED').toString(),
      rateLimitCount: (json['rate_limit_count'] as num?)?.toInt() ?? 60,
      rateLimitInterval: (json['rate_limit_interval'] ?? 'MINUTE').toString(),
      dailyQuota: (json['daily_quota'] as num?)?.toInt() ?? 5000,
      monthlyQuota: (json['monthly_quota'] as num?)?.toInt() ?? 100000,
      dailyBudget: (json['daily_budget'] as num?)?.toDouble() ?? 500,
      monthlyBudget: (json['monthly_budget'] as num?)?.toDouble() ?? 10000,
      costPerUnit: (json['cost_per_unit'] as num?)?.toDouble() ?? 0,
      smsGatewayDeviceId: json['sms_gateway_device_id']?.toString(),
      smsGatewaySubscriptionId: (json['sms_gateway_subscription_id'] as num?)?.toInt(),
      smtpHost: json['smtp_host']?.toString(),
      smtpPort: (json['smtp_port'] as num?)?.toInt(),
      smtpEncryption: json['smtp_encryption']?.toString(),
      smtpUser: json['smtp_user']?.toString(),
      senderName: json['sender_name']?.toString(),
      replyToEmail: json['reply_to_email']?.toString(),
    );
  }
}

class ChannelStatModel {
  final String channel;
  final int totalCount;
  final int activeQueueCount;
  final int pendingCount;
  final int scheduledCount;
  final int processingCount;
  final int deliveredCount;
  final int failedCount;
  final int cancelledCount;
  final ChannelConfigModel config;

  const ChannelStatModel({
    required this.channel,
    this.totalCount = 0,
    this.activeQueueCount = 0,
    this.pendingCount = 0,
    this.scheduledCount = 0,
    this.processingCount = 0,
    this.deliveredCount = 0,
    this.failedCount = 0,
    this.cancelledCount = 0,
    required this.config,
  });

  factory ChannelStatModel.fromJson(Map<String, dynamic> json) {
    return ChannelStatModel(
      channel: (json['channel'] ?? 'EMAIL').toString(),
      totalCount: (json['total_count'] as num?)?.toInt() ?? 0,
      activeQueueCount: (json['active_queue_count'] as num?)?.toInt() ?? 0,
      pendingCount: (json['pending_count'] as num?)?.toInt() ?? 0,
      scheduledCount: (json['scheduled_count'] as num?)?.toInt() ?? 0,
      processingCount: (json['processing_count'] as num?)?.toInt() ?? 0,
      deliveredCount: (json['delivered_count'] as num?)?.toInt() ?? 0,
      failedCount: (json['failed_count'] as num?)?.toInt() ?? 0,
      cancelledCount: (json['cancelled_count'] as num?)?.toInt() ?? 0,
      config: ChannelConfigModel.fromJson(
        json['config'] is Map ? Map<String, dynamic>.from(json['config']) : {'channel': json['channel']},
      ),
    );
  }
}

class MessageQueueItem {
  final String id;
  final String queueCode;
  final String sourceModule;
  final String? sourceEntityId;
  final String messageType;
  final String channel;
  final String? senderIdentity;
  final String recipientName;
  final String recipientType;
  final String recipientContact;
  final String? recipientClass;
  final String? recipientSection;
  final String? recipientDepartment;
  final String messageTitle;
  final String? emailSubject;
  final String messageBody;
  final String scheduleMode;
  final DateTime? scheduledAt;
  final DateTime? nextAttemptAt;
  final String frequency;
  final String priority;
  final String status;
  final String? suppressionReason;
  final int attemptCount;
  final int maxAttempts;
  final DateTime? lastAttemptAt;
  final DateTime? submittedAt;
  final DateTime? deliveredAt;
  final DateTime? failedAt;
  final String? providerName;
  final String? providerMessageId;
  final String? failureCategory;
  final String? failureReason;
  final double estimatedCost;
  final double? actualCost;
  final String? campusName;
  final String? createdByName;
  final DateTime? createdAt;

  const MessageQueueItem({
    required this.id,
    required this.queueCode,
    this.sourceModule = 'ANNOUNCEMENTS',
    this.sourceEntityId,
    this.messageType = 'DEFAULT',
    required this.channel,
    this.senderIdentity,
    required this.recipientName,
    this.recipientType = 'USER',
    this.recipientContact = '-',
    this.recipientClass,
    this.recipientSection,
    this.recipientDepartment,
    required this.messageTitle,
    this.emailSubject,
    required this.messageBody,
    this.scheduleMode = 'INSTANT',
    this.scheduledAt,
    this.nextAttemptAt,
    this.frequency = 'ONE_TIME',
    this.priority = 'NORMAL',
    required this.status,
    this.suppressionReason,
    this.attemptCount = 0,
    this.maxAttempts = 3,
    this.lastAttemptAt,
    this.submittedAt,
    this.deliveredAt,
    this.failedAt,
    this.providerName,
    this.providerMessageId,
    this.failureCategory,
    this.failureReason,
    this.estimatedCost = 0,
    this.actualCost,
    this.campusName,
    this.createdByName,
    this.createdAt,
  });

  static DateTime? _dt(dynamic v) => v == null ? null : DateTime.tryParse(v.toString());

  factory MessageQueueItem.fromJson(Map<String, dynamic> json) {
    return MessageQueueItem(
      id: (json['id'] ?? '').toString(),
      queueCode: (json['queue_code'] ?? '').toString(),
      sourceModule: (json['source_module'] ?? 'ANNOUNCEMENTS').toString(),
      sourceEntityId: json['source_entity_id']?.toString(),
      messageType: (json['message_type'] ?? 'DEFAULT').toString(),
      channel: (json['channel'] ?? 'EMAIL').toString(),
      senderIdentity: json['sender_identity']?.toString(),
      recipientName: (json['recipient_name'] ?? 'Recipient').toString(),
      recipientType: (json['recipient_type'] ?? 'USER').toString(),
      recipientContact: (json['recipient_contact'] ?? json['recipient_contact_masked'] ?? '-').toString(),
      recipientClass: json['recipient_class']?.toString(),
      recipientSection: json['recipient_section']?.toString(),
      recipientDepartment: json['recipient_department']?.toString(),
      messageTitle: (json['message_title'] ?? '').toString(),
      emailSubject: json['email_subject']?.toString(),
      messageBody: (json['message_body'] ?? '').toString(),
      scheduleMode: (json['schedule_mode'] ?? 'INSTANT').toString(),
      scheduledAt: _dt(json['scheduled_at']),
      nextAttemptAt: _dt(json['next_attempt_at']),
      frequency: (json['frequency'] ?? 'ONE_TIME').toString(),
      priority: (json['priority'] ?? 'NORMAL').toString(),
      status: (json['status'] ?? 'QUEUED').toString(),
      suppressionReason: json['suppression_reason']?.toString(),
      attemptCount: (json['attempt_count'] as num?)?.toInt() ?? 0,
      maxAttempts: (json['max_attempts'] as num?)?.toInt() ?? 3,
      lastAttemptAt: _dt(json['last_attempt_at']),
      submittedAt: _dt(json['submitted_at']),
      deliveredAt: _dt(json['delivered_at']),
      failedAt: _dt(json['failed_at']),
      providerName: json['provider_name']?.toString(),
      providerMessageId: json['provider_message_id']?.toString(),
      failureCategory: json['failure_category']?.toString(),
      failureReason: json['failure_reason']?.toString(),
      estimatedCost: (json['estimated_cost'] as num?)?.toDouble() ?? 0,
      actualCost: (json['actual_cost'] as num?)?.toDouble(),
      campusName: json['campus_name']?.toString(),
      createdByName: json['created_by_name']?.toString(),
      createdAt: _dt(json['created_at']),
    );
  }
}

class DeliveryRuleModel {
  final String? id;
  final String messageType;
  final String channel;
  final String deliveryMode;
  final String? scheduledTime;
  final String frequency;
  final int sendRate;
  final String rateInterval;
  final int maxConcurrentWorkers;
  final int dailyQuota;
  final int monthlyQuota;
  final double dailyBudget;
  final double monthlyBudget;
  final String budgetPolicy;
  final String institutionTimezone;
  final bool enableQueueProcessing;
  final bool enablePriorityQueue;
  final bool enableQuietHours;
  final String quietHoursStart;
  final String quietHoursEnd;
  final bool enableAutoRetry;
  final int maxRetries;
  final int retryDelaySeconds;
  final String defaultPriority;
  final String? senderOverride;
  final bool isActive;

  const DeliveryRuleModel({
    this.id,
    this.messageType = 'DEFAULT',
    this.channel = 'ALL',
    this.deliveryMode = 'INSTANT',
    this.scheduledTime,
    this.frequency = 'ONE_TIME',
    this.sendRate = 100,
    this.rateInterval = 'MINUTE',
    this.maxConcurrentWorkers = 2,
    this.dailyQuota = 5000,
    this.monthlyQuota = 100000,
    this.dailyBudget = 1000,
    this.monthlyBudget = 25000,
    this.budgetPolicy = 'PAUSE',
    this.institutionTimezone = 'Asia/Kolkata',
    this.enableQueueProcessing = true,
    this.enablePriorityQueue = true,
    this.enableQuietHours = false,
    this.quietHoursStart = '21:00',
    this.quietHoursEnd = '07:00',
    this.enableAutoRetry = true,
    this.maxRetries = 3,
    this.retryDelaySeconds = 60,
    this.defaultPriority = 'NORMAL',
    this.senderOverride,
    this.isActive = true,
  });

  factory DeliveryRuleModel.fromJson(Map<String, dynamic> json) {
    return DeliveryRuleModel(
      id: json['id']?.toString(),
      messageType: (json['message_type'] ?? 'DEFAULT').toString(),
      channel: (json['channel'] ?? 'ALL').toString(),
      deliveryMode: (json['delivery_mode'] ?? 'INSTANT').toString(),
      scheduledTime: json['scheduled_time']?.toString(),
      frequency: (json['frequency'] ?? 'ONE_TIME').toString(),
      sendRate: (json['send_rate'] as num?)?.toInt() ?? 100,
      rateInterval: (json['rate_interval'] ?? 'MINUTE').toString(),
      maxConcurrentWorkers: (json['max_concurrent_workers'] as num?)?.toInt() ?? 2,
      dailyQuota: (json['daily_quota'] as num?)?.toInt() ?? 5000,
      monthlyQuota: (json['monthly_quota'] as num?)?.toInt() ?? 100000,
      dailyBudget: (json['daily_budget'] as num?)?.toDouble() ?? 1000,
      monthlyBudget: (json['monthly_budget'] as num?)?.toDouble() ?? 25000,
      budgetPolicy: (json['budget_policy'] ?? 'PAUSE').toString(),
      institutionTimezone: (json['institution_timezone'] ?? 'Asia/Kolkata').toString(),
      enableQueueProcessing: json['enable_queue_processing'] != false,
      enablePriorityQueue: json['enable_priority_queue'] != false,
      enableQuietHours: json['enable_quiet_hours'] == true,
      quietHoursStart: (json['quiet_hours_start'] ?? '21:00').toString(),
      quietHoursEnd: (json['quiet_hours_end'] ?? '07:00').toString(),
      enableAutoRetry: json['enable_auto_retry'] != false,
      maxRetries: (json['max_retries'] as num?)?.toInt() ?? 3,
      retryDelaySeconds: (json['retry_delay_seconds'] as num?)?.toInt() ?? 60,
      defaultPriority: (json['default_priority'] ?? 'NORMAL').toString(),
      senderOverride: json['sender_override']?.toString(),
      isActive: json['is_active'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
        'message_type': messageType,
        'channel': channel,
        'delivery_mode': deliveryMode,
        'scheduled_time': scheduledTime,
        'frequency': frequency,
        'send_rate': sendRate,
        'rate_interval': rateInterval,
        'max_concurrent_workers': maxConcurrentWorkers,
        'daily_quota': dailyQuota,
        'monthly_quota': monthlyQuota,
        'daily_budget': dailyBudget,
        'monthly_budget': monthlyBudget,
        'budget_policy': budgetPolicy,
        'institution_timezone': institutionTimezone,
        'enable_queue_processing': enableQueueProcessing,
        'enable_priority_queue': enablePriorityQueue,
        'enable_quiet_hours': enableQuietHours,
        'quiet_hours_start': quietHoursStart,
        'quiet_hours_end': quietHoursEnd,
        'enable_auto_retry': enableAutoRetry,
        'max_retries': maxRetries,
        'retry_delay_seconds': retryDelaySeconds,
        'default_priority': defaultPriority,
        'sender_override': senderOverride,
        'is_active': isActive,
      };
}

class RecurringScheduleModel {
  final String id;
  final String scheduleCode;
  final String messageType;
  final String channel;
  final String title;
  final String messageBody;
  final String frequency;
  final int intervalValue;
  final String timezone;
  final DateTime? startAt;
  final DateTime? endAt;
  final DateTime? nextRunAt;
  final DateTime? lastRunAt;
  final int occurrencesCreated;
  final int? maxOccurrences;
  final String status;
  final int sendRate;
  final String rateInterval;
  final String priority;

  const RecurringScheduleModel({
    required this.id,
    required this.scheduleCode,
    required this.messageType,
    required this.channel,
    required this.title,
    required this.messageBody,
    required this.frequency,
    this.intervalValue = 1,
    this.timezone = 'Asia/Kolkata',
    this.startAt,
    this.endAt,
    this.nextRunAt,
    this.lastRunAt,
    this.occurrencesCreated = 0,
    this.maxOccurrences,
    this.status = 'ACTIVE',
    this.sendRate = 100,
    this.rateInterval = 'MINUTE',
    this.priority = 'NORMAL',
  });

  static DateTime? _dt(dynamic v) => v == null ? null : DateTime.tryParse(v.toString());

  factory RecurringScheduleModel.fromJson(Map<String, dynamic> json) {
    return RecurringScheduleModel(
      id: (json['id'] ?? '').toString(),
      scheduleCode: (json['schedule_code'] ?? '').toString(),
      messageType: (json['message_type'] ?? 'GENERAL_BROADCAST').toString(),
      channel: (json['channel'] ?? 'EMAIL').toString(),
      title: (json['title'] ?? '').toString(),
      messageBody: (json['message_body'] ?? '').toString(),
      frequency: (json['frequency'] ?? 'WEEKLY').toString(),
      intervalValue: (json['interval_value'] as num?)?.toInt() ?? 1,
      timezone: (json['timezone'] ?? 'Asia/Kolkata').toString(),
      startAt: _dt(json['start_at']),
      endAt: _dt(json['end_at']),
      nextRunAt: _dt(json['next_run_at']),
      lastRunAt: _dt(json['last_run_at']),
      occurrencesCreated: (json['occurrences_created'] as num?)?.toInt() ?? 0,
      maxOccurrences: (json['max_occurrences'] as num?)?.toInt(),
      status: (json['status'] ?? 'ACTIVE').toString(),
      sendRate: (json['send_rate'] as num?)?.toInt() ?? 100,
      rateInterval: (json['rate_interval'] ?? 'MINUTE').toString(),
      priority: (json['priority'] ?? 'NORMAL').toString(),
    );
  }
}
