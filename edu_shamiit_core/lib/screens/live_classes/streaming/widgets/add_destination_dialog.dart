import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import '../models/broadcast_models.dart';
import '../providers/broadcast_provider.dart';

class AddDestinationDialog extends StatefulWidget {
  final BroadcastProvider provider;
  final BroadcastDestinationItem? existing;

  const AddDestinationDialog({
    super.key,
    required this.provider,
    this.existing,
  });

  @override
  State<AddDestinationDialog> createState() => _AddDestinationDialogState();
}

class _AddDestinationDialogState extends State<AddDestinationDialog> {
  final _formKey = GlobalKey<FormState>();
  late String _selectedPlatform;
  late final TextEditingController _nameController;
  late final TextEditingController _emailController;
  late final TextEditingController _rtmpController;
  late final TextEditingController _keyController;
  bool _obscureKey = true;
  bool _saveToAccounts = true;
  bool _isSubmitting = false;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _selectedPlatform = e?.platformKey ?? 'youtube';
    _nameController = TextEditingController(
      text: e?.destinationName ?? 'YouTube Live Stream',
    );
    _emailController = TextEditingController();
    _rtmpController = TextEditingController(
      text: e?.rtmpUrl ?? 'rtmp://a.rtmp.youtube.com/live2',
    );
    _keyController = TextEditingController(text: e?.streamKey ?? '');
  }

  void _onPlatformChanged(String? platform) {
    if (platform == null || _isEdit) return;
    setState(() {
      _selectedPlatform = platform;
      if (platform == 'youtube') {
        _nameController.text = 'YouTube Live Stream';
        _rtmpController.text = 'rtmp://a.rtmp.youtube.com/live2';
      } else if (platform == 'facebook') {
        _nameController.text = 'Facebook Live Stream';
        _rtmpController.text = 'rtmps://live-api-s.facebook.com:443/rtmp/';
      } else if (platform == 'twitch') {
        _nameController.text = 'Twitch Live Channel';
        _rtmpController.text = 'rtmp://live.twitch.tv/app';
      } else if (platform == 'linkedin') {
        _nameController.text = 'LinkedIn Live Event';
        _rtmpController.text = 'rtmps://1-push-rtmp.linkedin.com:443/live/';
      } else if (platform == 'instagram') {
        _nameController.text = 'Instagram Live Producer';
        _rtmpController.text = 'rtmps://live-upload.instagram.com:443/rtmp/';
      } else if (platform == 'teams') {
        _nameController.text = 'Microsoft Teams Relay';
        _rtmpController.text = 'rtmp://ingest.teams.microsoft.com/live';
      } else if (platform == 'zoom') {
        _nameController.text = 'Zoom Live Stream';
        _rtmpController.text = 'rtmp://live.zoom.us/live';
      } else {
        _nameController.text = 'Custom RTMP Relay';
        _rtmpController.text = 'rtmp://live.edushamiit.internal/stream';
      }
    });
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSubmitting = true);

    bool success;
    if (_isEdit) {
      success = await widget.provider.updateDestination(
        destinationId: widget.existing!.id,
        name: _nameController.text.trim(),
        rtmpUrl: _rtmpController.text.trim(),
        streamKey: _keyController.text.trim(),
      );
    } else if (_saveToAccounts) {
      final accRes = await widget.provider.connectManualPlatformAccount(
        platformKey: _selectedPlatform,
        channelName: _nameController.text.trim(),
        accountEmail: _emailController.text.trim(),
        serverUrl: _rtmpController.text.trim(),
        streamKey: _keyController.text.trim(),
      );
      final accountId = (accRes['accountId'] as num?)?.toInt();
      if (accRes['success'] == true && accountId != null) {
        final attachRes =
            await widget.provider.attachAccountToBroadcast(accountId);
        success = attachRes['success'] == true;
      } else {
        success = await widget.provider.addDestination(
          platformKey: _selectedPlatform,
          name: _nameController.text.trim(),
          rtmpUrl: _rtmpController.text.trim(),
          streamKey: _keyController.text.trim(),
        );
      }
    } else {
      success = await widget.provider.addDestination(
        platformKey: _selectedPlatform,
        name: _nameController.text.trim(),
        rtmpUrl: _rtmpController.text.trim(),
        streamKey: _keyController.text.trim(),
      );
    }

    if (mounted) {
      setState(() => _isSubmitting = false);
      if (success) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isEdit
                ? 'Destination updated successfully!'
                : 'Destination added successfully!'),
            backgroundColor: const Color(0xFF16A34A),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isEdit
                ? 'Failed to update destination.'
                : 'Failed to add destination.'),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _rtmpController.dispose();
    _keyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Row(
                          children: [
                            Icon(
                              _isEdit ? Icons.edit_outlined : Icons.add_to_queue,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                _isEdit
                                    ? 'Edit Broadcast Destination'
                                    : 'Add Broadcast Destination',
                                style: const TextStyle(
                                    fontSize: 18, fontWeight: FontWeight.bold),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const Divider(height: 24),
                  if (!_isEdit && _selectedPlatform == 'youtube') ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFF0000).withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color:
                                const Color(0xFFFF0000).withValues(alpha: 0.25)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.play_circle_filled,
                              color: Color(0xFFFF0000), size: 22),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Connect your Google account to auto-create YouTube RTMP URL, key & watch link.',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton(
                            onPressed: _isSubmitting
                                ? null
                                : () async {
                                    Navigator.of(context).pop();
                                    final res = await widget.provider
                                        .connectYouTubeWithGoogle();
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          res['message']?.toString() ??
                                              'YouTube connection updated',
                                        ),
                                      ),
                                    );
                                  },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFDC2626),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                            ),
                            child: const Text('Connect Google'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const Text('Platform',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 6),
                  AbsorbPointer(
                    absorbing: _isEdit,
                    child: Opacity(
                      opacity: _isEdit ? 0.65 : 1.0,
                      child: AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: _selectedPlatform,
                        items: const [
                          DropdownMenuItem(
                              value: 'youtube', child: Text('YouTube Live')),
                          DropdownMenuItem(
                              value: 'facebook', child: Text('Facebook Live')),
                          DropdownMenuItem(
                              value: 'twitch', child: Text('Twitch')),
                          DropdownMenuItem(
                              value: 'linkedin', child: Text('LinkedIn Live')),
                          DropdownMenuItem(
                              value: 'instagram', child: Text('Instagram Live')),
                          DropdownMenuItem(
                              value: 'teams', child: Text('Microsoft Teams')),
                          DropdownMenuItem(
                              value: 'zoom', child: Text('Zoom Live')),
                          DropdownMenuItem(
                              value: 'custom_rtmp', child: Text('Custom RTMP')),
                        ],
                        onChanged: _onPlatformChanged,
                        decoration: InputDecoration(
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8)),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text('Destination / Channel Name *',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _nameController,
                    decoration: InputDecoration(
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                    validator: (v) =>
                        v == null || v.trim().isEmpty ? 'Name required' : null,
                  ),
                  if (!_isEdit) ...[
                    const SizedBox(height: 12),
                    const Text('Account Email / Handle (Optional)',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
                    const SizedBox(height: 6),
                    TextFormField(
                      controller: _emailController,
                      decoration: InputDecoration(
                        hintText: 'e.g. creator@gmail.com or @channel',
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  const Text('RTMP / RTMPS Server URL *',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _rtmpController,
                    decoration: InputDecoration(
                      hintText: 'rtmp://... or rtmps://...',
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) {
                        return 'RTMP URL required';
                      }
                      if (!v.trim().startsWith('rtmp://') &&
                          !v.trim().startsWith('rtmps://')) {
                        return 'Must start with rtmp:// or rtmps://';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 14),
                  const Text('Stream Key *',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _keyController,
                    obscureText: _obscureKey,
                    decoration: InputDecoration(
                      hintText: 'Enter stream key provided by platform',
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscureKey
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 18,
                        ),
                        onPressed: () =>
                            setState(() => _obscureKey = !_obscureKey),
                      ),
                    ),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'Stream key required'
                        : null,
                  ),
                  if (!_isEdit) ...[
                    const SizedBox(height: 10),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: _saveToAccounts,
                      onChanged: (v) =>
                          setState(() => _saveToAccounts = v ?? true),
                      title: const Text(
                        'Save to Connected Accounts for future multi-platform simulcasts',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 12),
                      ElevatedButton(
                        onPressed: _isSubmitting ? null : _submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: theme.colorScheme.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 12),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                        ),
                        child: _isSubmitting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : Text(
                                _isEdit ? 'Update Destination' : 'Save Destination'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
