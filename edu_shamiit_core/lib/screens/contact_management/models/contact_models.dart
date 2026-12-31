class ContactKpis {
  final int total;
  final int newCount;
  final int assignedToMe;
  final int inProgress;
  final int waitingForResponse;
  final int resolved;
  final int spam;
  final int archived;
  final int unassigned;
  final int overdue;

  const ContactKpis({
    this.total = 0,
    this.newCount = 0,
    this.assignedToMe = 0,
    this.inProgress = 0,
    this.waitingForResponse = 0,
    this.resolved = 0,
    this.spam = 0,
    this.archived = 0,
    this.unassigned = 0,
    this.overdue = 0,
  });

  factory ContactKpis.fromJson(Map<String, dynamic>? json) {
    final m = json ?? const {};
    int readInt(String k) => (m[k] as num?)?.toInt() ?? 0;
    return ContactKpis(
      total: readInt('total'),
      newCount: readInt('new_count'),
      assignedToMe: readInt('assigned_to_me'),
      inProgress: readInt('in_progress'),
      waitingForResponse: readInt('waiting_for_response'),
      resolved: readInt('resolved'),
      spam: readInt('spam'),
      archived: readInt('archived'),
      unassigned: readInt('unassigned'),
      overdue: readInt('overdue'),
    );
  }
}

class ContactAttachmentItem {
  final String id;
  final String originalFilename;
  final String mimeType;
  final int fileSize;
  final bool isPublic;
  final String? createdAt;

  const ContactAttachmentItem({
    required this.id,
    required this.originalFilename,
    required this.mimeType,
    required this.fileSize,
    this.isPublic = true,
    this.createdAt,
  });

  factory ContactAttachmentItem.fromJson(Map<String, dynamic> json) {
    return ContactAttachmentItem(
      id: (json['id'] ?? '').toString(),
      originalFilename: (json['original_filename'] ?? json['filename'] ?? 'attachment').toString(),
      mimeType: (json['mime_type'] ?? 'application/octet-stream').toString(),
      fileSize: (json['file_size'] as num?)?.toInt() ?? 0,
      isPublic: json['is_public'] != false,
      createdAt: json['created_at']?.toString(),
    );
  }
}

class ContactMessageEntry {
  final String id;
  final String entryType;
  final bool isInternal;
  final bool isDraft;
  final String senderType;
  final String? senderName;
  final String? senderEmail;
  final String? recipientEmail;
  final String? subject;
  final String? bodyHtml;
  final String? bodyText;
  final List<ContactAttachmentItem> attachments;
  final String? scheduledAt;
  final String? deliveryStatus;
  final String createdAt;

  const ContactMessageEntry({
    required this.id,
    required this.entryType,
    required this.isInternal,
    required this.isDraft,
    required this.senderType,
    this.senderName,
    this.senderEmail,
    this.recipientEmail,
    this.subject,
    this.bodyHtml,
    this.bodyText,
    this.attachments = const [],
    this.scheduledAt,
    this.deliveryStatus,
    required this.createdAt,
  });

  factory ContactMessageEntry.fromJson(Map<String, dynamic> json) {
    final rawAtt = json['attachments'] as List? ?? const [];
    return ContactMessageEntry(
      id: (json['id'] ?? '').toString(),
      entryType: (json['entry_type'] ?? 'REPLY').toString(),
      isInternal: json['is_internal'] == true,
      isDraft: json['is_draft'] == true,
      senderType: (json['sender_type'] ?? 'STAFF').toString(),
      senderName: (json['sender_name'] ?? json['sender_label'])?.toString(),
      senderEmail: json['sender_email']?.toString(),
      recipientEmail: json['recipient_email']?.toString(),
      subject: json['subject']?.toString(),
      bodyHtml: json['body_html']?.toString(),
      bodyText: json['body_text']?.toString(),
      attachments: rawAtt.whereType<Map>().map((e) => ContactAttachmentItem.fromJson(Map<String, dynamic>.from(e))).toList(),
      scheduledAt: json['scheduled_at']?.toString(),
      deliveryStatus: json['delivery_status']?.toString(),
      createdAt: (json['created_at'] ?? '').toString(),
    );
  }
}

class ContactQueryItem {
  final String id;
  final String? instituteId;
  final String? campusId;
  final String? campusName;
  final String referenceNumber;
  final String fullName;
  final String email;
  final String? countryCode;
  final String? mobileNumber;
  final String categoryCode;
  final String categoryLabel;
  final String departmentCode;
  final String departmentLabel;
  final String subject;
  final String message;
  final String status;
  final String priority;
  final String sourceChannel;
  final String? assignedTo;
  final String? assignedTeam;
  final String? assigneeDisplay;
  final String slaStatus;
  final String? firstResponseDueAt;
  final String? resolutionDueAt;
  final String? firstRespondedAt;
  final String? resolvedAt;
  final bool isSpam;
  final bool isArchived;
  final int attachmentCount;
  final String? internalNotesSummary;
  final String? draftReply;
  final String? response;
  final int reopenedCount;
  final String? lastActivityAt;
  final String createdAt;

