import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/broadcast_models.dart';
import '../providers/broadcast_provider.dart';

class BroadcastSettingsTabView extends StatefulWidget {
  final BroadcastProvider provider;

  const BroadcastSettingsTabView({super.key, required this.provider});

  @override
  State<BroadcastSettingsTabView> createState() =>
      _BroadcastSettingsTabViewState();
}

class _BroadcastSettingsTabViewState extends State<BroadcastSettingsTabView> {
  String _defaultQuality = '1080p (Full HD)';
  String _defaultBitrate = 'Auto (Recommended)';
  String _defaultPrivacy = 'Public';
  String _defaultCategory = 'Education';
  bool _autoRecord = true;
  bool _lowLatency = true;
  bool _dvrEnabled = true;
  bool _chatRelay = true;
  final TextEditingController _rtmpUrlController = TextEditingController();
  bool _isSaving = false;
  int? _syncedSettingsId;

  @override
  void initState() {
    super.initState();
    _syncFromProvider();
  }

  void _syncFromProvider() {
    final s = widget.provider.settings;
    if (s != null && _syncedSettingsId != s.id) {
      _syncedSettingsId = s.id;
      _defaultQuality = s.defaultQuality;
      _defaultBitrate = s.defaultBitrateMode;
      _defaultPrivacy = s.defaultPrivacy;
      _defaultCategory = s.defaultCategory;
      _autoRecord = s.autoRecordBroadcasts;
      _lowLatency = s.lowLatencyMode;
      _dvrEnabled = s.dvrEnabled;
      _chatRelay = s.enableChatRelay;
      _rtmpUrlController.text = s.customRtmpUrl;
    }
  }

