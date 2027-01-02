import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../services/live_chat_ring_service.dart';

/// Global incoming call-style overlay shown across all Admin ERP screens whenever
/// a public visitor requests a real human agent and selected responders are ringing.
class LiveChatRingOverlay extends StatefulWidget {
  final Widget child;
  final void Function(String conversationId)? onOpenConversation;
  final Future<void> Function(String conversationId)? onAcceptOverride;
  final ValueListenable<List<LiveChatRingAlert>>? alertsListenable;

  const LiveChatRingOverlay({
    super.key,
    required this.child,
    this.onOpenConversation,
    this.onAcceptOverride,
    this.alertsListenable,
  });

  @override
  State<LiveChatRingOverlay> createState() => _LiveChatRingOverlayState();
}

class _LiveChatRingOverlayState extends State<LiveChatRingOverlay> with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  final Set<String> _acceptingIds = <String>{};
  ValueListenable<List<LiveChatRingAlert>>? _boundListenable;

  ValueListenable<List<LiveChatRingAlert>> get _effectiveListenable =>
      widget.alertsListenable ?? LiveChatRingService.instance.activeRings;

  void _syncPulseAnimation() {
    final hasAlerts = (_boundListenable?.value.isNotEmpty ?? false);
    if (hasAlerts) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat(reverse: true);
      }
    } else if (_pulseController.isAnimating || _pulseController.value != 0.0) {
      _pulseController.stop();
      _pulseController.value = 0.0;
    }
  }

  void _bindListenable() {
    final next = _effectiveListenable;
    if (_boundListenable == next) return;
    _boundListenable?.removeListener(_syncPulseAnimation);
    _boundListenable = next;
    _boundListenable!.addListener(_syncPulseAnimation);
    _syncPulseAnimation();
  }

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _bindListenable();
  }

  @override
  void didUpdateWidget(covariant LiveChatRingOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bindListenable();
  }

  @override
  void dispose() {
    _boundListenable?.removeListener(_syncPulseAnimation);
    _pulseController.dispose();
    super.dispose();
  }

  String _formatCountdown(int sec) {
    final m = (sec ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _handleAccept(LiveChatRingAlert alert) async {
    if (_acceptingIds.contains(alert.conversationId)) return;
    setState(() => _acceptingIds.add(alert.conversationId));
    try {
      if (widget.onAcceptOverride != null) {
        await widget.onAcceptOverride!(alert.conversationId);
      } else {
        await LiveChatRingService.instance.acceptAndStopRing(alert.conversationId);
      }
      widget.onOpenConversation?.call(alert.conversationId);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not accept chat: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _acceptingIds.remove(alert.conversationId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = LiveChatRingService.instance;
    final listenable = widget.alertsListenable ?? service.activeRings;

    return Stack(
      children: [
        widget.child,
        ValueListenableBuilder<List<LiveChatRingAlert>>(
          valueListenable: listenable,
          builder: (context, alerts, _) {
            if (alerts.isEmpty) return const SizedBox.shrink();
            final top = alerts.first;
            final isAccepting = _acceptingIds.contains(top.conversationId);

            return Positioned(
              top: 14,
              right: 16,
              left: 16,
              child: SafeArea(
                bottom: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 580),
                    child: Material(
                      elevation: 16,
                      borderRadius: BorderRadius.circular(18),
                      color: const Color(0xFF0F172A),
                      shadowColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.45),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: Theme.of(context).colorScheme.primary, width: 1.5),
                          gradient: const LinearGradient(
                            colors: [Color(0xFF0F172A), Color(0xFF1E1B4B)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                AnimatedBuilder(
                                  animation: _pulseController,
                                  builder: (_, __) {
                                    final scale = 0.92 + (_pulseController.value * 0.16);
                                    return Transform.scale(
                                      scale: scale,
                                      child: Container(
                                        padding: const EdgeInsets.all(9),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF10B981).withValues(alpha: 0.2),
                                          shape: BoxShape.circle,
                                          border: Border.all(color: const Color(0xFF10B981)),
                                        ),
                                        child: const Icon(
                                          Icons.notifications_active_rounded,
                                          color: Color(0xFF34D399),
                                          size: 20,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          const Flexible(
                                            child: Text(
                                              'Incoming Public Live Chat Ring',
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.w700,
                                                fontSize: 13.5,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (alerts.length > 1) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFF59E0B),
                                                borderRadius: BorderRadius.circular(10),
                                              ),
                                              child: Text(
                                                '+${alerts.length - 1} waiting',
                                                style: const TextStyle(color: Colors.black, fontSize: 10, fontWeight: FontWeight.w800),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'EduAI is engaging ${top.visitorName} while waiting (${top.referenceNumber})',
                                        style: const TextStyle(color: Color(0xFFC7D2FE), fontSize: 11.5),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                ValueListenableBuilder<int>(
                                  valueListenable: service.tickVersion,
                                  builder: (_, __, ___) => Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF312E81),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: const Color(0xFF818CF8)),
                                    ),
                                    child: Text(
                                      _formatCountdown(top.remainingSeconds),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                ValueListenableBuilder<bool>(
                                  valueListenable: service.isMuted,
                                  builder: (_, muted, __) => Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(20),
                                      onTap: service.toggleMute,
                                      child: Padding(
                                        padding: const EdgeInsets.all(8),
                                        child: Icon(
                                          muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                                          color: muted ? Colors.orangeAccent : Colors.white70,
                                          size: 20,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (top.visitorContact.isNotEmpty || top.summaryPreview.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  [
                                    if (top.visitorContact.isNotEmpty) 'Contact: ${top.visitorContact}',
                                    if (top.summaryPreview.isNotEmpty) top.summaryPreview,
                                  ].join('  •  '),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 11.5),
                                ),
                              ),
                            ],
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                TextButton(
                                  onPressed: () => service.silenceLocally(top.conversationId),
                                  style: TextButton.styleFrom(foregroundColor: const Color(0xFFCBD5E1)),
                                  child: const Text('Silence Here'),
                                ),
                                const SizedBox(width: 8),
                                ElevatedButton.icon(
                                  onPressed: isAccepting ? null : () => _handleAccept(top),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF10B981),
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                  icon: isAccepting
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                        )
                                      : const Icon(Icons.support_agent_rounded, size: 17),
                                  label: Text(isAccepting ? 'Joining...' : 'Accept & Join Chat'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
