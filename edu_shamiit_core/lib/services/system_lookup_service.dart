import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'api_service.dart';
import 'lookup_event_bus.dart';

/// Single canonical lookup option returned by `/api/lookups/all-map`,
/// `/api/platform/lookups`, `/api/lookups/code/{KEY}`, or `/api/public/lookups/{KEY}`.
class SystemLookupOption {
  final String id;
  final String code;
  final String label;
  final String description;
  final int sortOrder;

  const SystemLookupOption({
    this.id = '',
    required this.code,
    required this.label,
    this.description = '',
    this.sortOrder = 10,
  });

  factory SystemLookupOption.fromJson(Map<String, dynamic> j) {
    final rawCode = (j['code'] ?? j['value_code'] ?? j['label'] ?? j['value_name'] ?? '').toString().trim();
    final rawLabel = (j['label'] ?? j['value_name'] ?? rawCode).toString().trim();
    return SystemLookupOption(
      id: (j['id'] ?? '').toString(),
      code: rawCode,
      label: rawLabel,
      description: (j['description'] ?? '').toString(),
      sortOrder: (j['sort_order'] as num?)?.toInt() ?? 10,
    );
  }
}

/// Deduplicates lookup options by both normalized `code` and normalized `label`
/// so duplicate dropdown entries can never render even if legacy data has duplicates.
List<SystemLookupOption> deduplicateLookupOptions(Iterable<SystemLookupOption> raw) {
  final seenCodes = <String>{};
  final seenLabels = <String>{};
  final out = <SystemLookupOption>[];
  for (final item in raw) {
    final c = item.code.trim().toUpperCase();
    final l = item.label.trim().toUpperCase();
    if (c.isEmpty && l.isEmpty) continue;
    if (seenCodes.contains(c) || seenLabels.contains(l)) continue;
    seenCodes.add(c);
    seenLabels.add(l);
    out.add(item);
  }
  return out;
}

/// Unified single-request lookup cache for Platform/Partner, Tenant/Admin, and Public flows.
class SystemLookupService {
  SystemLookupService._() {
    LookupEventBus.instance.addListener(_onLookupBusChange);
  }

  static final SystemLookupService instance = SystemLookupService._();

  final Map<String, List<SystemLookupOption>> _platformCache = {};
  final Map<String, List<SystemLookupOption>> _tenantCache = {};
  final Map<String, List<SystemLookupOption>> _publicCache = {};
  bool _platformLoaded = false;
  bool _tenantLoaded = false;
  Future<void>? _platformInFlight;
  Future<void>? _tenantInFlight;

  void _onLookupBusChange() {
    clearCache();
  }

  void clearCache([String? keyCode]) {
    if (keyCode != null && keyCode.trim().isNotEmpty) {
      final k = keyCode.trim().toUpperCase();
      _platformCache.remove(k);
      _tenantCache.remove(k);
      _publicCache.remove(k);
      return;
    }
    _platformCache.clear();
    _tenantCache.clear();
    _publicCache.clear();
    _platformLoaded = false;
    _tenantLoaded = false;
  }

  Map<String, List<SystemLookupOption>> get _activeCache =>
      ApiService.isPlatformMode ? _platformCache : _tenantCache;

  /// Bulk-loads all lookup keys in a single HTTP request (zero N+1).
  Future<void> ensureLoaded({bool force = false, bool? platformMode}) async {
    final isPlat = platformMode ?? ApiService.isPlatformMode;
    if (isPlat) {
      if (_platformLoaded && !force) return;
      _platformInFlight ??= _loadPlatformAll(force: force).whenComplete(() {
        _platformInFlight = null;
      });
      await _platformInFlight;
    } else {
      if (_tenantLoaded && !force) return;
      _tenantInFlight ??= _loadTenantAll(force: force).whenComplete(() {
        _tenantInFlight = null;
      });
      await _tenantInFlight;
    }
  }

  Future<void> _loadPlatformAll({bool force = false}) async {
    try {
      final res = await ApiService().get('/platform/lookups', useCache: !force);
      if (res['success'] == true && res['data'] is Map) {
        final keys = (res['data']['keys'] as List<dynamic>? ?? []);
        for (final k in keys) {
          if (k is Map) {
            final kc = (k['key_code'] ?? '').toString().trim().toUpperCase();
            if (kc.isEmpty) continue;
            final vals = (k['values'] as List<dynamic>? ?? [])
                .whereType<Map>()
                .map((v) => SystemLookupOption.fromJson(Map<String, dynamic>.from(v)))
                .toList();
            _platformCache[kc] = deduplicateLookupOptions(vals);
          }
        }
        _platformLoaded = true;
      }
    } catch (_) {}
  }

