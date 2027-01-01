class BroadcastLiveSessionItem {
  final String id;
  final String title;
  final String subject;
  final String className;
  final String status;
  final String roomCode;
  final String hostName;
  final int viewersCount;

  const BroadcastLiveSessionItem({
    required this.id,
    required this.title,
    required this.subject,
    required this.className,
    required this.status,
    required this.roomCode,
    required this.hostName,
    required this.viewersCount,
  });

  factory BroadcastLiveSessionItem.fromJson(Map<String, dynamic> json) {
    return BroadcastLiveSessionItem(
      id: (json['id'] ?? '').toString(),
      title: json['title'] as String? ?? 'Live Class Session',
      subject: json['subject'] as String? ?? '',
      className: json['className'] as String? ?? '',
      status: (json['status'] as String? ?? 'live').toLowerCase(),
      roomCode: json['roomCode'] as String? ?? '',
      hostName: json['hostName'] as String? ?? 'Class Host',
      viewersCount: (json['viewersCount'] as num?)?.toInt() ?? 0,
    );
  }

  String get displayLabel {
    final parts = <String>[];
    if (className.isNotEmpty) parts.add(className);
    if (subject.isNotEmpty) parts.add(subject);
    final prefix = parts.isNotEmpty ? '${parts.join(' · ')} — ' : '';
    return '$prefix$title (${status.toUpperCase()})';
  }
}

class LiveBroadcastItem {
  final int id;
  final String broadcastCode;
  final String title;
  final String description;
  final String category;
  final String privacy;
  final String streamQuality;
  final String bitrateMode;
  final String status;
  final int uptimeSeconds;
  final int currentViewers;
  final int totalViews;
  final int likesCount;
  final String streamHealth;
  final String resolution;
  final int actualBitrateKbps;
  final int actualFps;
  final String? recordingUrl;
  final String? sessionId;
  final String? classSubject;
  final String? hostName;
  final String meetingMode;
  final String sourceMode;
  final String? livekitRoomName;
  final bool isMicActive;
  final bool isCamActive;
  final bool isScreenActive;
  final bool isWhiteboardActive;
  final String egressStatus;
  final String? rtmpEgressId;

  const LiveBroadcastItem({
    required this.id,
    required this.broadcastCode,
    required this.title,
    required this.description,
    required this.category,
    required this.privacy,
    required this.streamQuality,
    required this.bitrateMode,
    required this.status,
    required this.uptimeSeconds,
    required this.currentViewers,
    required this.totalViews,
    required this.likesCount,
    required this.streamHealth,
    required this.resolution,
    required this.actualBitrateKbps,
    required this.actualFps,
    this.recordingUrl,
    this.sessionId,
    this.classSubject,
    this.hostName,
    this.meetingMode = 'online',
    this.sourceMode = 'camera',
    this.livekitRoomName,
    this.isMicActive = false,
    this.isCamActive = false,
    this.isScreenActive = false,
    this.isWhiteboardActive = false,
    this.egressStatus = 'idle',
    this.rtmpEgressId,
  });

  bool get isLive => status.toLowerCase() == 'live';
  bool get isPaused => status.toLowerCase() == 'paused';
  bool get isEnded => status.toLowerCase() == 'ended';
  bool get isActiveOrPaused => isLive || isPaused;

