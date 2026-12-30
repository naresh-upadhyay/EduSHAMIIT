import 'dart:async';
import 'package:flutter/material.dart';
import 'chunk_reload_helper.dart';

typedef DeferredLibraryLoader = Future<void> Function();

/// Loads a Dart deferred library chunk on demand and caches completion by
/// [chunkId], recovering automatically if a new deployment invalidated old JS chunks.
class DeferredScreen extends StatefulWidget {
  final String? chunkId;
  final DeferredLibraryLoader loader;
  final WidgetBuilder builder;

  const DeferredScreen({
    super.key,
    this.chunkId,
    required this.loader,
    required this.builder,
  });

  @override
  State<DeferredScreen> createState() => _DeferredScreenState();
}

class _DeferredScreenState extends State<DeferredScreen> {
  static final Set<String> _loadedChunks = <String>{};
  static final Map<String, Future<void>> _inFlightChunks =
      <String, Future<void>>{};

  Future<void>? _future;
  bool _readyInState = false;
  bool _reloadingForUpdate = false;

  @override
  void initState() {
    super.initState();
    _initOrReuseFuture();
  }

  @override
  void didUpdateWidget(covariant DeferredScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final chunkChanged = widget.chunkId != oldWidget.chunkId;
    final loaderChanged = widget.chunkId == null && widget.loader != oldWidget.loader;
    if (chunkChanged || loaderChanged) {
      _readyInState = false;
      _reloadingForUpdate = false;
      _initOrReuseFuture();
    }
  }

  Future<void> _loadWithRetry() async {
    const delays = [Duration(milliseconds: 300), Duration(milliseconds: 800)];
    Object? lastErr;
    StackTrace? lastSt;
    for (int attempt = 0; attempt <= delays.length; attempt++) {
      try {
        await widget.loader();
        return;
      } catch (err, st) {
        lastErr = err;
        lastSt = st;
        if (attempt < delays.length) {
          await Future<void>.delayed(delays[attempt]);
        }
      }
    }
    Error.throwWithStackTrace(lastErr!, lastSt!);
  }

  void _initOrReuseFuture() {
    final cid = widget.chunkId;
    if (cid != null) {
      if (_loadedChunks.contains(cid)) {
        _readyInState = true;
        _future = null;
        return;
      }
      _future = _inFlightChunks.putIfAbsent(
        cid,
        () => _loadWithRetry().then((_) {
          _loadedChunks.add(cid);
          _inFlightChunks.remove(cid);
        }, onError: (Object err, StackTrace st) {
          _inFlightChunks.remove(cid);
          if (!_reloadingForUpdate && tryAutoReloadForStaleChunk()) {
            _reloadingForUpdate = true;
          }
          Error.throwWithStackTrace(err, st);
        }),
      );
    } else {
      _future = _loadWithRetry().then((_) {
        if (mounted) _readyInState = true;
      }, onError: (Object err, StackTrace st) {
        if (!_reloadingForUpdate && tryAutoReloadForStaleChunk()) {
          _reloadingForUpdate = true;
        }
        Error.throwWithStackTrace(err, st);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cid = widget.chunkId;
    if (_readyInState || (cid != null && _loadedChunks.contains(cid))) {
      return widget.builder(context);
    }
    return FutureBuilder<void>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.done && !snap.hasError) {
          if (cid != null) _loadedChunks.add(cid);
          _readyInState = true;
          return widget.builder(context);
        }
        if (snap.hasError) {
          if (!_reloadingForUpdate && tryAutoReloadForStaleChunk()) {
            _reloadingForUpdate = true;
          }
          return Material(
            color: const Color(0xFF080D22),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _reloadingForUpdate
                          ? Icons.sync_rounded
                          : Icons.cloud_sync_rounded,
                      color: const Color(0xFF19D5F2),
                      size: 36,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _reloadingForUpdate
                          ? 'Updating to the latest version...'
                          : 'A newer version of this app is available.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _reloadingForUpdate
                          ? 'Refreshing automatically, please wait a moment.'
                          : 'Reload to fetch the latest module bundle.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (_reloadingForUpdate)
                      const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Color(0xFF19D5F2),
                        ),
                      )
                    else
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          FilledButton.icon(
                            onPressed: forceHardReloadForLatestBuild,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Reload Latest Version'),
                          ),
                          OutlinedButton(
                            onPressed: () {
                              if (cid != null) _inFlightChunks.remove(cid);
                              _readyInState = false;
                              setState(_initOrReuseFuture);
                            },
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          );
        }
        return const Scaffold(
          backgroundColor: Color(0xFF080D22),
          body: Align(
            alignment: Alignment.topCenter,
            child: LinearProgressIndicator(
              minHeight: 2.5,
              color: Color(0xFF19D5F2),
              backgroundColor: Color(0x33853BFF),
            ),
          ),
        );
      },
    );
  }
}
