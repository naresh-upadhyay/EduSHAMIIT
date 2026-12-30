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
      begin: const Offset(0, -1.3),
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
    return Stack(
      children: [
        widget.child,
        if (_currentIncoming != null)
          Positioned(
            top: 12,
            left: 16,
            right: 16,
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: SlideTransition(
                    position: _slideAnimation,
                    child: _buildBanner(_currentIncoming!),
                  ),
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
      elevation: 20,
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: const LinearGradient(
            colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
          ),
          border: Border.all(
            color: const Color(0xFF10B981).withValues(alpha: 0.7),
            width: 1.5,
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF10B981).withValues(alpha: 0.3),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Row(
          children: [
            AnimatedBuilder(
              animation: _pulseController,
              builder: (_, child) => Container(
                padding: EdgeInsets.all(2 + (_pulseController.value * 2.5)),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFF10B981).withValues(
                      alpha: 0.35 + (0.45 * _pulseController.value),
                    ),
                    width: 2,
                  ),
                ),
                child: child,
              ),
              child: Builder(
                builder: (context) {
                  final resolvedAvatar = AppConfig.resolveUrl(incoming.callerAvatarUrl);
                  return Container(
                    width: 48,
                    height: 48,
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
                                    fontSize: 20,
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
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                  );
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    incoming.callerName,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: isVideo ? Colors.cyanAccent : Colors.greenAccent,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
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
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Semantics(
              label: 'Decline call',
              button: true,
              child: InkWell(
                key: const Key('call_overlay_decline_btn'),
                onTap: _reject,
                borderRadius: BorderRadius.circular(24),
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    color: Color(0xFFEF4444),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.call_end_rounded, color: Colors.white, size: 22),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Semantics(
              label: 'Answer call',
              button: true,
              child: InkWell(
                key: const Key('call_overlay_accept_btn'),
                onTap: _accept,
                borderRadius: BorderRadius.circular(24),
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    color: Color(0xFF10B981),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                    color: Colors.white,
                    size: 22,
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
