import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/api_service.dart';

class SupportSessionState {
  final bool isActive;
  final String? sessionId;
  final String? sessionCode;
  final String? instituteId;
  final String? instituteName;
  final String? actorName;
  final String? actorEmail;
  final String? reason;
  final DateTime? startedAt;
  final DateTime? expiresAt;
  final List<String> permissions;
  final int remainingSeconds;

  const SupportSessionState({
    this.isActive = false,
    this.sessionId,
    this.sessionCode,
    this.instituteId,
    this.instituteName,
    this.actorName,
    this.actorEmail,
    this.reason,
    this.startedAt,
    this.expiresAt,
    this.permissions = const [],
    this.remainingSeconds = 0,
  });

  SupportSessionState copyWith({
    bool? isActive,
    String? sessionId,
    String? sessionCode,
    String? instituteId,
    String? instituteName,
    String? actorName,
    String? actorEmail,
    String? reason,
    DateTime? startedAt,
    DateTime? expiresAt,
    List<String>? permissions,
    int? remainingSeconds,
  }) {
    return SupportSessionState(
      isActive: isActive ?? this.isActive,
      sessionId: sessionId ?? this.sessionId,
      sessionCode: sessionCode ?? this.sessionCode,
      instituteId: instituteId ?? this.instituteId,
      instituteName: instituteName ?? this.instituteName,
      actorName: actorName ?? this.actorName,
      actorEmail: actorEmail ?? this.actorEmail,
      reason: reason ?? this.reason,
      startedAt: startedAt ?? this.startedAt,
      expiresAt: expiresAt ?? this.expiresAt,
      permissions: permissions ?? this.permissions,
      remainingSeconds: remainingSeconds ?? this.remainingSeconds,
    );
  }
}

class SupportSessionNotifier extends StateNotifier<SupportSessionState> {
  Timer? _countdownTimer;

  SupportSessionNotifier() : super(const SupportSessionState()) {
    restoreFromStorage();
  }

  Future<void> restoreFromStorage() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('active_support_session_json');
    if (raw == null || raw.isEmpty) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      await activateSession(map, persist: false);
    } catch (_) {
      await clearSession();
    }
  }

  Future<void> activateSession(Map<String, dynamic> data, {bool persist = true}) async {
    final sessionId = (data['id'] ?? data['session_id'] ?? '').toString();
    final instituteId = (data['institute_id'] ?? '').toString();
    if (sessionId.isEmpty || instituteId.isEmpty) return;

    final startedAt = DateTime.tryParse((data['started_at'] ?? '').toString());
    final expiresAt = DateTime.tryParse((data['expires_at'] ?? '').toString());
    final perms = (data['permissions'] as List<dynamic>? ??
            data['support_permissions'] as List<dynamic>? ??
            [])
        .map((e) => e.toString())
        .toList();

    final now = DateTime.now().toUtc();
    final rem = expiresAt != null ? expiresAt.toUtc().difference(now).inSeconds : 1800;
    if (rem <= 0) {
      await clearSession();
      return;
    }

    if (persist) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('active_support_session_id', sessionId);
      await prefs.setString('selected_institute_id', instituteId);
      await prefs.setString('active_support_session_json', jsonEncode(data));
      ApiService().clearCache();
    }

    state = SupportSessionState(
      isActive: true,
      sessionId: sessionId,
      sessionCode: data['session_code']?.toString(),
      instituteId: instituteId,
      instituteName: data['institute_name']?.toString(),
      actorName: data['actor_name']?.toString(),
      actorEmail: data['actor_email']?.toString(),
      reason: data['reason']?.toString(),
      startedAt: startedAt,
      expiresAt: expiresAt,
      permissions: perms,
      remainingSeconds: rem,
    );
    _startTicker();
  }

  void _startTicker() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!state.isActive || state.expiresAt == null) return;
      final rem = state.expiresAt!.toUtc().difference(DateTime.now().toUtc()).inSeconds;
      if (rem <= 0) {
        await clearSession();
      } else {
        state = state.copyWith(remainingSeconds: rem);
      }
    });
  }

  Future<void> endSessionRemote({String? reason}) async {
    final sid = state.sessionId;
    if (sid != null && sid.isNotEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final pToken = prefs.getString('platform_auth_token');
        if (pToken != null && pToken.isNotEmpty) {
          await ApiService().post(
            '/platform/support-sessions/$sid/end',
            {'reason': reason ?? 'Ended from ERP Support Banner'},
          );
        }
      } catch (_) {}
    }
    await clearSession();
  }

  Future<void> clearSession() async {
    _countdownTimer?.cancel();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('active_support_session_id');
    await prefs.remove('active_support_session_json');
    await prefs.remove('selected_institute_id');
    ApiService().clearCache();
    state = const SupportSessionState();
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }
}

final supportSessionProvider =
    StateNotifierProvider<SupportSessionNotifier, SupportSessionState>((ref) {
  return SupportSessionNotifier();
});
