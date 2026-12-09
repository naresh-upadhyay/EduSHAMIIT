import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../widgets/dropdowns/dropdowns.dart';
import '../models/message_queue_models.dart';
import '../providers/message_queue_provider.dart';
import '../services/message_queue_api_service.dart';
import '../../../../utils/date_formatter.dart';

class MqConfigPanel extends ConsumerStatefulWidget {
  final VoidCallback? onOpenSchedules;

  const MqConfigPanel({super.key, this.onOpenSchedules});

  @override
  ConsumerState<MqConfigPanel> createState() => _MqConfigPanelState();
}

class _MqConfigPanelState extends ConsumerState<MqConfigPanel> {
  int _innerTab = 0; // 0: Schedule & Delivery, 1: Channel Settings

  late TextEditingController _rateController;
  late TextEditingController _maxRetriesController;
  late TextEditingController _retryDelayController;
  late TextEditingController _dailyQuotaController;
  late TextEditingController _monthlyQuotaController;
  late TextEditingController _dailyBudgetController;
  late TextEditingController _monthlyBudgetController;
  late TextEditingController _scheduledTimeController;
  late TextEditingController _quietStartController;
  late TextEditingController _quietEndController;

  String _deliveryMode = 'INSTANT';
  String _frequency = 'ONE_TIME';
  String _rateInterval = 'MINUTE';
  String _timezone = 'Asia/Kolkata';
  bool _enableQueueProcessing = true;
  bool _enableAutoRetry = true;
  bool _enablePriorityQueue = true;
  bool _enableQuietHours = false;
  DateTime _scheduledDate = DateTime.now();
  String? _loadedRuleKey;

  @override
  void initState() {
    super.initState();
    _rateController = TextEditingController(text: '100');
    _maxRetriesController = TextEditingController(text: '3');
    _retryDelayController = TextEditingController(text: '60');
    _dailyQuotaController = TextEditingController(text: '5000');
    _monthlyQuotaController = TextEditingController(text: '100000');
    _dailyBudgetController = TextEditingController(text: '1000');
    _monthlyBudgetController = TextEditingController(text: '25000');
    _scheduledTimeController = TextEditingController(text: '11:00');
    _quietStartController = TextEditingController(text: '21:00');
    _quietEndController = TextEditingController(text: '07:00');
  }

  @override
  void dispose() {
    _rateController.dispose();
    _maxRetriesController.dispose();
    _retryDelayController.dispose();
    _dailyQuotaController.dispose();
    _monthlyQuotaController.dispose();
    _dailyBudgetController.dispose();
    _monthlyBudgetController.dispose();
    _scheduledTimeController.dispose();
    _quietStartController.dispose();
    _quietEndController.dispose();
    super.dispose();
  }

  void _syncControllersFromRule(DeliveryRuleModel rule, String key) {
    if (_loadedRuleKey == key) return;
    _loadedRuleKey = key;
    _deliveryMode = rule.deliveryMode;
    _frequency = rule.frequency;
    _rateInterval = rule.rateInterval;
    _timezone = rule.institutionTimezone;
    _enableQueueProcessing = rule.enableQueueProcessing;
    _enableAutoRetry = rule.enableAutoRetry;
    _enablePriorityQueue = rule.enablePriorityQueue;
    _enableQuietHours = rule.enableQuietHours;
    _rateController.text = '${rule.sendRate}';
    _maxRetriesController.text = '${rule.maxRetries}';
    _retryDelayController.text = '${rule.retryDelaySeconds}';
    _dailyQuotaController.text = '${rule.dailyQuota}';
    _monthlyQuotaController.text = '${rule.monthlyQuota}';
    _dailyBudgetController.text = '${rule.dailyBudget.toInt()}';
    _monthlyBudgetController.text = '${rule.monthlyBudget.toInt()}';
    _scheduledTimeController.text = rule.scheduledTime ?? '11:00';
    _quietStartController.text = rule.quietHoursStart;
    _quietEndController.text = rule.quietHoursEnd;
  }

