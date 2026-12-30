import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'shamiit_route_link.dart';

/// Represents a searchable navigation target (screen, tab, sub-tab, setting, or live DB entity).
class GlobalSearchEntry {
  final String id;
  final String title;
  final String breadcrumb;
  final String route;
  final String kind; // Screen | Tab | Sub-tab | Setting | Command | Live Entity
  final String category;
  final IconData icon;
  final String keywords;
  final String? permission;
  final String? status;
  final bool isLiveEntity;
  final VoidCallback? onAction;

  const GlobalSearchEntry({
    required this.id,
    required this.title,
    required this.breadcrumb,
    required this.route,
    required this.kind,
    required this.category,
    required this.icon,
    this.keywords = '',
    this.permission,
    this.status,
    this.isLiveEntity = false,
    this.onAction,
  });

  bool get isCommand => onAction != null || kind.toLowerCase() == 'command';

  Map<String, dynamic> toRecentJson() => {
        'id': id,
        'title': title,
        'breadcrumb': breadcrumb,
        'route': route,
        'kind': kind,
        'category': category,
      };
}

/// Top header compact search bar button shown in the common portal header (`Ctrl+K`).
class TopHeaderGlobalSearchTrigger extends StatefulWidget {
  final VoidCallback onTap;
  final bool compact;
  final String placeholder;

  const TopHeaderGlobalSearchTrigger({
    super.key,
    required this.onTap,
    this.compact = false,
    this.placeholder = 'Search screens, tabs, settings, records...',
  });

  @override
  State<TopHeaderGlobalSearchTrigger> createState() =>
      _TopHeaderGlobalSearchTriggerState();
}

