import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/broadcast_models.dart';
import '../providers/broadcast_provider.dart';

class PastStreamsTabView extends StatefulWidget {
  final BroadcastProvider provider;

  const PastStreamsTabView({super.key, required this.provider});

  @override
  State<PastStreamsTabView> createState() => _PastStreamsTabViewState();
}

class _PastStreamsTabViewState extends State<PastStreamsTabView> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openPlaybackModal(
      BuildContext context, PastStreamItem item) async {
    final cs = Theme.of(context).colorScheme;
    final hasUrl =
        item.recordingUrl != null && item.recordingUrl!.trim().isNotEmpty;

    await showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.play_circle_filled, color: cs.primary, size: 24),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.bold),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${item.classSubject} · Streamed ${item.streamedOn}',
                            style: TextStyle(
                                fontSize: 12, color: cs.onSurfaceVariant),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  height: 240,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        hasUrl ? Icons.ondemand_video : Icons.video_library,
                        color: hasUrl
                            ? const Color(0xFF4ADE80)
                            : const Color(0xFF94A3B8),
                        size: 52,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        hasUrl
                            ? 'Archive Ready for Playback'
                            : 'Broadcast Archive Summary',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        hasUrl
                            ? item.recordingUrl!
                            : 'Recording URL not yet attached (Egress processing or RTMP only)',
                        style: const TextStyle(
                            color: Color(0xFFCBD5E1), fontSize: 12),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 10,
                        children: [
                          _statPill('Duration', item.formattedDuration),
                          _statPill('Total Views', '${item.totalViews}'),
                          _statPill('Peak', '${item.peakViewers}'),
                          _statPill('Likes', '${item.likes}'),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (hasUrl) ...[
                      TextButton.icon(
                        onPressed: () {
                          Clipboard.setData(
                              ClipboardData(text: item.recordingUrl!));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text('Recording URL copied!')),
                          );
                        },
                        icon: const Icon(Icons.copy, size: 16),
                        label: const Text('Copy URL'),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        onPressed: () async {
                          final uri = Uri.tryParse(item.recordingUrl!);
                          if (uri != null) {
                            await launchUrl(uri,
                                mode: LaunchMode.externalApplication);
                          }
                        },
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: const Text('Open Video Stream'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: cs.primary,
                          foregroundColor: cs.onPrimary,
                        ),
                      ),
                    ] else
                      ElevatedButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Close'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _statPill(String label, String val) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '$label: $val',
        style: const TextStyle(color: Colors.white, fontSize: 11.5),
      ),
    );
  }

  Future<void> _downloadRecording(
      BuildContext context, PastStreamItem item) async {
    final url = item.recordingUrl?.trim() ?? '';
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'No downloadable MP4 URL stored yet for "${item.title}". Use End & Save with LiveKit Egress active to attach MP4.'),
        ),
      );
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      await Clipboard.setData(ClipboardData(text: url));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Recording link copied to clipboard: $url')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final all = widget.provider.pastStreams;
    final filtered = _searchQuery.isEmpty
        ? all
        : all
            .where((e) =>
                e.title.toLowerCase().contains(_searchQuery) ||
                e.classSubject.toLowerCase().contains(_searchQuery))
            .toList();

    final totalSeconds = all.fold<int>(
        0,
        (acc, e) =>
            acc +
            (e.durationSeconds > 0
                ? e.durationSeconds
                : (e.durationMinutes * 60).round()));
    final totalHours = totalSeconds / 3600.0;
    final totalViews = all.fold<int>(0, (acc, e) => acc + e.totalViews);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Past Streams & Video Archives',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: cs.onSurface),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Access completed live broadcasts, inspect audience metrics, and export MP4 recordings',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
              SizedBox(
                width: 260,
                child: TextField(
                  controller: _searchController,
                  onChanged: (v) =>
                      setState(() => _searchQuery = v.trim().toLowerCase()),
                  decoration: InputDecoration(
                    hintText: 'Filter past streams...',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Real Summary Row
          LayoutBuilder(
            builder: (context, constraints) {
              final stack = constraints.maxWidth < 600;
              final cards = [
                _buildSummaryBox(
                  cs,
                  'Total Archived',
                  '${all.length} Streams',
                  Icons.video_library,
                  const Color(0xFF2563EB),
                ),
                _buildSummaryBox(
                  cs,
                  'Total Watch Duration',
                  '${totalHours.toStringAsFixed(1)} hrs',
                  Icons.schedule,
                  const Color(0xFF7C3AED),
                ),
                _buildSummaryBox(
                  cs,
                  'Cumulative Views',
                  '$totalViews views',
                  Icons.bar_chart,
                  const Color(0xFF16A34A),
                ),
              ];
              if (stack) {
                return Column(
                  children: cards
                      .map((c) => Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: c,
                          ))
                      .toList(),
                );
              }
              return Row(
                children: [
                  Expanded(child: cards[0]),
                  const SizedBox(width: 12),
                  Expanded(child: cards[1]),
                  const SizedBox(width: 12),
                  Expanded(child: cards[2]),
                ],
              );
            },
          ),
          const SizedBox(height: 20),

          if (widget.provider.isLoading)
            const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (filtered.isEmpty)
            Container(
              padding: const EdgeInsets.all(40),
              decoration: BoxDecoration(
                color: cs.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.7)),
              ),
              child: Column(
                children: [
                  Icon(Icons.history,
                      size: 48,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.5)),
                  const SizedBox(height: 12),
                  Text(
                    all.isEmpty
                        ? 'No Past Broadcasts Archived Yet'
                        : 'No Matching Past Streams',
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface),
                  ),
                ],
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 680;
                return ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (context, index) => _buildPastStreamCard(
                    context,
                    filtered[index],
                    isCompact: isCompact,
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildPastStreamCard(
    BuildContext context,
    PastStreamItem item, {
    required bool isCompact,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 84,
                height: 54,
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Center(
                  child: Icon(Icons.play_circle_fill,
                      color: Colors.white, size: 28),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurface),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${item.classSubject} · ${item.streamedOn}',
                      style:
                          TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 14,
                      runSpacing: 4,
                      children: [
                        _metric(cs, Icons.timer_outlined, item.formattedDuration),
                        _metric(
                            cs, Icons.visibility_outlined, '${item.totalViews} views'),
                        _metric(cs, Icons.trending_up, '${item.peakViewers} peak'),
                        _metric(cs, Icons.thumb_up_outlined, '${item.likes} likes'),
                      ],
                    ),
                  ],
                ),
              ),
              if (!isCompact) _actions(context, item),
            ],
          ),
          if (isCompact) ...[
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: _actions(context, item),
            ),
          ],
        ],
      ),
    );
  }

  Widget _metric(ColorScheme cs, IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13.5, color: cs.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(label,
            style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
      ],
    );
  }

  Widget _actions(BuildContext context, PastStreamItem item) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton.icon(
          onPressed: () => _openPlaybackModal(context, item),
          icon: const Icon(Icons.play_arrow, size: 16),
          label: const Text('Play'),
        ),
        const SizedBox(width: 8),
        ElevatedButton.icon(
          onPressed: () => _downloadRecording(context, item),
          icon: const Icon(Icons.download, size: 16),
          label: const Text('MP4'),
          style: ElevatedButton.styleFrom(
            backgroundColor: cs.primary,
            foregroundColor: cs.onPrimary,
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Delete Archive',
          onPressed: () async {
            final confirm = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Delete Past Stream Archive?'),
                content: Text('Delete "${item.title}" from archive history?'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: const Text('Cancel'),
                  ),
                  ElevatedButton(
                    onPressed: () => Navigator.of(ctx).pop(true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFDC2626),
                      foregroundColor: Colors.white,
                    ),
                    child: const Text('Delete'),
                  ),
                ],
              ),
            );
            if (confirm == true) {
              await widget.provider.deletePastStream(item.id);
            }
          },
          icon: const Icon(Icons.delete_outline,
              size: 19, color: Color(0xFFDC2626)),
        ),
      ],
    );
  }

  Widget _buildSummaryBox(
    ColorScheme cs,
    String title,
    String value,
    IconData icon,
    Color color,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style:
                        TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