  Future<void> _saveRule() async {
    final state = ref.read(messageQueueProvider);
    final notifier = ref.read(messageQueueProvider.notifier);
    final rule = DeliveryRuleModel(
      messageType: state.configMessageType,
      channel: state.configChannel,
      deliveryMode: _deliveryMode,
      scheduledTime: _scheduledTimeController.text.trim(),
      frequency: _frequency,
      sendRate: int.tryParse(_rateController.text.trim()) ?? 100,
      rateInterval: _rateInterval,
      dailyQuota: int.tryParse(_dailyQuotaController.text.trim()) ?? 5000,
      monthlyQuota: int.tryParse(_monthlyQuotaController.text.trim()) ?? 100000,
      dailyBudget: double.tryParse(_dailyBudgetController.text.trim()) ?? 1000,
      monthlyBudget:
          double.tryParse(_monthlyBudgetController.text.trim()) ?? 25000,
      institutionTimezone: _timezone,
      enableQueueProcessing: _enableQueueProcessing,
      enablePriorityQueue: _enablePriorityQueue,
      enableQuietHours: _enableQuietHours,
      quietHoursStart: _quietStartController.text.trim(),
      quietHoursEnd: _quietEndController.text.trim(),
      enableAutoRetry: _enableAutoRetry,
      maxRetries: int.tryParse(_maxRetriesController.text.trim()) ?? 3,
      retryDelaySeconds: int.tryParse(_retryDelayController.text.trim()) ?? 60,
    );
    final ok = await notifier.saveDeliveryRule(rule);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok
            ? 'Saved configuration for ${state.configMessageType} (${state.configChannel})'
            : 'Failed to save configuration'),
        backgroundColor: ok ? const Color(0xFF10B981) : const Color(0xFFEF4444),
      ),
    );
  }

  void _resetRule() {
    setState(() {
      _loadedRuleKey = null;
    });
  }

  Future<void> _testChannel(ChannelConfigModel ch) async {
    try {
      final res = await MessageQueueApiService.instance.testChannel(ch.channel);
      if (!mounted) return;
      final ok = res['success'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              '${ch.channel}: ${res['message'] ?? (ok ? 'Connected' : 'Failed')}'),
          backgroundColor:
              ok ? const Color(0xFF10B981) : const Color(0xFFEF4444),
        ),
      );
      ref.read(messageQueueProvider.notifier).loadConfiguration();
      ref.read(messageQueueProvider.notifier).fetchDashboard();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('${ch.channel} test failed: $e'),
            backgroundColor: const Color(0xFFEF4444)),
      );
    }
  }

  Future<void> _editChannelLimitsDialog(ChannelConfigModel ch) async {
    final rateCtrl = TextEditingController(text: ch.rateLimitCount.toString());
    final dailyQuotaCtrl =
        TextEditingController(text: ch.dailyQuota.toString());
    final monthlyQuotaCtrl =
        TextEditingController(text: ch.monthlyQuota.toString());
    final costCtrl =
        TextEditingController(text: ch.costPerUnit.toStringAsFixed(2));
    String interval = ch.rateLimitInterval;
    final rateIntervals =
        ref.read(messageQueueProvider).lookups['COMM_RATE_INTERVAL'] ??
            const [
              LookupOption(code: 'SECOND', label: 'Per Second'),
              LookupOption(code: 'MINUTE', label: 'Per Minute'),
              LookupOption(code: 'HOUR', label: 'Per Hour'),
              LookupOption(code: 'DAY', label: 'Per Day'),
            ];

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('Configure ${ch.channel} Limits & Tariff'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: rateCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                            labelText: 'Send Rate Limit',
                            border: OutlineInputBorder(),
                            isDense: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue:
                            rateIntervals.any((r) => r.code == interval)
                                ? interval
                                : rateIntervals.first.code,
                        decoration: const InputDecoration(
                            labelText: 'Interval',
                            border: OutlineInputBorder(),
                            isDense: true),
                        items: rateIntervals
                            .map<DropdownMenuItem<String>>((r) =>
                                DropdownMenuItem<String>(
                                    value: r.code, child: Text(r.label)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setLocal(() => interval = v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: dailyQuotaCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                            labelText: 'Daily Quota',
                            border: OutlineInputBorder(),
                            isDense: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: monthlyQuotaCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                            labelText: 'Monthly Quota',
                            border: OutlineInputBorder(),
                            isDense: true),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: costCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                      labelText: 'Estimated Cost per Unit',
                      border: OutlineInputBorder(),
                      isDense: true),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Save Limits')),
          ],
        ),
      ),
    );
    if (saved == true) {
      try {
        await MessageQueueApiService.instance.saveConfiguration(channelConfig: {
          'channel': ch.channel,
          'rate_limit_count':
              int.tryParse(rateCtrl.text.trim()) ?? ch.rateLimitCount,
          'rate_limit_interval': interval,
          'daily_quota':
              int.tryParse(dailyQuotaCtrl.text.trim()) ?? ch.dailyQuota,
          'monthly_quota':
              int.tryParse(monthlyQuotaCtrl.text.trim()) ?? ch.monthlyQuota,
          'cost_per_unit':
              double.tryParse(costCtrl.text.trim()) ?? ch.costPerUnit,
        });
        await ref.read(messageQueueProvider.notifier).loadConfiguration();
        await ref.read(messageQueueProvider.notifier).fetchDashboard();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('${ch.channel} rate & quota settings updated'),
                backgroundColor: const Color(0xFF10B981)),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Failed to save ${ch.channel} limits: $e'),
                backgroundColor: const Color(0xFFEF4444)),
          );
        }
      }
    }
    rateCtrl.dispose();
    dailyQuotaCtrl.dispose();
    monthlyQuotaCtrl.dispose();
    costCtrl.dispose();
  }

  Future<void> _sendTestMessageDialog(ChannelConfigModel ch) async {
    final recipientCtrl = TextEditingController(
      text: ch.channel == 'SMS' ? '9548450539' : '',
    );
    final bodyCtrl = TextEditingController(
      text: 'Test ${ch.channel} message from EduSHAMIIT Message Queue.',
    );
    final sent = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Send Test ${ch.channel} Message'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: recipientCtrl,
              decoration: InputDecoration(
                labelText: ch.channel == 'EMAIL'
                    ? 'Recipient Email'
                    : 'Recipient Mobile Number',
                hintText:
                    ch.channel == 'EMAIL' ? 'user@example.com' : '9548450539',
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: bodyCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Message Body',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Queue & Send Test'),
          ),
        ],
      ),
    );
    if (sent != true || recipientCtrl.text.trim().isEmpty) return;
    try {
      final res = await MessageQueueApiService.instance.testChannel(
        ch.channel,
        recipient: recipientCtrl.text.trim(),
        messageBody: bodyCtrl.text.trim(),
        sendReal: true,
      );
      if (!mounted) return;
      ref.read(messageQueueProvider.notifier).refreshAll();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? 'Test queued'),
          backgroundColor: res['success'] == true
              ? const Color(0xFF10B981)
              : const Color(0xFFEF4444),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Failed to queue test message: $e'),
            backgroundColor: const Color(0xFFEF4444)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(messageQueueProvider);
    final notifier = ref.read(messageQueueProvider.notifier);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final rule = state.activeConfigRule;
    _syncControllersFromRule(rule,
        '${state.configMessageType}:${state.configChannel}:${state.rules.length}');

    final messageTypes = state.lookups['COMM_MESSAGE_TYPE'] ?? [];
    final channels = [
      const LookupOption(code: 'ALL', label: 'All Channels'),
      ...(state.lookups['COMM_CHANNEL'] ?? []),
    ];
    final frequencies = state.lookups['COMM_FREQUENCY'] ?? [];
    final rateIntervals = state.lookups['COMM_RATE_INTERVAL'] ?? [];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Outgoing Message Configuration',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 12),

          // Inner Tabs
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _innerTabBtn(
                    'Schedule & Delivery',
                    Icons.schedule_send_outlined,
                    _innerTab == 0,
                    isDark,
                    () => setState(() => _innerTab = 0),
                  ),
                ),
                Expanded(
                  child: _innerTabBtn(
                    'Channel Settings',
                    Icons.settings_input_component_outlined,
                    _innerTab == 1,
                    isDark,
                    () => setState(() => _innerTab = 1),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          if (_innerTab == 0) ...[
            // Separate Configuration per Message Type & Channel
            Text('Message Type (Logical Rule Scope)',
                style: _labelStyle(isDark)),
            const SizedBox(height: 4),
            _dropdownBox(
              isDark: isDark,
              child: DropdownButtonHideUnderline(
                child: AppSearchableDropdown<String>.fromMenuItems(
                  value:
                      messageTypes.any((m) => m.code == state.configMessageType)
                          ? state.configMessageType
                          : (messageTypes.isNotEmpty
                              ? messageTypes.first.code
                              : 'DEFAULT'),
                  isExpanded: true,
                  dropdownColor:
                      isDark ? const Color(0xFF1E293B) : Colors.white,
                  items: (messageTypes.isNotEmpty
                          ? messageTypes
                          : [
                              const LookupOption(
                                  code: 'DEFAULT', label: 'Default / General')
                            ])
                      .map<DropdownMenuItem<String>>((m) =>
                          DropdownMenuItem<String>(
                              value: m.code,
                              child: Text(m.label,
                                  style: const TextStyle(fontSize: 12.5))))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      _loadedRuleKey = null;
                      notifier.setConfigScope(messageType: v);
                    }
                  },
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text('Channel Scope', style: _labelStyle(isDark)),
            const SizedBox(height: 4),
            _dropdownBox(
              isDark: isDark,
              child: DropdownButtonHideUnderline(
                child: AppSearchableDropdown<String>.fromMenuItems(
                  value: channels.any((c) => c.code == state.configChannel)
                      ? state.configChannel
                      : 'ALL',
                  isExpanded: true,
                  dropdownColor:
                      isDark ? const Color(0xFF1E293B) : Colors.white,
                  items: channels
                      .map<DropdownMenuItem<String>>((c) =>
                          DropdownMenuItem<String>(
                              value: c.code,
                              child: Text(c.label,
                                  style: const TextStyle(fontSize: 12.5))))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      _loadedRuleKey = null;
                      notifier.setConfigScope(channel: v);
                    }
                  },
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Delivery Mode Radio
            Text('Delivery Mode', style: _labelStyle(isDark)),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _modeRadio('INSTANT', 'Instant (Send Now)', isDark),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _modeRadio('SCHEDULED', 'Scheduled', isDark),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Scheduled Date & Frequency
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Scheduled Date & Time', style: _labelStyle(isDark)),
                      const SizedBox(height: 4),
                      InkWell(
                        onTap: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: _scheduledDate,
                            firstDate: DateTime.now()
                                .subtract(const Duration(days: 1)),
                            lastDate:
                                DateTime.now().add(const Duration(days: 365)),
                          );
                          if (picked != null) {
                            setState(() => _scheduledDate = picked);
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 10),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF0F172A)
                                : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                                color: isDark
                                    ? const Color(0xFF334155)
                                    : const Color(0xFFCBD5E1)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${DateFormatter.formatDate(_scheduledDate)} ${_scheduledTimeController.text}',
                                  style: const TextStyle(fontSize: 12),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const Icon(Icons.calendar_today_outlined,
                                  size: 14),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Frequency', style: _labelStyle(isDark)),
                      const SizedBox(height: 4),
                      _dropdownBox(
                        isDark: isDark,
                        child: DropdownButtonHideUnderline(
                          child: AppSearchableDropdown<String>.fromMenuItems(
                            value: frequencies.any((f) => f.code == _frequency)
                                ? _frequency
                                : (frequencies.isNotEmpty
                                    ? frequencies.first.code
                                    : 'ONE_TIME'),
                            isExpanded: true,
                            dropdownColor:
                                isDark ? const Color(0xFF1E293B) : Colors.white,
                            items: (frequencies.isNotEmpty
                                    ? frequencies
                                    : [
                                        const LookupOption(
                                            code: 'ONE_TIME', label: 'One Time')
                                      ])
                                .map<DropdownMenuItem<String>>((f) =>
                                    DropdownMenuItem<String>(
                                        value: f.code,
                                        child: Text(f.label,
                                            style:
                                                const TextStyle(fontSize: 12))))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setState(() => _frequency = v);
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Delivery Throttling (Cost Control)
            Row(
              children: [
                Text('Delivery Throttling (Cost Control)',
                    style: _sectionStyle(isDark)),
                const SizedBox(width: 4),
                const Tooltip(
                  message:
                      'Controls maximum outgoing dispatch rate per interval to manage provider tariffs and bursts.',
                  child: Icon(Icons.info_outline_rounded,
                      size: 14, color: Color(0xFF64748B)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _rateController,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w700),
                    onChanged: (_) => setState(() {}),
                    decoration: _inputDeco('Send Rate', isDark),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: _dropdownBox(
                    isDark: isDark,
                    child: DropdownButtonHideUnderline(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: rateIntervals.any((r) => r.code == _rateInterval)
                            ? _rateInterval
                            : (rateIntervals.isNotEmpty
                                ? rateIntervals.first.code
                                : 'MINUTE'),
                        isExpanded: true,
                        dropdownColor:
                            isDark ? const Color(0xFF1E293B) : Colors.white,
                        items: (rateIntervals.isNotEmpty
                                ? rateIntervals
                                : [
                                    const LookupOption(
                                        code: 'MINUTE', label: 'Per Minute')
                                  ])
                            .map<DropdownMenuItem<String>>((r) =>
                                DropdownMenuItem<String>(
                                    value: r.code,
                                    child: Text(r.label,
                                        style:
                                            const TextStyle(fontSize: 12.5))))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _rateInterval = v);
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '~ ${int.tryParse(_rateController.text) ?? 100} messages will be sent every 1 ${_rateInterval.toLowerCase()} (throttled)',
              style: TextStyle(
                  fontSize: 11,
                  color: isDark
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF64748B)),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _dailyQuotaController,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(fontSize: 12),
                    decoration: _inputDeco('Daily Quota', isDark),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _dailyBudgetController,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(fontSize: 12),
                    decoration: _inputDeco('Daily Budget (₹)', isDark),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Switches
            _switchTile('Enable queue-based delivery', _enableQueueProcessing,
                (v) => setState(() => _enableQueueProcessing = v), isDark),
            _switchTile('Enable priority queue', _enablePriorityQueue,
                (v) => setState(() => _enablePriorityQueue = v), isDark),
            _switchTile(
                'Enable quiet hours (${_quietStartController.text}-${_quietEndController.text})',
                _enableQuietHours,
                (v) => setState(() => _enableQuietHours = v),
                isDark),
            _switchTile('Retry failed messages', _enableAutoRetry,
                (v) => setState(() => _enableAutoRetry = v), isDark),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _maxRetriesController,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(fontSize: 12.5),
                    decoration: _inputDeco('Max Retries', isDark),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _retryDelayController,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(fontSize: 12.5),
                    decoration: _inputDeco('Retry Delay (s)', isDark),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Buttons
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    onPressed: state.isConfigSaving ? null : _saveRule,
                    icon: const Icon(Icons.save_outlined, size: 16),
                    label: Text(
                        state.isConfigSaving
                            ? 'Saving...'
                            : 'Save Configuration',
                        style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w700)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _resetRule,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Reset', style: TextStyle(fontSize: 12.5)),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    onPressed: () async {
                      try {
                        final res =
                            await MessageQueueApiService.instance.processNow();
                        if (mounted) {
                          ref.read(messageQueueProvider.notifier).refreshAll();
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                                content: Text(
                                    'Worker cycle claimed ${res['claimed'] ?? 0} message(s)')),
                          );
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                                content: Text('Worker cycle failed: $e'),
                                backgroundColor: const Color(0xFFEF4444)),
                          );
                        }
                      }
                    },
                    icon: const Icon(Icons.play_arrow_rounded, size: 16),
                    label: const Text('Run Worker Cycle',
                        style: TextStyle(fontSize: 11.5)),
                  ),
                ),
                Expanded(
                  child: TextButton.icon(
                    onPressed: widget.onOpenSchedules,
                    icon: const Icon(Icons.event_repeat_rounded, size: 16),
                    label: const Text('View Active Rules',
                        style: TextStyle(fontSize: 11.5)),
                  ),
                ),
              ],
            ),
          ] else ...[
            // Channel Settings Tab
            for (final ch in state.channelConfigs) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: isDark
                          ? const Color(0xFF334155)
                          : const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(ch.channel,
                                      style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800)),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: (ch.isConfigured
                                              ? const Color(0xFF10B981)
                                              : const Color(0xFFF59E0B))
                                          .withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      ch.connectionStatus,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: ch.isConfigured
                                            ? const Color(0xFF10B981)
                                            : const Color(0xFFF59E0B),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${ch.providerName} • Sender: ${ch.senderIdentity ?? "Not Set"}',
                                maxLines: 2,
                                style: TextStyle(
                                    fontSize: 11,
                                    color: isDark
                                        ? const Color(0xFF94A3B8)
                                        : const Color(0xFF64748B)),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: ch.isEnabled,
                          activeThumbColor: Colors.white,
                          onChanged: (val) =>
                              notifier.toggleChannelEnabled(ch.channel, val),
                          activeTrackColor: Theme.of(context).colorScheme.primary,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Rate: ${ch.rateLimitCount}/${ch.rateLimitInterval.toLowerCase()} • Daily Quota: ${ch.dailyQuota} • Monthly: ${ch.monthlyQuota}',
                      style: TextStyle(
                          fontSize: 11,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        OutlinedButton(
                          onPressed: () => _testChannel(ch),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            minimumSize: Size.zero,
                          ),
                          child: const Text('Test Connection',
                              style: TextStyle(fontSize: 11)),
                        ),
                        OutlinedButton(
                          onPressed: () => _sendTestMessageDialog(ch),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            minimumSize: Size.zero,
                          ),
                          child: const Text('Test Message',
                              style: TextStyle(fontSize: 11)),
                        ),
                        OutlinedButton(
                          onPressed: () => _editChannelLimitsDialog(ch),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            minimumSize: Size.zero,
                          ),
                          child: const Text('Edit Limits',
                              style: TextStyle(fontSize: 11)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _innerTabBtn(String label, IconData icon, bool selected, bool isDark,
      VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        decoration: BoxDecoration(
          color: selected
              ? Theme.of(context).colorScheme.primary
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon,
                size: 14,
                color: selected
                    ? Colors.white
                    : (isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B))),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? Colors.white
                      : (isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B)),
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _modeRadio(String mode, String label, bool isDark) {
    final selected = _deliveryMode == mode;
    return InkWell(
      onTap: () => setState(() => _deliveryMode = mode),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.14)
              : (isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC)),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected
                ? Theme.of(context).colorScheme.primary
                : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              size: 16,
              color: selected
                  ? Theme.of(context).colorScheme.primary
                  : const Color(0xFF64748B),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _switchTile(
      String label, bool val, ValueChanged<bool> onChanged, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Switch(
            value: val,
            activeThumbColor: Colors.white,
            onChanged: onChanged,
            activeTrackColor: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: isDark
                      ? const Color(0xFFCBD5E1)
                      : const Color(0xFF334155)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _dropdownBox({required bool isDark, required Widget child}) {
    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
      ),
      child: child,
    );
  }

  InputDecoration _inputDeco(String label, bool isDark) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(fontSize: 11),
      filled: true,
      fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      isDense: true,
    );
  }

  TextStyle _labelStyle(bool isDark) => TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
      );

  TextStyle _sectionStyle(bool isDark) => TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        color: isDark ? Colors.white : const Color(0xFF0F172A),
      );
}
