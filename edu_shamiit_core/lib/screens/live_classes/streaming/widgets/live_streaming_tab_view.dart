import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/widgets/app_gradient_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/broadcast_models.dart';
import '../providers/broadcast_provider.dart';
import 'add_destination_dialog.dart';
import 'live_analytics_chart.dart';
import 'live_stream_player.dart';
import 'schedule_broadcast_dialog.dart';

class LiveStreamingTabView extends StatelessWidget {
  final BroadcastProvider provider;

  const LiveStreamingTabView({super.key, required this.provider});

  @override
  Widget build(BuildContext context) {
    final overview = provider.overview;
    final activeBroadcast = overview?.activeBroadcast;
    final destinations = overview?.destinations ?? [];
    final analytics = overview?.analyticsPoints ?? [];
    final upcoming = overview?.scheduledBroadcasts ?? [];
    final liveSessions = overview?.liveSessions ?? [];

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 860;
        final isCompact = constraints.maxWidth < 540;

        return SingleChildScrollView(
          padding: EdgeInsets.all(isCompact ? 12 : 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (provider.errorMessage != null) ...[
                _errorBanner(context, provider.errorMessage!),
                const SizedBox(height: 12),
              ],
              if (isWide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 7,
                      child: Column(
                        children: [
                          _buildPlayerCard(
                            context,
                            activeBroadcast,
                            destinations,
                            liveSessions,
                          ),
                          const SizedBox(height: 16),
                          _buildStreamSetupCard(
                            context,
                            activeBroadcast,
                            liveSessions,
                            isCompact: false,
                          ),
                          const SizedBox(height: 16),
                          _buildBroadcastControlsCard(
                              context, activeBroadcast),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      flex: 5,
                      child: Column(
                        children: [
                          _buildDestinationsCard(context, destinations),
                          const SizedBox(height: 16),
                          _buildStatusAndAnalyticsCard(
                            context,
                            activeBroadcast,
                            analytics,
                          ),
                          const SizedBox(height: 16),
                          _buildUpcomingScheduledCard(context, upcoming),
                        ],
                      ),
                    ),
                  ],
                )
              else
                Column(
                  children: [
                    _buildPlayerCard(
                      context,
                      activeBroadcast,
                      destinations,
                      liveSessions,
                    ),
                    const SizedBox(height: 16),
                    _buildBroadcastControlsCard(context, activeBroadcast),
                    const SizedBox(height: 16),
                    _buildStreamSetupCard(
                      context,
                      activeBroadcast,
                      liveSessions,
                      isCompact: isCompact,
                    ),
                    const SizedBox(height: 16),
                    _buildDestinationsCard(context, destinations),
                    const SizedBox(height: 16),
                    _buildStatusAndAnalyticsCard(
                        context, activeBroadcast, analytics),
                    const SizedBox(height: 16),
                    _buildUpcomingScheduledCard(context, upcoming),
                  ],
                ),
              const SizedBox(height: 18),
              _buildBottomShortcutCards(context, isWide),
            ],
          ),
        );
      },
    );
  }

  Widget _errorBanner(BuildContext context, String msg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFCA5A5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: Color(0xFFDC2626), size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              msg,
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF991B1B)),
            ),
          ),
          TextButton(
            onPressed: () => provider.loadOverview(preserveEditedForm: true),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Widget _buildPlayerCard(
    BuildContext context,
    LiveBroadcastItem? activeBroadcast,
    List<BroadcastDestinationItem> destinations,
    List<BroadcastLiveSessionItem> liveSessions,
  ) {
    final linkedSession = liveSessions
        .where((s) => s.id == provider.selectedSessionId)
        .firstOrNull;
    final activeViewers = activeBroadcast?.currentViewers ?? 0;

    return LiveStreamPlayer(
      activeBroadcast: activeBroadcast,
      provider: provider,
      linkedSession: linkedSession,
      destinations: destinations,
      formattedDuration: provider.formattedLiveDuration,
      activeViewerCount: activeViewers,
      onPlayPauseTap: () async {
        if (activeBroadcast == null || !activeBroadcast.isActiveOrPaused) {
          await _handleGoLive(context);
        } else if (activeBroadcast.isLive) {
          await provider.pauseBroadcast();
        } else {
          await provider.resumeBroadcast();
        }
      },
      onLikeTap: activeBroadcast != null
          ? () async {
              await provider.sendReactionLike();
            }
          : null,
      onQualitySelected: (q) async {
        provider.setQuality(q);
        await provider.saveOrCreateBroadcastSetup();
      },
      onFullscreenTap: () => _openFullscreenStudioPlayer(
        context,
        activeBroadcast,
        destinations,
        linkedSession,
      ),
    );
  }

  void _openFullscreenStudioPlayer(
    BuildContext context,
    LiveBroadcastItem? activeBroadcast,
    List<BroadcastDestinationItem> destinations,
    BroadcastLiveSessionItem? linkedSession,
  ) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.88),
      builder: (ctx) => ListenableBuilder(
        listenable: provider,
        builder: (context, _) {
          final current = provider.overview?.activeBroadcast;
          final currentDest = provider.overview?.destinations ?? destinations;
          return Dialog.fullscreen(
            backgroundColor: const Color(0xFF020617),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.sensors_rounded,
                            color: Color(0xFFE11D48)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            current?.title ?? 'Broadcast Studio Monitor',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(Icons.close, color: Colors.white),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: LiveStreamPlayer(
                        activeBroadcast: current,
                        provider: provider,
                        linkedSession: linkedSession,
                        destinations: currentDest,
                        formattedDuration: provider.formattedLiveDuration,
                        activeViewerCount: current?.currentViewers ?? 0,
                        isFullscreenView: true,
                        onPlayPauseTap: () async {
                          if (current == null || !current.isActiveOrPaused) {
                            await provider.startBroadcast();
                          } else if (current.isLive) {
                            await provider.pauseBroadcast();
                          } else {
                            await provider.resumeBroadcast();
                          }
                        },
                        onLikeTap: current != null
                            ? () => provider.sendReactionLike()
                            : null,
                        onFullscreenTap: () => Navigator.of(ctx).pop(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _handleGoLive(BuildContext context) async {
    final ok = await provider.startBroadcast();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok
            ? 'Broadcast is now LIVE! Streaming to active destinations.'
            : 'Could not start broadcast. Check stream title and server.'),
        backgroundColor:
            ok ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
      ),
    );
  }

  Widget _buildStreamSetupCard(
    BuildContext context,
    LiveBroadcastItem? activeBroadcast,
    List<BroadcastLiveSessionItem> liveSessions, {
    required bool isCompact,
  }) {
    final cs = Theme.of(context).colorScheme;
    final selectedSessValid = provider.selectedSessionId != null &&
        liveSessions.any((s) => s.id == provider.selectedSessionId);

    return Container(
      padding: const EdgeInsets.all(18),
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
              Icon(Icons.tune_rounded, color: cs.primary, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Stream Setup & Source Linking',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface),
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: provider.isSavingSetup
                    ? null
                    : () async {
                        final ok =
                            await provider.saveOrCreateBroadcastSetup();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(ok
                                ? 'Stream configuration saved to database!'
                                : (provider.errorMessage ??
                                    'Failed to save stream setup.')),
                            backgroundColor: ok
                                ? const Color(0xFF16A34A)
                                : const Color(0xFFDC2626),
                          ),
                        );
                      },
                icon: provider.isSavingSetup
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined, size: 16),
                label: Text(
                    activeBroadcast == null ? 'Create Stream' : 'Save Setup'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text('Broadcast Mode',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                avatar: Icon(Icons.cast_for_education_rounded,
                    size: 16,
                    color: provider.selectedMeetingMode == 'online'
                        ? cs.onPrimary
                        : cs.primary),
                label: const Text('Online Live Class'),
                selected: provider.selectedMeetingMode == 'online',
                selectedColor: cs.primary,
                labelStyle: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: provider.selectedMeetingMode == 'online'
                      ? cs.onPrimary
                      : cs.onSurface,
                ),
                onSelected: (_) => provider.setMeetingMode('online'),
              ),
              ChoiceChip(
                avatar: Icon(Icons.meeting_room_outlined,
                    size: 16,
                    color: provider.selectedMeetingMode == 'offline'
                        ? cs.onPrimary
                        : cs.primary),
                label: const Text('Offline / Classroom Meeting'),
                selected: provider.selectedMeetingMode == 'offline',
                selectedColor: cs.primary,
                labelStyle: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: provider.selectedMeetingMode == 'offline'
                      ? cs.onPrimary
                      : cs.onSurface,
                ),
                onSelected: (_) => provider.setMeetingMode('offline'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text('Active Stream Source',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final src in const [
                ('camera', 'Camera', Icons.videocam_rounded),
                ('screen', 'Screen Share', Icons.screen_share_rounded),
                ('whiteboard', 'Whiteboard', Icons.draw_rounded),
                ('camera_whiteboard', 'Board + Cam', Icons.picture_in_picture_alt_rounded),
                ('screen_camera', 'Screen + Cam', Icons.present_to_all_rounded),
              ])
                ChoiceChip(
                  avatar: Icon(src.$3,
                      size: 15,
                      color: provider.selectedSourceMode == src.$1
                          ? cs.onPrimary
                          : cs.primary),
                  label: Text(src.$2),
                  selected: provider.selectedSourceMode == src.$1,
                  selectedColor: cs.primary,
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: provider.selectedSourceMode == src.$1
                        ? cs.onPrimary
                        : cs.onSurface,
                  ),
                  onSelected: (_) => provider.setSourceMode(src.$1),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (provider.selectedMeetingMode == 'offline') ...[
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: cs.primary.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  Icon(Icons.sensors_rounded, color: cs.primary, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Offline Classroom Broadcast: streams this room directly via WebRTC & RTMP relays using Camera, Screen Share, and Whiteboard.',
                      style: TextStyle(fontSize: 12, color: cs.onSurface),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ] else if (liveSessions.isNotEmpty) ...[
            Text('Link Live Classroom Feed',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface)),
            const SizedBox(height: 6),
            AppSearchableDropdownFormField<String>.fromMenuItems(
              key: ValueKey('bcast-sess-${provider.selectedSessionId ?? 'none'}'),
              initialValue:
                  selectedSessValid ? provider.selectedSessionId : '__none__',
              items: [
                const DropdownMenuItem<String>(
                  value: '__none__',
                  child: Text('Standalone Studio Broadcast (No linked session)'),
                ),
                ...liveSessions.map(
                  (s) => DropdownMenuItem<String>(
                    value: s.id,
                    child: Text(s.displayLabel,
                        overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
              onChanged: (v) =>
                  provider.selectLiveSession(v == '__none__' ? null : v),
              decoration: InputDecoration(
                isDense: true,
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
            const SizedBox(height: 14),
          ],
          Text('Stream Title *',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface)),
          const SizedBox(height: 6),
          TextFormField(
            controller: provider.titleController,
            onChanged: (_) => provider.markFormEdited(),
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              hintText: 'e.g. Class 10 - Mathematics: Quadratic Equations',
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
          ),
          const SizedBox(height: 14),
          Text('Description',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface)),
          const SizedBox(height: 6),
          TextFormField(
            controller: provider.descriptionController,
            onChanged: (_) => provider.markFormEdited(),
            maxLines: 2,
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Topics covered in this live class broadcast...',
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
          ),
          const SizedBox(height: 14),
          if (isCompact) ...[
            _setupDropdown(
              cs,
              'Category',
              provider.selectedCategory,
              const ['Education', 'Science', 'Mathematics', 'Exam Prep', 'Workshop'],
              provider.setCategory,
            ),
            const SizedBox(height: 12),
            _setupDropdown(
              cs,
              'Privacy',
              provider.selectedPrivacy,
              const ['Public', 'Unlisted', 'Private'],
              provider.setPrivacy,
            ),
            const SizedBox(height: 12),
            _setupDropdown(
              cs,
              'Stream Quality',
              provider.selectedQuality,
              const ['1080p (Full HD)', '720p (HD)', '480p (SD)', '4K (Ultra HD)'],
              provider.setQuality,
            ),
            const SizedBox(height: 12),
            _setupDropdown(
              cs,
              'Bitrate Mode',
              provider.selectedBitrate,
              const [
                'Auto (Recommended)',
                'High (6000 Kbps)',
                'Medium (3500 Kbps)',
                'Low (1500 Kbps)'
              ],
              provider.setBitrate,
            ),
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: _setupDropdown(
                    cs,
                    'Category',
                    provider.selectedCategory,
                    const [
                      'Education',
                      'Science',
                      'Mathematics',
                      'Exam Prep',
                      'Workshop'
                    ],
                    provider.setCategory,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _setupDropdown(
                    cs,
                    'Privacy',
                    provider.selectedPrivacy,
                    const ['Public', 'Unlisted', 'Private'],
                    provider.setPrivacy,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _setupDropdown(
                    cs,
                    'Stream Quality',
                    provider.selectedQuality,
                    const [
                      '1080p (Full HD)',
                      '720p (HD)',
                      '480p (SD)',
                      '4K (Ultra HD)'
                    ],
                    provider.setQuality,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _setupDropdown(
                    cs,
                    'Bitrate Mode',
                    provider.selectedBitrate,
                    const [
                      'Auto (Recommended)',
                      'High (6000 Kbps)',
                      'Medium (3500 Kbps)',
                      'Low (1500 Kbps)'
                    ],
                    provider.setBitrate,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _setupDropdown(
    ColorScheme cs,
    String label,
    String value,
    List<String> items,
    ValueChanged<String> onChanged,
  ) {
    final safeVal = items.contains(value) ? value : items.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: cs.onSurface)),
        const SizedBox(height: 6),
        AppSearchableDropdownFormField<String>.fromMenuItems(
          key: ValueKey('setup-$label-$safeVal'),
          initialValue: safeVal,
          items: items
              .map((e) => DropdownMenuItem(value: e, child: Text(e)))
              .toList(),
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
          decoration: InputDecoration(
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        ),
      ],
    );
  }

  Widget _buildBroadcastControlsCard(
      BuildContext context, LiveBroadcastItem? activeBroadcast) {
    final cs = Theme.of(context).colorScheme;
    final isLive = activeBroadcast?.isLive == true;
    final isPaused = activeBroadcast?.isPaused == true;
    final canControl = activeBroadcast != null && (isLive || isPaused);

    return Container(
      padding: const EdgeInsets.all(18),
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
              Icon(Icons.play_circle_filled_rounded,
                  color: cs.primary, size: 19),
              const SizedBox(width: 8),
              Text(
                'Broadcast Controls',
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: cs.onSurface),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (!isLive && !isPaused)
                ElevatedButton.icon(
                  onPressed:
                      provider.isActionBusy ? null : () => _handleGoLive(context),
                  icon: const Icon(Icons.sensors_rounded, size: 18),
                  label: Text(activeBroadcast == null
                      ? 'Create & Go Live'
                      : 'Go Live Now'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              if (isPaused)
                ElevatedButton.icon(
                  onPressed: provider.isActionBusy
                      ? null
                      : () async {
                          final ok = await provider.resumeBroadcast();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(ok
                                  ? 'Broadcast resumed!'
                                  : 'Failed to resume broadcast'),
                              backgroundColor: cs.primary,
                            ),
                          );
                        },
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Resume Stream'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                  ),
                ),
              if (isLive)
                ElevatedButton.icon(
                  onPressed: provider.isActionBusy
                      ? null
                      : () async {
                          final ok = await provider.pauseBroadcast();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(ok
                                  ? 'Stream paused'
                                  : 'Failed to pause stream'),
                              backgroundColor: const Color(0xFFD97706),
                            ),
                          );
                        },
                  icon: const Icon(Icons.pause_rounded, size: 18),
                  label: const Text('Pause Stream'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFD97706),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                  ),
                ),
              if (canControl) ...[
                OutlinedButton.icon(
                  onPressed: provider.isActionBusy
                      ? null
                      : () async {
                          final ok = await provider.stopBroadcast();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(ok
                                  ? 'Stream stopped and archived to Past Streams.'
                                  : 'Failed to stop broadcast'),
                            ),
                          );
                        },
                  icon: const Icon(Icons.stop_circle_outlined,
                      size: 18, color: Color(0xFFDC2626)),
                  label: const Text('Stop Stream',
                      style: TextStyle(color: Color(0xFFDC2626))),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFFCA5A5)),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: provider.isActionBusy
                      ? null
                      : () async {
                          final res = await provider.endAndSaveBroadcast();
                          if (!context.mounted) return;
                          final ok = res['success'] == true;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(ok
                                  ? (res['savedToRecordings'] == true
                                      ? 'Stream ended and saved to Recordings Catalog!'
                                      : 'Stream ended & archived.')
                                  : 'Failed to end and save broadcast.'),
                              backgroundColor: ok
                                  ? const Color(0xFF16A34A)
                                  : const Color(0xFFDC2626),
                            ),
                          );
                        },
                  icon: const Icon(Icons.check_circle_outline, size: 18),
                  label: const Text('End & Save to Recordings'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDestinationsCard(
      BuildContext context, List<BroadcastDestinationItem> destinations) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(18),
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
              Icon(Icons.public_rounded, color: cs.primary, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Broadcast Destinations',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => AddDestinationDialog(provider: provider),
                ),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add Platform'),
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (destinations.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'No external RTMP destinations configured yet. Click "+ Add Platform" to relay to YouTube, Facebook, Zoom, Teams, or custom RTMP.',
                style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
              ),
            )
          else
            ...destinations.map((d) => _buildDestinationRow(context, d)),
        ],
      ),
    );
  }

  Widget _buildDestinationRow(
      BuildContext context, BroadcastDestinationItem dest) {
    final cs = Theme.of(context).colorScheme;
    final IconData icon;
    final Color brandColor;
    switch (dest.platformKey.toLowerCase()) {
      case 'youtube':
        icon = Icons.play_circle_filled;
        brandColor = const Color(0xFFFF0000);
        break;
      case 'facebook':
        icon = Icons.facebook;
        brandColor = const Color(0xFF1877F2);
        break;
      case 'teams':
        icon = Icons.groups;
        brandColor = const Color(0xFF5558AF);
        break;
      case 'zoom':
        icon = Icons.videocam;
        brandColor = const Color(0xFF2D8CFF);
        break;
      default:
        icon = Icons.cast_connected;
        brandColor = Theme.of(context).colorScheme.primary;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: brandColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: brandColor, size: 19),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  dest.destinationName,
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${dest.syncStatus.toUpperCase()} · ${dest.rtmpUrl}',
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          AppGradientSwitch(
            value: dest.isActive,
            activeColor: cs.primary,
            onChanged: (val) => provider.toggleDestination(dest.id, val),
            semanticsLabel: 'Toggle ${dest.destinationName}',
          ),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, size: 18, color: cs.onSurfaceVariant),
            tooltip: 'Destination Options',
            onSelected: (action) async {
              if (action == 'edit') {
                await showDialog(
                  context: context,
                  builder: (_) => AddDestinationDialog(
                    provider: provider,
                    existing: dest,
                  ),
                );
              } else if (action == 'test') {
                final res = await provider.testDestination(dest.id);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                        res['message']?.toString() ?? 'Connection tested'),
                    backgroundColor: res['success'] == true
                        ? const Color(0xFF16A34A)
                        : const Color(0xFFDC2626),
                  ),
                );
              } else if (action == 'copy') {
                await Clipboard.setData(ClipboardData(text: dest.rtmpUrl));
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('RTMP URL copied!')),
                );
              } else if (action == 'delete') {
                await provider.deleteDestination(dest.id);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('Edit URL & Key')),
              PopupMenuItem(value: 'test', child: Text('Test Connection')),
              PopupMenuItem(value: 'copy', child: Text('Copy RTMP URL')),
              PopupMenuItem(
                value: 'delete',
                child: Text('Remove Platform',
                    style: TextStyle(color: Color(0xFFDC2626))),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusAndAnalyticsCard(
    BuildContext context,
    LiveBroadcastItem? b,
    List<AnalyticsPoint> points,
  ) {
    final cs = Theme.of(context).colorScheme;
    final status = (b?.status ?? 'idle').toLowerCase();
    final isLive = status == 'live';
    final isPaused = status == 'paused';
    final totalViews = b?.totalViews ?? 0;
    final likes = b?.likesCount ?? 0;
    final resolution = b?.resolution ?? '1080p';
    final bitrate = b != null && b.actualBitrateKbps > 0
        ? '${b.actualBitrateKbps} kbps'
        : '--';
    final health = b?.streamHealth ?? 'Standby';
    final uptime = provider.formattedLiveUptime;

    return Container(
      padding: const EdgeInsets.all(18),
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
              Icon(Icons.monitor_heart_outlined, color: cs.primary, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Stream Status & Analytics',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: isLive
                      ? const Color(0xFFE11D48)
                      : (isPaused
                          ? const Color(0xFFD97706)
                          : cs.surfaceContainerHighest),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  isLive
                      ? 'LIVE'
                      : (isPaused ? 'PAUSED' : 'STANDBY'),
                  style: TextStyle(
                    color: (isLive || isPaused)
                        ? Colors.white
                        : cs.onSurfaceVariant,
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _miniStat(cs, 'Total Views', '$totalViews'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _miniStat(cs, 'Likes', '$likes'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _miniStat(cs, 'Bitrate', bitrate),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Uptime: $uptime',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface)),
                    Text('Health: $health',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isLive
                              ? const Color(0xFF16A34A)
                              : cs.onSurfaceVariant,
                        )),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Resolution: $resolution',
                        style: TextStyle(
                            fontSize: 11.5, color: cs.onSurfaceVariant)),
                    Text('Code: ${b?.broadcastCode ?? 'Not created'}',
                        style: TextStyle(
                            fontSize: 11.5, color: cs.onSurfaceVariant)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          LiveAnalyticsChart(
            points: points,
            currentPeak: b?.currentViewers ?? 0,
          ),
        ],
      ),
    );
  }

  Widget _miniStat(ColorScheme cs, String label, String val) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant)),
          const SizedBox(height: 2),
          Text(
            val,
            style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: cs.onSurface),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildUpcomingScheduledCard(
    BuildContext context,
    List<ScheduledBroadcastItem> upcoming,
  ) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(18),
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
              Icon(Icons.event_note_rounded, color: cs.primary, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Upcoming Scheduled',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                onPressed: () => provider.setTabIndex(1),
                child: const Text('View All'),
              ),
              FilledButton.tonalIcon(
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => ScheduleBroadcastDialog(provider: provider),
                ),
                icon: const Icon(Icons.add, size: 15),
                label: const Text('Schedule'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (upcoming.isEmpty)
            Text(
              'No upcoming scheduled broadcasts.',
              style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
            )
          else
            ...upcoming.take(3).map(
                  (u) => InkWell(
                    onTap: () => provider.setTabIndex(1),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  u.title,
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: cs.onSurface),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  '${u.scheduledDate} · ${u.scheduledTime} · ${u.platform.toUpperCase()}',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: cs.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right, size: 18),
                        ],
                      ),
                    ),
                  ),
                ),
        ],
      ),
    );
  }

  Widget _buildBottomShortcutCards(BuildContext context, bool isWide) {
    final items = [
      (
        'Encoder Settings',
        'Quality, DVR & RTMP profile',
        Icons.tune,
        const Color(0xFF2563EB),
        () => provider.setTabIndex(4),
      ),
      (
        'Past Archives',
        'Playback & download MP4',
        Icons.video_library_outlined,
        const Color(0xFF7C3AED),
        () => provider.setTabIndex(2),
      ),
      (
        'Analytics Hub',
        'Views & platform breakdown',
        Icons.analytics_outlined,
        const Color(0xFF16A34A),
        () => provider.setTabIndex(3),
      ),
      (
        'Broadcast Guide',
        'RTMP & multi-platform tips',
        Icons.help_outline,
        const Color(0xFFF59E0B),
        () => _showHelpDialog(context),
      ),
    ];

    if (!isWide) {
      return GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: 2.1,
        children: items
            .map((e) => _shortcutTile(context, e.$1, e.$2, e.$3, e.$4, e.$5))
            .toList(),
      );
    }
    return Row(
      children: items
          .map(
            (e) => Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: _shortcutTile(context, e.$1, e.$2, e.$3, e.$4, e.$5),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _shortcutTile(
    BuildContext context,
    String title,
    String sub,
    IconData icon,
    Color color,
    VoidCallback onTap,
  ) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.7)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: color, size: 19),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: cs.onSurface),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    sub,
                    style:
                        TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showHelpDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Streaming & Broadcast Studio Guide'),
        content: const SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('1. Link a Live Classroom session or enter a custom title.'),
              SizedBox(height: 8),
              Text(
                  '2. Enable YouTube, Facebook, Zoom, Teams, or Custom RTMP destinations and run "Test Connection".'),
              SizedBox(height: 8),
              Text(
                  '3. Click "Go Live Now" to start real-time broadcast telemetry and heartbeat tracking.'),
              SizedBox(height: 8),
              Text(
                  '4. Click "End & Save to Recordings" when done to archive both into Past Streams and Recordings Catalog.'),
            ],
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }
}