  factory LiveBroadcastItem.fromJson(Map<String, dynamic> json) {
    final sess = json['sessionId']?.toString();
    return LiveBroadcastItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      broadcastCode: json['broadcastCode'] as String? ?? 'BC-DRAFT',
      title: json['title'] as String? ?? 'Untitled Broadcast',
      description: json['description'] as String? ?? '',
      category: json['category'] as String? ?? 'Education',
      privacy: json['privacy'] as String? ?? 'Public',
      streamQuality: json['streamQuality'] as String? ?? '1080p (Full HD)',
      bitrateMode: json['bitrateMode'] as String? ?? 'Auto (Recommended)',
      status: (json['status'] as String? ?? 'idle').toLowerCase(),
      uptimeSeconds: (json['uptimeSeconds'] as num?)?.toInt() ?? 0,
      currentViewers: (json['currentViewers'] as num?)?.toInt() ?? 0,
      totalViews: (json['totalViews'] as num?)?.toInt() ?? 0,
      likesCount: (json['likesCount'] as num?)?.toInt() ?? 0,
      streamHealth: json['streamHealth'] as String? ?? 'Standby',
      resolution: json['resolution'] as String? ?? '1080p',
      actualBitrateKbps: (json['actualBitrateKbps'] as num?)?.toInt() ?? 0,
      actualFps: (json['actualFps'] as num?)?.toInt() ?? 30,
      recordingUrl: json['recordingUrl'] as String?,
      sessionId: sess,
      classSubject: json['classSubject'] as String?,
      hostName: json['hostName'] as String?,
      meetingMode: (json['meetingMode'] as String?)?.isNotEmpty == true
          ? json['meetingMode'] as String
          : ((sess != null && sess.isNotEmpty) ? 'online' : 'offline'),
      sourceMode: json['sourceMode'] as String? ?? 'camera',
      livekitRoomName: json['livekitRoomName'] as String?,
      isMicActive: json['isMicActive'] as bool? ?? false,
      isCamActive: json['isCamActive'] as bool? ?? false,
      isScreenActive: json['isScreenActive'] as bool? ?? false,
      isWhiteboardActive: json['isWhiteboardActive'] as bool? ?? false,
      egressStatus: json['egressStatus'] as String? ?? 'idle',
      rtmpEgressId: json['rtmpEgressId'] as String?,
    );
  }

  LiveBroadcastItem copyWith({
    String? title,
    String? description,
    String? category,
    String? privacy,
    String? streamQuality,
    String? bitrateMode,
    String? status,
    int? uptimeSeconds,
    int? currentViewers,
    int? totalViews,
    int? likesCount,
    String? streamHealth,
    String? resolution,
    int? actualBitrateKbps,
    int? actualFps,
    String? recordingUrl,
    String? sessionId,
    String? classSubject,
    String? hostName,
    String? meetingMode,
    String? sourceMode,
    String? livekitRoomName,
    bool? isMicActive,
    bool? isCamActive,
    bool? isScreenActive,
    bool? isWhiteboardActive,
    String? egressStatus,
    String? rtmpEgressId,
  }) {
    return LiveBroadcastItem(
      id: id,
      broadcastCode: broadcastCode,
      title: title ?? this.title,
      description: description ?? this.description,
      category: category ?? this.category,
      privacy: privacy ?? this.privacy,
      streamQuality: streamQuality ?? this.streamQuality,
      bitrateMode: bitrateMode ?? this.bitrateMode,
      status: status ?? this.status,
      uptimeSeconds: uptimeSeconds ?? this.uptimeSeconds,
      currentViewers: currentViewers ?? this.currentViewers,
      totalViews: totalViews ?? this.totalViews,
      likesCount: likesCount ?? this.likesCount,
      streamHealth: streamHealth ?? this.streamHealth,
      resolution: resolution ?? this.resolution,
      actualBitrateKbps: actualBitrateKbps ?? this.actualBitrateKbps,
      actualFps: actualFps ?? this.actualFps,
      recordingUrl: recordingUrl ?? this.recordingUrl,
      sessionId: sessionId ?? this.sessionId,
      classSubject: classSubject ?? this.classSubject,
      hostName: hostName ?? this.hostName,
      meetingMode: meetingMode ?? this.meetingMode,
      sourceMode: sourceMode ?? this.sourceMode,
      livekitRoomName: livekitRoomName ?? this.livekitRoomName,
      isMicActive: isMicActive ?? this.isMicActive,
      isCamActive: isCamActive ?? this.isCamActive,
      isScreenActive: isScreenActive ?? this.isScreenActive,
      isWhiteboardActive: isWhiteboardActive ?? this.isWhiteboardActive,
      egressStatus: egressStatus ?? this.egressStatus,
      rtmpEgressId: rtmpEgressId ?? this.rtmpEgressId,
    );
  }

  String get formattedUptime {
    final h = (uptimeSeconds ~/ 3600).toString().padLeft(2, '0');
    final m = ((uptimeSeconds % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (uptimeSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }
}

class StudioWhiteboardPoint {
  final double x;
  final double y;

  const StudioWhiteboardPoint(this.x, this.y);

  Map<String, dynamic> toJson() => {'x': x, 'y': y};

  factory StudioWhiteboardPoint.fromJson(Map<String, dynamic> j) =>
      StudioWhiteboardPoint(
        (j['x'] as num?)?.toDouble() ?? 0.0,
        (j['y'] as num?)?.toDouble() ?? 0.0,
      );
}

class StudioWhiteboardStroke {
  final String id;
  final String tool; // 'pen', 'highlighter', 'line', 'rect', 'eraser'
  final int colorValue;
  final double strokeWidth;
  final List<StudioWhiteboardPoint> points;

  const StudioWhiteboardStroke({
    required this.id,
    required this.tool,
    required this.colorValue,
    required this.strokeWidth,
    required this.points,
  });

  StudioWhiteboardStroke copyWith({List<StudioWhiteboardPoint>? points}) {
    return StudioWhiteboardStroke(
      id: id,
      tool: tool,
      colorValue: colorValue,
      strokeWidth: strokeWidth,
      points: points ?? this.points,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'tool': tool,
        'colorValue': colorValue,
        'strokeWidth': strokeWidth,
        'points': points.map((p) => p.toJson()).toList(),
      };

  factory StudioWhiteboardStroke.fromJson(Map<String, dynamic> j) {
    final rawPts = (j['points'] as List<dynamic>?) ?? const [];
    return StudioWhiteboardStroke(
      id: j['id']?.toString() ?? '',
      tool: j['tool']?.toString() ?? 'pen',
      colorValue: (j['colorValue'] as num?)?.toInt() ?? 0xFFFFFFFF,
      strokeWidth: (j['strokeWidth'] as num?)?.toDouble() ?? 3.0,
      points: rawPts
          .whereType<Map>()
          .map((e) => StudioWhiteboardPoint.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

class BroadcastDestinationItem {
  final int id;
  final String platformKey;
  final String destinationName;
  final String rtmpUrl;
  final String streamKey;
  final bool isActive;
  final bool isConnected;
  final String syncStatus;
  final int viewers;
  final int liveLikes;
  final int? accountId;
  final String? externalBroadcastId;
  final String? externalStreamId;
  final String? watchUrl;
  final String externalLifecycleStatus;
  final String? errorMessage;

  const BroadcastDestinationItem({
    required this.id,
    required this.platformKey,
    required this.destinationName,
    required this.rtmpUrl,
    required this.streamKey,
    required this.isActive,
    required this.isConnected,
    required this.syncStatus,
    required this.viewers,
    this.liveLikes = 0,
    this.accountId,
    this.externalBroadcastId,
    this.externalStreamId,
    this.watchUrl,
    this.externalLifecycleStatus = 'ready',
    this.errorMessage,
  });

  factory BroadcastDestinationItem.fromJson(Map<String, dynamic> json) {
    return BroadcastDestinationItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      platformKey: json['platformKey'] as String? ?? 'custom_rtmp',
      destinationName: json['destinationName'] as String? ?? 'Custom Platform',
      rtmpUrl: json['rtmpUrl'] as String? ?? '',
      streamKey: json['streamKey'] as String? ?? '',
      isActive: json['isActive'] as bool? ?? false,
      isConnected: json['isConnected'] as bool? ?? false,
      syncStatus: json['syncStatus'] as String? ?? 'ready',
      viewers: (json['viewers'] as num?)?.toInt() ?? 0,
      liveLikes: (json['liveLikes'] as num?)?.toInt() ?? 0,
      accountId: (json['accountId'] as num?)?.toInt(),
      externalBroadcastId: json['externalBroadcastId'] as String?,
      externalStreamId: json['externalStreamId'] as String?,
      watchUrl: json['watchUrl'] as String?,
      externalLifecycleStatus:
          json['externalLifecycleStatus'] as String? ?? 'ready',
      errorMessage: json['errorMessage'] as String?,
    );
  }

  BroadcastDestinationItem copyWith({
    String? destinationName,
    String? rtmpUrl,
    String? streamKey,
    bool? isActive,
    bool? isConnected,
    String? syncStatus,
    int? viewers,
    int? liveLikes,
    String? watchUrl,
    String? externalLifecycleStatus,
    String? errorMessage,
  }) {
    return BroadcastDestinationItem(
      id: id,
      platformKey: platformKey,
      destinationName: destinationName ?? this.destinationName,
      rtmpUrl: rtmpUrl ?? this.rtmpUrl,
      streamKey: streamKey ?? this.streamKey,
      isActive: isActive ?? this.isActive,
      isConnected: isConnected ?? this.isConnected,
      syncStatus: syncStatus ?? this.syncStatus,
      viewers: viewers ?? this.viewers,
      liveLikes: liveLikes ?? this.liveLikes,
      accountId: accountId,
      externalBroadcastId: externalBroadcastId,
      externalStreamId: externalStreamId,
      watchUrl: watchUrl ?? this.watchUrl,
      externalLifecycleStatus:
          externalLifecycleStatus ?? this.externalLifecycleStatus,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

class ConnectedStreamingAccountItem {
  final int id;
  final String platformKey;
  final String platformName;
  final String accountEmail;
  final String channelName;
  final String channelUrl;
  final String avatarUrl;
  final String externalAccountId;
  final String serverUrl;
  final bool hasStreamKey;
  final bool isConnected;
  final bool isEnabled;
  final bool hasOAuthToken;
  final String? statusMessage;

  const ConnectedStreamingAccountItem({
    required this.id,
    required this.platformKey,
    required this.platformName,
    required this.accountEmail,
    required this.channelName,
    required this.channelUrl,
    required this.avatarUrl,
    required this.externalAccountId,
    required this.serverUrl,
    required this.hasStreamKey,
    required this.isConnected,
    required this.isEnabled,
    required this.hasOAuthToken,
    this.statusMessage,
  });

  factory ConnectedStreamingAccountItem.fromJson(Map<String, dynamic> json) {
    return ConnectedStreamingAccountItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      platformKey: json['platformKey'] as String? ?? 'custom_rtmp',
      platformName: json['platformName'] as String? ?? 'Platform',
      accountEmail: json['accountEmail'] as String? ?? '',
      channelName: json['channelName'] as String? ?? 'Connected Channel',
      channelUrl: json['channelUrl'] as String? ?? '',
      avatarUrl: json['avatarUrl'] as String? ?? '',
      externalAccountId: json['externalAccountId'] as String? ?? '',
      serverUrl: json['serverUrl'] as String? ?? '',
      hasStreamKey: json['hasStreamKey'] as bool? ?? false,
      isConnected: json['isConnected'] as bool? ?? false,
      isEnabled: json['isEnabled'] as bool? ?? true,
      hasOAuthToken: json['hasOAuthToken'] as bool? ?? false,
      statusMessage: json['statusMessage'] as String?,
    );
  }
}

class AnalyticsPoint {
  final String minuteMark;
  final int viewerCount;

  const AnalyticsPoint({
    required this.minuteMark,
    required this.viewerCount,
  });

  factory AnalyticsPoint.fromJson(Map<String, dynamic> json) {
    return AnalyticsPoint(
      minuteMark: json['minuteMark'] as String? ?? '00:00',
      viewerCount: (json['viewerCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class ScheduledBroadcastItem {
  final int id;
  final String broadcastCode;
  final String title;
  final String? description;
  final String classSubject;
  final String scheduledDate;
  final String scheduledTime;
  final String? scheduledIso;
  final String platform;
  final String? privacy;
  final String? quality;
  final String status;
  final String? sessionId;

  const ScheduledBroadcastItem({
    required this.id,
    required this.broadcastCode,
    required this.title,
    this.description,
    required this.classSubject,
    required this.scheduledDate,
    required this.scheduledTime,
    this.scheduledIso,
    required this.platform,
    this.privacy,
    this.quality,
    required this.status,
    this.sessionId,
  });

  factory ScheduledBroadcastItem.fromJson(Map<String, dynamic> json) {
    return ScheduledBroadcastItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      broadcastCode: json['broadcastCode'] as String? ?? '',
      title: json['title'] as String? ?? '',
      description: json['description'] as String?,
      classSubject: json['classSubject'] as String? ?? '',
      scheduledDate: json['scheduledDate'] as String? ?? '',
      scheduledTime: json['scheduledTime'] as String? ?? '',
      scheduledIso: json['scheduledIso'] as String?,
      platform: json['platform'] as String? ?? 'youtube',
      privacy: json['privacy'] as String?,
      quality: json['quality'] as String?,
      status: json['status'] as String? ?? 'scheduled',
      sessionId: json['sessionId']?.toString(),
    );
  }
}

class PastStreamItem {
  final int id;
  final String broadcastCode;
  final String title;
  final String classSubject;
  final String streamedOn;
  final double durationMinutes;
  final int durationSeconds;
  final int totalViews;
  final int peakViewers;
  final int likes;
  final String? recordingUrl;
  final String status;

  const PastStreamItem({
    required this.id,
    required this.broadcastCode,
    required this.title,
    required this.classSubject,
    required this.streamedOn,
    required this.durationMinutes,
    required this.durationSeconds,
    required this.totalViews,
    required this.peakViewers,
    required this.likes,
    this.recordingUrl,
    required this.status,
  });

  factory PastStreamItem.fromJson(Map<String, dynamic> json) {
    return PastStreamItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      broadcastCode: json['broadcastCode'] as String? ?? '',
      title: json['title'] as String? ?? '',
      classSubject: json['classSubject'] as String? ?? '',
      streamedOn: json['streamedOn'] as String? ?? '',
      durationMinutes: (json['durationMinutes'] as num?)?.toDouble() ?? 0.0,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      totalViews: (json['totalViews'] as num?)?.toInt() ?? 0,
      peakViewers: (json['peakViewers'] as num?)?.toInt() ?? 0,
      likes: (json['likes'] as num?)?.toInt() ?? 0,
      recordingUrl: json['recordingUrl'] as String?,
      status: json['status'] as String? ?? 'ended',
    );
  }

  String get formattedDuration {
    if (durationSeconds > 0 && durationSeconds < 60) {
      return '${durationSeconds}s';
    }
    return '${durationMinutes.toStringAsFixed(0)} mins';
  }
}

class StreamAnalyticsData {
  final int totalBroadcasts;
  final double totalWatchHours;
  final int totalViews;
  final int totalLikes;
  final double avgEngagementPct;
  final List<Map<String, dynamic>> platformBreakdown;
  final List<Map<String, dynamic>> recentStreams;

  const StreamAnalyticsData({
    required this.totalBroadcasts,
    required this.totalWatchHours,
    required this.totalViews,
    required this.totalLikes,
    required this.avgEngagementPct,
    required this.platformBreakdown,
    required this.recentStreams,
  });

  factory StreamAnalyticsData.fromJson(Map<String, dynamic> json) {
    return StreamAnalyticsData(
      totalBroadcasts: (json['totalBroadcasts'] as num?)?.toInt() ?? 0,
      totalWatchHours: (json['totalWatchHours'] as num?)?.toDouble() ?? 0.0,
      totalViews: (json['totalViews'] as num?)?.toInt() ?? 0,
      totalLikes: (json['totalLikes'] as num?)?.toInt() ?? 0,
      avgEngagementPct: (json['avgEngagementPct'] as num?)?.toDouble() ?? 0.0,
      platformBreakdown: (json['platformBreakdown'] as List<dynamic>?)
              ?.map((e) => Map<String, dynamic>.from(e as Map))
              .toList() ??
          [],
      recentStreams: (json['recentStreams'] as List<dynamic>?)
              ?.map((e) => Map<String, dynamic>.from(e as Map))
              .toList() ??
          [],
    );
  }
}

class BroadcastSettingsData {
  final int id;
  final String defaultQuality;
  final String defaultBitrateMode;
  final String defaultPrivacy;
  final String defaultCategory;
  final bool autoRecordBroadcasts;
  final bool lowLatencyMode;
  final bool dvrEnabled;
  final bool enableChatRelay;
  final String customRtmpUrl;
  final String customStreamKey;

  const BroadcastSettingsData({
    required this.id,
    required this.defaultQuality,
    required this.defaultBitrateMode,
    required this.defaultPrivacy,
    required this.defaultCategory,
    required this.autoRecordBroadcasts,
    required this.lowLatencyMode,
    required this.dvrEnabled,
    required this.enableChatRelay,
    required this.customRtmpUrl,
    required this.customStreamKey,
  });

  factory BroadcastSettingsData.fromJson(Map<String, dynamic> json) {
    return BroadcastSettingsData(
      id: (json['id'] as num?)?.toInt() ?? 0,
      defaultQuality: json['defaultQuality'] as String? ?? '1080p (Full HD)',
      defaultBitrateMode:
          json['defaultBitrateMode'] as String? ?? 'Auto (Recommended)',
      defaultPrivacy: json['defaultPrivacy'] as String? ?? 'Public',
      defaultCategory: json['defaultCategory'] as String? ?? 'Education',
      autoRecordBroadcasts: json['autoRecordBroadcasts'] as bool? ?? true,
      lowLatencyMode: json['lowLatencyMode'] as bool? ?? true,
      dvrEnabled: json['dvrEnabled'] as bool? ?? true,
      enableChatRelay: json['enableChatRelay'] as bool? ?? true,
      customRtmpUrl: json['customRtmpUrl'] as String? ??
          'rtmp://live.edushamiit.internal/stream',
      customStreamKey: json['customStreamKey'] as String? ?? '',
    );
  }
}

class BroadcastOverviewData {
  final LiveBroadcastItem? activeBroadcast;
  final List<BroadcastDestinationItem> destinations;
  final List<ConnectedStreamingAccountItem> connectedAccounts;
  final List<AnalyticsPoint> analyticsPoints;
  final List<ScheduledBroadcastItem> scheduledBroadcasts;
  final List<BroadcastLiveSessionItem> liveSessions;

  const BroadcastOverviewData({
    this.activeBroadcast,
    required this.destinations,
    this.connectedAccounts = const [],
    required this.analyticsPoints,
    required this.scheduledBroadcasts,
    required this.liveSessions,
  });

  factory BroadcastOverviewData.fromJson(Map<String, dynamic> json) {
    return BroadcastOverviewData(
      activeBroadcast: json['activeBroadcast'] != null
          ? LiveBroadcastItem.fromJson(
              json['activeBroadcast'] as Map<String, dynamic>)
          : null,
      destinations: (json['destinations'] as List<dynamic>?)
              ?.map((e) =>
                  BroadcastDestinationItem.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      connectedAccounts: (json['connectedAccounts'] as List<dynamic>?)
              ?.map((e) => ConnectedStreamingAccountItem.fromJson(
                  e as Map<String, dynamic>))
              .toList() ??
          [],
      analyticsPoints: (json['analyticsPoints'] as List<dynamic>?)
              ?.map((e) => AnalyticsPoint.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      scheduledBroadcasts: (json['scheduledBroadcasts'] as List<dynamic>?)
              ?.map((e) =>
                  ScheduledBroadcastItem.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      liveSessions: (json['liveSessions'] as List<dynamic>?)
              ?.map((e) =>
                  BroadcastLiveSessionItem.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }
}
