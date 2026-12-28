import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';


class PlatformVaultScreen extends ConsumerStatefulWidget {
  const PlatformVaultScreen({super.key});

  @override
  ConsumerState<PlatformVaultScreen> createState() => _PlatformVaultScreenState();
}

class _PlatformVaultScreenState extends ConsumerState<PlatformVaultScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _aiProviders = [];
  int _total = 0;
  int _page = 1;
  int _pageSize = 15;
  String _search = '';
  String _typeFilter = 'all';
  String _envFilter = 'all';
  String _statusFilter = 'all';
  String _sortBy = 'secret_name';
  String _sortDir = 'ASC';

  int? get _sortColIdx => switch (_sortBy) {
        'secret_name' => 0,
        'secret_path' => 1,
        'secret_type' => 2,
        'environment' => 3,
        'version' => 5,
        'status' => 6,
        _ => null,
      };

  void _onSort(String sortKey, bool asc) {
    setState(() {
      if (_sortBy == sortKey) {
        _sortDir = _sortDir == 'ASC' ? 'DESC' : 'ASC';
      } else {
        _sortBy = sortKey;
        _sortDir = asc ? 'ASC' : 'DESC';
      }
      _page = 1;
    });
    _load();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      try {
        final aiRes = await ApiService().get('/platform/vault/ai-providers', useCache: false);
        if (mounted && aiRes['success'] == true && aiRes['data'] is List) {
          _aiProviders = (aiRes['data'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        }
      } catch (_) {}
      final q = [
        if (_search.isNotEmpty) 'search=${Uri.encodeQueryComponent(_search)}',
        if (_typeFilter != 'all') 'secret_type=$_typeFilter',
        if (_envFilter != 'all') 'environment=$_envFilter',
        if (_statusFilter != 'all') 'status=$_statusFilter',
        'page=$_page',
        'page_size=$_pageSize',
        'sort_by=$_sortBy',
        'sort_dir=$_sortDir',
      ].join('&');
      final res = await ApiService().get('/platform/vault/secrets?$q', useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        final raw = (res['data']['items'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (mounted) {
          setState(() {
            _items = raw;
            _total = (res['data']['total'] as int?) ?? raw.length;
            _loading = false;
          });
        }
      } else {
        throw Exception(res['detail'] ?? 'Failed to load vault secrets');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _revealSecret(Map<String, dynamic> secret) async {
    try {
      final res = await ApiService().get('/platform/vault/secrets/${secret['id']}/reveal', useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        final plain = '${res['data']['value'] ?? res['data']['secret_value'] ?? ''}';
        if (!mounted) return;
        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            insetPadding: const ResponsiveInsetPadding(),
            title: Text('Decrypted Secret: ${secret['secret_name']}'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Path: ${secret['secret_path']} • Version v${secret['version'] ?? 1}', style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3)),
                      ),
                      child: SelectableText(plain, style: GoogleFonts.jetBrainsMono(fontSize: 13, fontWeight: FontWeight.w700)),
                    ),
                    const SizedBox(height: 8),
                    const Text('This reveal action has been logged in the immutable platform audit trail.', style: TextStyle(fontSize: 11, color: Colors.orange)),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: plain));
                  showPlatformToast(context, 'Secret copied to clipboard.');
                },
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copy'),
              ),
              ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
            ],
          ),
        );
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  void _openAiProviderSlot(Map<String, dynamic> prov) {
    final sName = '${prov['secret_name'] ?? ''}'.toUpperCase();
    Map<String, dynamic>? existing;
    for (final s in _items) {
      final u = '${s['secret_name'] ?? ''}'.toUpperCase();
      if (u == sName ||
          (sName == 'XAI_API_KEY' && u == 'GROK_API_KEY') ||
          (sName == 'GEMINI_API_KEY' && u == 'GOOGLE_API_KEY')) {
        existing = s;
        break;
      }
    }
    if (existing != null) {
      _openUpsertDialog(existing);
    } else {
      _openUpsertDialog(
        null,
        '${prov['secret_name'] ?? ''}',
        '${prov['secret_path'] ?? 'ai'}',
        '${prov['secret_type'] ?? 'api_key'}',
        '${prov['description'] ?? ''}',
      );
    }
  }

  Future<void> _openUpsertDialog([
    Map<String, dynamic>? existing,
    String? prefillName,
    String? prefillPath,
    String? prefillType,
    String? prefillDesc,
  ]) async {
    final lookups = ref.read(platformLookupsProvider);
    final types = lookups.valuesFor('VAULT_SECRET_TYPE').map((e) => '${e['code']}').toList();
    if (types.isEmpty) types.addAll(['api_key', 'smtp', 'database', 'webhook', 'oauth', 'encryption', 'certificate', 'other']);
    final envs = lookups.valuesFor('VAULT_ENVIRONMENT').map((e) => '${e['code']}').toList();
    if (envs.isEmpty) envs.addAll(['production', 'staging', 'development']);

    final nameCtrl = TextEditingController(text: existing?['secret_name']?.toString() ?? prefillName ?? '');
    final pathCtrl = TextEditingController(text: existing?['secret_path']?.toString() ?? prefillPath ?? 'platform/prod');
    final valCtrl = TextEditingController();
    final descCtrl = TextEditingController(text: existing?['description']?.toString() ?? prefillDesc ?? '');
    String secType = existing?['secret_type']?.toString() ?? prefillType ?? types.first;
    String env = existing?['environment']?.toString() ?? envs.first;
    if (!types.contains(secType)) types.add(secType);
    if (!envs.contains(env)) envs.add(env);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 520),
          title: Text(existing == null ? 'Store Encrypted Vault Secret' : 'Rotate / Update ${existing['secret_name']}'),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (existing == null) ...[
                    const Text(
                      'AI PROVIDER QUICK TEMPLATES',
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.9),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final tpl in const [
                          ('XAI_API_KEY', 'ai/grok', 'api_key', 'xAI Grok API Key (xai-...) for Partner AI Chat'),
                          ('GEMINI_API_KEY', 'ai/gemini', 'api_key', 'Google Gemini API Key (AIza...)'),
                          ('GROQ_API_KEY', 'ai/groq', 'api_key', 'Groq Cloud Inference API Key (gsk_...)'),
                          ('OPENAI_API_KEY', 'ai/openai', 'api_key', 'OpenAI API Key (sk-...)'),
                          ('OPENROUTER_API_KEY', 'ai/openrouter', 'api_key', 'OpenRouter Multi-Model Key (sk-or-...)'),
                          ('CLOUDFLARE_API_KEY', 'ai/cloudflare', 'api_key', 'Cloudflare Workers AI Bearer Token'),
                          ('CLOUDFLARE_ACCOUNT_ID', 'ai/cloudflare', 'other', 'Cloudflare Account ID'),
                          ('AI_PROVIDER_PRIORITY', 'ai', 'other', 'Failover order e.g. grok,gemini,groq,openai'),
                        ])
                          ActionChip(
                            visualDensity: VisualDensity.compact,
                            label: Text(tpl.$1, style: GoogleFonts.jetBrainsMono(fontSize: 10.5)),
                            onPressed: () => setS(() {
                              nameCtrl.text = tpl.$1;
                              pathCtrl.text = tpl.$2;
                              secType = types.contains(tpl.$3) ? tpl.$3 : types.first;
                              descCtrl.text = tpl.$4;
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Secret Name *', hintText: 'XAI_API_KEY / GEMINI_API_KEY')),
                  const SizedBox(height: 10),
                  TextField(controller: pathCtrl, decoration: const InputDecoration(labelText: 'Secret Namespace / Path')),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: secType,
                          labelText: 'Secret Type',
                          items: types,
                          onChanged: (v) {
                            if (v != null) setS(() => secType = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: env,
                          labelText: 'Environment',
                          items: envs,
                          onChanged: (v) {
                            if (v != null) setS(() => env = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: valCtrl,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: existing == null ? 'Secret Value (AES-PGCrypto Encrypted) *' : 'New Secret Value (leave blank to keep value & update metadata)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Purpose & Rotation Notes')),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                if (existing == null && valCtrl.text.trim().isEmpty) {
                  showPlatformToast(ctx, 'Secret value is required when creating.', isError: true);
                  return;
                }
                try {
                  final body = {
                    'secret_name': nameCtrl.text.trim(),
                    'secret_path': pathCtrl.text.trim().isEmpty ? 'platform/prod' : pathCtrl.text.trim(),
                    'secret_type': secType,
                    'environment': env,
                    'description': descCtrl.text.trim(),
                    if (valCtrl.text.isNotEmpty) 'secret_value': valCtrl.text,
                  };
                  if (existing == null) {
                    await ApiService().post('/platform/vault/secrets', body);
                  } else {
                    await ApiService().put('/platform/vault/secrets/${existing['id']}', body);
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                }
              },
              child: Text(existing == null ? 'Encrypt & Store' : 'Save / Rotate'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      if (mounted) showPlatformToast(context, 'Vault secret saved securely.');
      _load();
    }
  }

  Future<void> _deleteSecret(Map<String, dynamic> s) async {
    final yes = await showPlatformConfirmDialog(
      context,
      title: 'Revoke & Delete "${s['secret_name']}"?',
      message: 'This removes all encrypted versions of this secret from the Platform Vault.',
      confirmLabel: 'Delete Secret',
      confirmColor: const Color(0xFFEF4444),
    );
    if (!yes) return;
    try {
      await ApiService().delete('/platform/vault/secrets/${s['id']}');
      if (mounted) showPlatformToast(context, 'Secret deleted.');
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lookups = ref.watch(platformLookupsProvider);
    final typeOpts = ['all', ...lookups.valuesFor('VAULT_SECRET_TYPE').map((e) => '${e['code']}')];
    if (typeOpts.length == 1) typeOpts.addAll(['api_key', 'smtp', 'database', 'webhook', 'oauth', 'encryption', 'certificate', 'other']);
    final envOpts = ['all', ...lookups.valuesFor('VAULT_ENVIRONMENT').map((e) => '${e['code']}')];
    if (envOpts.length == 1) envOpts.addAll(['production', 'staging', 'development']);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlatformPageHeader(
            eyebrow: 'Zero-Trust Key Management',
            title: 'Platform Secrets Vault',
            subtitle: 'PGCrypto-encrypted credentials, payment gateway keys, and webhook signing secrets with version rotation & audit logging.',
            icon: Icons.vpn_key_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              PlatformPageHeader.primaryButton(
                onPressed: () => _openUpsertDialog(),
                icon: Icons.add_moderator_rounded,
                label: 'New Secret',
              ),
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(builder: (ctx, c) {
            final w = c.maxWidth >= 760 ? (c.maxWidth - 28) / 3 : c.maxWidth;
            final prodCount = _items.where((i) => '${i['environment']}' == 'production').length;
            final activeCount = _items.where((i) => '${i['status']}'.toLowerCase() == 'active').length;
            return Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                SizedBox(width: w, child: PlatformKpiCard(label: 'Stored Secrets', value: '$_total', icon: Icons.lock_outline_rounded, color: cs.primary)),
                SizedBox(width: w, child: PlatformKpiCard(label: 'Active Secrets', value: '$activeCount', icon: Icons.verified_user_outlined, color: const Color(0xFF10B981))),
                SizedBox(width: w, child: PlatformKpiCard(label: 'Production Scope', value: '$prodCount', icon: Icons.shield_outlined, color: const Color(0xFF0284C7))),
              ],
            );
          }),
          const SizedBox(height: 16),
          PlatformSectionCard(
            title: 'AI Provider Credentials (Grok, Gemini, Groq, OpenAI, OpenRouter, Cloudflare)',
            subtitle: 'Configure any provider key below to activate Tenant-Isolated Partner AI Chat immediately',
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: (_aiProviders.isNotEmpty
                      ? _aiProviders
                      : const [
                          {'label': 'Grok (xAI)', 'secret_name': 'XAI_API_KEY', 'secret_path': 'ai/grok', 'secret_type': 'api_key', 'description': 'xAI Grok API Key (xai-...)'},
                          {'label': 'Google Gemini', 'secret_name': 'GEMINI_API_KEY', 'secret_path': 'ai/gemini', 'secret_type': 'api_key', 'description': 'Google Gemini API Key (AIza...)'},
                          {'label': 'Groq Cloud', 'secret_name': 'GROQ_API_KEY', 'secret_path': 'ai/groq', 'secret_type': 'api_key', 'description': 'Groq API Key (gsk_...)'},
                          {'label': 'OpenAI', 'secret_name': 'OPENAI_API_KEY', 'secret_path': 'ai/openai', 'secret_type': 'api_key', 'description': 'OpenAI API Key (sk-...)'},
                          {'label': 'OpenRouter', 'secret_name': 'OPENROUTER_API_KEY', 'secret_path': 'ai/openrouter', 'secret_type': 'api_key', 'description': 'OpenRouter API Key'},
                          {'label': 'Cloudflare Workers AI', 'secret_name': 'CLOUDFLARE_API_KEY', 'secret_path': 'ai/cloudflare', 'secret_type': 'api_key', 'description': 'Cloudflare Workers AI Token'},
                          {'label': 'Cloudflare Account ID', 'secret_name': 'CLOUDFLARE_ACCOUNT_ID', 'secret_path': 'ai/cloudflare', 'secret_type': 'other', 'description': 'Cloudflare Account ID'},
                          {'label': 'Provider Priority', 'secret_name': 'AI_PROVIDER_PRIORITY', 'secret_path': 'ai', 'secret_type': 'other', 'description': 'Failover priority e.g. grok,gemini,groq'},
                        ])
                  .map((prov) {
                final sName = '${prov['secret_name'] ?? ''}';
                final configured = prov['configured'] == true ||
                    _items.any((s) => '${s['secret_name']}'.toUpperCase() == sName.toUpperCase() && '${s['status']}'.toLowerCase() == 'active');
                final inherited = prov['inherited_global'] == true && !configured;
                return InkWell(
                  onTap: () => _openAiProviderSlot(Map<String, dynamic>.from(prov)),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(
                      color: configured
                          ? const Color(0xFF10B981).withValues(alpha: 0.1)
                          : (inherited ? cs.primary.withValues(alpha: 0.08) : Theme.of(context).scaffoldBackgroundColor),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: configured
                            ? const Color(0xFF10B981).withValues(alpha: 0.45)
                            : (inherited ? cs.primary.withValues(alpha: 0.35) : cs.outline.withValues(alpha: 0.25)),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          configured
                              ? Icons.check_circle_rounded
                              : (inherited ? Icons.cloud_done_outlined : Icons.vpn_key_outlined),
                          size: 15,
                          color: configured ? const Color(0xFF10B981) : cs.primary,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '${prov['label'] ?? sName}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                              ),
                              Text(
                                configured
                                    ? '$sName • Tenant Key Active'
                                    : (inherited ? '$sName • Global Active (Override)' : '$sName • Configure Key'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.jetBrainsMono(
                                  fontSize: 10,
                                  color: configured ? const Color(0xFF10B981) : cs.onSurface.withValues(alpha: 0.65),
                                ),
                              ),
                            ],
                          ),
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
            title: 'Encrypted Vault Registry ($_total)',
            trailing: [
              SizedBox(
                width: 210,
                child: TextField(
                  decoration: const InputDecoration(hintText: 'Search secret or path...', prefixIcon: Icon(Icons.search, size: 16), isDense: true),
                  onSubmitted: (v) {
                    setState(() {
                      _search = v.trim();
                      _page = 1;
                    });
                    _load();
                  },
                ),
              ),
              SizedBox(
                width: 150,
                child: AppSearchableDropdown<String>(
                  value: _typeFilter,
                  label: 'Type',
                  items: typeOpts,
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _typeFilter = v;
                        _page = 1;
                      });
                      _load();
                    }
                  },
                ),
              ),
              SizedBox(
                width: 140,
                child: AppSearchableDropdown<String>(
                  value: _envFilter,
                  label: 'Env',
                  items: envOpts,
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _envFilter = v;
                        _page = 1;
                      });
                      _load();
                    }
                  },
                ),
              ),
              SizedBox(
                width: 120,
                child: AppSearchableDropdown<String>(
                  value: _statusFilter,
                  label: 'Status',
                  items: (() {
                    final opts = ref
                        .watch(platformLookupsProvider)
                        .optionsFor('VAULT_SECRET_STATUS')
                        .map((e) => e.code)
                        .toList();
                    return ['all', ...(opts.isNotEmpty ? opts : const ['active', 'revoked'])];
                  })(),
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _statusFilter = v;
                        _page = 1;
                      });
                      _load();
                    }
                  },
                ),
              ),
            ],
            child: _loading && _items.isEmpty
                ? const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
                : _error != null && _items.isEmpty
                    ? PlatformErrorState(message: _error!, onRetry: _load)
                    : _items.isEmpty
                        ? PlatformEmptyState(
                            title: 'No Vault Secrets Found',
                            subtitle: 'Create an encrypted API key or credential to securely manage platform infrastructure.',
                            icon: Icons.vpn_key_off_outlined,
                            action: PlatformPageHeader.primaryButton(onPressed: () => _openUpsertDialog(), icon: Icons.add, label: 'Add Secret'),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: ResizableDataTable(
                                  sortColumnIndex: _sortColIdx,
                                  sortAscending: _sortDir == 'ASC',
                                  columns: [
                                    DataColumn(label: const Text('Secret Name'), onSort: (_, asc) => _onSort('secret_name', asc)),
                                    DataColumn(label: const Text('Path'), onSort: (_, asc) => _onSort('secret_path', asc)),
                                    DataColumn(label: const Text('Type'), onSort: (_, asc) => _onSort('secret_type', asc)),
                                    DataColumn(label: const Text('Environment'), onSort: (_, asc) => _onSort('environment', asc)),
                                    const DataColumn(label: Text('Masked Value')),
                                    DataColumn(label: const Text('Ver'), numeric: true, onSort: (_, asc) => _onSort('version', asc)),
                                    DataColumn(label: const Text('Status'), onSort: (_, asc) => _onSort('status', asc)),
                                    const DataColumn(label: Text('Actions')),
                                  ],
                                  rows: _items.map((s) => DataRow(cells: [
                                    DataCell(Text('${s['secret_name']}', style: TextStyle(fontWeight: FontWeight.w700, color: cs.primary))),
                                    DataCell(Text('${s['secret_path'] ?? ''}', style: GoogleFonts.jetBrainsMono(fontSize: 11.5))),
                                    DataCell(Text('${s['secret_type'] ?? ''}')),
                                    DataCell(PlatformStatusBadge('${s['environment'] ?? 'production'}')),
                                    DataCell(Text('${s['masked_preview'] ?? '••••'}', style: GoogleFonts.jetBrainsMono(fontSize: 11.5))),
                                    DataCell(Text('v${s['version'] ?? 1}')),
                                    DataCell(PlatformStatusBadge('${s['status'] ?? 'active'}')),
                                    DataCell(Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(tooltip: 'Reveal & Audit', icon: const Icon(Icons.visibility_outlined, size: 18), onPressed: () => _revealSecret(s)),
                                        IconButton(tooltip: 'Rotate / Edit', icon: const Icon(Icons.rotate_right_rounded, size: 18), onPressed: () => _openUpsertDialog(s)),
                                        IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFEF4444)), onPressed: () => _deleteSecret(s)),
                                      ],
                                    )),
                                  ])).toList(),
                                ),
                              ),
                              PlatformPaginationBar(
                                total: _total,
                                page: _page,
                                pageSize: _pageSize,
                                onPageChanged: (p) {
                                  setState(() => _page = p);
                                  _load();
                                },
                                onPageSizeChanged: (ps) {
                                  setState(() {
                                    _pageSize = ps;
                                    _page = 1;
                                  });
                                  _load();
                                },
                              ),
                            ],
                          ),
          ),
        ],
      ),
    );
  }
}
