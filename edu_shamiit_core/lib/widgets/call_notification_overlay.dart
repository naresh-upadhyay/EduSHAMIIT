import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../config/app_config.dart';
import '../services/call_service.dart';
import '../screens/call/call_screen.dart';

/// App-level incoming call notification banner overlay.
/// Wrap MaterialApp's builder with this widget so incoming calls pop up
/// over any active route across all portals (Master, Partner, Institute, Mobile).
class CallNotificationOverlay extends StatefulWidget {
  final Widget child;
  final GlobalKey<NavigatorState>? navigatorKey;

  static GlobalKey<NavigatorState>? globalNavigatorKey;

  const CallNotificationOverlay({
    super.key,
    required this.child,
    this.navigatorKey,
  });

  @override
  State<CallNotificationOverlay> createState() => _CallNotificationOverlayState();
}

class _CallNotificationOverlayState extends State<CallNotificationOverlay>
    with TickerProviderStateMixin {
  final _callService = CallService.instance;
  IncomingCallInfo? _currentIncoming;

  late AnimationController _slideController;
  late Animation<Offset> _slideAnimation;
  late AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _slideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(1.08, 0),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(parent: _slideController, curve: Curves.easeOutCubic),
    );
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );

    _callService.incomingCall.addListener(_onIncomingCallChanged);
    final pending = _callService.incomingCall.value;
    if (pending != null) {
      _currentIncoming = pending;
      _slideController.value = 1.0;
      _pulseController.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _callService.incomingCall.removeListener(_onIncomingCallChanged);
    _slideController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  void _onIncomingCallChanged() {
    final incoming = _callService.incomingCall.value;
    if (incoming != null) {
      final hadNone = _currentIncoming == null;
      setState(() => _currentIncoming = incoming);
      if (hadNone) {
        _slideController.forward(from: 0);
        _pulseController.repeat(reverse: true);
      }
    } else if (_currentIncoming != null) {
      _pulseController.stop();
      _slideController.reverse().then((_) {
        if (mounted && _callService.incomingCall.value == null) {
          setState(() => _currentIncoming = null);
        }
      });
    }
  }

  void _accept() {
    final incoming = _currentIncoming;
    if (incoming == null) return;

    _pulseController.stop();
    setState(() => _currentIncoming = null);
    _callService.incomingCall.value = null;

    _callService.answerCall(incoming);

    final navState = widget.navigatorKey?.currentState ??
        CallNotificationOverlay.globalNavigatorKey?.currentState;

    if (navState != null) {
      navState.push(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => const CallScreen(),
        ),
      );
    } else {
      try {
        Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => const CallScreen(),
          ),
        );
      } catch (e) {
        debugPrint('[CallNotificationOverlay] Navigation error: $e');
      }
    }
  }

  void _reject() {
    _callService.rejectIncomingCall();
  }

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.of(context).size.width;
    final popupMaxW = math.min(330.0, math.max(240.0, screenW - 32.0));
    final topOffset = MediaQuery.of(context).padding.top + 60.0;

    return Stack(
      children: [
        widget.child,
        if (_currentIncoming != null)
          Positioned(
            top: topOffset,
            right: 16,
            child: SafeArea(
              top: false,
              bottom: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: popupMaxW),
                child: SlideTransition(
                  position: _slideAnimation,
                  child: _buildBanner(_currentIncoming!),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildBanner(IncomingCallInfo incoming) {
    final isVideo = incoming.callType == CallType.video;
    final initials = incoming.callerName.isNotEmpty
        ? incoming.callerName[0].toUpperCase()
        : '?';

    return Material(
      elevation: 16,
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: const LinearGradient(
            colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
          ),
          border: Border.all(
            color: const Color(0xFF10B981).withValues(alpha: 0.7),
            width: 1.25,
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF10B981).withValues(alpha: 0.25),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          children: [
            AnimatedBuilder(
              animation: _pulseController,
              builder: (_, child) => Container(
                padding: EdgeInsets.all(1.5 + (_pulseController.value * 2.0)),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFF10B981).withValues(
                      alpha: 0.35 + (0.45 * _pulseController.value),
                    ),
                    width: 1.5,
                  ),
                ),
                child: child,
              ),
              child: Builder(
                builder: (context) {
                  final resolvedAvatar = AppConfig.resolveUrl(incoming.callerAvatarUrl);
                  return Container(
                    width: 38,
                    height: 38,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [Color(0xFF2563EB), Color(0xFF10B981)],
                      ),
                    ),
                    child: resolvedAvatar.isNotEmpty
                        ? ClipOval(
                            child: Image.network(
                              resolvedAvatar,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Center(
                                child: Text(
                                  initials,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                          )
                        : Center(
                            child: Text(
                              initials,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                  );
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    incoming.callerName,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: isVideo ? Colors.cyanAccent : Colors.greenAccent,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          incoming.isGroup
                              ? 'Group ${isVideo ? "Video" : "Voice"} Call • ${incoming.groupName ?? "Group"}'
                              : (isVideo
                                  ? 'Incoming Video Call...'
                                  : 'Incoming Voice Call...'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.85),
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Semantics(
              label: 'Decline call',
              button: true,
              child: InkWell(
                key: const Key('call_overlay_decline_btn'),
                onTap: _reject,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: const BoxDecoration(
                    color: Color(0xFFEF4444),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.call_end_rounded, color: Colors.white, size: 18),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Semantics(
              label: 'Answer call',
              button: true,
              child: InkWell(
                key: const Key('call_overlay_accept_btn'),
                onTap: _accept,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: const BoxDecoration(
                    color: Color(0xFF10B981),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