  const ContactQueryItem({
    required this.id,
    this.instituteId,
    this.campusId,
    this.campusName,
    required this.referenceNumber,
    required this.fullName,
    required this.email,
    this.countryCode,
    this.mobileNumber,
    required this.categoryCode,
    required this.categoryLabel,
    required this.departmentCode,
    required this.departmentLabel,
    required this.subject,
    required this.message,
    required this.status,
    required this.priority,
    required this.sourceChannel,
    this.assignedTo,
    this.assignedTeam,
    this.assigneeDisplay,
    required this.slaStatus,
    this.firstResponseDueAt,
    this.resolutionDueAt,
    this.firstRespondedAt,
    this.resolvedAt,
    this.isSpam = false,
    this.isArchived = false,
    this.attachmentCount = 0,
    this.internalNotesSummary,
    this.draftReply,
    this.response,
    this.reopenedCount = 0,
    this.lastActivityAt,
    required this.createdAt,
  });

  factory ContactQueryItem.fromJson(Map<String, dynamic> json) {
    return ContactQueryItem(
      id: (json['id'] ?? '').toString(),
      instituteId: json['institute_id']?.toString(),
      campusId: json['campus_id']?.toString(),
      campusName: json['campus_name']?.toString(),
      referenceNumber: (json['reference_number'] ?? '').toString(),
      fullName: (json['full_name'] ?? '').toString(),
      email: (json['email'] ?? '').toString(),
      countryCode: json['country_code']?.toString(),
      mobileNumber: json['mobile_number']?.toString(),
      categoryCode: (json['category_code'] ?? 'GENERAL').toString(),
      categoryLabel: (json['category_label'] ?? json['category_code'] ?? 'General').toString(),
      departmentCode: (json['department_code'] ?? 'GENERAL').toString(),
      departmentLabel: (json['department_label'] ?? json['department_code'] ?? 'General').toString(),
      subject: (json['subject'] ?? '').toString(),
      message: (json['message'] ?? '').toString(),
      status: (json['status'] ?? 'New').toString(),
      priority: (json['priority'] ?? 'Medium').toString(),
      sourceChannel: (json['source_channel'] ?? 'Public Contact Form').toString(),
      assignedTo: json['assigned_to']?.toString(),
      assignedTeam: json['assigned_team']?.toString(),
      assigneeDisplay: (json['assignee_display'] ?? json['assignee_name'])?.toString(),
      slaStatus: (json['sla_status'] ?? 'On Track').toString(),
      firstResponseDueAt: json['first_response_due_at']?.toString(),
      resolutionDueAt: json['resolution_due_at']?.toString(),
      firstRespondedAt: json['first_responded_at']?.toString(),
      resolvedAt: json['resolved_at']?.toString(),
      isSpam: json['is_spam'] == true,
      isArchived: json['is_archived'] == true,
      attachmentCount: (json['attachment_count'] as num?)?.toInt() ?? 0,
      internalNotesSummary: json['internal_notes_summary']?.toString(),
      draftReply: json['draft_reply']?.toString(),
      response: json['response']?.toString(),
      reopenedCount: (json['reopened_count'] as num?)?.toInt() ?? 0,
      lastActivityAt: json['last_activity_at']?.toString(),
      createdAt: (json['created_at'] ?? '').toString(),
    );
  }
}

class ContactLookupOption {
  final String code;
  final String name;
  final String? description;

  const ContactLookupOption({
    required this.code,
    required this.name,
    this.description,
  });

  factory ContactLookupOption.fromJson(Map<String, dynamic> json) {
    return ContactLookupOption(
      code: (json['value_code'] ?? json['code'] ?? json['id'] ?? '').toString(),
      name: (json['value_name'] ?? json['name'] ?? json['label'] ?? '').toString(),
      description: json['description']?.toString(),
    );
  }
}

class ContactStaffOption {
  final String id;
  final String fullName;
  final String email;
  final String role;

  const ContactStaffOption({
    required this.id,
    required this.fullName,
    required this.email,
    required this.role,
  });

  factory ContactStaffOption.fromJson(Map<String, dynamic> json) {
    return ContactStaffOption(
      id: (json['id'] ?? '').toString(),
      fullName: (json['full_name'] ?? 'Staff').toString(),
      email: (json['email'] ?? '').toString(),
      role: (json['role'] ?? 'staff').toString(),
    );
  }
}

class ContactCampusOption {
  final String id;
  final String name;
  final String code;
  final String? address;
  final String? city;
  final String? state;
  final String? country;
  final String? postalCode;
  final String status;
  final Map<String, dynamic> metadata;

  const ContactCampusOption({
    required this.id,
    required this.name,
    required this.code,
    this.address,
    this.city,
    this.state,
    this.country,
    this.postalCode,
    this.status = 'ACTIVE',
    this.metadata = const {},
  });

  factory ContactCampusOption.fromJson(Map<String, dynamic> json) {
    return ContactCampusOption(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      code: (json['code'] ?? '').toString(),
      address: json['address']?.toString(),
      city: json['city']?.toString(),
      state: json['state']?.toString(),
      country: json['country']?.toString(),
      postalCode: json['postal_code']?.toString(),
      status: (json['status'] ?? 'ACTIVE').toString(),
      metadata: json['metadata'] is Map ? Map<String, dynamic>.from(json['metadata']) : const {},
    );
  }
}
