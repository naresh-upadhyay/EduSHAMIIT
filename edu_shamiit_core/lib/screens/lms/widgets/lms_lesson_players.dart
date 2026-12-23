import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import '../../../utils/digital_media_player_helper.dart';
import '../../../utils/math_formatter.dart';
import '../services/lms_api_service.dart';
import 'lms_palette.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
typedef ProgressSaveCallback = Future<void> Function({
  int positionSec,
  int lastPage,
  int lastSlide,
  double scrollPct,
  int timeDeltaSec,
  bool markComplete,
});

// =============================================================================
// 1. VIDEO LESSON PLAYER (Real HTML5/YouTube/HLS + Interactive Visual Video)
// =============================================================================
class LmsVideoLessonPlayer extends StatefulWidget {
  final Map<String, dynamic> lesson;
  final Map<String, dynamic> progress;
  final ProgressSaveCallback onSaveProgress;
  final VoidCallback onBookmark;
  final void Function(int timestampSec) onAddTimestampNote;
  final VoidCallback onReportIssue;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final ValueListenable<int?>? seekTrigger;

  const LmsVideoLessonPlayer({
    super.key,
    required this.lesson,
    required this.progress,
    required this.onSaveProgress,
    required this.onBookmark,
    required this.onAddTimestampNote,
    required this.onReportIssue,
    this.onPrevious,
    this.onNext,
    this.seekTrigger,
  });

  @override
  State<LmsVideoLessonPlayer> createState() => _LmsVideoLessonPlayerState();
}

