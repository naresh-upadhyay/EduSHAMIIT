// ignore_for_file: avoid_web_libraries_in_flutter
import 'dart:async';
import 'dart:html' as html;
import 'dart:js' as js;
import 'dart:math' as math;
import 'package:livekit_client/livekit_client.dart' as lk;
import '../models/broadcast_models.dart';

class WhiteboardStreamBridge {
  static html.CanvasElement? _canvas;
  static Timer? _keepAliveTimer;
  static String _lastTheme = 'chalkboard';
  static List<StudioWhiteboardStroke> _lastStrokes = const [];
  static StudioWhiteboardStroke? _lastActiveStroke;
  static String _lastBadgeLabel = 'EDUSHAMIIT LIVE WHITEBOARD';

  static Future<lk.LocalVideoTrack?> createVideoTrack({
    required String boardTheme,
    required List<StudioWhiteboardStroke> strokes,
    StudioWhiteboardStroke? activeStroke,
    String? badgeLabel,
  }) async {
    _lastTheme = boardTheme;
    _lastStrokes = List<StudioWhiteboardStroke>.from(strokes);
    _lastActiveStroke = activeStroke;
    if (badgeLabel != null && badgeLabel.isNotEmpty) {
      _lastBadgeLabel = badgeLabel;
    }

    await stopCapture();

    final canvas = html.CanvasElement(width: 1280, height: 720);
    _canvas = canvas;
    js.context['__shamiitWhiteboardCanvas'] = canvas;

    _paintCanvas(
      canvas,
      boardTheme: _lastTheme,
      strokes: _lastStrokes,
      activeStroke: _lastActiveStroke,
      badgeLabel: _lastBadgeLabel,
    );

    _keepAliveTimer?.cancel();
    _keepAliveTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      final c = _canvas;
      if (c != null) {
        _paintCanvas(
          c,
          boardTheme: _lastTheme,
          strokes: _lastStrokes,
          activeStroke: _lastActiveStroke,
          badgeLabel: _lastBadgeLabel,
        );
      }
    });

    js.context.callMethod('eval', [
      '''
      (function() {
        var md = navigator && navigator.mediaDevices;
        if (!md) return;
        window.__shamiitOrigGetDisplayMedia = md.getDisplayMedia ? md.getDisplayMedia.bind(md) : null;
        md.getDisplayMedia = function() {
          var c = window.__shamiitWhiteboardCanvas;
          if (!c) return Promise.reject(new Error('Whiteboard canvas not ready'));
          var stream = c.captureStream(15);
          window.__shamiitWhiteboardStream = stream;
          return Promise.resolve(stream);
        };
      })();
      '''
    ]);

    try {
      return await lk.LocalVideoTrack.createScreenShareTrack(
        const lk.ScreenShareCaptureOptions(
          captureScreenAudio: false,
          params: lk.VideoParametersPresets.screenShareH1080FPS30,
        ),
      );
    } finally {
      js.context.callMethod('eval', [
        '''
        (function() {
          var md = navigator && navigator.mediaDevices;
          if (md && window.__shamiitOrigGetDisplayMedia !== undefined) {
            md.getDisplayMedia = window.__shamiitOrigGetDisplayMedia;
            delete window.__shamiitOrigGetDisplayMedia;
          }
        })();
        '''
      ]);
    }
  }

  static void renderFrame({
    required String boardTheme,
    required List<StudioWhiteboardStroke> strokes,
    StudioWhiteboardStroke? activeStroke,
    String? badgeLabel,
  }) {
    _lastTheme = boardTheme;
    _lastStrokes = List<StudioWhiteboardStroke>.from(strokes);
    _lastActiveStroke = activeStroke;
    if (badgeLabel != null && badgeLabel.isNotEmpty) {
      _lastBadgeLabel = badgeLabel;
    }
    final c = _canvas;
    if (c == null) return;
    _paintCanvas(
      c,
      boardTheme: _lastTheme,
      strokes: _lastStrokes,
      activeStroke: _lastActiveStroke,
      badgeLabel: _lastBadgeLabel,
    );
  }

  static Future<void> stopCapture() async {
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
    _canvas = null;
    try {
      js.context.callMethod('eval', [
        '''
        (function() {
          try {
            if (window.__shamiitWhiteboardStream) {
              window.__shamiitWhiteboardStream.getTracks().forEach(function(t) { t.stop(); });
              delete window.__shamiitWhiteboardStream;
            }
            delete window.__shamiitWhiteboardCanvas;
          } catch (_) {}
        })();
        '''
      ]);
    } catch (_) {}
  }

  static void _paintCanvas(
    html.CanvasElement canvas, {
    required String boardTheme,
    required List<StudioWhiteboardStroke> strokes,
    StudioWhiteboardStroke? activeStroke,
    required String badgeLabel,
  }) {
    final ctx = canvas.context2D;
    final w = (canvas.width ?? 1280).toDouble();
    final h = (canvas.height ?? 720).toDouble();

    final isLight = boardTheme == 'light' || boardTheme == 'grid';
    final bgHex = boardTheme == 'light'
        ? '#FFFFFF'
        : (boardTheme == 'grid' ? '#F8FAFC' : '#0F172A');
    ctx.fillStyle = bgHex;
    ctx.fillRect(0, 0, w, h);

    if (boardTheme == 'grid') {
      ctx.strokeStyle = 'rgba(148, 163, 184, 0.25)';
      ctx.lineWidth = 1;
      for (double x = 0; x < w; x += 40) {
        ctx.beginPath();
        ctx.moveTo(x, 0);
        ctx.lineTo(x, h);
        ctx.stroke();
      }
      for (double y = 0; y < h; y += 40) {
        ctx.beginPath();
        ctx.moveTo(0, y);
        ctx.lineTo(w, y);
        ctx.stroke();
      }
    }

    final allStrokes = <StudioWhiteboardStroke>[
      ...strokes,
      if (activeStroke != null) activeStroke,
    ];

    for (final s in allStrokes) {
      if (s.points.isEmpty) continue;
      ctx.save();
      ctx.lineCap = 'round';
      ctx.lineJoin = 'round';

      late final String strokeCss;
      if (s.tool == 'eraser') {
        strokeCss = bgHex;
        ctx.lineWidth = math.max(18.0, s.strokeWidth * 4.5);
      } else if (s.tool == 'highlighter') {
        strokeCss = _cssRgba(s.colorValue, 0.42);
        ctx.lineWidth = math.max(14.0, s.strokeWidth * 3.8);
      } else {
        strokeCss = _cssRgba(s.colorValue, 1.0);
        ctx.lineWidth = math.max(2.0, s.strokeWidth * 1.4);
      }
      ctx.strokeStyle = strokeCss;
      ctx.fillStyle = strokeCss;

      if (s.tool == 'line' && s.points.length >= 2) {
        final p1 = s.points.first;
        final p2 = s.points.last;
        ctx.beginPath();
        ctx.moveTo(p1.x * w, p1.y * h);
        ctx.lineTo(p2.x * w, p2.y * h);
        ctx.stroke();
      } else if (s.tool == 'rect' && s.points.length >= 2) {
        final p1 = s.points.first;
        final p2 = s.points.last;
        final rx = math.min(p1.x, p2.x) * w;
        final ry = math.min(p1.y, p2.y) * h;
        final rw = (p2.x - p1.x).abs() * w;
        final rh = (p2.y - p1.y).abs() * h;
        ctx.strokeRect(rx, ry, rw, rh);
      } else if (s.points.length == 1) {
        final p = s.points.first;
        ctx.beginPath();
        ctx.arc(p.x * w, p.y * h, ctx.lineWidth / 2, 0, math.pi * 2);
        ctx.fill();
      } else {
        ctx.beginPath();
        ctx.moveTo(s.points.first.x * w, s.points.first.y * h);
        for (int i = 1; i < s.points.length; i++) {
          ctx.lineTo(s.points[i].x * w, s.points[i].y * h);
        }
        ctx.stroke();
      }
      ctx.restore();
    }

    ctx.save();
    ctx.fillStyle =
        isLight ? 'rgba(15, 23, 42, 0.08)' : 'rgba(255, 255, 255, 0.1)';
    ctx.fillRect(w - 280, 18, 256, 30);
    ctx.fillStyle = isLight ? '#334155' : '#E2E8F0';
    ctx.font = 'bold 13px sans-serif';
    ctx.fillText(badgeLabel, w - 266, 38);
    ctx.restore();
  }

  static String _cssRgba(int argb, double? overrideAlpha) {
    final a = overrideAlpha ?? (((argb >> 24) & 0xFF) / 255.0);
    final r = (argb >> 16) & 0xFF;
    final g = (argb >> 8) & 0xFF;
    final b = argb & 0xFF;
    return 'rgba($r, $g, $b, ${a.toStringAsFixed(2)})';
  }
}