class _TopHeaderGlobalSearchTriggerState
    extends State<TopHeaderGlobalSearchTrigger> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;

    Widget buildCompactButton() {
      return Tooltip(
        message: 'Global Search (Ctrl+K)',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isDark
                      ? const Color(0xFF334155)
                      : const Color(0xFFE2E8F0),
                ),
              ),
              child: Icon(
                Icons.search_rounded,
                size: 18,
                color: primary,
              ),
            ),
          ),
        ),
      );
    }

    if (widget.compact) {
      return buildCompactButton();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        if (maxW.isFinite && maxW < 110) {
          return buildCompactButton();
        }
        final showBadge = !maxW.isFinite || maxW >= 195;
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: Tooltip(
            message: 'Global Command & Entity Search (Ctrl+K)',
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: widget.onTap,
                borderRadius: BorderRadius.circular(12),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  height: 38,
                  constraints: const BoxConstraints(minWidth: 0, maxWidth: 440),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: _hover
                        ? (isDark
                            ? const Color(0xFF1E293B)
                            : const Color(0xFFF8FAFC))
                        : (isDark
                            ? const Color(0xFF11192D)
                            : const Color(0xFFF1F5F9)),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _hover
                          ? primary.withValues(alpha: 0.55)
                          : (isDark
                              ? const Color(0xFF283548)
                              : const Color(0xFFE2E8F0)),
                    ),
                    boxShadow: _hover
                        ? [
                            BoxShadow(
                              color: primary.withValues(alpha: 0.12),
                              blurRadius: 12,
                              offset: const Offset(0, 3),
                            ),
                          ]
                        : const [],
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.search_rounded,
                        size: 17,
                        color: _hover
                            ? primary
                            : (isDark
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF64748B)),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          widget.placeholder,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: isDark
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF64748B),
                          ),
                        ),
                      ),
                      if (showBadge) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF0B1120)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: isDark
                                  ? const Color(0xFF334155)
                                  : const Color(0xFFCBD5E1),
                            ),
                          ),
                          child: Text(
                            'Ctrl+K',
                            style: GoogleFonts.dmMono(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? const Color(0xFFCBD5E1)
                                  : const Color(0xFF475569),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Modal Global Search Command Palette (`Ctrl+K`) with static module/tab/setting
/// indexing, Quick Commands (`>`), Pinned Favorites, Recent History, and Live DB Search.
class GlobalSearchPaletteDialog extends StatefulWidget {
  final List<GlobalSearchEntry> catalog;
  final List<GlobalSearchEntry> quickCommands;
  final List<String> defaultPinnedIds;
  final String historyPrefsKey;
  final String pinnedPrefsKey;
  final bool Function(String? permission)? canAccessPermission;
  final Future<List<GlobalSearchEntry>> Function(String query)? liveSearch;
  final void Function(String route) onNavigate;
  final String searchHint;

  const GlobalSearchPaletteDialog({
    super.key,
    required this.catalog,
    required this.onNavigate,
    this.quickCommands = const [],
    this.defaultPinnedIds = const [],
    this.historyPrefsKey = 'edu_global_search_recent_v1',
    this.pinnedPrefsKey = 'edu_global_search_pinned_v1',
    this.canAccessPermission,
    this.liveSearch,
    this.searchHint =
        'Search any screen, tab, setting, command (>), or live record...',
  });

  @override
  State<GlobalSearchPaletteDialog> createState() =>
      _GlobalSearchPaletteDialogState();
}

class _GlobalSearchPaletteDialogState extends State<GlobalSearchPaletteDialog> {
  final TextEditingController _queryCtrl = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final ScrollController _listScrollCtrl = ScrollController();

  String _activeCategory = 'All';
  int _selectedIndex = 0;
  bool _loadingLive = false;
  String? _liveError;
  Timer? _debounce;
  List<GlobalSearchEntry> _liveResults = const [];
  List<GlobalSearchEntry> _recentEntries = const [];
  Set<String> _pinnedIds = {};

  static const _categories = <String>[
    'All',
    'Screens & Tabs',
    'Quick Actions',
    'Pinned',
    'Settings',
    'Live Records',
  ];

  @override
  void initState() {
    super.initState();
    _pinnedIds = widget.defaultPinnedIds.toSet();
    _loadPrefs();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _inputFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _queryCtrl.dispose();
    _inputFocus.dispose();
    _listScrollCtrl.dispose();
    super.dispose();
  }

  bool _isAllowed(GlobalSearchEntry e) {
    final checker = widget.canAccessPermission;
    if (checker == null) return true;
    return checker(e.permission);
  }

  List<GlobalSearchEntry> get _accessibleCatalog =>
      widget.catalog.where(_isAllowed).toList();

  List<GlobalSearchEntry> get _accessibleCommands =>
      widget.quickCommands.where(_isAllowed).toList();

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedPinned = prefs.getStringList(widget.pinnedPrefsKey);
      if (savedPinned != null && mounted) {
        setState(() {
          _pinnedIds = savedPinned.toSet();
        });
      }

      final raw = prefs.getString(widget.historyPrefsKey);
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw);
      if (list is! List) return;
      final byId = {for (final e in _accessibleCatalog) e.id: e};
      final restored = <GlobalSearchEntry>[];
      for (final row in list) {
        if (row is! Map) continue;
        final id = (row['id'] ?? '').toString();
        if (byId.containsKey(id)) {
          restored.add(byId[id]!);
        } else {
          final route = (row['route'] ?? '').toString();
          final title = (row['title'] ?? '').toString();
          if (route.isNotEmpty && title.isNotEmpty) {
            restored.add(
              GlobalSearchEntry(
                id: id.isEmpty ? 'recent_$route' : id,
                title: title,
                breadcrumb: (row['breadcrumb'] ?? route).toString(),
                route: route,
                kind: (row['kind'] ?? 'Recent').toString(),
                category: (row['category'] ?? 'Recent').toString(),
                icon: Icons.history_rounded,
              ),
            );
          }
        }
      }
      if (mounted) {
        setState(() => _recentEntries = restored.take(6).toList());
      }
    } catch (_) {}
  }

  Future<void> _togglePin(GlobalSearchEntry entry) async {
    if (entry.isLiveEntity || entry.isCommand) return;
    setState(() {
      if (_pinnedIds.contains(entry.id)) {
        _pinnedIds.remove(entry.id);
      } else {
        _pinnedIds.add(entry.id);
      }
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(widget.pinnedPrefsKey, _pinnedIds.toList());
    } catch (_) {}
  }

  Future<void> _recordRecent(GlobalSearchEntry entry) async {
    if (entry.isCommand) return;
    try {
      final updated = <GlobalSearchEntry>[
        entry,
        ..._recentEntries.where((r) => r.id != entry.id && r.route != entry.route),
      ].take(6).toList();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        widget.historyPrefsKey,
        jsonEncode(updated.map((e) => e.toRecentJson()).toList()),
      );
    } catch (_) {}
  }

  void _onQueryChanged(String value) {
    setState(() {
      _selectedIndex = 0;
      _liveError = null;
    });

    final q = value.trim();
    final isCommandMode = q.startsWith('>');
    _debounce?.cancel();

    if (isCommandMode || q.length < 2 || widget.liveSearch == null) {
      setState(() {
        _liveResults = const [];
        _loadingLive = false;
      });
      return;
    }

    _debounce = Timer(const Duration(milliseconds: 220), () {
      _runLiveSearch(q);
    });
  }

  Future<void> _runLiveSearch(String query) async {
    final cb = widget.liveSearch;
    if (cb == null) return;
    if (!mounted) return;
    setState(() {
      _loadingLive = true;
      _liveError = null;
    });
    try {
      final items = await cb(query);
      if (!mounted || _queryCtrl.text.trim() != query) return;
      setState(() {
        _liveResults = items.where(_isAllowed).toList();
        _loadingLive = false;
        _selectedIndex = 0;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingLive = false;
        _liveError = e.toString();
      });
    }
  }

  int _scoreEntry(GlobalSearchEntry e, String rawQ) {
    final q = rawQ.toLowerCase();
    final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return 0;

    final titleL = e.title.toLowerCase();
    final breadL = e.breadcrumb.toLowerCase();
    final kwL = e.keywords.toLowerCase();
    final routeL = e.route.toLowerCase();
    final kindL = e.kind.toLowerCase();

    int totalScore = 0;
    for (final tok in tokens) {
      int tokScore = 0;
      if (titleL == tok) {
        tokScore = 150;
      } else if (titleL.startsWith(tok)) {
        tokScore = 110;
      } else if (titleL.contains(tok)) {
        tokScore = 80;
      } else if (breadL.contains(tok)) {
        tokScore = 55;
      } else if (kwL.contains(tok)) {
        tokScore = 40;
      } else if (routeL.contains(tok) || kindL.contains(tok)) {
        tokScore = 25;
      } else {
        return -1;
      }
      totalScore += tokScore;
    }
    if (titleL.contains(q)) totalScore += 45;
    if (_pinnedIds.contains(e.id)) totalScore += 18;
    return totalScore;
  }

  List<GlobalSearchEntry> _buildVisibleResults() {
    final raw = _queryCtrl.text.trim();
    final commandMode = raw.startsWith('>');
    final q = commandMode ? raw.substring(1).trim() : raw;
    final results = <GlobalSearchEntry>[];

    if (commandMode) {
      final matchedCmds = _accessibleCommands
          .where((c) => q.isEmpty || _scoreEntry(c, q) > 0)
          .toList();
      if (_activeCategory == 'All' || _activeCategory == 'Quick Actions') {
        return matchedCmds;
      }
      return const [];
    }

    if (q.isEmpty) {
      final pinned = _accessibleCatalog
          .where((e) => _pinnedIds.contains(e.id))
          .toList();

      if (_activeCategory == 'Pinned') return pinned;
      if (_activeCategory == 'Quick Actions') return _accessibleCommands;
      if (_activeCategory == 'All') {
        final combined = <GlobalSearchEntry>[
          ..._recentEntries,
          ...pinned.where((p) => !_recentEntries.any((r) => r.id == p.id)),
          ..._accessibleCommands.take(4),
        ];
        final seen = combined.map((e) => e.id).toSet();
        for (final entry in _accessibleCatalog) {
          if (combined.length >= 14) break;
          if (!seen.contains(entry.id)) {
            combined.add(entry);
            seen.add(entry.id);
          }
        }
        return combined;
      }
      if (_activeCategory == 'Live Records') return const [];
      return _accessibleCatalog
          .where((e) => e.category == _activeCategory)
          .toList();
    }

    if (_activeCategory == 'All' || _activeCategory == 'Quick Actions') {
      final cmdMatches = <({GlobalSearchEntry entry, int score})>[];
      for (final c in _accessibleCommands) {
        final s = _scoreEntry(c, q);
        if (s > 0) cmdMatches.add((entry: c, score: s + 10));
      }
      cmdMatches.sort((a, b) => b.score.compareTo(a.score));
      results.addAll(cmdMatches.take(4).map((m) => m.entry));
    }

    if (_activeCategory != 'Live Records' &&
        _activeCategory != 'Quick Actions') {
      final scored = <({GlobalSearchEntry entry, int score})>[];
      for (final e in _accessibleCatalog) {
        if (_activeCategory == 'Pinned' && !_pinnedIds.contains(e.id)) {
          continue;
        }
        if (_activeCategory != 'All' &&
            _activeCategory != 'Pinned' &&
            e.category != _activeCategory) {
          continue;
        }
        final s = _scoreEntry(e, q);
        if (s > 0) scored.add((entry: e, score: s));
      }
      scored.sort((a, b) => b.score.compareTo(a.score));
      results.addAll(scored.take(24).map((s) => s.entry));
    }

    if (_activeCategory == 'All' || _activeCategory == 'Live Records') {
      results.addAll(_liveResults);
    }

    return results;
  }

  void _activateEntry(GlobalSearchEntry entry) {
    Navigator.of(context).pop();
    if (entry.isCommand && entry.onAction != null) {
      entry.onAction!.call();
      return;
    }
    _recordRecent(entry);
    if (shamiitIsNewTabModifierPressed()) {
      shamiitMarkNewTabTriggered();
      shamiitOpenInNewTab(entry.route);
    } else {
      widget.onNavigate(entry.route);
    }
  }

  void _handleKey(KeyEvent event, List<GlobalSearchEntry> visible) {
    if (event is! KeyDownEvent) return;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return;
    }
    if (visible.isEmpty) return;

    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(() {
        _selectedIndex = (_selectedIndex + 1) % visible.length;
      });
    } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(() {
        _selectedIndex =
            (_selectedIndex - 1 + visible.length) % visible.length;
      });
    } else if (event.logicalKey == LogicalKeyboardKey.enter) {
      final idx = _selectedIndex.clamp(0, visible.length - 1);
      _activateEntry(visible[idx]);
    }
  }

  Color _kindColor(String kind, Color primary) {
    switch (kind.toLowerCase()) {
      case 'setting':
        return const Color(0xFF8B5CF6);
      case 'tab':
        return const Color(0xFF0EA5E9);
      case 'sub-tab':
        return const Color(0xFF06B6D4);
      case 'command':
        return const Color(0xFFEC4899);
      case 'recent':
        return const Color(0xFFF59E0B);
      default:
        return primary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final size = MediaQuery.sizeOf(context);
    final visible = _buildVisibleResults();
    if (_selectedIndex >= visible.length && visible.isNotEmpty) {
      _selectedIndex = 0;
    }

    return KeyboardListener(
      focusNode: FocusNode(skipTraversal: true),
      onKeyEvent: (e) => _handleKey(e, visible),
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.symmetric(
          horizontal: size.width < 700 ? 12 : 28,
          vertical: size.height < 640 ? 16 : 44,
        ),
        child: Align(
          alignment: Alignment.topCenter,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 780, maxHeight: 620),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0B1120) : Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isDark
                    ? const Color(0xFF1E293B)
                    : const Color(0xFFE2E8F0),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.55 : 0.18),
                  blurRadius: 36,
                  offset: const Offset(0, 14),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // ── Top Search Input ────────────────────────────────────────
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: isDark
                            ? const Color(0xFF1E293B)
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.search_rounded, color: primary, size: 22),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _queryCtrl,
                          focusNode: _inputFocus,
                          autofocus: true,
                          onChanged: _onQueryChanged,
                          style: GoogleFonts.dmSans(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF0F172A),
                          ),
                          decoration: InputDecoration(
                            hintText: widget.searchHint,
                            hintStyle: GoogleFonts.dmSans(
                              fontSize: 14,
                              color: isDark
                                  ? const Color(0xFF64748B)
                                  : const Color(0xFF94A3B8),
                            ),
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding:
                                const EdgeInsets.symmetric(vertical: 6),
                          ),
                        ),
                      ),
                      if (_loadingLive)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: primary,
                            ),
                          ),
                        ),
                      if (_queryCtrl.text.isNotEmpty)
                        IconButton(
                          tooltip: 'Clear query',
                          icon: const Icon(Icons.backspace_outlined, size: 17),
                          onPressed: () {
                            _queryCtrl.clear();
                            _onQueryChanged('');
                            _inputFocus.requestFocus();
                          },
                        ),
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => Navigator.of(context).pop(),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF1E293B)
                                : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'ESC',
                            style: GoogleFonts.dmMono(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        key: const Key('global_search_close_btn'),
                        tooltip: 'Close search (ESC)',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),

                // ── Filter Chips ────────────────────────────────────────────
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF070B14)
                        : const Color(0xFFF8FAFC),
                    border: Border(
                      bottom: BorderSide(
                        color: isDark
                            ? const Color(0xFF1E293B)
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: _categories.map((cat) {
                        final selected = _activeCategory == cat;
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(
                              cat,
                              style: GoogleFonts.dmSans(
                                fontSize: 11.5,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: selected
                                    ? Colors.white
                                    : (isDark
                                        ? const Color(0xFFCBD5E1)
                                        : const Color(0xFF475569)),
                              ),
                            ),
                            selected: selected,
                            selectedColor: primary,
                            backgroundColor: isDark
                                ? const Color(0xFF11192D)
                                : Colors.white,
                            side: BorderSide(
                              color: selected
                                  ? primary
                                  : (isDark
                                      ? const Color(0xFF334155)
                                      : const Color(0xFFE2E8F0)),
                            ),
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) {
                              setState(() {
                                _activeCategory = cat;
                                _selectedIndex = 0;
                              });
                              _inputFocus.requestFocus();
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),

                // ── Results List ────────────────────────────────────────────
                Flexible(
                  child: visible.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 24, vertical: 34),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.travel_explore_rounded,
                                size: 38,
                                color: isDark
                                    ? const Color(0xFF475569)
                                    : const Color(0xFF94A3B8),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _queryCtrl.text.trim().isEmpty
                                    ? 'Start typing to jump to any screen, tab, setting, or live record'
                                    : (_loadingLive
                                        ? 'Searching portal & database...'
                                        : 'No matching screens, commands, or records found'),
                                textAlign: TextAlign.center,
                                style: GoogleFonts.dmSans(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: isDark
                                      ? const Color(0xFFCBD5E1)
                                      : const Color(0xFF475569),
                                ),
                              ),
                              if (_liveError != null) ...[
                                const SizedBox(height: 6),
                                Text(
                                  'Live record lookup unavailable offline — showing local navigation hits.',
                                  style: GoogleFonts.dmSans(
                                      fontSize: 11.5, color: Colors.orange),
                                ),
                              ],
                            ],
                          ),
                        )
                      : ListView.builder(
                          controller: _listScrollCtrl,
                          shrinkWrap: true,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 10),
                          itemCount: visible.length,
                          itemBuilder: (context, idx) {
                            final item = visible[idx];
                            final selected = idx == _selectedIndex;
                            final badgeColor = item.isLiveEntity
                                ? const Color(0xFF10B981)
                                : _kindColor(item.kind, primary);
                            final isPinned = _pinnedIds.contains(item.id);
                            return _SearchResultTile(
                              entry: item,
                              selected: selected,
                              isDark: isDark,
                              primary: primary,
                              badgeColor: badgeColor,
                              isPinned: isPinned,
                              onHover: () {
                                if (_selectedIndex != idx) {
                                  setState(() => _selectedIndex = idx);
                                }
                              },
                              onTap: () => _activateEntry(item),
                              onTogglePin: item.isLiveEntity || item.isCommand
                                  ? null
                                  : () => _togglePin(item),
                              onOpenNewTab: item.isCommand
                                  ? null
                                  : () {
                                      Navigator.of(context).pop();
                                      _recordRecent(item);
                                      shamiitOpenInNewTab(item.route);
                                    },
                            );
                          },
                        ),
                ),

                // ── Footer Hints ────────────────────────────────────────────
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF070B14)
                        : const Color(0xFFF8FAFC),
                    borderRadius: const BorderRadius.vertical(
                      bottom: Radius.circular(18),
                    ),
                    border: Border(
                      top: BorderSide(
                        color: isDark
                            ? const Color(0xFF1E293B)
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      _FooterHintChip(label: '↑↓', desc: 'Navigate', isDark: isDark),
                      const SizedBox(width: 10),
                      _FooterHintChip(label: 'Enter', desc: 'Open', isDark: isDark),
                      const SizedBox(width: 10),
                      _FooterHintChip(
                          label: 'Ctrl+Click', desc: 'New Tab', isDark: isDark),
                      const SizedBox(width: 10),
                      _FooterHintChip(label: '>', desc: 'Commands', isDark: isDark),
                      const Spacer(),
                      Text(
                        '${visible.length} results',
                        style: GoogleFonts.dmSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? const Color(0xFF64748B)
                              : const Color(0xFF94A3B8),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchResultTile extends StatelessWidget {
  final GlobalSearchEntry entry;
  final bool selected;
  final bool isDark;
  final Color primary;
  final Color badgeColor;
  final bool isPinned;
  final VoidCallback onHover;
  final VoidCallback onTap;
  final VoidCallback? onTogglePin;
  final VoidCallback? onOpenNewTab;

  const _SearchResultTile({
    required this.entry,
    required this.selected,
    required this.isDark,
    required this.primary,
    required this.badgeColor,
    required this.isPinned,
    required this.onHover,
    required this.onTap,
    this.onTogglePin,
    this.onOpenNewTab,
  });

  @override
  Widget build(BuildContext context) {
    final rowContent = InkWell(
      onTap: onTap,
      onHover: (hovered) {
        if (hovered) onHover();
      },
      borderRadius: BorderRadius.circular(11),
      child: Container(
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? primary.withValues(alpha: isDark ? 0.18 : 0.09)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected
                ? primary.withValues(alpha: 0.45)
                : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(entry.icon, size: 18, color: badgeColor),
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
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: badgeColor.withValues(alpha: 0.13),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          entry.kind,
                          style: GoogleFonts.dmSans(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: badgeColor,
                          ),
                        ),
                      ),
                      if (entry.status != null &&
                          entry.status!.trim().isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF1E293B)
                                : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            entry.status!.toUpperCase(),
                            style: GoogleFonts.dmSans(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    entry.breadcrumb,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(
                      fontSize: 11.5,
                      color: isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
            if (onTogglePin != null)
              IconButton(
                tooltip: isPinned ? 'Unpin favorite' : 'Pin to favorites',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  size: 16,
                  color: isPinned
                      ? primary
                      : (isDark
                          ? const Color(0xFF64748B)
                          : const Color(0xFF94A3B8)),
                ),
                onPressed: onTogglePin,
              ),
            if (onOpenNewTab != null)
              IconButton(
                tooltip: 'Open in new tab',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.open_in_new_rounded,
                  size: 15,
                  color: isDark
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF64748B),
                ),
                onPressed: onOpenNewTab,
              ),
            if (selected)
              Icon(
                Icons.keyboard_return_rounded,
                size: 16,
                color: primary,
              ),
          ],
        ),
      ),
    );

    if (entry.isCommand) return rowContent;
    return ShamiitRouteLink(
      route: entry.route,
      onTapOverride: onTap,
      child: rowContent,
    );
  }
}

class _FooterHintChip extends StatelessWidget {
  final String label;
  final String desc;
  final bool isDark;

  const _FooterHintChip({
    required this.label,
    required this.desc,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(
              color: isDark
                  ? const Color(0xFF334155)
                  : const Color(0xFFCBD5E1),
            ),
          ),
          child: Text(
            label,
            style: GoogleFonts.dmMono(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: isDark ? const Color(0xFFE2E8F0) : const Color(0xFF334155),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          desc,
          style: GoogleFonts.dmSans(
            fontSize: 11,
            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
          ),
        ),
      ],
    );
  }
}
