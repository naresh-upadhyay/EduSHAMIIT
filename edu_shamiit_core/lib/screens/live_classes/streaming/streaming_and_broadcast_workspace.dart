import 'package:flutter/material.dart';
import 'providers/broadcast_provider.dart';
import 'widgets/live_streaming_tab_view.dart';
import 'widgets/scheduled_broadcasts_tab_view.dart';
import 'widgets/past_streams_tab_view.dart';
import 'widgets/stream_analytics_tab_view.dart';
import 'widgets/broadcast_settings_tab_view.dart';

class StreamingAndBroadcastWorkspace extends StatefulWidget {
  final VoidCallback? onToggleFullscreen;
  final bool isFullscreen;

  const StreamingAndBroadcastWorkspace({
    super.key,
    this.onToggleFullscreen,
    this.isFullscreen = false,
  });

  @override
  State<StreamingAndBroadcastWorkspace> createState() =>
      _StreamingAndBroadcastWorkspaceState();
}

class _StreamingAndBroadcastWorkspaceState
    extends State<StreamingAndBroadcastWorkspace> {
  late BroadcastProvider _provider;

  @override
  void initState() {
    super.initState();
    _provider = BroadcastProvider();
    _provider.loadOverview();
  }

  @override
  void dispose() {
    _provider.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return ListenableBuilder(
      listenable: _provider,
      builder: (context, child) {
        final provider = _provider;
        final isLive = provider.overview?.activeBroadcast?.isLive == true;

        return Container(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.65)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top Header Banner
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLowest,
                  border: Border(
                    bottom: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: isLive
                            ? const Color(0xFFFEE2E2)
                            : cs.primaryContainer.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.sensors_rounded,
                        color: isLive ? const Color(0xFFE11D48) : cs.primary,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  'Streaming & Broadcast Studio',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.bold,
                                    color: cs.onSurface,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (isLive) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFE11D48),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Text(
                                    'ON AIR',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Broadcast classes across YouTube, Facebook, Teams, Zoom, or custom RTMP relays.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: cs.onSurfaceVariant,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh Broadcast Data',
                      onPressed: () {
                        if (provider.selectedTabIndex == 0) {
                          provider.loadOverview(preserveEditedForm: true);
                        } else if (provider.selectedTabIndex == 1) {
                          provider.loadScheduledBroadcasts();
                        } else if (provider.selectedTabIndex == 2) {
                          provider.loadPastStreams();
                        } else if (provider.selectedTabIndex == 3) {
                          provider.loadAnalytics();
                        } else {
                          provider.loadSettings();
                        }
                      },
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                    ),
                    if (widget.onToggleFullscreen != null)
                      IconButton(
                        tooltip: widget.isFullscreen
                            ? 'Exit Full Screen Studio'
                            : 'Expand Full Screen Studio',
                        onPressed: widget.onToggleFullscreen,
                        icon: Icon(
                          widget.isFullscreen
                              ? Icons.fullscreen_exit_rounded
                              : Icons.fullscreen_rounded,
                          size: 21,
                        ),
                      ),
                  ],
                ),
              ),

              // 5 Sub-tab Pills Bar
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                color: cs.surfaceContainerLowest,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildTabPill(
                        index: 0,
                        label: 'Live Streaming',
                        icon: Icons.sensors,
                        provider: provider,
                      ),
                      const SizedBox(width: 8),
                      _buildTabPill(
                        index: 1,
                        label: 'Scheduled Broadcasts',
                        icon: Icons.calendar_today,
                        provider: provider,
                      ),
                      const SizedBox(width: 8),
                      _buildTabPill(
                        index: 2,
                        label: 'Past Streams',
                        icon: Icons.play_circle_outline,
                        provider: provider,
                      ),
                      const SizedBox(width: 8),
                      _buildTabPill(
                        index: 3,
                        label: 'Stream Analytics',
                        icon: Icons.bar_chart,
                        provider: provider,
                      ),
                      const SizedBox(width: 8),
                      _buildTabPill(
                        index: 4,
                        label: 'Settings',
                        icon: Icons.settings,
                        provider: provider,
                      ),
                    ],
                  ),
                ),
              ),
              Divider(
                  height: 1, color: cs.outlineVariant.withValues(alpha: 0.6)),

              // Tab Content Body
              if (provider.isLoading && provider.overview == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator()),
                )
              else
                _buildActiveTabView(provider),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTabPill({
    required int index,
    required String label,
    required IconData icon,
    required BroadcastProvider provider,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isSelected = provider.selectedTabIndex == index;

    return InkWell(
      onTap: () => provider.setTabIndex(index),
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? cs.primary : cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected
                ? cs.primary
                : cs.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: isSelected ? cs.onPrimary : cs.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                color: isSelected ? cs.onPrimary : cs.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActiveTabView(BroadcastProvider provider) {
    switch (provider.selectedTabIndex) {
      case 0:
        return LiveStreamingTabView(provider: provider);
      case 1:
        return ScheduledBroadcastsTabView(provider: provider);
      case 2:
        return PastStreamsTabView(provider: provider);
      case 3:
        return StreamAnalyticsTabView(provider: provider);
      case 4:
        return BroadcastSettingsTabView(provider: provider);
      default:
        return LiveStreamingTabView(provider: provider);
    }
  }
}
