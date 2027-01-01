import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../services/api_service.dart';

/// Full-featured Storage Servers & Vault Link Console:
/// - Lists configured storage profiles (Local, SFTP, FTP/FTPS, S3/MinIO, Supabase)
/// - Creates/edits profiles linked to encrypted Vault secrets (or auto-saves credentials to Vault)
/// - Runs live connection probes & switches the active upload server safely without breaking old files
/// - Starts & monitors background server-to-server file migrations
class StorageServersDialog extends StatefulWidget {
  final VoidCallback? onChanged;
  final ApiService? apiService;
  const StorageServersDialog({super.key, this.onChanged, this.apiService});

  @override
  State<StorageServersDialog> createState() => _StorageServersDialogState();
}

class _StorageServersDialogState extends State<StorageServersDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final ApiService _api;

  bool _loading = true;
  bool _busy = false;
  String? _statusMsg;
  bool _statusIsError = false;

  List<Map<String, dynamic>> _profiles = [];
  List<Map<String, dynamic>> _vaultOptions = [];
  List<Map<String, dynamic>> _migrations = [];
  String? _testingProfileId;

  // Create / Link form state
  bool _showCreateForm = false;
  String? _editingProfileId;
  final _nameCtrl = TextEditingController();
  String _driver = 'sftp';
  String? _selectedVaultSecretName;
  bool _createInlineVaultSecret = true;
  final _secretNameCtrl = TextEditingController();
  final _hostCtrl = TextEditingController();
  final _portCtrl = TextEditingController(text: '22');
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _basePathCtrl = TextEditingController(text: 'shamiit_docs');
  final _bucketCtrl = TextEditingController();
  final _endpointCtrl = TextEditingController();
  bool _useTls = true;
  bool _passiveMode = true;
  bool _readThroughCache = true;
  bool _activateOnSave = false;

  // Migration state
  String? _migSourceId;
  String? _migTargetId;

  @override
  void initState() {
    super.initState();
    _api = widget.apiService ?? ApiService();
    _tabController = TabController(length: 2, vsync: this);
    _loadAll();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _nameCtrl.dispose();
    _secretNameCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _basePathCtrl.dispose();
    _bucketCtrl.dispose();
    _endpointCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll({bool clearStatus = true}) async {
    setState(() {
      _loading = true;
      if (clearStatus) _statusMsg = null;
    });
    try {
      final results = await Future.wait([
        _api.get('/storage-profiles', useCache: false),
        _api.get('/storage-profiles/vault-options', useCache: false),
        _api.get('/storage-profiles/migrations', useCache: false),
      ]);
      if (!mounted) return;
      final profList = (results[0]['data']?['items'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final vaultList = (results[1]['data']?['items'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final migList = (results[2]['data']?['items'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      setState(() {
        _profiles = profList;
        _vaultOptions = vaultList;
        _migrations = migList;
        if (_migTargetId == null && profList.isNotEmpty) {
          final active = profList.where((p) => p['is_active'] == true).firstOrNull;
          _migTargetId = (active ?? profList.first)['id']?.toString();
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _statusIsError = true;
        _statusMsg = 'Failed to load storage configuration: $e';
      });
    }
  }

  void _openForm({Map<String, dynamic>? existing}) {
    setState(() {
      _showCreateForm = true;
      _editingProfileId = existing?['id']?.toString();
      _nameCtrl.text = (existing?['profile_name'] ?? '').toString();
      _driver = (existing?['driver'] ?? 'sftp').toString();
      _selectedVaultSecretName = existing?['vault_secret_name']?.toString();
      _createInlineVaultSecret = existing == null;
      _secretNameCtrl.text = existing != null
          ? (_selectedVaultSecretName ?? '')
          : 'DOC_STORAGE_${_driver.toUpperCase()}_${DateTime.now().millisecondsSinceEpoch % 1000}';
      _basePathCtrl.text = (existing?['base_path'] ?? '').toString();
      _bucketCtrl.text = (existing?['bucket_name'] ?? '').toString();
      _endpointCtrl.text = (existing?['public_base_url'] ?? '').toString();
      _portCtrl.text = _driver == 'ftp' ? '21' : (_driver == 'sftp' ? '22' : '');
      _hostCtrl.clear();
      _userCtrl.clear();
      _passCtrl.clear();
      final opts = existing?['options'] is Map
          ? Map<String, dynamic>.from(existing!['options'] as Map)
          : <String, dynamic>{};
      _readThroughCache = opts['read_through_cache'] != false;
      _activateOnSave = existing?['is_active'] == true;
    });
  }

  Future<void> _saveProfile() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() {
        _statusIsError = true;
        _statusMsg = 'Profile name is required.';
      });
      return;
    }

    setState(() {
      _busy = true;
      _statusMsg = null;
    });

    try {
      String? vaultName = _selectedVaultSecretName;
      if (_driver != 'local' && _createInlineVaultSecret && _hostCtrl.text.trim().isNotEmpty) {
        final secName = _secretNameCtrl.text.trim().isEmpty
            ? 'DOC_STORAGE_${_driver.toUpperCase()}_${DateTime.now().millisecondsSinceEpoch}'
            : _secretNameCtrl.text.trim();
        final secretJson = <String, dynamic>{
          if (_hostCtrl.text.trim().isNotEmpty) 'host': _hostCtrl.text.trim(),
          if (int.tryParse(_portCtrl.text.trim()) != null) 'port': int.parse(_portCtrl.text.trim()),
          if (_userCtrl.text.trim().isNotEmpty) 'username': _userCtrl.text.trim(),
          if (_passCtrl.text.trim().isNotEmpty) 'password': _passCtrl.text.trim(),
          if (_basePathCtrl.text.trim().isNotEmpty) 'base_path': _basePathCtrl.text.trim(),
          if (_bucketCtrl.text.trim().isNotEmpty) 'bucket': _bucketCtrl.text.trim(),
          if (_endpointCtrl.text.trim().isNotEmpty) 'endpoint_url': _endpointCtrl.text.trim(),
          if (_driver == 's3_minio') ...{
            'access_key': _userCtrl.text.trim(),
            'secret_key': _passCtrl.text.trim(),
          },
          'use_tls': _useTls,
          'passive_mode': _passiveMode,
        };
        await _api.post('/admin/vault/secrets', {
          'name': secName,
          'value': jsonEncode(secretJson),
          'path': 'storage/$_driver',
          'secret_type': 'Config',
          'description': 'Document storage credentials for $name ($_driver)',
          'scope': 'global',
        });
        vaultName = secName;
      }

      final payload = {
        'profile_name': name,
        'driver': _driver,
        'vault_secret_name': vaultName,
        'base_path': _basePathCtrl.text.trim(),
        'bucket_name': _bucketCtrl.text.trim().isEmpty ? null : _bucketCtrl.text.trim(),
        'public_base_url': _endpointCtrl.text.trim().isEmpty ? null : _endpointCtrl.text.trim(),
        'options': {
          'read_through_cache': _readThroughCache,
          'use_tls': _useTls,
          'passive_mode': _passiveMode,
        },
        'is_active': _activateOnSave,
      };

      if (_editingProfileId != null) {
        await _api.put('/storage-profiles/$_editingProfileId', payload);
      } else {
        await _api.post('/storage-profiles', payload);
      }

      widget.onChanged?.call();
      if (!mounted) return;
      setState(() {
        _showCreateForm = false;
        _busy = false;
        _statusIsError = false;
        _statusMsg = 'Storage profile saved cleanly.';
      });
      await _loadAll(clearStatus: false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusIsError = true;
        _statusMsg = 'Save failed: $e';
      });
    }
  }

  Future<void> _testConnection(String profileId) async {
    setState(() {
      _testingProfileId = profileId;
      _statusMsg = null;
    });
    try {
      final res = await _api.post('/storage-profiles/$profileId/test', {});
      final data = res['data'] as Map<String, dynamic>? ?? {};
      final healthy = data['healthy'] == true;
      if (!mounted) return;
      setState(() {
        _testingProfileId = null;
        _statusIsError = !healthy;
        _statusMsg = healthy
            ? (data['message']?.toString() ?? 'Connection healthy!')
            : 'Probe failed: ${data['error'] ?? 'Unable to connect'}';
      });
      await _loadAll(clearStatus: false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testingProfileId = null;
        _statusIsError = true;
        _statusMsg = 'Probe error: $e';
      });
    }
  }

  Future<void> _activateProfile(String profileId) async {
    setState(() {
      _busy = true;
      _statusMsg = null;
    });
    try {
      await _api.post('/storage-profiles/$profileId/activate', {});
      widget.onChanged?.call();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusIsError = false;
        _statusMsg = 'Active upload server switched. All existing files remain readable from their recorded servers.';
      });
      await _loadAll(clearStatus: false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusIsError = true;
        _statusMsg = 'Activation failed: $e';
      });
    }
  }

  Future<void> _startMigration() async {
    if (_migTargetId == null || _migTargetId!.isEmpty) return;
    setState(() {
      _busy = true;
      _statusMsg = null;
    });
    try {
      await _api.post('/storage-profiles/migrations', {
        'source_profile_id': _migSourceId,
        'target_profile_id': _migTargetId,
      });
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusIsError = false;
        _statusMsg = 'Background file migration started. You can continue working.';
      });
      await _loadAll(clearStatus: false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusIsError = true;
        _statusMsg = 'Migration start failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    final bg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);

    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      backgroundColor: bg,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880, maxHeight: 720),
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 16, 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.dns_rounded, color: primary, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Document Storage Servers & Vault Link',
                          style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          'Switch between Local, SFTP, FTP/FTPS, S3/MinIO, or Supabase using encrypted Vault credentials with zero broken links.',
                          style: GoogleFonts.dmSans(fontSize: 12, color: isDark ? Colors.white60 : const Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded),
                    tooltip: 'Refresh',
                    onPressed: _loadAll,
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            if (_statusMsg != null)
              Container(
                margin: const EdgeInsets.fromLTRB(22, 0, 22, 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: (_statusIsError ? Colors.red : const Color(0xFF10B981)).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: (_statusIsError ? Colors.red : const Color(0xFF10B981)).withValues(alpha: 0.35)),
                ),
                child: Row(
                  children: [
                    Icon(_statusIsError ? Icons.error_outline : Icons.check_circle_outline,
                        size: 16, color: _statusIsError ? Colors.red : const Color(0xFF10B981)),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_statusMsg!, style: GoogleFonts.dmSans(fontSize: 12))),
                  ],
                ),
              ),

            TabBar(
              controller: _tabController,
              tabs: [
                Tab(text: 'Storage Servers (${_profiles.length})'),
                Tab(text: 'Server Migration (${_migrations.length})'),
              ],
            ),

            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : TabBarView(
                      controller: _tabController,
                      children: [
                        _buildServersTab(isDark, primary, border),
                        _buildMigrationsTab(isDark, primary, border),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildServersTab(bool isDark, Color primary, Color border) {
    if (_showCreateForm) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  _editingProfileId != null ? 'Update Storage Profile' : 'Add Storage Server Profile',
                  style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(() => _showCreateForm = false),
                  child: const Text('Back to List'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Server Profile Name *',
                      hintText: 'e.g. Primary SFTP Vault Node',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _driver,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Driver', border: OutlineInputBorder()),
                    items: const [
                      DropdownMenuItem(value: 'sftp', child: Text('SFTP (SSH)')),
                      DropdownMenuItem(value: 'ftp', child: Text('FTP / FTPS')),
                      DropdownMenuItem(value: 's3_minio', child: Text('S3 / MinIO / R2')),
                      DropdownMenuItem(value: 'supabase', child: Text('Supabase Storage')),
                      DropdownMenuItem(value: 'local', child: Text('Local Volume')),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() {
                        _driver = v;
                        _portCtrl.text = v == 'ftp' ? '21' : (v == 'sftp' ? '22' : '');
                      });
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_driver != 'local') ...[
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Save credentials securely into Vault now'),
                subtitle: const Text('Encrypts host/username/password in Vault and links it automatically, or turn off to pick an existing Vault secret.'),
                value: _createInlineVaultSecret,
                onChanged: (v) => setState(() => _createInlineVaultSecret = v),
              ),
              if (!_createInlineVaultSecret) ...[
                DropdownButtonFormField<String>(
                  value: _vaultOptions.any((v) => v['name']?.toString() == _selectedVaultSecretName)
                      ? _selectedVaultSecretName
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Linked Vault Secret',
                    border: OutlineInputBorder(),
                  ),
                  items: _vaultOptions
                      .map((v) => DropdownMenuItem(
                            value: v['name']?.toString(),
                            child: Text('${v['name']} (${v['path'] ?? v['source']})'),
                          ))
                      .toList(),
                  onChanged: (val) => setState(() => _selectedVaultSecretName = val),
                ),
                const SizedBox(height: 12),
              ] else ...[
                TextField(
                  controller: _secretNameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Vault Secret Name (auto-encrypted)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                if (_driver == 'sftp' || _driver == 'ftp')
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _hostCtrl,
                          decoration: const InputDecoration(labelText: 'Server Host / IP', border: OutlineInputBorder()),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _portCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Port', border: OutlineInputBorder()),
                        ),
                      ),
                    ],
                  ),
                if (_driver == 's3_minio') ...[
                  TextField(
                    controller: _endpointCtrl,
                    decoration: const InputDecoration(labelText: 'S3 Endpoint URL', hintText: 'https://s3.amazonaws.com or http://master-minio:9000', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _bucketCtrl,
                    decoration: const InputDecoration(labelText: 'Bucket Name', border: OutlineInputBorder()),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _userCtrl,
                        decoration: InputDecoration(
                          labelText: _driver == 's3_minio' ? 'Access Key ID' : 'Username',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _passCtrl,
                        obscureText: true,
                        decoration: InputDecoration(
                          labelText: _driver == 's3_minio' ? 'Secret Access Key' : 'Password / Key Passphrase',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
            ],
            TextField(
              controller: _basePathCtrl,
              decoration: InputDecoration(
                labelText: _driver == 'sftp' || _driver == 'ftp' ? 'Remote Base Directory' : 'Base Directory / Prefix',
                hintText: _driver == 'local' ? 'assets/documents' : 'shamiit_docs',
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              children: [
                if (_driver == 'ftp' || _driver == 'sftp')
                  FilterChip(
                    label: const Text('Use TLS / Encrypted Transport'),
                    selected: _useTls,
                    onSelected: (v) => setState(() => _useTls = v),
                  ),
                if (_driver == 'ftp')
                  FilterChip(
                    label: const Text('FTP Passive Mode'),
                    selected: _passiveMode,
                    onSelected: (v) => setState(() => _passiveMode = v),
                  ),
                FilterChip(
                  label: const Text('Hot Local Edge Read Cache (Fast Previews)'),
                  selected: _readThroughCache,
                  onSelected: (v) => setState(() => _readThroughCache = v),
                ),
                FilterChip(
                  label: const Text('Set as Active Upload Server Now'),
                  selected: _activateOnSave,
                  onSelected: (v) => setState(() => _activateOnSave = v),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(
                  onPressed: _busy ? null : () => setState(() => _showCreateForm = false),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  onPressed: _busy ? null : _saveProfile,
                  icon: _busy
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.save_rounded, size: 16),
                  label: const Text('Save Storage Profile'),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Active & Historical Document Storage Nodes',
                  style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w700),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: () => _openForm(),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Add Storage Server'),
                style: ElevatedButton.styleFrom(backgroundColor: primary, foregroundColor: Colors.white),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            itemCount: _profiles.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (_, idx) {
              final p = _profiles[idx];
              final isActive = p['is_active'] == true;
              final drv = (p['driver'] ?? 'local').toString();
              final health = (p['health_status'] ?? 'untested').toString();
              final latency = p['last_latency_ms'];
              final docsCount = p['documents_count'] ?? 0;
              final testingThis = _testingProfileId == p['id']?.toString();

              return Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isActive ? primary : border,
                    width: isActive ? 1.6 : 1,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      drv == 'sftp' || drv == 'ftp'
                          ? Icons.settings_ethernet_rounded
                          : (drv == 's3_minio' ? Icons.cloud_queue_rounded : Icons.storage_rounded),
                      color: isActive ? primary : Colors.blueGrey,
                      size: 24,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text('${p['profile_name']}', style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.w700)),
                              Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text(drv.toUpperCase(), style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
                              ),
                              if (isActive)
                                Chip(
                                  visualDensity: VisualDensity.compact,
                                  backgroundColor: primary.withValues(alpha: 0.14),
                                  label: Text('ACTIVE WRITE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: primary)),
                                ),
                              Chip(
                                visualDensity: VisualDensity.compact,
                                backgroundColor: (health == 'healthy' ? Colors.green : (health == 'error' ? Colors.red : Colors.grey)).withValues(alpha: 0.12),
                                label: Text(
                                  latency != null ? '$health (${latency}ms)' : health,
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: health == 'healthy' ? Colors.green : (health == 'error' ? Colors.red : Colors.grey),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Vault: ${p['vault_secret_name'] ?? 'Embedded/Default'} • Base: ${p['base_path'] ?? '/'} • Docs Stored: $docsCount',
                            style: GoogleFonts.dmSans(fontSize: 11.5, color: isDark ? Colors.white60 : const Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                    Wrap(
                      spacing: 6,
                      children: [
                        OutlinedButton(
                          onPressed: testingThis ? null : () => _testConnection(p['id'].toString()),
                          child: Text(testingThis ? 'Testing...' : 'Test'),
                        ),
                        if (!isActive)
                          ElevatedButton(
                            onPressed: _busy ? null : () => _activateProfile(p['id'].toString()),
                            style: ElevatedButton.styleFrom(backgroundColor: primary, foregroundColor: Colors.white),
                            child: const Text('Activate'),
                          ),
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          tooltip: 'Edit Profile',
                          onPressed: () => _openForm(existing: p),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildMigrationsTab(bool isDark, Color primary, Color border) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String?>(
                    value: _migSourceId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Source Server', border: OutlineInputBorder()),
                    items: [
                      const DropdownMenuItem(value: null, child: Text('All Non-Target / Legacy Files', overflow: TextOverflow.ellipsis)),
                      ..._profiles.map((p) => DropdownMenuItem(
                            value: p['id'].toString(),
                            child: Text('${p['profile_name']} (${p['driver']})', overflow: TextOverflow.ellipsis),
                          )),
                    ],
                    onChanged: (v) => setState(() => _migSourceId = v),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<String?>(
                    value: _migTargetId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Target Server', border: OutlineInputBorder()),
                    items: _profiles
                        .map((p) => DropdownMenuItem(
                              value: p['id'].toString(),
                              child: Text('${p['profile_name']} (${p['driver']})', overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (v) => setState(() => _migTargetId = v),
                  ),
                ),
                const SizedBox(width: 12),
                ElevatedButton.icon(
                  onPressed: (_busy || _migTargetId == null) ? null : _startMigration,
                  icon: const Icon(Icons.sync_alt_rounded, size: 16),
                  label: const Text('Start Migration'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: _migrations.isEmpty
                ? const Center(child: Text('No background file migration jobs recorded yet.'))
                : ListView.separated(
                    itemCount: _migrations.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final m = _migrations[idx];
                      final tot = (m['total_files'] as num?)?.toInt() ?? 0;
                      final done = (m['migrated_files'] as num?)?.toInt() ?? 0;
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: border),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${m['source_profile_name'] ?? 'Legacy/Other'} -> ${m['target_profile_name']} (${m['target_driver']})',
                                    style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 13),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Status: ${m['status']} • Migrated: $done/$tot • Skipped: ${m['skipped_files'] ?? 0} • Failed: ${m['failed_files'] ?? 0}',
                                    style: GoogleFonts.dmSans(fontSize: 11.5, color: Colors.grey),
                                  ),
                                ],
                              ),
                            ),
                            Text('${m['status']}'.toUpperCase(), style: TextStyle(fontWeight: FontWeight.bold, color: primary, fontSize: 11)),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