class _LmsVideoLessonPlayerState extends State<LmsVideoLessonPlayer> {
  late int _positionSec;
  late int _durationSec;
  bool _playing = false;
  double _speed = 1.0;
  bool _showCaptions = true;
  String _quality = 'Auto (720p)';
  double _volume = 0.85;
  Timer? _tickTimer;
  Timer? _syncTimer;
  int _unsyncedDelta = 0;
  String? _webVideoViewType;
  DateTime _openedAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    _initLessonState();
    widget.seekTrigger?.addListener(_handleExternalSeek);
  }

  @override
  void didUpdateWidget(covariant LmsVideoLessonPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.seekTrigger != widget.seekTrigger) {
      oldWidget.seekTrigger?.removeListener(_handleExternalSeek);
      widget.seekTrigger?.addListener(_handleExternalSeek);
    }
    if (oldWidget.lesson['id'] != widget.lesson['id']) {
      _stopTimers();
      _initLessonState();
    }
  }

  void _handleExternalSeek() {
    final target = widget.seekTrigger?.value;
    if (target == null || !mounted) return;
    final clamped = target.clamp(0, _durationSec);
    setState(() => _positionSec = clamped);
    widget.onSaveProgress(positionSec: clamped, timeDeltaSec: 1);
  }

  void _initLessonState() {
    _durationSec = ((widget.lesson['media_duration_seconds'] as num?)?.toInt() ?? 480).clamp(30, 36000);
    _positionSec = ((widget.progress['last_position_seconds'] as num?)?.toInt() ?? 0).clamp(0, _durationSec);
    _playing = false;
    _unsyncedDelta = 0;
    _openedAt = DateTime.now();
    final rawUrl = widget.lesson['media_url']?.toString() ?? '';
    final lowerPath = (Uri.tryParse(rawUrl)?.path ?? rawUrl).toLowerCase();
    final isExternalVideo = rawUrl.isNotEmpty &&
        !rawUrl.contains('/interactive-video/') &&
        (rawUrl.contains('/api/lms/media/') ||
            rawUrl.contains('youtube') ||
            rawUrl.contains('youtu.be') ||
            rawUrl.contains('vimeo') ||
            lowerPath.endsWith('.mp4') ||
            lowerPath.endsWith('.webm') ||
            lowerPath.endsWith('.mov') ||
            lowerPath.endsWith('.m3u8'));
    if (LmsApiService.supportsEmbeddedWebMedia && isExternalVideo) {
      final resolved = LmsPalette.resolveUrl(rawUrl);
      final viewId = 'lms-video-${widget.lesson['id']}-${DateTime.now().millisecondsSinceEpoch}';
      registerDigitalVideoView(viewId, resolved, onDurationLoaded: (dur) {
        if (mounted && dur >= 5) setState(() => _durationSec = dur);
      });
      _webVideoViewType = viewId;
    } else {
      _webVideoViewType = null;
    }
  }

  void _stopTimers() {
    _tickTimer?.cancel();
    _syncTimer?.cancel();
  }

  @override
  void dispose() {
    widget.seekTrigger?.removeListener(_handleExternalSeek);
    _stopTimers();
    if (_unsyncedDelta > 0) {
      widget.onSaveProgress(positionSec: _positionSec, timeDeltaSec: _unsyncedDelta);
    }
    super.dispose();
  }

  void _togglePlay() {
    setState(() => _playing = !_playing);
    _tickTimer?.cancel();
    _syncTimer?.cancel();
    if (_playing) {
      _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || !_playing) return;
        final step = _speed >= 1.5 ? 2 : 1;
        setState(() {
          _positionSec = (_positionSec + step).clamp(0, _durationSec);
          _unsyncedDelta += step;
          if (_positionSec >= _durationSec) {
            _playing = false;
            _tickTimer?.cancel();
          }
        });
      });
      _syncTimer = Timer.periodic(const Duration(seconds: 8), (_) async {
        if (!mounted || _unsyncedDelta == 0) return;
        final delta = _unsyncedDelta;
        _unsyncedDelta = 0;
        await widget.onSaveProgress(positionSec: _positionSec, timeDeltaSec: delta);
      });
    } else if (_unsyncedDelta > 0) {
      final delta = _unsyncedDelta;
      _unsyncedDelta = 0;
      widget.onSaveProgress(positionSec: _positionSec, timeDeltaSec: delta);
    }
  }

  void _openFullscreen(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            Center(child: _buildCinemaCanvas(fullscreen: true)),
            Positioned(
              top: 16,
              right: 16,
              child: IconButton(
                onPressed: () => Navigator.pop(ctx),
                style: IconButton.styleFrom(backgroundColor: Colors.white24, foregroundColor: Colors.white),
                icon: const Icon(Icons.fullscreen_exit_rounded),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCinemaCanvas({bool fullscreen = false}) {
    final frames = (widget.lesson['interactive_config']?['frames'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final captions = (widget.lesson['captions_json'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final thumbUrl = LmsPalette.resolveUrl(widget.lesson['thumbnail_url']?.toString());
    final frameIdx = frames.isEmpty ? 0 : ((_positionSec ~/ 5) % frames.length);
    final activeFrame = frames.isNotEmpty ? frames[frameIdx] : null;
    final activeCaption = captions.isEmpty
        ? null
        : captions[(_positionSec ~/ 4) % captions.length]['text']?.toString();

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF06122E), Color(0xFF0B2559), Color(0xFF0F172A)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_webVideoViewType != null)
            HtmlElementView(viewType: _webVideoViewType!)
          else if (thumbUrl.isNotEmpty)
            Opacity(
              opacity: 0.42,
              child: Image.network(thumbUrl, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
            ),
          // Lesson title & interactive frame overlay matching Screenshot 2
          if (_webVideoViewType == null)
            LayoutBuilder(
              builder: (context, canvasBox) {
                final isCompactCanvas = !fullscreen && canvasBox.maxWidth < 520;
                return Padding(
                  padding: EdgeInsets.all(
                      fullscreen ? 36 : (isCompactCanvas ? 8 : 20)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              widget.lesson['title']?.toString() ?? 'Video Lesson',
                              maxLines: isCompactCanvas ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: fullscreen
                                    ? 24
                                    : (isCompactCanvas ? 13 : 17),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: isCompactCanvas ? 7 : 9,
                              vertical: isCompactCanvas ? 2 : 4,
                            ),
                            decoration: BoxDecoration(
                                color: Colors.white12,
                                borderRadius: BorderRadius.circular(8)),
                            child: Text(
                              _quality,
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: isCompactCanvas ? 10 : 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (activeFrame != null)
                        Flexible(
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                                vertical: isCompactCanvas ? 4 : 8),
                            child: Row(
                              children: [
                                if (thumbUrl.isNotEmpty &&
                                    MediaQuery.of(context).size.width >= 600) ...[
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: SizedBox(
                                      width: fullscreen ? 260 : 180,
                                      height: fullscreen ? 165 : 112,
                                      child: Image.network(thumbUrl,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) =>
                                              const SizedBox.shrink()),
                                    ),
                                  ),
                                  const SizedBox(width: 18),
                                ],
                                Expanded(
                                  child: Container(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: isCompactCanvas ? 9 : 14,
                                      vertical: isCompactCanvas ? 6 : 14,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.48),
                                      borderRadius: BorderRadius.circular(
                                          isCompactCanvas ? 10 : 14),
                                      border: Border.all(color: Colors.white24),
                                    ),
                                    child: SingleChildScrollView(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Row(
                                            children: [
                                              Icon(Icons.check_circle_rounded,
                                                  color: const Color(0xFF22C55E),
                                                  size: isCompactCanvas ? 14 : 18),
                                              const SizedBox(width: 6),
                                              Expanded(
                                                child: Text(
                                                  activeFrame['title']?.toString() ??
                                                      '',
                                                  maxLines: isCompactCanvas ? 1 : 2,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: Colors.white,
                                                    fontWeight: FontWeight.w800,
                                                    fontSize: fullscreen
                                                        ? 20
                                                        : (isCompactCanvas
                                                            ? 12.5
                                                            : 15.5),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          SizedBox(height: isCompactCanvas ? 2 : 6),
                                          Text(
                                            activeFrame['subtitle']?.toString() ??
                                                '',
                                            maxLines: isCompactCanvas ? 2 : 3,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: Colors.white
                                                  .withValues(alpha: 0.9),
                                              fontSize: fullscreen
                                                  ? 16
                                                  : (isCompactCanvas ? 11 : 13),
                                              height: 1.25,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (_showCaptions && activeCaption != null)
                        Center(
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: isCompactCanvas ? 8 : 12,
                              vertical: isCompactCanvas ? 3 : 6,
                            ),
                            decoration: BoxDecoration(
                                color: Colors.black87,
                                borderRadius: BorderRadius.circular(8)),
                            child: Text(
                              activeCaption,
                              maxLines: isCompactCanvas ? 1 : 3,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: isCompactCanvas ? 10.5 : 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        )
                      else
                        const SizedBox.shrink(),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final isCompleted = widget.progress['completed'] == true;
    final xpReward = (widget.lesson['xp_reward'] as num?)?.toInt() ?? 100;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Column(
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: _buildCinemaCanvas(),
              ),
              // Dark Control Bar matching Screenshot 2
              Container(
                color: const Color(0xFF0F172A),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Column(
                  children: [
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 4,
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                      ),
                      child: Slider(
                        value: _positionSec.toDouble().clamp(0, _durationSec.toDouble()),
                        max: _durationSec.toDouble(),
                        activeColor: const Color(0xFF38BDF8),
                        inactiveColor: Colors.white24,
                        onChanged: (v) => setState(() => _positionSec = v.round()),
                        onChangeEnd: (v) => widget.onSaveProgress(positionSec: v.round(), timeDeltaSec: 2),
                      ),
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              onPressed: _togglePlay,
                              color: Colors.white,
                              icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 24),
                              tooltip: _playing ? 'Pause' : 'Play',
                            ),
                            Text(
                              '${LmsPalette.formatSecondsClock(_positionSec)} / ${LmsPalette.formatSecondsClock(_durationSec)}',
                              style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PopupMenuButton<double>(
                              tooltip: 'Playback Speed',
                              onSelected: (s) => setState(() => _speed = s),
                              itemBuilder: (_) => [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
                                  .map((s) => PopupMenuItem(value: s, child: Text('${s}x Speed')))
                                  .toList(),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(6)),
                                child: Text('${_speed}x', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Toggle Captions',
                              onPressed: () => setState(() => _showCaptions = !_showCaptions),
                              icon: Icon(_showCaptions ? Icons.closed_caption_rounded : Icons.closed_caption_off_rounded, color: _showCaptions ? const Color(0xFF38BDF8) : Colors.white70, size: 20),
                            ),
                            PopupMenuButton<double>(
                              tooltip: 'Volume',
                              onSelected: (v) => setState(() => _volume = v),
                              itemBuilder: (_) => [0.0, 0.5, 0.85, 1.0]
                                  .map((v) => PopupMenuItem(value: v, child: Text(v == 0 ? 'Mute' : 'Volume ${(v * 100).round()}%')))
                                  .toList(),
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Icon(_volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: Colors.white70, size: 20),
                              ),
                            ),
                            PopupMenuButton<String>(
                              tooltip: 'Video Quality',
                              onSelected: (q) => setState(() => _quality = q),
                              itemBuilder: (_) => ['Auto (720p)', '1080p HD', '720p', '480p', '360p']
                                  .map((q) => PopupMenuItem(value: q, child: Text(q)))
                                  .toList(),
                              child: const Padding(
                                padding: EdgeInsets.all(6),
                                child: Icon(Icons.settings_rounded, color: Colors.white70, size: 19),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Fullscreen',
                              onPressed: () => _openFullscreen(context),
                              icon: const Icon(Icons.fullscreen_rounded, color: Colors.white, size: 21),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Action Bar below video player (Bookmark, Timestamp Note, Complete, Prev/Next, Report Issue)
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget.lesson['allow_bookmarks'] != false)
                  OutlinedButton.icon(
                    onPressed: widget.onBookmark,
                    icon: Icon(widget.lesson['is_bookmarked'] == true ? Icons.bookmark_rounded : Icons.bookmark_outline_rounded, size: 16),
                    label: const Text('Bookmark'),
                  ),
                if (widget.lesson['allow_notes'] != false)
                  OutlinedButton.icon(
                    onPressed: () => widget.onAddTimestampNote(_positionSec),
                    icon: const Icon(Icons.note_add_outlined, size: 16),
                    label: Text('Note @ ${LmsPalette.formatSecondsClock(_positionSec)}'),
                  ),
                TextButton.icon(
                  onPressed: widget.onReportIssue,
                  icon: Icon(Icons.flag_outlined, size: 16, color: p.textMuted),
                  label: Text('Report Issue', style: TextStyle(color: p.textMuted)),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget.onPrevious != null)
                  OutlinedButton.icon(
                    onPressed: widget.onPrevious,
                    icon: const Icon(Icons.arrow_back_rounded, size: 16),
                    label: const Text('Previous'),
                  ),
                ElevatedButton.icon(
                  onPressed: isCompleted
                      ? null
                      : () async {
                          final elapsedSec = DateTime.now().difference(_openedAt).inSeconds.clamp(0, 7200);
                          final realDelta = _unsyncedDelta > elapsedSec ? _unsyncedDelta : elapsedSec;
                          final effectivePos = _positionSec > 0 ? _positionSec : realDelta.clamp(0, _durationSec);
                          _unsyncedDelta = 0;
                          await widget.onSaveProgress(
                            positionSec: effectivePos,
                            timeDeltaSec: realDelta,
                            markComplete: true,
                          );
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isCompleted ? p.success : p.primary,
                    foregroundColor: Colors.white,
                  ),
                  icon: Icon(isCompleted ? Icons.check_circle_rounded : Icons.check_rounded, size: 17),
                  label: Text(isCompleted ? 'Completed ✓' : 'Mark Complete (+$xpReward XP)'),
                ),
                if (widget.onNext != null)
                  OutlinedButton.icon(
                    onPressed: widget.onNext,
                    icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                    label: const Text('Next'),
                  ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

// =============================================================================
// 2. TEXT-BASED TEXTBOOK LESSON PLAYER (Screenshot 4 Match!)
// =============================================================================
class LmsTextLessonPlayer extends StatefulWidget {
  final Map<String, dynamic> lesson;
  final Map<String, dynamic> progress;
  final ProgressSaveCallback onSaveProgress;
  final VoidCallback onBookmark;
  final void Function({String? highlightText, String? sectionAnchor}) onHighlightOrNote;
  final VoidCallback? onDownloadPdf;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  const LmsTextLessonPlayer({
    super.key,
    required this.lesson,
    required this.progress,
    required this.onSaveProgress,
    required this.onBookmark,
    required this.onHighlightOrNote,
    this.onDownloadPdf,
    this.onPrevious,
    this.onNext,
  });

  @override
  State<LmsTextLessonPlayer> createState() => _LmsTextLessonPlayerState();
}

class _LmsTextLessonPlayerState extends State<LmsTextLessonPlayer> {
  double _fontSize = 14.5;
  bool _forceDarkPaper = false;
  bool _comfortableWidth = true;
  DateTime _readOpenedAt = DateTime.now();

  @override
  void didUpdateWidget(covariant LmsTextLessonPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lesson['id'] != widget.lesson['id']) {
      _readOpenedAt = DateTime.now();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final paperDark = _forceDarkPaper || p.isDark;
    final paperBg = paperDark ? const Color(0xFF0F172A) : Colors.white;
    final paperFg = paperDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
    final paperMuted = paperDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);

    final rawMd = MathFormatter.cleanMathExpressions(widget.lesson['content']?.toString() ?? '');
    final diagramUrl = LmsPalette.resolveUrl(widget.lesson['diagram_url']?.toString());
    final diagramCaption = widget.lesson['diagram_caption']?.toString() ?? '';
    final takeaways = (widget.lesson['key_takeaways'] as List? ?? []).map((e) => e.toString()).toList();
    final isCompleted = widget.progress['completed'] == true;
    final xpReward = (widget.lesson['xp_reward'] as num?)?.toInt() ?? 100;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: paperBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.border),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: _comfortableWidth ? 900 : 1400),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Reading Header & Font/Mode Toolbar matching Screenshot 4
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.lesson['chapter_title']?.toString() ?? 'Lesson Reading',
                          style: TextStyle(color: p.primary, fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.lesson['title']?.toString() ?? '',
                          style: TextStyle(color: paperFg, fontSize: 22, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.border)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          onPressed: () => setState(() => _fontSize = (_fontSize - 1.5).clamp(12, 22)),
                          child: Text('A-', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                        ),
                        TextButton(
                          onPressed: () => setState(() => _fontSize = 14.5),
                          child: Text('A', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
                        ),
                        TextButton(
                          onPressed: () => setState(() => _fontSize = (_fontSize + 1.5).clamp(12, 22)),
                          child: Text('A+', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                        ),
                        IconButton(
                          tooltip: _forceDarkPaper ? 'Light Reading Mode' : 'Dark Reading Mode',
                          onPressed: () => setState(() => _forceDarkPaper = !_forceDarkPaper),
                          icon: Icon(_forceDarkPaper ? Icons.light_mode_rounded : Icons.dark_mode_rounded, size: 18, color: p.text),
                        ),
                        IconButton(
                          tooltip: _comfortableWidth ? 'Expand Reading Width' : 'Comfortable Width',
                          onPressed: () => setState(() => _comfortableWidth = !_comfortableWidth),
                          icon: Icon(_comfortableWidth ? Icons.open_in_full_rounded : Icons.close_fullscreen_rounded, size: 18, color: p.text),
                        ),
                        if (widget.onDownloadPdf != null && widget.lesson['allow_downloads'] != false)
                          IconButton(
                            tooltip: 'Download Notes PDF',
                            onPressed: widget.onDownloadPdf,
                            icon: Icon(Icons.picture_as_pdf_rounded, size: 18, color: p.primary),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Split textbook content + Diagram side-by-side (stacked on mobile) matching Screenshot 4
              LayoutBuilder(
                builder: (ctx, c) {
                  final wide = c.maxWidth >= 680 && diagramUrl.isNotEmpty;
                  final contentCol = SelectionArea(
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: paperDark ? const Color(0xFF1E293B).withValues(alpha: 0.55) : const Color(0xFFF8FAFF),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: p.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LmsRichContentBody(
                            markdown: rawMd.isNotEmpty ? rawMd : (widget.lesson['summary']?.toString() ?? ''),
                            palette: p,
                            fontSize: _fontSize,
                            textColor: paperFg,
                            mutedColor: paperMuted,
                            surfaceDark: paperDark,
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            children: [
                              if (widget.lesson['allow_notes'] != false)
                                OutlinedButton.icon(
                                  onPressed: () => widget.onHighlightOrNote(
                                    highlightText: widget.lesson['summary']?.toString(),
                                    sectionAnchor: widget.lesson['title']?.toString(),
                                  ),
                                  icon: const Icon(Icons.edit_note_rounded, size: 16),
                                  label: const Text('Attach Note / Highlight Section'),
                                ),
                              if (widget.lesson['allow_bookmarks'] != false)
                                OutlinedButton.icon(
                                  onPressed: widget.onBookmark,
                                  icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                                  label: const Text('Bookmark Lesson'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );

                  final diagramWidget = diagramUrl.isEmpty
                      ? const SizedBox.shrink()
                      : Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: paperDark ? const Color(0xFF1E293B) : Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: p.border),
                          ),
                          child: Column(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: InteractiveViewer(
                                  maxScale: 3.0,
                                  child: Image.network(
                                    diagramUrl,
                                    fit: BoxFit.contain,
                                    errorBuilder: (_, __, ___) => const SizedBox(height: 160, child: Center(child: Icon(Icons.image_outlined))),
                                  ),
                                ),
                              ),
                              if (diagramCaption.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(diagramCaption, textAlign: TextAlign.center, style: TextStyle(color: paperMuted, fontSize: 11.5, fontWeight: FontWeight.w600)),
                              ],
                            ],
                          ),
                        );

                  if (!wide) {
                    return Column(
                      children: [
                        contentCol,
                        if (diagramUrl.isNotEmpty) ...[const SizedBox(height: 12), diagramWidget],
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 3, child: contentCol),
                      const SizedBox(width: 14),
                      Expanded(flex: 2, child: diagramWidget),
                    ],
                  );
                },
              ),
              if (takeaways.isNotEmpty) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: paperDark ? const Color(0xFF064E3B).withValues(alpha: 0.4) : const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: p.success.withValues(alpha: 0.35)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.check_circle_rounded, color: p.success, size: 19),
                          const SizedBox(width: 8),
                          Text('Key Takeaways', style: TextStyle(color: paperFg, fontWeight: FontWeight.w800, fontSize: 15)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ...takeaways.map(
                        (tk) => Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('•  ', style: TextStyle(color: p.success, fontWeight: FontWeight.w800)),
                              Expanded(child: Text(tk, style: TextStyle(color: paperFg, fontSize: _fontSize - 0.5, height: 1.4))),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              // Bottom Navigation & Mark as Complete Bar matching Screenshot 4
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: widget.onPrevious,
                    icon: const Icon(Icons.arrow_back_rounded, size: 16),
                    label: const Text('Previous Lesson'),
                  ),
                  ElevatedButton.icon(
                    onPressed: isCompleted
                        ? null
                        : () {
                            final readElapsed = DateTime.now().difference(_readOpenedAt).inSeconds.clamp(1, 3600);
                            widget.onSaveProgress(scrollPct: 100, timeDeltaSec: readElapsed, markComplete: true);
                          },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isCompleted ? p.success : p.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: Text(
                      isCompleted ? 'Completed ✓' : 'Mark as Complete  +$xpReward XP',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: widget.onNext,
                    icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                    label: const Text('Next Lesson'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// 3. OTHER FORMAT PLAYERS (PDF, Audio, Presentation Slides, Image Gallery, Interactive)
// =============================================================================
class LmsPdfOrSlideOrAudioPlayer extends StatefulWidget {
  final Map<String, dynamic> lesson;
  final Map<String, dynamic> progress;
  final ProgressSaveCallback onSaveProgress;
  final VoidCallback onDownload;

  const LmsPdfOrSlideOrAudioPlayer({
    super.key,
    required this.lesson,
    required this.progress,
    required this.onSaveProgress,
    required this.onDownload,
  });

  @override
  State<LmsPdfOrSlideOrAudioPlayer> createState() => _LmsPdfOrSlideOrAudioPlayerState();
}

class _LmsPdfOrSlideOrAudioPlayerState extends State<LmsPdfOrSlideOrAudioPlayer> {
  int _slideIdx = 0;
  int _audioPos = 0;
  int _audioDurationSec = 600;
  bool _audioPlaying = false;
  double _audioSpeed = 1.0;
  Timer? _audioTimer;
  DateTime _openedAt = DateTime.now();
  final TextEditingController _interactiveAnswerCtrl = TextEditingController();
  String? _interactiveFeedback;
  int? _interactiveSelectedIdx;
  bool _flashcardFlipped = false;
  final Map<String, String> _interactiveMatchAnswers = {};
  String? _pdfViewId;
  String? _audioViewId;

  @override
  void initState() {
    super.initState();
    _initViews();
  }

  @override
  void didUpdateWidget(covariant LmsPdfOrSlideOrAudioPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lesson['id'] != widget.lesson['id']) {
      _audioTimer?.cancel();
      _audioPlaying = false;
      _interactiveAnswerCtrl.clear();
      _interactiveFeedback = null;
      _interactiveSelectedIdx = null;
      _flashcardFlipped = false;
      _interactiveMatchAnswers.clear();
      _initViews();
    }
  }

  void _initViews() {
    if (_audioViewId != null) {
      disposeWebAudio(_audioViewId!);
      _audioViewId = null;
    }
    _openedAt = DateTime.now();
    _slideIdx = (widget.progress['last_slide'] as num?)?.toInt() ?? 0;
    _audioDurationSec = ((widget.lesson['media_duration_seconds'] as num?)?.toInt() ?? 600).clamp(15, 36000);
    _audioPos = ((widget.progress['last_position_seconds'] as num?)?.toInt() ?? 0).clamp(0, _audioDurationSec);
    final ltype = (widget.lesson['lesson_type']?.toString() ?? 'pdf').toLowerCase();
    final url = LmsPalette.resolveUrl(widget.lesson['media_url']?.toString());
    if (LmsApiService.supportsEmbeddedWebMedia && ltype == 'pdf' && url.isNotEmpty) {
      final id = 'lms-pdf-${widget.lesson['id']}-${DateTime.now().millisecondsSinceEpoch}';
      registerDigitalPdfView(id, url);
      _pdfViewId = id;
    } else {
      _pdfViewId = null;
    }
    if (LmsApiService.supportsEmbeddedWebMedia && ltype == 'audio' && url.isNotEmpty) {
      final id = 'lms-audio-${widget.lesson['id']}-${DateTime.now().millisecondsSinceEpoch}';
      registerDigitalAudioView(
        id,
        url,
        onDurationLoaded: (dur) {
          if (mounted && dur >= 5) setState(() => _audioDurationSec = dur);
        },
        onTimeUpdate: (pos) {
          if (mounted) setState(() => _audioPos = pos.round().clamp(0, _audioDurationSec));
        },
        onPlay: () {
          if (mounted) setState(() => _audioPlaying = true);
        },
        onPause: () {
          if (mounted) setState(() => _audioPlaying = false);
        },
        onEnded: () {
          if (mounted) setState(() => _audioPlaying = false);
        },
      );
      _audioViewId = id;
    } else {
      _audioViewId = null;
    }
  }

  void _toggleAudioFallback() {
    setState(() => _audioPlaying = !_audioPlaying);
    _audioTimer?.cancel();
    if (_audioPlaying) {
      if (_audioViewId != null) playWebAudio(_audioViewId!);
      _audioTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || !_audioPlaying) return;
        setState(() {
          _audioPos = (_audioPos + _audioSpeed.round().clamp(1, 3)).clamp(0, _audioDurationSec);
          if (_audioPos >= _audioDurationSec) {
            _audioPlaying = false;
            _audioTimer?.cancel();
          }
        });
      });
    } else {
      if (_audioViewId != null) pauseWebAudio(_audioViewId!);
    }
  }

  @override
  void dispose() {
    _audioTimer?.cancel();
    if (_audioViewId != null) {
      disposeWebAudio(_audioViewId!);
    }
    _interactiveAnswerCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final ltype = (widget.lesson['lesson_type']?.toString() ?? 'pdf').toLowerCase();
    final isCompleted = widget.progress['completed'] == true;
    final xp = (widget.lesson['xp_reward'] as num?)?.toInt() ?? 100;

    if (ltype == 'presentation') {
      final slides = (widget.lesson['slides_json'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      final idx = slides.isEmpty ? 0 : _slideIdx.clamp(0, slides.length - 1);
      final slide = slides.isNotEmpty ? slides[idx] : {'title': widget.lesson['title'], 'bullets': [widget.lesson['summary']]};
      final bullets = (slide['bullets'] as List? ?? []).map((e) => e.toString()).toList();
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                  child: Text('Presentation Slide ${idx + 1} of ${slides.isEmpty ? 1 : slides.length}', style: TextStyle(color: p.primary, fontWeight: FontWeight.w700, fontSize: 12)),
                ),
                const Spacer(),
                if (widget.lesson['allow_downloads'] != false)
                  TextButton.icon(onPressed: widget.onDownload, icon: const Icon(Icons.download_rounded, size: 16), label: const Text('Download Slides PDF')),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(gradient: p.heroBannerGradient, borderRadius: BorderRadius.circular(16)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(slide['title']?.toString() ?? '', style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 14),
                  ...bullets.map((b) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            const Icon(Icons.check_circle_rounded, color: Color(0xFF34D399), size: 18),
                            const SizedBox(width: 10),
                            Expanded(child: Text(b, style: const TextStyle(color: Colors.white, fontSize: 15))),
                          ],
                        ),
                      )),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                OutlinedButton(
                  onPressed: idx > 0 ? () => setState(() => _slideIdx = idx - 1) : null,
                  child: const Text('← Previous Slide'),
                ),
                ElevatedButton(
                  onPressed: isCompleted ? null : () => widget.onSaveProgress(lastSlide: idx, scrollPct: 100, markComplete: true),
                  style: ElevatedButton.styleFrom(backgroundColor: isCompleted ? p.success : p.primary, foregroundColor: Colors.white),
                  child: Text(isCompleted ? 'Completed ✓' : 'Complete Deck (+$xp XP)'),
                ),
                OutlinedButton(
                  onPressed: idx < slides.length - 1
                      ? () {
                          setState(() => _slideIdx = idx + 1);
                          widget.onSaveProgress(lastSlide: idx + 1, scrollPct: ((idx + 2) / slides.length) * 100);
                        }
                      : null,
                  child: const Text('Next Slide →'),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (ltype == 'image') {
      final imgs = (widget.lesson['images_json'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      final idx = imgs.isEmpty ? 0 : _slideIdx.clamp(0, imgs.length - 1);
      final imgUrl = LmsPalette.resolveUrl(imgs.isNotEmpty ? imgs[idx]['url']?.toString() : widget.lesson['media_url']?.toString());
      final cap = imgs.isNotEmpty ? imgs[idx]['caption']?.toString() : widget.lesson['diagram_caption']?.toString();
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
        child: Column(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                height: 360,
                width: double.infinity,
                child: InteractiveViewer(
                  maxScale: 4,
                  child: imgUrl.isEmpty
                      ? Center(child: Icon(Icons.image_not_supported_outlined, size: 48, color: p.textMuted))
                      : Image.network(
                          imgUrl,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.broken_image_outlined, size: 42, color: p.textMuted),
                                const SizedBox(height: 8),
                                Text('Unable to load image', style: TextStyle(color: p.textMuted)),
                              ],
                            ),
                          ),
                        ),
                ),
              ),
            ),
            if (cap != null) ...[
              const SizedBox(height: 8),
              Text(cap, style: TextStyle(color: p.text, fontWeight: FontWeight.w600)),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (imgs.length > 1)
                  OutlinedButton(onPressed: idx > 0 ? () => setState(() => _slideIdx = idx - 1) : null, child: const Text('Prev Image')),
                ElevatedButton(
                  onPressed: isCompleted ? null : () => widget.onSaveProgress(scrollPct: 100, markComplete: true),
                  style: ElevatedButton.styleFrom(backgroundColor: isCompleted ? p.success : p.primary, foregroundColor: Colors.white),
                  child: Text(isCompleted ? 'Completed ✓' : 'Mark Gallery Complete (+$xp XP)'),
                ),
                if (imgs.length > 1)
                  OutlinedButton(onPressed: idx < imgs.length - 1 ? () => setState(() => _slideIdx = idx + 1) : null, child: const Text('Next Image')),
              ],
            ),
          ],
        ),
      );
    }

    if (ltype == 'audio') {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(gradient: p.primaryGradient, borderRadius: BorderRadius.circular(14)),
                  child: const Icon(Icons.headphones_rounded, color: Colors.white, size: 28),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.lesson['title']?.toString() ?? 'Audio Lesson', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 17)),
                      Text(widget.lesson['summary']?.toString() ?? '', style: TextStyle(color: p.textMuted, fontSize: 13)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_audioViewId != null)
              SizedBox(height: 68, child: HtmlElementView(viewType: _audioViewId!))
            else
              Row(
                children: [
                  IconButton.filled(
                    onPressed: _toggleAudioFallback,
                    icon: Icon(_audioPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                  ),
                  Expanded(
                    child: Slider(
                      value: _audioPos.toDouble().clamp(0, _audioDurationSec.toDouble()),
                      max: _audioDurationSec.toDouble(),
                      onChanged: (v) {
                        final sec = v.round();
                        setState(() => _audioPos = sec);
                        if (_audioViewId != null) seekWebAudio(_audioViewId!, sec.toDouble());
                      },
                    ),
                  ),
                  Text(
                    '${LmsPalette.formatSecondsClock(_audioPos)} / ${LmsPalette.formatSecondsClock(_audioDurationSec)}',
                    style: TextStyle(color: p.textMuted, fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 8),
                  DropdownButton<double>(
                    value: _audioSpeed,
                    items: [0.75, 1.0, 1.25, 1.5, 2.0].map((s) => DropdownMenuItem(value: s, child: Text('${s}x'))).toList(),
                    onChanged: (s) {
                      final spd = s ?? 1.0;
                      setState(() => _audioSpeed = spd);
                      if (_audioViewId != null) setAudioSpeedWeb(_audioViewId!, spd);
                    },
                  ),
                ],
              ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: isCompleted
                  ? null
                  : () {
                      final elapsed = DateTime.now().difference(_openedAt).inSeconds.clamp(1, 3600);
                      final effPos = _audioPos > 0 ? _audioPos : elapsed.clamp(0, _audioDurationSec);
                      widget.onSaveProgress(positionSec: effPos, timeDeltaSec: elapsed, markComplete: true);
                    },
              style: ElevatedButton.styleFrom(backgroundColor: isCompleted ? p.success : p.primary, foregroundColor: Colors.white),
              icon: const Icon(Icons.check_rounded),
              label: Text(isCompleted ? 'Audio Completed ✓' : 'Complete Audio Lesson (+$xp XP)'),
            ),
          ],
        ),
      );
    }

    if (ltype == 'interactive') {
      final cfg = Map<String, dynamic>.from(widget.lesson['interactive_config'] as Map? ?? {});
      final blocks = (cfg['blocks'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      final options = (cfg['options'] as List? ?? []).map((e) => e.toString()).toList();
      final pairs = (cfg['pairs'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      final expected = cfg['expected_answer']?.toString().trim() ?? '';
      final frontText = cfg['front']?.toString() ?? '';
      final backText = cfg['back']?.toString() ?? '';
      final elapsed = DateTime.now().difference(_openedAt).inSeconds.clamp(1, 3600);

      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.science_rounded, color: p.primary),
                const SizedBox(width: 8),
                Text('Interactive Learning Activity', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 17)),
              ],
            ),
            const SizedBox(height: 10),
            Text(cfg['prompt']?.toString() ?? widget.lesson['summary']?.toString() ?? '', style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w600)),
            if (cfg['hint'] != null && cfg['hint'].toString().trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('Hint: ${cfg['hint']}', style: TextStyle(color: p.textMuted, fontSize: 13)),
            ],
            if (frontText.isNotEmpty || backText.isNotEmpty) ...[
              const SizedBox(height: 12),
              InkWell(
                onTap: () => setState(() => _flashcardFlipped = !_flashcardFlipped),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: _flashcardFlipped ? null : p.primaryGradient,
                    color: _flashcardFlipped ? p.surfaceAlt : null,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: p.primary.withValues(alpha: 0.35)),
                  ),
                  child: Column(
                    children: [
                      Text(
                        _flashcardFlipped ? (backText.isNotEmpty ? backText : frontText) : frontText,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: _flashcardFlipped ? p.text : Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Tap card to flip',
                        style: TextStyle(color: _flashcardFlipped ? p.textMuted : Colors.white70, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (blocks.isNotEmpty) ...[
              const SizedBox(height: 12),
              ...blocks.map((blk) => Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.border)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (blk['title'] != null) Text(blk['title'].toString(), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                        if (blk['content'] != null) Text(blk['content'].toString(), style: TextStyle(color: p.textMuted, fontSize: 13)),
                      ],
                    ),
                  )),
            ],
            if (pairs.isNotEmpty) ...[
              const SizedBox(height: 12),
              ...pairs.asMap().entries.map((e) {
                final left = e.value['left']?.toString() ?? '';
                final rights = pairs.map((pr) => pr['right']?.toString() ?? '').where((r) => r.isNotEmpty).toSet().toList();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(child: Text(left, style: TextStyle(color: p.text, fontWeight: FontWeight.w600))),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: ValueKey('imatch_${left}_${_interactiveMatchAnswers[left] ?? ''}'),
                          initialValue: _interactiveMatchAnswers[left],
                          isExpanded: true,
                          items: rights.map((r) => DropdownMenuItem(value: r, child: Text(r, overflow: TextOverflow.ellipsis))).toList(),
                          onChanged: (v) => setState(() {
                            if (v != null) _interactiveMatchAnswers[left] = v;
                          }),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: 'Select match',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 8),
              ElevatedButton(
                onPressed: isCompleted
                    ? null
                    : () async {
                        final allCorrect = pairs.every((pr) => (_interactiveMatchAnswers[pr['left']?.toString() ?? ''] ?? '').toLowerCase() == (pr['right']?.toString() ?? '').toLowerCase());
                        setState(() => _interactiveFeedback = allCorrect ? 'Correct! Great mastery — lesson marked complete.' : 'Some pairs do not match yet. Review and try again.');
                        if (allCorrect) {
                          await widget.onSaveProgress(scrollPct: 100, timeDeltaSec: elapsed, markComplete: true);
                        }
                      },
                style: ElevatedButton.styleFrom(backgroundColor: isCompleted ? p.success : p.primary, foregroundColor: Colors.white),
                child: Text(isCompleted ? 'Completed ✓' : 'Check Pairs & Complete (+$xp XP)'),
              ),
            ] else if (options.isNotEmpty) ...[
              const SizedBox(height: 12),
              RadioGroup<int>(
                groupValue: _interactiveSelectedIdx,
                onChanged: (v) => setState(() => _interactiveSelectedIdx = v),
                child: Column(
                  children: options.asMap().entries.map((entry) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: RadioListTile<int>(
                          value: entry.key,
                          title: Text(entry.value, style: TextStyle(color: p.text, fontSize: 14)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: p.border)),
                        ),
                      )).toList(),
                ),
              ),
              ElevatedButton(
                onPressed: isCompleted || _interactiveSelectedIdx == null
                    ? null
                    : () async {
                        final chosen = options[_interactiveSelectedIdx!].trim().toLowerCase();
                        final ok = expected.isEmpty || chosen == expected.toLowerCase();
                        setState(() => _interactiveFeedback = ok ? 'Correct! Great mastery — lesson marked complete.' : 'Not quite. Hint: ${cfg['hint'] ?? ''}');
                        if (ok) {
                          await widget.onSaveProgress(scrollPct: 100, timeDeltaSec: elapsed, markComplete: true);
                        }
                      },
                style: ElevatedButton.styleFrom(backgroundColor: isCompleted ? p.success : p.primary, foregroundColor: Colors.white),
                child: Text(isCompleted ? 'Completed ✓' : 'Verify & Complete (+$xp XP)'),
              ),
            ] else if (expected.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _interactiveAnswerCtrl,
                      decoration: InputDecoration(
                        labelText: 'Your Answer${cfg['unit'] != null && cfg['unit'].toString().isNotEmpty ? ' (${cfg['unit']})' : ''}',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: isCompleted
                        ? null
                        : () async {
                            final ok = _interactiveAnswerCtrl.text.trim().toLowerCase() == expected.toLowerCase();
                            setState(() => _interactiveFeedback = ok ? 'Correct! Great mastery — lesson marked complete.' : 'Not quite. Hint: ${cfg['hint'] ?? ''}');
                            if (ok) {
                              await widget.onSaveProgress(scrollPct: 100, timeDeltaSec: elapsed, markComplete: true);
                            }
                          },
                    style: ElevatedButton.styleFrom(backgroundColor: isCompleted ? p.success : p.primary, foregroundColor: Colors.white),
                    child: Text(isCompleted ? 'Completed ✓' : 'Verify & Complete'),
                  ),
                ],
              ),
            ] else ...[
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: isCompleted ? null : () => widget.onSaveProgress(scrollPct: 100, timeDeltaSec: elapsed, markComplete: true),
                style: ElevatedButton.styleFrom(backgroundColor: isCompleted ? p.success : p.primary, foregroundColor: Colors.white),
                icon: const Icon(Icons.check_rounded),
                label: Text(isCompleted ? 'Completed ✓' : 'Mark Activity Complete (+$xp XP)'),
              ),
            ],
            if (_interactiveFeedback != null) ...[
              const SizedBox(height: 10),
              Text(_interactiveFeedback!, style: TextStyle(color: _interactiveFeedback!.startsWith('Correct') ? p.success : p.warning, fontWeight: FontWeight.w700)),
            ],
          ],
        ),
      );
    }

    // Default PDF Reader
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.picture_as_pdf_rounded, color: p.danger),
              const SizedBox(width: 8),
              Expanded(child: Text(widget.lesson['title']?.toString() ?? 'PDF Lesson', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16))),
              if (widget.lesson['allow_downloads'] != false)
                OutlinedButton.icon(onPressed: widget.onDownload, icon: const Icon(Icons.download_rounded, size: 16), label: const Text('Download PDF')),
            ],
          ),
          const SizedBox(height: 12),
          if (_pdfViewId != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(height: 460, width: double.infinity, child: HtmlElementView(viewType: _pdfViewId!)),
            )
          else
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(12)),
              child: Column(
                children: [
                  Text(widget.lesson['summary']?.toString() ?? 'Download and read this PDF document.', style: TextStyle(color: p.text)),
                  if (widget.lesson['allow_downloads'] != false) ...[
                    const SizedBox(height: 10),
                    ElevatedButton.icon(onPressed: widget.onDownload, icon: const Icon(Icons.open_in_new_rounded), label: const Text('Open / Download PDF')),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton.icon(
              onPressed: isCompleted
                  ? null
                  : () {
                      final elapsed = DateTime.now().difference(_openedAt).inSeconds.clamp(1, 3600);
                      widget.onSaveProgress(lastPage: 1, scrollPct: 100, timeDeltaSec: elapsed, markComplete: true);
                    },
              style: ElevatedButton.styleFrom(backgroundColor: isCompleted ? p.success : p.primary, foregroundColor: Colors.white),
              icon: const Icon(Icons.check_rounded),
              label: Text(isCompleted ? 'PDF Completed ✓' : 'Mark PDF Read (+$xp XP)'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shared Enterprise Rich Lesson Content Renderer used identically across
/// both Student Text Lesson Reader and LMS Studio Live Student Preview.
class LmsRichContentBody extends StatelessWidget {
  final String markdown;
  final LmsPalette palette;
  final double fontSize;
  final Color? textColor;
  final Color? mutedColor;
  final bool? surfaceDark;

  const LmsRichContentBody({
    super.key,
    required this.markdown,
    required this.palette,
    this.fontSize = 15.0,
    this.textColor,
    this.mutedColor,
    this.surfaceDark,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final fg = textColor ?? p.text;
    final muted = mutedColor ?? p.textMuted;
    final isDarkPaper = surfaceDark ?? p.isDark;
    final cleanSrc = markdown.trim();
    if (cleanSrc.isEmpty) {
      return Text('No lesson content yet.', style: TextStyle(color: muted, fontSize: fontSize));
    }

    final blocks = _parseRichBlocks(cleanSrc);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: blocks.map((blk) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: _buildBlockWidget(context, blk, p, fg, muted, isDarkPaper),
      )).toList(),
    );
  }

  List<_RichBlock> _parseRichBlocks(String src) {
    final lines = src.replaceAll('\r\n', '\n').split('\n');
    final out = <_RichBlock>[];
    final mdBuf = StringBuffer();

    void flushMd() {
      final text = mdBuf.toString().trim();
      if (text.isNotEmpty) {
        out.add(_RichBlock(type: _RichBlockType.markdown, content: text));
      }
      mdBuf.clear();
    }

    int i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();

      // 1. Fenced Code Block (```lang ... ```)
      if (trimmed.startsWith('```')) {
        flushMd();
        final lang = trimmed.substring(3).trim();
        final codeBuf = StringBuffer();
        i++;
        while (i < lines.length && !lines[i].trim().startsWith('```')) {
          if (codeBuf.isNotEmpty) codeBuf.writeln();
          codeBuf.write(lines[i]);
          i++;
        }
        out.add(_RichBlock(type: _RichBlockType.code, content: codeBuf.toString(), meta: lang.isEmpty ? 'code' : lang));
        i++;
        continue;
      }

      // 2. Display Math Equation Block ($$ ... $$)
      if (trimmed.startsWith(r'$$')) {
        flushMd();
        if (trimmed.length > 4 && trimmed.endsWith(r'$$')) {
          out.add(_RichBlock(type: _RichBlockType.equation, content: trimmed.substring(2, trimmed.length - 2).trim()));
          i++;
          continue;
        }
        final eqBuf = StringBuffer();
        final firstRest = trimmed.substring(2).trim();
        if (firstRest.isNotEmpty) eqBuf.write(firstRest);
        i++;
        while (i < lines.length && !lines[i].trim().endsWith(r'$$')) {
          if (eqBuf.isNotEmpty) eqBuf.write(' ');
          eqBuf.write(lines[i].trim());
          i++;
        }
        if (i < lines.length) {
          final tail = lines[i].trim();
          final beforeEnd = tail.substring(0, tail.length - 2).trim();
          if (beforeEnd.isNotEmpty) eqBuf.write(' $beforeEnd');
          i++;
        }
        out.add(_RichBlock(type: _RichBlockType.equation, content: eqBuf.toString().trim()));
        continue;
      }

      // 3. Markdown Table (| col | col | followed by |---|---|)
      if (trimmed.startsWith('|') && trimmed.contains('|', 1) && i + 1 < lines.length && RegExp(r'^\|[\s:|-]+\|').hasMatch(lines[i + 1].trim())) {
        flushMd();
        final tLines = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('|')) {
          tLines.add(lines[i].trim());
          i++;
        }
        out.add(_RichBlock(type: _RichBlockType.table, content: tLines.join('\n')));
        continue;
      }

      // 4. Standalone Image (![caption](url))
      final imgMatch = RegExp(r'^!\[([^\]]*)\]\(([^)]+)\)$').firstMatch(trimmed);
      if (imgMatch != null) {
        flushMd();
        out.add(_RichBlock(
          type: _RichBlockType.image,
          content: imgMatch.group(2)!.trim(),
          meta: imgMatch.group(1)!.trim(),
        ));
        i++;
        continue;
      }

      // 5. Blockquote / Callout (> ...)
      if (trimmed.startsWith('>')) {
        flushMd();
        final qLines = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('>')) {
          qLines.add(lines[i].trim().replaceFirst(RegExp(r'^>\s?'), ''));
          i++;
        }
        out.add(_RichBlock(type: _RichBlockType.callout, content: qLines.join('\n')));
        continue;
      }

      mdBuf.writeln(line);
      i++;
    }
    flushMd();
    return out;
  }

  Widget _buildBlockWidget(
    BuildContext context,
    _RichBlock blk,
    LmsPalette p,
    Color fg,
    Color muted,
    bool isDarkPaper,
  ) {
    switch (blk.type) {
      case _RichBlockType.code:
        final lang = (blk.meta ?? 'code').toUpperCase();
        return Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.primary.withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(13)),
                  border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
                ),
                child: Row(
                  children: [
                    Container(width: 8, height: 8, decoration: const BoxDecoration(color: Color(0xFFEF4444), shape: BoxShape.circle)),
                    const SizedBox(width: 6),
                    Container(width: 8, height: 8, decoration: const BoxDecoration(color: Color(0xFFF59E0B), shape: BoxShape.circle)),
                    const SizedBox(width: 6),
                    Container(width: 8, height: 8, decoration: const BoxDecoration(color: Color(0xFF10B981), shape: BoxShape.circle)),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(6)),
                      child: Text(lang, style: const TextStyle(color: Color(0xFF93C5FD), fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.5)),
                    ),
                    const Spacer(),
                    InkWell(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: blk.content));
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code copied to clipboard'), duration: Duration(seconds: 1)));
                      },
                      borderRadius: BorderRadius.circular(6),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.copy_rounded, size: 13, color: Color(0xFFCBD5E1)),
                            SizedBox(width: 4),
                            Text('Copy', style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11, fontWeight: FontWeight.w700)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.all(14),
                child: SelectableText(
                  blk.content,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    height: 1.55,
                    color: Color(0xFFE2E8F0),
                  ),
                ),
              ),
            ],
          ),
        );

      case _RichBlockType.equation:
        final formatted = MathFormatter.cleanMathExpressions(blk.content);
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            color: p.primary.withValues(alpha: isDarkPaper ? 0.14 : 0.06),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.primary.withValues(alpha: 0.28)),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(7)),
                child: Text('fx', style: TextStyle(color: p.primary, fontWeight: FontWeight.w900, fontSize: 12, fontStyle: FontStyle.italic)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: SelectableText(
                  formatted,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: fg, fontSize: fontSize + 2, fontWeight: FontWeight.w800, letterSpacing: 0.4),
                ),
              ),
            ],
          ),
        );

      case _RichBlockType.table:
        final rawRows = blk.content.split('\n');
        List<String> splitRow(String r) {
          var s = r.trim();
          if (s.startsWith('|')) s = s.substring(1);
          if (s.endsWith('|')) s = s.substring(0, s.length - 1);
          return s.split('|').map((c) => c.trim()).toList();
        }
        final headers = splitRow(rawRows.first);
        final dataRows = rawRows.length > 2 ? rawRows.sublist(2).map(splitRow).toList() : <List<String>>[];
        return Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: isDarkPaper ? const Color(0xFF1E293B) : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ResizableDataTable(
              headingRowColor: WidgetStatePropertyAll(p.primary.withValues(alpha: isDarkPaper ? 0.22 : 0.08)),
              dataRowColor: WidgetStateProperty.resolveWith((states) => null),
              dividerThickness: 0.8,
              horizontalMargin: 16,
              columnSpacing: 24,
              columns: headers
                  .map((h) => DataColumn(label: Text(MathFormatter.cleanMathExpressions(h), style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: fontSize - 1))))
                  .toList(),
              rows: dataRows.map((row) {
                return DataRow(
                  cells: List.generate(
                    headers.length,
                    (ci) => DataCell(
                      Text(
                        ci < row.length ? MathFormatter.cleanMathExpressions(row[ci]) : '',
                        style: TextStyle(color: fg, fontSize: fontSize - 1.5, height: 1.4),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        );

      case _RichBlockType.image:
        final resolved = LmsPalette.resolveUrl(blk.content);
        final caption = blk.meta ?? '';
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: isDarkPaper ? const Color(0xFF1E293B) : p.surfaceAlt,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.border),
          ),
          child: Column(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: InteractiveViewer(
                    maxScale: 3.0,
                    child: Image.network(
                      resolved,
                      fit: BoxFit.contain,
                      width: double.infinity,
                      errorBuilder: (_, __, ___) => SizedBox(
                        height: 120,
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.broken_image_outlined, color: muted, size: 28),
                              const SizedBox(height: 6),
                              Text('Image could not be loaded ($resolved)', style: TextStyle(color: muted, fontSize: 11.5), textAlign: TextAlign.center),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (caption.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(caption, textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
        );

      case _RichBlockType.callout:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: p.accent.withValues(alpha: isDarkPaper ? 0.14 : 0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border(left: BorderSide(color: p.accent, width: 4)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lightbulb_rounded, color: p.accent, size: 19),
              const SizedBox(width: 10),
              Expanded(
                child: MarkdownBody(
                  data: MathFormatter.cleanMathExpressions(blk.content),
                  styleSheet: MarkdownStyleSheet(
                    p: TextStyle(color: fg, fontSize: fontSize - 0.5, height: 1.5, fontWeight: FontWeight.w500),
                    strong: TextStyle(color: fg, fontWeight: FontWeight.w800),
                    listBullet: TextStyle(color: p.accent, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        );

      case _RichBlockType.markdown:
        return MarkdownBody(
          data: MathFormatter.cleanMathExpressions(blk.content),
          styleSheet: MarkdownStyleSheet(
            p: TextStyle(color: fg, fontSize: fontSize, height: 1.6),
            h1: TextStyle(color: fg, fontSize: fontSize + 7, fontWeight: FontWeight.w900, height: 1.3),
            h2: TextStyle(color: fg, fontSize: fontSize + 4.5, fontWeight: FontWeight.w800, height: 1.35),
            h3: TextStyle(color: p.primary, fontSize: fontSize + 2, fontWeight: FontWeight.w800, height: 1.35),
            strong: TextStyle(color: fg, fontWeight: FontWeight.w800),
            em: TextStyle(color: fg, fontStyle: FontStyle.italic),
            listBullet: TextStyle(color: p.primary, fontSize: fontSize, fontWeight: FontWeight.w700),
            code: TextStyle(color: p.primary, backgroundColor: p.primary.withValues(alpha: 0.1), fontFamily: 'monospace', fontSize: fontSize - 1.5),
            horizontalRuleDecoration: BoxDecoration(border: Border(top: BorderSide(color: p.border, width: 1.2))),
            a: TextStyle(color: p.primary, decoration: TextDecoration.underline, fontWeight: FontWeight.w700),
          ),
        );
    }
  }
}

enum _RichBlockType { markdown, code, equation, table, image, callout }

class _RichBlock {
  final _RichBlockType type;
  final String content;
  final String? meta;
  const _RichBlock({required this.type, required this.content, this.meta});
}
