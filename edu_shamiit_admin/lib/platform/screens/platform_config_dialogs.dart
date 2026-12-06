import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_widgets.dart';

Future<void> showProviderTestResultDialog(
  BuildContext context, {
  required Map<String, dynamic> result,
}) async {
  final steps = (result['steps'] as List<dynamic>? ?? [])
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList();
  final healthy = result['healthy'] == true;

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      insetPadding: const ResponsiveInsetPadding(),
      title: Row(
        children: [
          Icon(
            healthy ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
            color: healthy ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Diagnostics • ${result['setting_key']}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  PlatformStatusBadge(healthy ? 'healthy' : 'warning'),
                  Chip(label: Text('Provider: ${result['provider'] ?? '-'}')),
                ],
              ),
              const SizedBox(height: 12),
              ...steps.map((st) {
                final ok = st['passed'] == true;
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                    color: ok ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                    size: 18,
                  ),
                  title: Text(
                    '${st['step']}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text('${st['detail'] ?? ''}'),
                );
              }),
            ],
          ),
        ),
      ),
      actions: [
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Close Diagnostics'),
        ),
      ],
    ),
  );
}

Future<bool> showVersionDiffDialog(
  BuildContext context, {
  required Map<String, dynamic> versionEntry,
  required Map<String, dynamic>? currentSetting,
}) async {
  final snap = Map<String, dynamic>.from(versionEntry['value_json'] as Map? ?? {});
  final live = Map<String, dynamic>.from(currentSetting?['value_json'] as Map? ?? {});
  final keys = <String>{...snap.keys, ...live.keys}.toList()..sort();

  final rollback = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      insetPadding: const ResponsiveInsetPadding(maxWidth: 560),
      title: Text(
        'Snapshot ${versionEntry['setting_key']} • v${versionEntry['version']}',
      ),
      content: SizedBox(
        width: 560,
        height: (MediaQuery.sizeOf(ctx).height -
                MediaQuery.viewInsetsOf(ctx).bottom -
                180)
            .clamp(180.0, 380.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Change Note: ${versionEntry['change_note'] ?? 'Snapshot'} • By: ${versionEntry['changed_by_email'] ?? 'System'}',
              style: GoogleFonts.dmSans(
                fontSize: 12.5,
                color: Theme.of(ctx).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.separated(
                itemCount: keys.length,
                separatorBuilder: (_, __) => const Divider(height: 12),
                itemBuilder: (ctx, i) {
                  final k = keys[i];
                  final oldV = jsonEncode(snap[k]);
                  final newV = jsonEncode(live[k]);
                  final changed = oldV != newV;
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 3,
                        child: Text(
                          k,
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 4,
                        child: Text(
                          'Snapshot: $oldV',
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 11.5,
                            color: changed
                                ? const Color(0xFFF59E0B)
                                : Theme.of(ctx).colorScheme.onSurface,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 4,
                        child: Text(
                          'Live: $newV',
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 11.5,
                            color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Close'),
        ),
        ElevatedButton.icon(
          icon: const Icon(Icons.restore_rounded, size: 16),
          label: Text('Rollback to v${versionEntry['version']}'),
          onPressed: () => Navigator.pop(ctx, true),
        ),
      ],
    ),
  );
  return rollback == true;
}

Future<bool> showAddLookupOptionDialog(
  BuildContext context, {
  required String lookupKey,
}) async {
  final codeCtrl = TextEditingController();
  final nameCtrl = TextEditingController();
  final sortCtrl = TextEditingController(text: '20');
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: Text('Add Lookup Option • $lookupKey'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: codeCtrl,
                  decoration: const InputDecoration(labelText: 'Value Code *'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Display Label *'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: sortCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Sort Order'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: saving
                ? null
                : () async {
                    if (codeCtrl.text.trim().isEmpty ||
                        nameCtrl.text.trim().isEmpty) {
                      showPlatformToast(
                        ctx,
                        'Code and Display Label are required.',
                        isError: true,
                      );
                      return;
                    }
                    setS(() => saving = true);
                    try {
                      await ApiService().post(
                        '/platform/lookups/$lookupKey/values',
                        {
                          'value_code': codeCtrl.text.trim(),
                          'value_name': nameCtrl.text.trim(),
                          'sort_order': int.tryParse(sortCtrl.text) ?? 20,
                          'status': 'ACTIVE',
                        },
                      );
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) {
                        showPlatformToast(ctx, e.toString(), isError: true);
                      }
                    }
                  },
            child: Text(saving ? 'Saving...' : 'Save Option'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}
