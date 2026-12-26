import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';

/// Partner & Platform Public Website CMS screen.
/// Allows partners to customize their Partner Portal public website AND any of
/// their owned institutes' public websites, with every piece of content saved
/// dynamically in PostgreSQL (`public_website_configs`).
class PlatformPublicWebsiteScreen extends ConsumerStatefulWidget {
  const PlatformPublicWebsiteScreen({super.key});

  @override
  ConsumerState<PlatformPublicWebsiteScreen> createState() =>
      _PlatformPublicWebsiteScreenState();
}

class _PlatformPublicWebsiteScreenState
    extends ConsumerState<PlatformPublicWebsiteScreen> {
  final _api = ApiService();
  List<Map<String, dynamic>> _targets = const [];
  String _initialScopeType = 'partner';
  String? _initialScopeId;
  bool _loadingTargets = true;

  @override
  void initState() {
    super.initState();
    _loadTargets();
  }

  Future<void> _loadTargets() async {
    final pAuth = ref.read(platformAuthProvider);
    final pid = (pAuth.user?['partner_id'] ?? '').toString().trim();
    final isPartnerScoped = pAuth.isPartnerScoped && pid.isNotEmpty;

    final list = <Map<String, dynamic>>[];
    if (isPartnerScoped) {
      _initialScopeType = 'partner';
      _initialScopeId = pid;
      final partnerLabel =
          (TenantDomainService.instance.companyName ?? '').trim().isNotEmpty
              ? '${TenantDomainService.instance.companyName} (Partner Portal)'
              : 'My Partner Website';
      list.add({
        'scope_type': 'partner',
        'scope_id': pid,
        'label': partnerLabel,
      });
    } else {
      _initialScopeType = 'global';
      _initialScopeId = null;
      list.add({
        'scope_type': 'global',
        'scope_id': '',
        'label': 'Global Default Portal Website',
      });
      if (pid.isNotEmpty) {
        list.add({
          'scope_type': 'partner',
          'scope_id': pid,
          'label': 'Partner Portal ($pid)',
        });
      }
      try {
        final pRes = await _api.get('/platform/partners', query: {'limit': '100'});
        final pItems = (pRes['data']?['items'] ??
                pRes['items'] ??
                (pRes['data'] is List ? pRes['data'] : const []))
            as List<dynamic>;
        for (final item in pItems) {
          if (item is Map) {
            final id = item['id']?.toString() ?? '';
            final name = item['company_name']?.toString() ?? id;
            if (id.isNotEmpty && !list.any((e) => e['scope_id'] == id)) {
              list.add({
                'scope_type': 'partner',
                'scope_id': id,
                'label': 'Partner: $name',
              });
            }
          }
        }
      } catch (_) {}
    }

    try {
      final res = await _api.get('/platform/institutes', query: {'limit': '100'});
      final rawItems = (res['data']?['items'] ??
              res['items'] ??
              (res['data'] is List ? res['data'] : const []))
          as List<dynamic>;
      for (final item in rawItems) {
        if (item is Map) {
          final id = item['id']?.toString() ?? '';
          final name = item['name']?.toString() ?? id;
          if (id.isNotEmpty) {
            list.add({
              'scope_type': 'institute',
              'scope_id': id,
              'label': 'Institute: $name',
            });
          }
        }
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _targets = list;
        _loadingTargets = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loadingTargets) {
      return const Center(child: CircularProgressIndicator());
    }
    return Padding(
      padding: const EdgeInsets.all(20),
      child: PublicWebsiteStudioWidget(
        platformMode: true,
        initialScopeType: _initialScopeType,
        initialScopeId: _initialScopeId,
        scopeTargets: _targets,
        onPreview: () async {
          await launchUrl(
            Uri.parse('/'),
            webOnlyWindowName: '_blank',
          );
        },
        onSaved: () {
          final td = TenantDomainService.instance;
          ref.read(systemConfigProvider.notifier).loadConfig(
                instituteId: td.instituteId,
                partnerId: td.partnerId,
              );
        },
      ),
    );
  }
}