  Future<void> _saveSettings() async {
    setState(() => _isSaving = true);
    final updated = BroadcastSettingsData(
      id: widget.provider.settings?.id ?? 1,
      defaultQuality: _defaultQuality,
      defaultBitrateMode: _defaultBitrate,
      defaultPrivacy: _defaultPrivacy,
      defaultCategory: _defaultCategory,
      autoRecordBroadcasts: _autoRecord,
      lowLatencyMode: _lowLatency,
      dvrEnabled: _dvrEnabled,
      enableChatRelay: _chatRelay,
      customRtmpUrl: _rtmpUrlController.text.trim(),
      customStreamKey: widget.provider.settings?.customStreamKey ?? '',
    );

    final ok = await widget.provider.updateSettings(updated);
    if (mounted) {
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok
              ? 'Broadcast settings saved successfully!'
              : 'Failed to save settings.'),
          backgroundColor:
              ok ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
        ),
      );
    }
  }

  @override
  void dispose() {
    _rtmpUrlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _syncFromProvider();
    final cs = Theme.of(context).colorScheme;
    final streamKey = widget.provider.settings?.customStreamKey ?? '';

    if (widget.provider.isLoading && widget.provider.settings == null) {
      return const Padding(
        padding: EdgeInsets.all(60),
        child: Center(child: CircularProgressIndicator()),
      );
    }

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
                    'Broadcast & Encoder Settings',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: cs.onSurface),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Configure default encoding profile, DVR recording, latency, and institute RTMP endpoint',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
              ElevatedButton.icon(
                onPressed: _isSaving ? null : _saveSettings,
                icon: _isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.save, size: 18),
                label: const Text('Save Settings'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: cs.primary,
                  foregroundColor: cs.onPrimary,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.7)),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 560;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Default Encoding Profile',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurface),
                    ),
                    const SizedBox(height: 16),
                    if (isCompact) ...[
                      _dropdownField(
                        cs,
                        'Default Stream Quality',
                        _defaultQuality,
                        const [
                          '1080p (Full HD)',
                          '720p (HD)',
                          '480p (SD)',
                          '4K (Ultra HD)'
                        ],
                        (v) => setState(() => _defaultQuality = v),
                      ),
                      const SizedBox(height: 14),
                      _dropdownField(
                        cs,
                        'Bitrate Strategy',
                        _defaultBitrate,
                        const [
                          'Auto (Recommended)',
                          'High (6000 Kbps)',
                          'Medium (3500 Kbps)',
                          'Low (1500 Kbps)'
                        ],
                        (v) => setState(() => _defaultBitrate = v),
                      ),
                    ] else
                      Row(
                        children: [
                          Expanded(
                            child: _dropdownField(
                              cs,
                              'Default Stream Quality',
                              _defaultQuality,
                              const [
                                '1080p (Full HD)',
                                '720p (HD)',
                                '480p (SD)',
                                '4K (Ultra HD)'
                              ],
                              (v) => setState(() => _defaultQuality = v),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: _dropdownField(
                              cs,
                              'Bitrate Strategy',
                              _defaultBitrate,
                              const [
                                'Auto (Recommended)',
                                'High (6000 Kbps)',
                                'Medium (3500 Kbps)',
                                'Low (1500 Kbps)'
                              ],
                              (v) => setState(() => _defaultBitrate = v),
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 14),
                    if (isCompact) ...[
                      _dropdownField(
                        cs,
                        'Default Privacy',
                        _defaultPrivacy,
                        const ['Public', 'Unlisted', 'Private'],
                        (v) => setState(() => _defaultPrivacy = v),
                      ),
                      const SizedBox(height: 14),
                      _dropdownField(
                        cs,
                        'Default Category',
                        _defaultCategory,
                        const [
                          'Education',
                          'Science',
                          'Mathematics',
                          'Exam Prep',
                          'Workshop'
                        ],
                        (v) => setState(() => _defaultCategory = v),
                      ),
                    ] else
                      Row(
                        children: [
                          Expanded(
                            child: _dropdownField(
                              cs,
                              'Default Privacy',
                              _defaultPrivacy,
                              const ['Public', 'Unlisted', 'Private'],
                              (v) => setState(() => _defaultPrivacy = v),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: _dropdownField(
                              cs,
                              'Default Category',
                              _defaultCategory,
                              const [
                                'Education',
                                'Science',
                                'Mathematics',
                                'Exam Prep',
                                'Workshop'
                              ],
                              (v) => setState(() => _defaultCategory = v),
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 22),
                    Divider(color: cs.outlineVariant.withValues(alpha: 0.5)),
                    const SizedBox(height: 14),
                    Text(
                      'Advanced Stream Controls',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurface),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      title: const Text('Auto-Record Live Broadcasts',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w500)),
                      subtitle: const Text(
                          'Automatically save recordings to archive catalog',
                          style: TextStyle(fontSize: 12)),
                      value: _autoRecord,
                      onChanged: (v) => setState(() => _autoRecord = v),
                      contentPadding: EdgeInsets.zero,
                    ),
                    SwitchListTile(
                      title: const Text('Ultra-Low Latency Mode (LL-HLS)',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w500)),
                      subtitle: const Text(
                          'Reduce stream delay below 3 seconds for real-time Q&A',
                          style: TextStyle(fontSize: 12)),
                      value: _lowLatency,
                      onChanged: (v) => setState(() => _lowLatency = v),
                      contentPadding: EdgeInsets.zero,
                    ),
                    SwitchListTile(
                      title: const Text('Enable Viewer DVR Scrubbing',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w500)),
                      subtitle: const Text(
                          'Allow students to rewind up to 30 minutes during live class',
                          style: TextStyle(fontSize: 12)),
                      value: _dvrEnabled,
                      onChanged: (v) => setState(() => _dvrEnabled = v),
                      contentPadding: EdgeInsets.zero,
                    ),
                    SwitchListTile(
                      title: const Text('Cross-Platform Chat Relay',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w500)),
                      subtitle: const Text(
                          'Bridge comments from YouTube/Facebook into class chat',
                          style: TextStyle(fontSize: 12)),
                      value: _chatRelay,
                      onChanged: (v) => setState(() => _chatRelay = v),
                      contentPadding: EdgeInsets.zero,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Institute RTMP Ingestion Server',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface),
                    ),
                    const SizedBox(height: 6),
                    TextFormField(
                      controller: _rtmpUrlController,
                      decoration: InputDecoration(
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        suffixIcon: IconButton(
                          tooltip: 'Copy RTMP URL',
                          icon: const Icon(Icons.copy, size: 17),
                          onPressed: () {
                            Clipboard.setData(
                                ClipboardData(text: _rtmpUrlController.text));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text('RTMP Server URL copied!')),
                            );
                          },
                        ),
                      ),
                    ),
                    if (streamKey.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                              color: cs.outlineVariant.withValues(alpha: 0.6)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.vpn_key_outlined, size: 16),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Institute Stream Key: ••••••••${streamKey.length > 4 ? streamKey.substring(streamKey.length - 4) : streamKey}',
                                style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () {
                                Clipboard.setData(
                                    ClipboardData(text: streamKey));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text(
                                          'Institute stream key copied!')),
                                );
                              },
                              icon: const Icon(Icons.copy, size: 15),
                              label: const Text('Copy Key'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _dropdownField(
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
        Text(
          label,
          style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurface),
        ),
        const SizedBox(height: 6),
        AppSearchableDropdownFormField<String>.fromMenuItems(
          key: ValueKey('bcast-setting-$label-$safeVal'),
          initialValue: safeVal,
          items: items
              .map((e) => DropdownMenuItem(value: e, child: Text(e)))
              .toList(),
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
          decoration: InputDecoration(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        ),
      ],
    );
  }
}
