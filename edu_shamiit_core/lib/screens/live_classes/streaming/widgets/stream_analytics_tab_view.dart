import 'package:flutter/material.dart';
import '../providers/broadcast_provider.dart';

class StreamAnalyticsTabView extends StatelessWidget {
  final BroadcastProvider provider;

  const StreamAnalyticsTabView({super.key, required this.provider});

  Color _platformColor(String platform) {
    switch (platform.toLowerCase()) {
      case 'youtube':
        return const Color(0xFFEF4444);
      case 'facebook':
        return const Color(0xFF2563EB);
      case 'teams':
        return const Color(0xFF6366F1);
      case 'zoom':
        return const Color(0xFF0EA5E9);
      default:
        return const Color(0xFF10B981);
    }
  }

  String _platformTitle(String platform) {
    switch (platform.toLowerCase()) {
      case 'youtube':
        return 'YouTube Live';
      case 'facebook':
        return 'Facebook Live';
      case 'teams':
        return 'Microsoft Teams';
      case 'zoom':
        return 'Zoom Webinar';
      default:
        return 'Custom RTMP / Portal';
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final data = provider.analytics;

    if (provider.isLoading && data == null) {
      return const Padding(
        padding: EdgeInsets.all(60),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final totalBroadcasts = data?.totalBroadcasts ?? 0;
    final watchHours = data?.totalWatchHours ?? 0.0;
    final totalViews = data?.totalViews ?? 0;
    final avgEngagement = data?.avgEngagementPct ?? 0.0;
    final breakdown = data?.platformBreakdown ?? [];
    final recent = data?.recentStreams ?? [];

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Stream Analytics & Audience Insights',
            style: TextStyle(
                fontSize: 18, fontWeight: FontWeight.bold, color: cs.onSurface),
          ),
          const SizedBox(height: 2),
          Text(
            'Live telemetry and historical reach aggregated from institute broadcast sessions',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 20),

          // Metric Cards Row (Responsive Wrap / Grid)
          LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final crossCount = w >= 920 ? 4 : (w >= 540 ? 2 : 1);
              final cards = [
                _buildAnalyticsMetricCard(
                  cs,
                  'Total Broadcasts',
                  '$totalBroadcasts',
                  'Sessions recorded',
                  Icons.podcasts_rounded,
                  const Color(0xFF2563EB),
                ),
                _buildAnalyticsMetricCard(
                  cs,
                  'Watch Hours',
                  '${watchHours.toStringAsFixed(1)}h',
                  'Cumulative watch time',
                  Icons.access_time_filled_rounded,
                  const Color(0xFF7C3AED),
                ),
                _buildAnalyticsMetricCard(
                  cs,
                  'Total Views',
                  '$totalViews',
                  'Cross-platform reach',
                  Icons.visibility_rounded,
                  const Color(0xFF16A34A),
                ),
                _buildAnalyticsMetricCard(
                  cs,
                  'Avg. Engagement',
                  '${avgEngagement.toStringAsFixed(1)}%',
                  'Reactions + interactions',
                  Icons.trending_up_rounded,
                  const Color(0xFFF59E0B),
                ),
              ];

              if (crossCount == 1) {
                return Column(
                  children: cards
                      .map((c) => Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: c,
                          ))
                      .toList(),
                );
              }
              return GridView.count(
                crossAxisCount: crossCount,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                childAspectRatio: crossCount == 4 ? 2.1 : 2.3,
                children: cards,
              );
            },
          ),
          const SizedBox(height: 20),

          // Platform Distribution Card (100% Real Data)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.7)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Platform Audience Distribution',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface),
                ),
                const SizedBox(height: 4),
                Text(
                  'Real share calculated from configured and active broadcast destinations',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                if (breakdown.isEmpty)
                  Text(
                    'No platform distribution data yet. Start a broadcast with active destinations to see breakdown metrics.',
                    style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                  )
                else
                  ...breakdown.map((item) {
                    final platform =
                        (item['platform'] ?? 'custom').toString();
                    final pct =
                        ((item['sharePct'] as num?)?.toDouble() ?? 0.0) / 100.0;
                    final views = (item['views'] as num?)?.toInt() ?? 0;
                    final color = _platformColor(platform);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: _buildPlatformProgress(
                        cs,
                        _platformTitle(platform),
                        pct.clamp(0.0, 1.0),
                        color,
                        '$views views',
                      ),
                    );
                  }),
              ],
            ),
          ),

          if (recent.isNotEmpty) ...[
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: cs.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.7)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Recent Broadcast Performance',
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: cs.onSurface),
                  ),
                  const SizedBox(height: 12),
                  ...recent.map((r) {
                    final t = (r['title'] ?? 'Broadcast').toString();
                    final status = (r['status'] ?? 'ended').toString();
                    final views = (r['totalViews'] as num?)?.toInt() ?? 0;
                    final peak = (r['peakViewers'] as num?)?.toInt() ?? 0;
                    final likes = (r['likes'] as num?)?.toInt() ?? 0;
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        radius: 16,
                        backgroundColor: cs.primaryContainer,
                        child: Icon(Icons.sensors, size: 16, color: cs.primary),
                      ),
                      title: Text(
                        t,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface),
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        'Peak: $peak viewers · Total: $views views · $likes likes',
                        style: TextStyle(
                            fontSize: 11.5, color: cs.onSurfaceVariant),
                      ),
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: status == 'live'
                              ? const Color(0xFFFEE2E2)
                              : cs.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          status.toUpperCase(),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: status == 'live'
                                ? const Color(0xFFE11D48)
                                : cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAnalyticsMetricCard(
    ColorScheme cs,
    String title,
    String value,
    String subtitle,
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w500),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: TextStyle(
                fontSize: 21, fontWeight: FontWeight.bold, color: cs.onSurface),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildPlatformProgress(
    ColorScheme cs,
    String name,
    double pct,
    Color color,
    String subtext,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                name,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${(pct * 100).toStringAsFixed(0)}% · $subtext',
              style: TextStyle(
                  fontSize: 12,
                  color: cs.onSurfaceVariant,
                  fontWeight: FontWeight.w500),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: pct,
            minHeight: 8,
            backgroundColor: cs.surfaceContainerHighest,
            color: color,
          ),
        ),
      ],
    );
  }
}
