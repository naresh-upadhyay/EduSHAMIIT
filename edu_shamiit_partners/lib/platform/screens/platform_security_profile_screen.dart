import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';


class PlatformSecurityProfileScreen extends ConsumerStatefulWidget {
  final bool profileMode;
  const PlatformSecurityProfileScreen({super.key, this.profileMode = false});

  @override
  ConsumerState<PlatformSecurityProfileScreen> createState() =>
      _PlatformSecurityProfileScreenState();
}

class _PlatformSecurityProfileScreenState
    extends ConsumerState<PlatformSecurityProfileScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  bool _loading = true;
  bool _savingProfile = false;
  Map<String, dynamic> _security = {};
  String? _pendingSecret;
  String? _pendingOtpauthUri;
  List<String> _pendingBackupCodes = [];
  final _totpCtrl = TextEditingController();

  // Profile form fields
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _deptCtrl = TextEditingController();
  final _desigCtrl = TextEditingController();
  final _bioCtrl = TextEditingController();
  final _tzCtrl = TextEditingController();
  final _langCtrl = TextEditingController();
  String _selectedTheme = 'Light';
  String _selectedColorHex = '#10B981';
  double _selectedZoomScale = 1.0;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.profileMode ? 0 : 2,
    );
    _syncFromAuth();
    _load();
  }

  void _syncFromAuth() {
    final user = ref.read(platformAuthProvider).user;
    if (user == null) return;
    _nameCtrl.text = '${user['full_name'] ?? ''}';
    _phoneCtrl.text = '${user['phone'] ?? ''}';
    _deptCtrl.text = '${user['department'] ?? ''}';
    _desigCtrl.text = '${user['designation'] ?? ''}';
    _bioCtrl.text = '${user['bio'] ?? ''}';
    _tzCtrl.text = '${user['timezone'] ?? 'Asia/Kolkata'}';
    _langCtrl.text = '${user['language'] ?? 'en'}';
    _selectedTheme = normalizeVisualMode(user['preferred_theme']?.toString());
    final col = user['preferred_primary_color']?.toString();
    if (col != null && col.isNotEmpty) {
      _selectedColorHex = col;
    }
    final appearance = ref.read(userAppearanceProvider);
    final rawZoom = user['preferred_zoom_scale'] ?? user['preferredZoomScale'];
    _selectedZoomScale = rawZoom != null
        ? normalizeZoomScale(rawZoom)
        : appearance.desktopZoomScale;
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _totpCtrl.dispose();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _deptCtrl.dispose();
    _desigCtrl.dispose();
    _bioCtrl.dispose();
    _tzCtrl.dispose();
    _langCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      await ref.read(platformLookupsProvider.notifier).load();
      await ref.read(platformAuthProvider.notifier).refreshProfile();
      _syncFromAuth();
      final res = await ApiService().get('/platform/security', useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        if (mounted) {
          setState(() {
            _security = Map<String, dynamic>.from(res['data'] as Map);
            _loading = false;
          });
        }
      } else {
        if (mounted) setState(() => _loading = false);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showPlatformToast(context, e.toString(), isError: true);
      }
    }
  }

  Future<void> _saveProfile({
    String? themeOverride,
    String? colorOverride,
    double? zoomOverride,
    bool? hideHbarOverride,
  }) async {
    final isAppearancePatch = themeOverride != null ||
        colorOverride != null ||
        zoomOverride != null ||
        hideHbarOverride != null;
    final normZoom =
        zoomOverride != null ? normalizeZoomScale(zoomOverride) : null;

    setState(() {
      _savingProfile = true;
      if (themeOverride != null) _selectedTheme = themeOverride;
      if (colorOverride != null) _selectedColorHex = colorOverride;
      if (normZoom != null) _selectedZoomScale = normZoom;
    });

    final payload = <String, dynamic>{};
    if (isAppearancePatch) {
      if (themeOverride != null) payload['preferred_theme'] = themeOverride;
      if (colorOverride != null) {
        payload['preferred_primary_color'] = colorOverride;
      }
      if (normZoom != null) payload['preferred_zoom_scale'] = normZoom;
      if (hideHbarOverride != null) {
        payload['preferred_hide_horizontal_scrollbar'] = hideHbarOverride;
      }
      // Apply only the changed preference immediately without touching others
      ref.read(userAppearanceProvider.notifier).syncFromProfile(payload);
    } else {
      payload.addAll({
        'full_name': _nameCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'department': _deptCtrl.text.trim(),
        'designation': _desigCtrl.text.trim(),
        'bio': _bioCtrl.text.trim(),
        'timezone': _tzCtrl.text.trim().isEmpty
            ? 'Asia/Kolkata'
            : _tzCtrl.text.trim(),
        'language': _langCtrl.text.trim().isEmpty ? 'en' : _langCtrl.text.trim(),
      });
    }

    try {
      final res = await ApiService().put('/platform/profile', payload);
      if (res['success'] == true && res['data'] is Map) {
        ref.read(platformAuthProvider.notifier).applyFreshUser(
              Map<String, dynamic>.from(res['data'] as Map),
            );
      }
      if (mounted) {
        showPlatformToast(
          context,
          isAppearancePatch
              ? 'Appearance preference saved.'
              : 'Profile details saved.',
        );
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  Future<void> _revokeSession(String sid) async {
    try {
      await ApiService().post('/platform/security/sessions/$sid/revoke', {});
      if (mounted) showPlatformToast(context, 'Session revoked.');
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _setupMfa() async {
    try {
      final res = await ApiService().post('/platform/security/mfa/setup', {});
      if (res['success'] == true && res['data'] is Map) {
        final data = Map<String, dynamic>.from(res['data'] as Map);
        setState(() {
          _pendingSecret = data['secret']?.toString();
          _pendingOtpauthUri = (data['otpauth_uri'] ?? data['otpauth_url'])?.toString();
          _pendingBackupCodes = (data['backup_codes'] as List?)
                  ?.map((e) => e.toString())
                  .toList() ??
              [];
        });
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _verifyMfa() async {
    try {
      final codesToSave = List<String>.from(_pendingBackupCodes);
      await ApiService().post('/platform/security/mfa/verify', {
        'totp_code': _totpCtrl.text.trim(),
        if (codesToSave.isNotEmpty) 'backup_codes': codesToSave,
      });
      setState(() {
        _pendingSecret = null;
        _pendingOtpauthUri = null;
        _pendingBackupCodes = [];
        _totpCtrl.clear();
      });
      await ref.read(platformAuthProvider.notifier).refreshProfile();
      if (mounted) {
        showPlatformToast(context, 'MFA enabled on your platform account.');
        if (codesToSave.isNotEmpty) {
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Save Recovery Backup Codes'),
              content: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Store these one-time recovery codes safely in case you lose your authenticator app:',
                      style: TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: codesToSave
                          .map((c) => Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F172A),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: SelectableText(
                                  c,
                                  style: GoogleFonts.jetBrainsMono(
                                    color: const Color(0xFF34D399),
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                              ))
                          .toList(),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton.icon(
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy All'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: codesToSave.join('\n')));
                    showPlatformToast(context, 'Backup codes copied.');
                  },
                ),
                ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
              ],
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _disableMfa() async {
    try {
      await ApiService().post('/platform/security/mfa/disable', {});
      await ref.read(platformAuthProvider.notifier).refreshProfile();
      if (mounted) showPlatformToast(context, 'MFA disabled.');
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Color _parseColor(String hex, Color fallback) {
    try {
      final clean = hex.replaceAll('#', '').trim();
      if (clean.length == 6) return Color(int.parse('FF$clean', radix: 16));
    } catch (_) {}
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    final pAuth = ref.watch(platformAuthProvider);
    final lookups = ref.watch(platformLookupsProvider);
    final cs = Theme.of(context).colorScheme;
    final sessions = (_security['active_sessions'] as List<dynamic>? ?? []).whereType<Map>().toList();
    final history = (_security['login_history'] as List<dynamic>? ?? []).whereType<Map>().toList();
    final mfaEnabled = pAuth.user?['mfa_enabled'] == true;

    final colorPresets = lookups.valuesFor('THEME_COLOR_PRESET');
    final swatches = colorPresets.isNotEmpty
        ? colorPresets
            .map((v) => {'hex': v['code'] ?? '#10B981', 'label': v['label'] ?? v['code'] ?? '#10B981'})
            .toList()
        : const [
            {'hex': '#10B981', 'label': 'Emerald Green (Default)'},
            {'hex': '#059669', 'label': 'Forest Green'},
            {'hex': '#0D9488', 'label': 'Teal Green'},
            {'hex': '#0284C7', 'label': 'Ocean Blue'},
            {'hex': '#4F46E5', 'label': 'Royal Indigo'},
            {'hex': '#D97706', 'label': 'Amber Gold'},
          ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
          child: PlatformPageHeader(
            eyebrow: widget.profileMode ? 'My Platform Account' : 'Platform Security',
            title: widget.profileMode ? 'Profile, Theme & Security' : 'Platform Security Center',
            subtitle: 'Manage identity metadata, workspace Light/Dark mode & primary green theme, active sessions, and TOTP MFA.',
            icon: widget.profileMode ? Icons.person_rounded : Icons.shield_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              PlatformPageHeader.primaryButton(
                onPressed: _savingProfile ? () {} : () => _saveProfile(),
                icon: Icons.save_rounded,
                label: _savingProfile ? 'Saving...' : 'Save Changes',
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).cardColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Theme.of(context).dividerColor.withValues(alpha: 0.4)),
            ),
            child: TabBar(
              controller: _tabCtrl,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: cs.primary,
              indicatorColor: cs.primary,
              tabs: const [
                Tab(icon: Icon(Icons.badge_outlined, size: 18), text: 'Profile Details'),
                Tab(icon: Icon(Icons.palette_outlined, size: 18), text: 'Appearance & Theme'),
                Tab(icon: Icon(Icons.devices_rounded, size: 18), text: 'Sessions & Logins'),
                Tab(icon: Icon(Icons.verified_user_outlined, size: 18), text: 'TOTP MFA'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: TabBarView(
            controller: _tabCtrl,
            children: [
              // Tab 1: Profile Details
              SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                child: PlatformSectionCard(
                  title: 'Personal & Organizational Metadata',
                  subtitle: '${pAuth.email} • Role: ${pAuth.primaryRoleName}',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      LayoutBuilder(
                        builder: (ctx, c) {
                          final w = c.maxWidth >= 700 ? (c.maxWidth - 16) / 2 : c.maxWidth;
                          return Wrap(
                            spacing: 16,
                            runSpacing: 14,
                            children: [
                              SizedBox(width: w, child: TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'Full Name', prefixIcon: Icon(Icons.person_outline)))),
                              SizedBox(width: w, child: TextField(controller: _phoneCtrl, decoration: const InputDecoration(labelText: 'Phone Number', prefixIcon: Icon(Icons.phone_outlined)))),
                              SizedBox(width: w, child: TextField(controller: _deptCtrl, decoration: const InputDecoration(labelText: 'Department', prefixIcon: Icon(Icons.business_center_outlined)))),
                              SizedBox(width: w, child: TextField(controller: _desigCtrl, decoration: const InputDecoration(labelText: 'Designation', prefixIcon: Icon(Icons.work_outline)))),
                              SizedBox(width: w, child: TextField(controller: _tzCtrl, decoration: const InputDecoration(labelText: 'Timezone', prefixIcon: Icon(Icons.public)))),
                              SizedBox(width: w, child: TextField(controller: _langCtrl, decoration: const InputDecoration(labelText: 'Preferred Language', prefixIcon: Icon(Icons.translate)))),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _bioCtrl,
                        maxLines: 3,
                        decoration: const InputDecoration(labelText: 'Role Bio & Operational Notes', alignLabelWithHint: true),
                      ),
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerRight,
                        child: PlatformPageHeader.primaryButton(
                          onPressed: _savingProfile ? () {} : () => _saveProfile(),
                          icon: Icons.check_circle_outline,
                          label: 'Update Profile',
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Tab 2: Appearance & Theme
              SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PlatformSectionCard(
                      title: 'Theme Mode',
                      subtitle: 'Light theme is enabled by default across the Platform Owner Console. Changes apply instantaneously and persist across logins.',
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: ['Light', 'Dark'].map((mode) {
                          final active = _selectedTheme == mode;
                          return InkWell(
                            onTap: () => _saveProfile(themeOverride: mode),
                            borderRadius: BorderRadius.circular(14),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              width: 220,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: active ? cs.primary.withValues(alpha: 0.1) : Theme.of(context).scaffoldBackgroundColor,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: active ? cs.primary : Theme.of(context).dividerColor,
                                  width: active ? 2 : 1,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    mode == 'Light' ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                                    color: active ? cs.primary : Theme.of(context).textTheme.bodyMedium?.color,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('$mode Theme', style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700, fontSize: 14)),
                                        Text(mode == 'Light' ? 'Crisp daylight surface' : 'Low-glare dark surface', style: const TextStyle(fontSize: 11)),
                                      ],
                                    ),
                                  ),
                                  if (active) Icon(Icons.check_circle, color: cs.primary, size: 20),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    PlatformSectionCard(
                      title: 'Primary Accent Color (DB Lookup: THEME_COLOR_PRESET)',
                      subtitle: 'Default primary color is Emerald Green (#10B981). Every button, tab, badge, chart series, and sidebar highlight inherits this color.',
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: swatches.map((s) {
                          final hex = s['hex']!;
                          final label = s['label']!;
                          final swatchColor = _parseColor(hex, cs.primary);
                          final active = _selectedColorHex.toUpperCase() == hex.toUpperCase();
                          return InkWell(
                            onTap: () => _saveProfile(colorOverride: hex),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: active ? swatchColor.withValues(alpha: 0.12) : Theme.of(context).scaffoldBackgroundColor,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: active ? swatchColor : Theme.of(context).dividerColor, width: active ? 2 : 1),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 22,
                                    height: 22,
                                    decoration: BoxDecoration(
                                      color: swatchColor,
                                      shape: BoxShape.circle,
                                      border: Border.all(color: Colors.white, width: 2),
                                      boxShadow: [BoxShadow(color: swatchColor.withValues(alpha: 0.35), blurRadius: 6)],
                                    ),
                                    child: active ? const Icon(Icons.check, size: 14, color: Colors.white) : null,
                                  ),
                                  const SizedBox(width: 10),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(label, style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 13)),
                                      Text(hex, style: GoogleFonts.jetBrainsMono(fontSize: 11, color: swatchColor)),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    PlatformSectionCard(
                      title: 'Desktop Viewport Zoom Level',
                      subtitle: 'Default is 100%. Pick a lower zoom (like 75%) to fit more columns on desktop screens, or enlarge up to 125%.',
                      child: Builder(
                        builder: (_) {
                          final activeZoom = normalizeZoomScale(
                            ref.watch(userAppearanceProvider).desktopZoomScale,
                            fallback: _selectedZoomScale,
                          );
                          final zoomPct = (activeZoom * 100).round();
                          final zoomPresets = <double>[0.70, 0.75, 0.80, 0.85, 0.90, 1.00, 1.10, 1.25];
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: cs.primary.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(color: cs.primary.withValues(alpha: 0.4)),
                                    ),
                                    child: Text(
                                      zoomPct == 100 ? 'Active: 100% (Default)' : 'Active: $zoomPct%',
                                      style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w700, color: cs.primary),
                                    ),
                                  ),
                                  if (zoomPct != 100)
                                    TextButton.icon(
                                      onPressed: () => _saveProfile(zoomOverride: 1.0),
                                      icon: const Icon(Icons.refresh_rounded, size: 15),
                                      label: const Text('Reset 100%'),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: zoomPresets.map((p) {
                                  final pct = (p * 100).round();
                                  final sel = (activeZoom - p).abs() < 0.015;
                                  return ChoiceChip(
                                    label: Text(pct == 100 ? '100% Default' : '$pct%'),
                                    selected: sel,
                                    selectedColor: cs.primary,
                                    labelStyle: TextStyle(
                                      fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                                      color: sel ? Colors.white : null,
                                    ),
                                    onSelected: (_) => _saveProfile(zoomOverride: p),
                                  );
                                }).toList(),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  const Text('65%', style: TextStyle(fontSize: 11, color: Colors.grey)),
                                  Expanded(
                                    child: Slider(
                                      value: activeZoom.clamp(0.65, 1.25).toDouble(),
                                      min: 0.65,
                                      max: 1.25,
                                      divisions: 12,
                                      label: '$zoomPct%',
                                      activeColor: cs.primary,
                                      onChanged: (v) {
                                        final rounded = normalizeZoomScale(v);
                                        setState(() => _selectedZoomScale = rounded);
                                        ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(rounded);
                                      },
                                      onChangeEnd: (v) => _saveProfile(zoomOverride: normalizeZoomScale(v)),
                                    ),
                                  ),
                                  const Text('125%', style: TextStyle(fontSize: 11, color: Colors.grey)),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 16),
                    PlatformSectionCard(
                      title: 'Global Horizontal Scrollbar Visibility',
                      subtitle: 'Hide horizontal scrollbars across all screens and wide tables while keeping horizontal mouse-drag & Shift+Wheel scrolling functional.',
                      child: SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        activeThumbColor: Colors.white,
                        activeTrackColor: cs.primary,
                        inactiveThumbColor: Theme.of(context).brightness == Brightness.dark
                            ? const Color(0xFFF8FAFC)
                            : Colors.white,
                        inactiveTrackColor: Theme.of(context).brightness == Brightness.dark
                            ? const Color(0xFF334155)
                            : const Color(0xFFCBD5E1),
                        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
                          if (states.contains(WidgetState.selected)) {
                            return cs.primary.withValues(alpha: 0.25);
                          }
                          return Theme.of(context).brightness == Brightness.dark
                              ? const Color(0xFF475569)
                              : const Color(0xFF94A3B8);
                        }),
                        thumbIcon: WidgetStateProperty.resolveWith((states) {
                          if (states.contains(WidgetState.selected)) {
                            return Icon(Icons.check_rounded, size: 14, color: cs.primary);
                          }
                          return Icon(
                            Icons.close_rounded,
                            size: 11,
                            color: Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFF475569)
                                : const Color(0xFF94A3B8),
                          );
                        }),
                        title: Text(
                          'Hide Horizontal Scrollbars Globally',
                          style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 13.5),
                        ),
                        subtitle: Text(
                          ref.watch(userAppearanceProvider).hideHorizontalScrollbar
                              ? 'Hidden visually — drag, trackpad, or Shift+Wheel horizontal scroll still active.'
                              : 'Visible on wide desktop grids & horizontal panels.',
                          style: GoogleFonts.dmSans(fontSize: 12),
                        ),
                        value: ref.watch(userAppearanceProvider).hideHorizontalScrollbar,
                        onChanged: (v) => _saveProfile(hideHbarOverride: v),
                      ),
                    ),
                  ],
                ),
              ),

              // Tab 3: Sessions & Logins
              SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 14,
                      runSpacing: 14,
                      children: [
                        SizedBox(width: 260, child: PlatformKpiCard(label: 'Active Platform Sessions', value: '${sessions.length}', icon: Icons.devices, color: cs.primary)),
                        SizedBox(width: 260, child: PlatformKpiCard(label: 'Suspicious Events (7d)', value: '${_security['suspicious_events_count'] ?? 0}', icon: Icons.warning_amber, color: const Color(0xFFF59E0B))),
                        SizedBox(width: 260, child: PlatformKpiCard(label: 'Failed Logins (24h)', value: '${_security['failed_logins_24h'] ?? 0}', icon: Icons.gpp_bad, color: const Color(0xFFEF4444))),
                      ],
                    ),
                    const SizedBox(height: 16),
                    PlatformSectionCard(
                      title: 'Active Platform Sessions (${sessions.length})',
                      child: sessions.isEmpty
                          ? const Text('No active platform sessions.')
                          : Column(
                              children: sessions.map((s) => ListTile(
                                dense: true,
                                leading: Icon(Icons.laptop_mac, color: cs.primary),
                                title: Text('${s['full_name']} (${s['email']})'),
                                subtitle: Text('${s['device_name']} / ${s['browser_name']} • IP: ${s['ip_address']} • MFA: ${s['mfa_verified']}'),
                                trailing: TextButton(
                                  onPressed: () => _revokeSession('${s['id']}'),
                                  child: const Text('Revoke', style: TextStyle(color: Color(0xFFEF4444))),
                                ),
                              )).toList(),
                            ),
                    ),
                    const SizedBox(height: 16),
                    PlatformSectionCard(
                      title: 'Platform Login History (${history.length})',
                      child: history.isEmpty
                          ? const Text('No login events recorded yet.')
                          : Column(
                              children: history.map((h) => ListTile(
                                dense: true,
                                leading: PlatformStatusBadge('${h['status']}'),
                                title: Text('${h['email']} • IP: ${h['ip_address'] ?? '-'}'),
                                subtitle: Text('${h['failure_reason'] ?? 'Authenticated'} • ${h['created_at']}'),
                              )).toList(),
                            ),
                    ),
                  ],
                ),
              ),

              // Tab 4: TOTP MFA
              SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                child: PlatformSectionCard(
                  title: 'Multi-Factor Authentication (TOTP)',
                  subtitle: '${pAuth.fullName} (${pAuth.email}) • Role: ${pAuth.primaryRoleName}',
                  trailing: [
                    PlatformStatusBadge(mfaEnabled ? 'MFA ENABLED' : 'MFA DISABLED'),
                    if (!mfaEnabled)
                      PlatformPageHeader.primaryButton(onPressed: _setupMfa, icon: Icons.qr_code_2, label: 'Enroll TOTP MFA')
                    else
                      PlatformPageHeader.secondaryButton(context: context, onPressed: _disableMfa, icon: Icons.no_encryption_outlined, label: 'Disable MFA'),
                  ],
                  child: _pendingSecret == null
                      ? Text('Your privileged platform account is protected by hardware/app TOTP verification and server-side session tracking.', style: GoogleFonts.dmSans(fontSize: 13))
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('1. Scan this QR code in Google Authenticator / Microsoft Authenticator / Authy:', style: TextStyle(fontWeight: FontWeight.w700)),
                            const SizedBox(height: 12),
                            if ((_pendingOtpauthUri ?? '').isNotEmpty || (_pendingSecret ?? '').isNotEmpty)
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: cs.primary.withValues(alpha: 0.25)),
                                ),
                                child: QrImageView(
                                  data: (_pendingOtpauthUri != null && _pendingOtpauthUri!.isNotEmpty)
                                      ? _pendingOtpauthUri!
                                      : _pendingSecret!,
                                  version: QrVersions.auto,
                                  size: 168,
                                  backgroundColor: Colors.white,
                                ),
                              ),
                            const SizedBox(height: 12),
                            const Text('Or enter this TOTP secret key manually:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Flexible(
                                  child: SelectableText(_pendingSecret!, style: GoogleFonts.jetBrainsMono(fontSize: 14, fontWeight: FontWeight.w700, color: cs.primary)),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.copy, size: 18),
                                  onPressed: () {
                                    Clipboard.setData(ClipboardData(text: _pendingSecret!));
                                    showPlatformToast(context, 'Secret copied.');
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                SizedBox(
                                  width: 210,
                                  child: TextField(
                                    controller: _totpCtrl,
                                    maxLength: 6,
                                    keyboardType: TextInputType.number,
                                    onSubmitted: (_) => _verifyMfa(),
                                    decoration: const InputDecoration(counterText: '', labelText: '6-Digit TOTP Code'),
                                  ),
                                ),
                                PlatformPageHeader.primaryButton(onPressed: _verifyMfa, icon: Icons.verified_user, label: 'Verify & Enable'),
                              ],
                            ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
