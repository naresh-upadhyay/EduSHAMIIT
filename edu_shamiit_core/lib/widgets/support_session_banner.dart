import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../providers/support_session_provider.dart';

/// Persistent, non-dismissible warning banner shown across the entire School ERP
/// whenever a Platform Support / Platform Owner session is active.
class SupportSessionBanner extends ConsumerWidget {
  final VoidCallback? onEnded;
  const SupportSessionBanner({super.key, this.onEnded});

  String _formatCountdown(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sess = ref.watch(supportSessionProvider);
    if (!sess.isActive) return const SizedBox.shrink();

    final startStr = sess.startedAt != null
        ? DateFormat('HH:mm').format(sess.startedAt!.toLocal())
        : '--';
    final expStr = sess.expiresAt != null
        ? DateFormat('HH:mm').format(sess.expiresAt!.toLocal())
        : '--';

    return Material(
      color: const Color(0xFFB45309),
      elevation: 4,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFFB45309), Color(0xFFDC2626)],
          ),
        ),
        child: Wrap(
          spacing: 16,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.security_rounded, color: Colors.white, size: 20),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'AUDITED SUPPORT SESSION ACTIVE • ${sess.schoolName ?? "School"} (${sess.sessionCode ?? ""})',
                        style: GoogleFonts.outfit(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Actor: ${sess.actorName ?? sess.actorEmail ?? "Platform Staff"} • Reason: ${sess.reason ?? "-"} • Started: $startStr • Expires: $expStr (${_formatCountdown(sess.remainingSeconds)} left)',
                        style: GoogleFonts.dmSans(
                          color: Colors.white.withValues(alpha: 0.92),
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (sess.permissions.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'Scopes: ${sess.permissions.take(3).join(", ")}${sess.permissions.length > 3 ? " +${sess.permissions.length - 3}" : ""}',
                      style: GoogleFonts.dmSans(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ElevatedButton.icon(
                  onPressed: () async {
                    await ref.read(supportSessionProvider.notifier).endSessionRemote();
                    onEnded?.call();
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFFB91C1C),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    minimumSize: const Size(0, 32),
                    textStyle: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 12),
                  ),
                  icon: const Icon(Icons.stop_circle_outlined, size: 16),
                  label: const Text('End Support Session'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