  Future<void> _loadTenantAll({bool force = false}) async {
    try {
      final res = await ApiService().get('/lookups/all-map', useCache: !force);
      if (res['success'] == true && res['data'] is Map) {
        final map = res['data'] as Map;
        map.forEach((k, v) {
          final kc = k.toString().trim().toUpperCase();
          if (kc.isEmpty || v is! List) return;
          final vals = v
              .whereType<Map>()
              .map((item) => SystemLookupOption.fromJson(Map<String, dynamic>.from(item)))
              .toList();
          _tenantCache[kc] = deduplicateLookupOptions(vals);
        });
        _tenantLoaded = true;
      }
    } catch (_) {}
  }

  /// Synchronously returns cached deduplicated options for [keyCode] (or [fallback] while loading).
  List<SystemLookupOption> cachedOptions(
    String keyCode, {
    List<SystemLookupOption> fallback = const [],
    bool? platformMode,
  }) {
    final k = keyCode.trim().toUpperCase();
    final map = platformMode == null
        ? _activeCache
        : (platformMode ? _platformCache : _tenantCache);
    final hit = map[k];
    if (hit != null && hit.isNotEmpty) return hit;
    return deduplicateLookupOptions(fallback);
  }

  /// Fetch options for a single [keyCode], checking bulk cache first, then targeted API,
  /// then deduplicated [fallback].
  Future<List<SystemLookupOption>> getOptions(
    String keyCode, {
    List<SystemLookupOption> fallback = const [],
    bool forceRefresh = false,
    bool? platformMode,
    bool isPublic = false,
  }) async {
    final k = keyCode.trim().toUpperCase();
    if (isPublic) {
      if (!forceRefresh && (_publicCache[k]?.isNotEmpty ?? false)) {
        return _publicCache[k]!;
      }
      try {
        final res = await ApiService().get('/public/lookups/$k', useCache: !forceRefresh);
        final vals = ((res['data'] is Map ? res['data']['values'] : null) as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => SystemLookupOption.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        final dedup = deduplicateLookupOptions(vals);
        if (dedup.isNotEmpty) {
          _publicCache[k] = dedup;
          return dedup;
        }
      } catch (_) {}
      return deduplicateLookupOptions(fallback);
    }

    final isPlat = platformMode ?? ApiService.isPlatformMode;
    final targetCache = isPlat ? _platformCache : _tenantCache;
    if (!forceRefresh && (targetCache[k]?.isNotEmpty ?? false)) {
      return targetCache[k]!;
    }

    await ensureLoaded(force: forceRefresh, platformMode: isPlat);
    if (targetCache[k]?.isNotEmpty ?? false) {
      return targetCache[k]!;
    }

    // Targeted single-key fallback in case bulk load failed or a new key was just added
    try {
      final path = isPlat ? '/platform/lookups?key_code=$k' : '/lookups/code/$k';
      final res = await ApiService().get(path, useCache: false);
      final rawVals = isPlat
          ? ((res['data'] is Map ? res['data']['values'] : null) as List<dynamic>? ?? [])
          : ((res['values'] ?? (res['data'] is List ? res['data'] : null)) as List<dynamic>? ?? []);
      final vals = rawVals
          .whereType<Map>()
          .map((e) => SystemLookupOption.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final dedup = deduplicateLookupOptions(vals);
      if (dedup.isNotEmpty) {
        targetCache[k] = dedup;
        return dedup;
      }
    } catch (_) {}

    return deduplicateLookupOptions(fallback);
  }

  Future<List<String>> getLabels(
    String keyCode, {
    bool includeAll = false,
    String allLabel = 'All',
    List<String> fallback = const [],
    bool forceRefresh = false,
    bool? platformMode,
    bool isPublic = false,
  }) async {
    final opts = await getOptions(
      keyCode,
      fallback: fallback.map((s) => SystemLookupOption(code: s, label: s)).toList(),
      forceRefresh: forceRefresh,
      platformMode: platformMode,
      isPublic: isPublic,
    );
    final labels = <String>[];
    final seen = <String>{};
    if (includeAll) {
      labels.add(allLabel);
      seen.add(allLabel.toUpperCase());
    }
    for (final o in opts) {
      final u = o.label.trim().toUpperCase();
      if (u.isEmpty || seen.contains(u)) continue;
      seen.add(u);
      labels.add(o.label.trim());
    }
    return labels;
  }

  List<String> cachedLabels(
    String keyCode, {
    bool includeAll = false,
    String allLabel = 'All',
    List<String> fallback = const [],
    bool? platformMode,
  }) {
    final opts = cachedOptions(
      keyCode,
      fallback: fallback.map((s) => SystemLookupOption(code: s, label: s)).toList(),
      platformMode: platformMode,
    );
    final labels = <String>[];
    final seen = <String>{};
    if (includeAll) {
      labels.add(allLabel);
      seen.add(allLabel.toUpperCase());
    }
    for (final o in opts) {
      final u = o.label.trim().toUpperCase();
      if (u.isEmpty || seen.contains(u)) continue;
      seen.add(u);
      labels.add(o.label.trim());
    }
    return labels;
  }

  List<String> cachedCodes(
    String keyCode, {
    bool includeAll = false,
    String allValue = 'All',
    List<String> fallback = const [],
    bool? platformMode,
  }) {
    final opts = cachedOptions(
      keyCode,
      fallback: fallback.map((s) => SystemLookupOption(code: s, label: s)).toList(),
      platformMode: platformMode,
    );
    final codes = <String>[];
    final seen = <String>{};
    if (includeAll) {
      codes.add(allValue);
      seen.add(allValue.toUpperCase());
    }
    for (final o in opts) {
      final c = o.code.trim();
      final u = c.toUpperCase();
      if (u.isEmpty || seen.contains(u)) continue;
      seen.add(u);
      codes.add(c);
    }
    return codes;
  }
}

class SystemLookupsState {
  final bool isLoading;
  final Map<String, List<SystemLookupOption>> byKey;

  const SystemLookupsState({this.isLoading = false, this.byKey = const {}});

  List<SystemLookupOption> optionsFor(
    String keyCode, {
    List<SystemLookupOption> fallback = const [],
  }) {
    final hit = byKey[keyCode.trim().toUpperCase()];
    if (hit != null && hit.isNotEmpty) return hit;
    return deduplicateLookupOptions(fallback);
  }

  List<String> labelsFor(
    String keyCode, {
    bool includeAll = false,
    String allLabel = 'All',
    List<String> fallback = const [],
  }) {
    final opts = optionsFor(
      keyCode,
      fallback: fallback.map((s) => SystemLookupOption(code: s, label: s)).toList(),
    );
    final out = <String>[];
    final seen = <String>{};
    if (includeAll) {
      out.add(allLabel);
      seen.add(allLabel.toUpperCase());
    }
    for (final o in opts) {
      final u = o.label.trim().toUpperCase();
      if (u.isEmpty || seen.contains(u)) continue;
      seen.add(u);
      out.add(o.label.trim());
    }
    return out;
  }
}

class SystemLookupsNotifier extends StateNotifier<SystemLookupsState> {
  SystemLookupsNotifier() : super(const SystemLookupsState()) {
    LookupEventBus.instance.addListener(_onBus);
  }

  void _onBus() => load(force: true);

  @override
  void dispose() {
    LookupEventBus.instance.removeListener(_onBus);
    super.dispose();
  }

  Future<void> load({bool force = false, bool? platformMode}) async {
    state = SystemLookupsState(isLoading: true, byKey: state.byKey);
    await SystemLookupService.instance.ensureLoaded(force: force, platformMode: platformMode);
    final isPlat = platformMode ?? ApiService.isPlatformMode;
    final src = isPlat
        ? SystemLookupService.instance._platformCache
        : SystemLookupService.instance._tenantCache;
    state = SystemLookupsState(
      isLoading: false,
      byKey: Map<String, List<SystemLookupOption>>.from(src),
    );
  }
}

final systemLookupsProvider =
    StateNotifierProvider<SystemLookupsNotifier, SystemLookupsState>((ref) {
  return SystemLookupsNotifier();
});
