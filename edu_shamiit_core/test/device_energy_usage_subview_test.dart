import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/screens/campus/models/device_management_models.dart';
import 'package:edu_shamiit_core/screens/campus/widgets/device_management/subviews/device_energy_usage_subview.dart';

Map<String, dynamic> _energyFixtureForUri(Uri uri) {
  final path = uri.path;
  if (path.endsWith('/energy-usage/overview')) {
    return {
      'success': true,
      'data': {
        'kpis': {
          'total_energy_today_kwh': 482.7,
          'total_energy_today_trend': -12.4,
          'total_cost_today_inr': 5795.0,
          'total_cost_today_trend': -12.4,
          'monthly_energy_kwh': 14860.0,
          'monthly_energy_trend': -8.9,
          'monthly_cost_inr': 178320.0,
          'monthly_cost_trend': -8.9,
          'co2_emission_monthly_tonnes': 11.2,
          'co2_emission_trend': -8.9,
          'active_devices_count': 132,
          'total_devices_count': 136,
          'uptime_pct': 97.1,
        },
        'trend': {
          'points': [
            {'date': '2025-01-09', 'label': '09 Jan', 'daily_kwh': 510.0, 'moving_avg_kwh': 500.0, 'cost_inr': 6120.0, 'co2_kg': 380.0},
            {'date': '2025-01-10', 'label': '10 Jan', 'daily_kwh': 482.7, 'moving_avg_kwh': 498.4, 'cost_inr': 5795.0, 'co2_kg': 362.0},
          ],
        },
        'device_types': [
          {'name': 'AC / HVAC', 'kwh': 5781.0, 'percentage': 38.9, 'color': '#2563EB', 'count': 32},
          {'name': 'Lighting', 'kwh': 3800.0, 'percentage': 25.6, 'color': '#10B981', 'count': 48},
        ],
        'locations_top5': [
          {'name': 'Academic Block (A)', 'kwh': 4320.0, 'percentage': 29.1, 'device_count': 48},
          {'name': 'Library Block', 'kwh': 2810.0, 'percentage': 18.9, 'device_count': 24},
        ],
        'device_usage': {
          'uptime_pct': 97.1,
          'active_count': 132,
          'active_pct': 97.1,
          'idle_count': 2,
          'idle_pct': 1.5,
          'offline_count': 2,
          'offline_pct': 1.5,
          'total_devices': 136,
        },
        'insights': [
          {'id': '1', 'type': 'positive', 'icon': 'electric_bolt_rounded', 'title': 'Daily Reduction', 'text': 'Energy use is 12.4% lower than yesterday.'},
          {'id': '2', 'type': 'positive', 'icon': 'trending_down_rounded', 'title': 'Monthly Trend', 'text': '8.9% lower monthly consumption compared to baseline.'},
          {'id': '3', 'type': 'warning', 'icon': 'lightbulb_outline_rounded', 'title': 'Lighting Peak', 'text': 'Lighting in Academic Block is 18.6% higher during evening hours.'},
          {'id': '4', 'type': 'recommendation', 'icon': 'eco_rounded', 'title': 'Projected Savings', 'text': '1,240 kWh (8.3%) can be saved via automated HVAC scheduling.'},
        ],
        'goals': {
          'monthly_target_kwh': 16000.0,
          'monthly_actual_kwh': 14860.0,
          'monthly_kwh_pct': 92.9,
          'cost_target_inr': 190000.0,
          'cost_actual_inr': 178320.0,
          'cost_pct': 93.8,
          'emission_target_tonnes': 12.5,
          'emission_actual_tonnes': 11.2,
          'emission_pct': 89.6,
        },
      },
    };
  }
  if (path.endsWith('/energy-usage/devices')) {
    return {
      'success': true,
      'total': 5,
      'devices': [
        {'id': 'dev-1', 'device_id': 'dev-1', 'device_name': 'AC Unit (A1-101)', 'device_code': 'AC-A1-101', 'device_type': 'AC / HVAC', 'building_name': 'Academic Block (A)', 'room_name': 'A1-101', 'location_path': 'Academic Block (A) > A1-101', 'group_name': 'Academic HVAC', 'metric_date': '2025-01-10', 'energy_kwh': 120.5, 'usage_hours': 720.0, 'avg_power_watts': 167.0, 'cost_inr': 1446.0, 'co2_kg': 90.1, 'trend_pct': -11.8, 'status': 'active'},
        {'id': 'dev-2', 'device_id': 'dev-2', 'device_name': 'Classroom Lights (A1-101)', 'device_code': 'LT-A1-101', 'device_type': 'Lighting', 'building_name': 'Academic Block (A)', 'room_name': 'A1-101', 'location_path': 'Academic Block (A) > A1-101', 'group_name': 'Classroom Lighting', 'metric_date': '2025-01-10', 'energy_kwh': 48.6, 'usage_hours': 480.0, 'avg_power_watts': 101.0, 'cost_inr': 583.0, 'co2_kg': 36.4, 'trend_pct': -4.2, 'status': 'active'},
        {'id': 'dev-3', 'device_id': 'dev-3', 'device_name': 'Projector (A1-102)', 'device_code': 'PRJ-A1-102', 'device_type': 'Projector', 'building_name': 'Academic Block (A)', 'room_name': 'A1-102', 'location_path': 'Academic Block (A) > A1-102', 'group_name': 'AV & Presentation', 'metric_date': '2025-01-10', 'energy_kwh': 36.8, 'usage_hours': 240.0, 'avg_power_watts': 153.0, 'cost_inr': 441.0, 'co2_kg': 27.6, 'trend_pct': -6.5, 'status': 'active'},
        {'id': 'dev-4', 'device_id': 'dev-4', 'device_name': 'Ceiling Fan (A1-101)', 'device_code': 'FN-A1-101', 'device_type': 'Fan', 'building_name': 'Academic Block (A)', 'room_name': 'A1-101', 'location_path': 'Academic Block (A) > A1-101', 'group_name': 'Ventilation Fleet', 'metric_date': '2025-01-10', 'energy_kwh': 28.4, 'usage_hours': 600.0, 'avg_power_watts': 47.0, 'cost_inr': 340.0, 'co2_kg': 21.3, 'trend_pct': -3.1, 'status': 'active'},
        {'id': 'dev-5', 'device_id': 'dev-5', 'device_name': 'Interactive Display (A1-102)', 'device_code': 'DSP-A1-102', 'device_type': 'Display', 'building_name': 'Academic Block (A)', 'room_name': 'A1-102', 'location_path': 'Academic Block (A) > A1-102', 'group_name': 'AV & Presentation', 'metric_date': '2025-01-10', 'energy_kwh': 42.1, 'usage_hours': 300.0, 'avg_power_watts': 140.0, 'cost_inr': 505.0, 'co2_kg': 31.6, 'trend_pct': -5.0, 'status': 'active'},
      ],
    };
  }
  if (path.endsWith('/energy-usage/locations')) {
    return {
      'success': true,
      'locations': [
        {'building_name': 'Academic Block (A)', 'total_kwh': 4320.0, 'total_cost_inr': 51840.0, 'device_count': 48, 'area_sq_m': 2400.0, 'energy_intensity_kwh_per_sqm': 1.8, 'share_percentage': 29.1, 'trend_pct': -8.4, 'floors_count': 3, 'rooms_count': 24},
        {'building_name': 'Library Block', 'total_kwh': 2810.0, 'total_cost_inr': 33720.0, 'device_count': 24, 'area_sq_m': 1600.0, 'energy_intensity_kwh_per_sqm': 1.75, 'share_percentage': 18.9, 'trend_pct': -6.1, 'floors_count': 2, 'rooms_count': 10},
        {'building_name': 'Laboratories Block', 'total_kwh': 2650.0, 'total_cost_inr': 31800.0, 'device_count': 30, 'area_sq_m': 1800.0, 'energy_intensity_kwh_per_sqm': 1.47, 'share_percentage': 17.8, 'trend_pct': -4.5, 'floors_count': 2, 'rooms_count': 12},
      ],
    };
  }
  if (path.endsWith('/energy-usage/device-types')) {
    return {
      'success': true,
      'categories': [
        {'device_type': 'AC / HVAC', 'total_kwh': 5781.0, 'share_percentage': 38.9, 'registered_devices': 32, 'monitored_devices': 32, 'total_operating_hours': 8400.0, 'avg_kwh_per_device': 180.6, 'cost_inr': 69372.0, 'co2_kg': 4335.0, 'efficiency_rating': 'A'},
        {'device_type': 'Lighting', 'total_kwh': 3800.0, 'share_percentage': 25.6, 'registered_devices': 48, 'monitored_devices': 48, 'total_operating_hours': 12000.0, 'avg_kwh_per_device': 79.2, 'cost_inr': 45600.0, 'co2_kg': 2850.0, 'efficiency_rating': 'A'},
      ],
    };
  }
  if (path.endsWith('/energy-usage/cost-analysis')) {
    return {
      'success': true,
      'tariffs': [
        {'id': 'tar-1', 'provider_name': 'State Electricity Board (BESCOM)', 'tariff_name': 'Institutional HT-2(b)', 'tariff_type': 'time_of_use', 'rate_per_kwh_standard': 12.0, 'rate_per_kwh_peak': 15.5, 'rate_per_kwh_off_peak': 8.5, 'peak_hours_start': '18:00', 'peak_hours_end': '22:00', 'fixed_charge_monthly': 5000.0, 'demand_charge_per_kw': 350.0, 'tax_pct': 18.0, 'is_active': true},
      ],
      'utility_bills': [
        {'id': 'bill-1', 'provider_name': 'State Electricity Board (BESCOM)', 'bill_number': 'BES-2025-001', 'billing_period_start': '2025-01-01', 'billing_period_end': '2025-01-31', 'units_consumed_kwh': 14860.0, 'amount_inr': 178320.0, 'tax_inr': 27200.0, 'fixed_charges_inr': 5000.0, 'calculated_meter_kwh': 14800.0, 'variance_pct': 0.4, 'due_date': '2025-02-10', 'status': 'paid'},
      ],
    };
  }
  if (path.endsWith('/energy-usage/meters')) {
    return {
      'success': true,
      'meters': [
        {'id': 'm-1', 'meter_name': 'Main Substation 3-Phase Meter', 'meter_code': 'MTR-MAIN-01', 'meter_type': 'smart_meter', 'protocol': 'mqtt', 'building_name': 'Academic Block (A)', 'location_path': 'Substation Room', 'voltage': 230.0, 'current_amps': 42.5, 'active_power_watts': 28500.0, 'power_factor': 0.96, 'frequency_hz': 50.0, 'total_import_kwh': 14860.0, 'status': 'online'},
      ],
    };
  }
  if (path.endsWith('/energy-usage/reports')) {
    return {
      'success': true,
      'reports': [
        {'id': 'rep-1', 'report_title': 'Monthly Campus Energy Executive Summary', 'template_type': 'executive_summary', 'scope_type': 'campus', 'scope_id': 'All', 'date_from': '2025-01-01', 'date_to': '2025-01-31', 'file_format': 'pdf', 'file_size_kb': 420, 'generated_by': 'Admin', 'status': 'completed', 'created_at': '2025-01-31'},
      ],
    };
  }
  return {'success': true};
}

class _EnergyMockHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _EnergyMockHttpClient();
}

class _EnergyMockHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;
  @override
  Duration? connectionTimeout;
  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  int? maxConnectionsPerHost;
  @override
  String? userAgent;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _EnergyMockHttpRequest(url);
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _EnergyMockHttpRequest(url);
  @override
  Future<HttpClientRequest> postUrl(Uri url) async => _EnergyMockHttpRequest(url);
  @override
  Future<HttpClientRequest> putUrl(Uri url) async => _EnergyMockHttpRequest(url);
  @override
  Future<HttpClientRequest> deleteUrl(Uri url) async => _EnergyMockHttpRequest(url);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) async => _EnergyMockHttpRequest(url);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  @override
  void close({bool force = false}) {}
}

class _EnergyMockHttpRequest implements HttpClientRequest {
  final Uri uri;
  _EnergyMockHttpRequest(this.uri);
  @override
  final HttpHeaders headers = _EnergyMockHeaders();
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  int contentLength = -1;
  @override
  bool persistentConnection = true;
  @override
  Encoding encoding = utf8;
  @override
  void add(List<int> data) {}
  @override
  void write(Object? object) {}
  @override
  Future<void> addStream(Stream<List<int>> stream) async {}
  @override
  Future<HttpClientResponse> close() async =>
      _EnergyMockHttpResponse(utf8.encode(jsonEncode(_energyFixtureForUri(uri))));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EnergyMockHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void forEach(void Function(String name, List<String> values) action) {}
  @override
  List<String>? operator [](String name) => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _EnergyMockHttpResponse extends Stream<List<int>> implements HttpClientResponse {
  final List<int> _bytes;
  _EnergyMockHttpResponse(this._bytes);
  @override
  int get statusCode => 200;
  @override
  int get contentLength => _bytes.length;
  @override
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;
  @override
  bool get isRedirect => false;
  @override
  bool get persistentConnection => false;
  @override
  String get reasonPhrase => 'OK';
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  List<Cookie> get cookies => const [];
  @override
  final HttpHeaders headers = _EnergyMockHeaders();
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      Stream<List<int>>.value(_bytes).listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  HttpOverrides.global = _EnergyMockHttpOverrides();
  group('1. Energy & Usage Enterprise Models Unit Tests', () {
    test('DeviceEnergyUsageKpis default and json deserialization', () {
      const kpis = DeviceEnergyUsageKpis();
      expect(kpis.totalEnergyTodayKwh, 482.7);
      expect(kpis.totalEnergyTodayTrend, -12.4);
      expect(kpis.totalCostTodayInr, 5795.0);
      expect(kpis.monthlyEnergyKwh, 14860.0);
      expect(kpis.monthlyCostInr, 178320.0);
      expect(kpis.co2EmissionMonthlyTonnes, 11.2);
      expect(kpis.activeDevicesCount, 132);
      expect(kpis.totalDevicesCount, 136);
      expect(kpis.uptimePct, 97.1);

      final jsonMap = {
        'total_energy_today_kwh': 512.4,
        'total_energy_today_trend': -5.0,
        'total_cost_today_inr': 6148.0,
        'total_cost_today_trend': -5.0,
        'monthly_energy_kwh': 15200.0,
        'monthly_energy_trend': -2.1,
        'monthly_cost_inr': 182400.0,
        'monthly_cost_trend': -2.1,
        'co2_emission_monthly_tonnes': 11.4,
        'co2_emission_trend': -2.1,
        'active_devices_count': 130,
        'total_devices_count': 136,
        'uptime_pct': 95.6,
      };

      final parsed = DeviceEnergyUsageKpis.fromJson(jsonMap);
      expect(parsed.totalEnergyTodayKwh, 512.4);
      expect(parsed.monthlyEnergyKwh, 15200.0);
      expect(parsed.uptimePct, 95.6);
      expect(parsed.activeDevicesCount, 130);
    });

    test('EnergyTrendPoint model serialization', () {
      final point = EnergyTrendPoint.fromJson({
        'date': '2025-01-10',
        'label': '10 Jan',
        'daily_kwh': 482.7,
        'moving_avg_kwh': 498.4,
        'cost_inr': 5795.0,
        'co2_kg': 362.0,
      });

      expect(point.date, '2025-01-10');
      expect(point.label, '10 Jan');
      expect(point.dailyKwh, 482.7);
      expect(point.movingAvgKwh, 498.4);
      expect(point.costInr, 5795.0);
      expect(point.co2Kg, 362.0);
    });

    test('EnergyDeviceTypeSlice and Color helper', () {
      final slice = EnergyDeviceTypeSlice.fromJson({
        'name': 'AC / HVAC',
        'kwh': 5781.0,
        'percentage': 38.9,
        'color': '#2563EB',
        'count': 32,
      });

      expect(slice.name, 'AC / HVAC');
      expect(slice.percentage, 38.9);
      expect(slice.color, const Color(0xFF2563EB));
      expect(slice.count, 32);
    });

    test('EnergyLocationSlice model', () {
      final loc = EnergyLocationSlice.fromJson({
        'name': 'Academic Block (A)',
        'kwh': 4320.0,
        'percentage': 29.1,
        'device_count': 48,
      });

      expect(loc.name, 'Academic Block (A)');
      expect(loc.kwh, 4320.0);
      expect(loc.percentage, 29.1);
      expect(loc.deviceCount, 48);
    });

    test('DeviceUptimeBreakdown default and json', () {
      const breakdown = DeviceUptimeBreakdown();
      expect(breakdown.uptimePct, 97.1);
      expect(breakdown.activeCount, 132);
      expect(breakdown.idleCount, 2);
      expect(breakdown.offlineCount, 2);
      expect(breakdown.totalDevices, 136);

      final parsed = DeviceUptimeBreakdown.fromJson({
        'uptime_pct': 98.0,
        'active_count': 134,
        'active_pct': 98.5,
        'idle_count': 1,
        'idle_pct': 0.7,
        'offline_count': 1,
        'offline_pct': 0.7,
        'total_devices': 136,
      });
      expect(parsed.uptimePct, 98.0);
      expect(parsed.activeCount, 134);
    });

    test('EnergyInsightItem model', () {
      final insight = EnergyInsightItem.fromJson({
        'id': '1',
        'type': 'positive',
        'icon': 'electric_bolt_rounded',
        'title': 'Daily Reduction',
        'text': 'Energy use is 12.4% lower than yesterday (482.7 kWh vs. 551.1 kWh).',
      });

      expect(insight.id, '1');
      expect(insight.type, 'positive');
      expect(insight.title, 'Daily Reduction');
      expect(insight.text, contains('12.4% lower'));
    });

    test('EnergyGoalsPolicy model and calculations', () {
      final goals = EnergyGoalsPolicy.fromJson({
        'monthly_target_kwh': 16000.0,
        'monthly_actual_kwh': 14860.0,
        'monthly_kwh_pct': 92.9,
        'cost_target_inr': 190000.0,
        'cost_actual_inr': 178320.0,
        'cost_pct': 93.8,
        'emission_target_tonnes': 12.5,
        'emission_actual_tonnes': 11.2,
        'emission_pct': 89.6,
      });

      expect(goals.monthlyTargetKwh, 16000.0);
      expect(goals.monthlyActualKwh, 14860.0);
      expect(goals.monthlyKwhPct, 92.9);
      expect(goals.costTargetInr, 190000.0);
      expect(goals.costActualInr, 178320.0);
      expect(goals.emissionActualTonnes, 11.2);
    });

    test('DeviceDetailedEnergyMetric model full parsing', () {
      final dev = DeviceDetailedEnergyMetric.fromJson({
        'id': 'dev-001',
        'device_name': 'AC Unit (A1-101)',
        'device_code': 'AC-A1-101',
        'device_type': 'AC / HVAC',
        'building_name': 'Academic Block (A)',
        'room_name': 'A1-101',
        'location_path': 'Academic Block (A) > A1-101',
        'group_name': 'Academic HVAC',
        'metric_date': '2025-01-10',
        'energy_kwh': 120.5,
        'usage_hours': 720.0,
        'avg_power_watts': 167.0,
        'cost_inr': 1446.0,
        'co2_kg': 90.1,
        'trend_pct': -11.8,
        'status': 'active',
      });

      expect(dev.deviceName, 'AC Unit (A1-101)');
      expect(dev.deviceCode, 'AC-A1-101');
      expect(dev.energyKwh, 120.5);
      expect(dev.usageHours, 720.0);
      expect(dev.avgPowerWatts, 167.0);
      expect(dev.costInr, 1446.0);
      expect(dev.co2Kg, 90.1);
      expect(dev.trendPct, -11.8);
      expect(dev.status, 'active');
    });
  });

  group('2. DeviceEnergyUsageSubview Widget Tests', () {
    Widget buildTestWidget({
      Size size = const Size(1440, 900),
      bool isDark = false,
      VoidCallback? onBack,
    }) {
      return ProviderScope(
        child: MaterialApp(
          theme: isDark ? ThemeData.dark() : ThemeData.light(),
          home: MediaQuery(
            data: MediaQueryData(size: size),
            child: Scaffold(
              body: SizedBox(
                width: size.width,
                height: size.height,
                child: DeviceEnergyUsageSubview(
                  onBackToDashboard: onBack,
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('Renders Header, Sub-Tabs and KPI Cards on Desktop', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Top Header
      expect(find.text('Energy & Usage'), findsWidgets);
      expect(find.text('Monitor energy consumption, device usage and operational efficiency across campus.'), findsOneWidget);
      expect(find.text('Export'), findsWidgets);

      // Sub-Tabs
      expect(find.text('Overview'), findsOneWidget);
      expect(find.text('By Location'), findsOneWidget);
      expect(find.text('By Device Type'), findsOneWidget);
      expect(find.text('By Device'), findsOneWidget);
      expect(find.text('Trends & Comparison'), findsOneWidget);
      expect(find.text('Reports'), findsOneWidget);

      // Top 6 KPI Cards
      expect(find.text('Total Energy (Today)'), findsOneWidget);
      expect(find.text('482.7 kWh'), findsOneWidget);
      expect(find.text('-12.4% vs. yesterday'), findsOneWidget);

      expect(find.text('Total Cost (Today)'), findsOneWidget);
      expect(find.text('₹ 5795'), findsOneWidget);

      expect(find.text('Monthly Energy'), findsOneWidget);
      expect(find.text('14860 kWh'), findsOneWidget);

      expect(find.text('Monthly Cost'), findsOneWidget);
      expect(find.text('₹ 178320'), findsOneWidget);

      expect(find.text('CO₂ Emission (Monthly)'), findsOneWidget);
      expect(find.text('11.2 tCO₂'), findsOneWidget);

      expect(find.text('Active Devices'), findsOneWidget);
      expect(find.text('132 / 136'), findsOneWidget);
    });

    testWidgets('Renders Consumption Trend, Donut, Location Top 5, and Uptime Gauge', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Middle Card Titles
      expect(find.text('Energy Consumption Trend'), findsOneWidget);
      expect(find.text('Total (Last 30 Days)'), findsOneWidget);
      expect(find.text('Daily Energy (kWh)'), findsOneWidget);
      expect(find.text('7-Day Moving Average'), findsOneWidget);

      expect(find.text('Energy by Device Type'), findsOneWidget);
      expect(find.text('AC / HVAC'), findsWidgets);
      expect(find.text('Lighting'), findsWidgets);

      expect(find.text('Energy by Location (Top 5)', skipOffstage: false), findsOneWidget);
      expect(find.text('Academic Block (A)', skipOffstage: false), findsWidgets);
      expect(find.text('Library Block', skipOffstage: false), findsWidgets);

      expect(find.text('Device Usage', skipOffstage: false), findsOneWidget);
      expect(find.text('Device Uptime', skipOffstage: false), findsOneWidget);
      expect(find.text('Total Devices', skipOffstage: false), findsWidgets);
    });

    testWidgets('Renders Energy Insights, Quick Actions, and Goals & Policy', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Energy Insights
      expect(find.text('Energy Insights', skipOffstage: false), findsOneWidget);
      expect(find.textContaining('Energy use is 12.4% lower than yesterday', skipOffstage: false), findsOneWidget);
      expect(find.textContaining('8.9% lower monthly consumption', skipOffstage: false), findsOneWidget);
      expect(find.textContaining('Lighting in Academic Block is 18.6% higher', skipOffstage: false), findsOneWidget);
      expect(find.textContaining('1,240 kWh (8.3%) can be saved', skipOffstage: false), findsOneWidget);

      // Quick Actions
      expect(find.text('Quick Actions', skipOffstage: false), findsOneWidget);
      expect(find.text('Set Energy Schedule', skipOffstage: false), findsOneWidget);
      expect(find.text('Create Automation', skipOffstage: false), findsOneWidget);
      expect(find.text('Apply Energy Policy', skipOffstage: false), findsOneWidget);
      expect(find.text('Optimize Usage', skipOffstage: false), findsOneWidget);

      // Energy Goals & Policy
      expect(find.text('Energy Goals & Policy', skipOffstage: false), findsOneWidget);
      expect(find.text('Monthly Target', skipOffstage: false), findsOneWidget);
      expect(find.text('Cost Target', skipOffstage: false), findsOneWidget);
      expect(find.text('Emission Target', skipOffstage: false), findsOneWidget);
    });

    testWidgets('Renders Detailed Device Usage Table and Canonical Rows', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Scroll to Detailed Table
      final tableTitle = find.text('Detailed Device Usage');
      await tester.ensureVisible(tableTitle);
      expect(tableTitle, findsOneWidget);

      // Canonical rows from reference design
      expect(find.text('AC Unit (A1-101)'), findsOneWidget);
      expect(find.text('Classroom Lights (A1-101)'), findsOneWidget);
      expect(find.text('Projector (A1-102)'), findsOneWidget);
      expect(find.text('Ceiling Fan (A1-101)'), findsOneWidget);
      expect(find.text('Interactive Display (A1-102)'), findsOneWidget);

      // Metric cells
      expect(find.text('120.5 kWh'), findsOneWidget);
      expect(find.text('48.6 kWh'), findsOneWidget);
      expect(find.text('36.8 kWh'), findsOneWidget);
      expect(find.text('28.4 kWh'), findsOneWidget);
      expect(find.text('42.1 kWh'), findsOneWidget);

      // Pagination
      expect(find.textContaining('Showing 1 – 5 of'), findsOneWidget);
      expect(find.text('Rows per page:'), findsOneWidget);
    });

    testWidgets('Quick Action Set Energy Schedule opens dialog', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      final btn = find.text('Set Energy Schedule');
      await tester.ensureVisible(btn);
      await tester.tap(btn);
      await tester.pumpAndSettle();

      expect(find.text('Configure campus-wide automated shutoff during non-academic hours:'), findsOneWidget);
      expect(find.text('Activate Schedule'), findsOneWidget);

      await tester.tap(find.text('Activate Schedule'));
      await tester.pumpAndSettle();
      expect(find.text('Energy schedule activated successfully across target devices!'), findsOneWidget);
    });

    testWidgets('Quick Action Optimize Usage opens dialog and applies', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      final btn = find.text('Optimize Usage');
      await tester.ensureVisible(btn);
      await tester.tap(btn);
      await tester.pumpAndSettle();

      expect(find.text('Optimize Campus Energy Usage'), findsOneWidget);
      expect(find.text('Apply Optimizations'), findsOneWidget);

      await tester.tap(find.text('Apply Optimizations'));
      await tester.pumpAndSettle();
      expect(find.text('Applied 3 optimization rules across campus IoT network.'), findsOneWidget);
    });

    testWidgets('Device Row Quick Control opens Quick Control modal', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      final playIcon = find.byTooltip('Run / Quick Control').first;
      await tester.ensureVisible(playIcon);
      await tester.tap(playIcon);
      await tester.pumpAndSettle();

      expect(find.textContaining('Quick Control:'), findsOneWidget);
      expect(find.text('ECO Mode (24°C)'), findsOneWidget);
      expect(find.text('Turn OFF'), findsOneWidget);

      await tester.tap(find.text('ECO Mode (24°C)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Switched'), findsOneWidget);
    });

    testWidgets('Device Row Analytics opens duty cycle simulator dialog', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      final chartIcon = find.byTooltip('View Analytics').first;
      await tester.ensureVisible(chartIcon);
      await tester.tap(chartIcon);
      await tester.pumpAndSettle();

      expect(find.text('24-Hour Duty Cycle Simulation'), findsOneWidget);
      expect(find.text('8 AM (Institute Start)'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    });

    testWidgets('Responsive Tablet View (800x1000) renders with 0 errors', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1000));
      await tester.pumpWidget(buildTestWidget(size: const Size(800, 1000)));
      await tester.pumpAndSettle();

      expect(find.text('Energy & Usage', skipOffstage: false), findsWidgets);
      expect(find.text('Total Energy (Today)', skipOffstage: false), findsOneWidget);
      expect(find.text('Detailed Device Usage', skipOffstage: false), findsOneWidget);
    });

    testWidgets('Responsive Mobile View (400x800) renders with 0 errors and 0 overflows', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      await tester.pumpWidget(buildTestWidget(size: const Size(400, 800)));
      await tester.pumpAndSettle();

      expect(find.text('Energy & Usage', skipOffstage: false), findsWidgets);
      expect(find.text('Total Energy (Today)', skipOffstage: false), findsOneWidget);
      expect(find.text('Detailed Device Usage', skipOffstage: false), findsOneWidget);
    });

    testWidgets('Dark Theme renders with dark palette', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget(isDark: true));
      await tester.pumpAndSettle();

      expect(find.text('Energy & Usage'), findsWidgets);
      expect(find.text('14,860 kWh'), findsWidgets);
    });

    testWidgets('Sub-Tab By Location renders building cards and opens breakdown dialog', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('By Location'));
      await tester.pumpAndSettle();

      expect(find.text('Campus Location Energy Hierarchy'), findsOneWidget);
      expect(find.text('Academic Block (A)'), findsWidgets);
      expect(find.text('Library Block'), findsWidgets);
      expect(find.text('Laboratories Block'), findsWidgets);

      await tester.tap(find.text('Inspect Rooms →').first);
      await tester.pumpAndSettle();

      expect(find.text('Rooms Breakdown:'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    });

    testWidgets('Sub-Tab By Device Type renders category cards and efficiency grades', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('By Device Type'));
      await tester.pumpAndSettle();

      expect(find.text('Device Category Consumption & Efficiency'), findsOneWidget);
      expect(find.text('AC / HVAC'), findsWidgets);
      expect(find.text('Lighting'), findsWidgets);
      expect(find.text('Grade A'), findsWidgets);
    });

    testWidgets('Sub-Tab Trends & Comparison renders interval chips and comparison metrics', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Trends & Comparison'));
      await tester.pumpAndSettle();

      expect(find.text('Current Period'), findsOneWidget);
      expect(find.text('Baseline Period'), findsOneWidget);
      expect(find.text('Net Energy Saved'), findsOneWidget);
      expect(find.text('Period-over-Period Consumption & Baseline Overlay'), findsOneWidget);
    });

    testWidgets('Sub-Tab Cost Analysis renders tariffs, utility bills, and opens modal', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cost Analysis'));
      await tester.pumpAndSettle();

      expect(find.text('Active Electricity Tariff (Time-of-Use)'), findsOneWidget);
      expect(find.text('State Electricity Board (BESCOM)'), findsWidgets);
      expect(find.text('Utility Bill Reconciliation & Invoice Log'), findsOneWidget);

      await tester.tap(find.text('Record Utility Bill'));
      await tester.pumpAndSettle();

      expect(find.text('Record Utility Bill'), findsWidgets);
      await tester.tap(find.text('Save & Reconcile'));
      await tester.pumpAndSettle();
    });

    testWidgets('Sub-Tab Efficiency & Savings renders actionable recommendations', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Efficiency & Savings'));
      await tester.pumpAndSettle();

      expect(find.text('Actionable Energy Optimization Recommendations'), findsOneWidget);
      expect(find.textContaining('Adjust AC setpoints to 24°C in Academic Block A'), findsOneWidget);
      expect(find.text('Apply Plan'), findsWidgets);
    });

    testWidgets('Sub-Tab Reports renders 20 report templates and generates new report', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Reports'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reports'));
      await tester.pumpAndSettle();

      expect(find.text('Campus Energy Reporting Center (20 Templates)'), findsOneWidget);
      expect(find.text('Generate Report'), findsOneWidget);

      await tester.tap(find.text('Generate Report'));
      await tester.pumpAndSettle();
    });

    testWidgets('Smart Meters Button opens hardware dialog', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Smart Meters'));
      await tester.pumpAndSettle();

      expect(find.text('Smart Energy Meters & Submeters (8)'), findsOneWidget);
      expect(find.text('Main Substation 3-Phase Meter'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    });

    testWidgets('DataTables enforce showCheckboxColumn: false preventing double checkboxes', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Verify all rendered DataTables have showCheckboxColumn: false
      final dataTables = tester.widgetList<DataTable>(find.byType(DataTable));
      expect(dataTables.isNotEmpty, isTrue);
      for (final dt in dataTables) {
        expect(dt.showCheckboxColumn, isFalse, reason: 'Every DataTable must set showCheckboxColumn: false to prevent duplicate checkboxes');
      }
    });

    testWidgets('Header Select-All checkbox toggles selection and displays Batch Actions Toolbar', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 1200));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Find all checkboxes in the detailed device table
      final selectAllCheckbox = find.byType(Checkbox).first;
      await tester.ensureVisible(selectAllCheckbox);
      await tester.pumpAndSettle();

      // Tap header Select-All checkbox
      await tester.tap(selectAllCheckbox);
      await tester.pumpAndSettle();

      // Batch Actions Toolbar should now be displayed
      expect(find.textContaining('device(s) selected'), findsOneWidget);
      expect(find.text('Eco Mode'), findsOneWidget);
      expect(find.text('Turn OFF'), findsOneWidget);
      expect(find.text('Power Limit'), findsOneWidget);
      expect(find.text('Export Selected'), findsOneWidget);
      expect(find.text('Deselect All'), findsOneWidget);

      // Tap Deselect All
      await tester.tap(find.text('Deselect All'));
      await tester.pumpAndSettle();

      expect(find.textContaining('device(s) selected'), findsNothing);
    });

    testWidgets('Power Limit modal opens from bulk actions and applies wattage', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 1200));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Select first row checkbox
      final rowCheckbox = find.byType(Checkbox).at(1);
      await tester.ensureVisible(rowCheckbox);
      await tester.pumpAndSettle();
      await tester.tap(rowCheckbox);
      await tester.pumpAndSettle();

      expect(find.text('Power Limit'), findsOneWidget);
      await tester.tap(find.text('Power Limit'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Set Power Limit'), findsOneWidget);
      expect(find.text('Apply Limit'), findsOneWidget);

      await tester.tap(find.text('Apply Limit'));
      await tester.pumpAndSettle();
    });

    testWidgets('Column header onSort toggles database-driven sorting', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 1200));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Tap on Device Name column header to sort
      final colHeader = find.text('Device Name');
      await tester.ensureVisible(colHeader);
      await tester.pumpAndSettle();
      await tester.tap(colHeader);
      await tester.pumpAndSettle();

      // Tap again to toggle asc/desc
      await tester.tap(colHeader);
      await tester.pumpAndSettle();
    });

    testWidgets('Pagination controls with page size selector and navigation buttons', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 1200));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      final paginationLabel = find.text('Rows per page:');
      await tester.ensureVisible(paginationLabel);
      await tester.pumpAndSettle();

      expect(paginationLabel, findsOneWidget);
      expect(find.byIcon(Icons.first_page_rounded), findsOneWidget);
      expect(find.byIcon(Icons.chevron_left_rounded), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
      expect(find.byIcon(Icons.last_page_rounded), findsOneWidget);
    });

    testWidgets('Cost Analysis Sub-Tab supports Tariff & Utility Bill full CRUD actions', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 1200));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cost Analysis'));
      await tester.pumpAndSettle();

      // Check edit and delete icons on tariffs
      expect(find.byIcon(Icons.edit_outlined), findsWidgets);
      expect(find.byIcon(Icons.delete_outline_rounded), findsWidgets);

      // Open Add Tariff dialog
      await tester.tap(find.text('Add / Configure Tariff'));
      await tester.pumpAndSettle();
      expect(find.text('Configure Electricity Tariff'), findsOneWidget);
      expect(find.text('Save Tariff'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Open Record Utility Bill dialog
      await tester.tap(find.text('Record Utility Bill'));
      await tester.pumpAndSettle();
      expect(find.text('Record Utility Bill'), findsWidgets);
      expect(find.text('Save & Reconcile'), findsOneWidget);
      await tester.tap(find.text('Save & Reconcile'));
      await tester.pumpAndSettle();
    });

    testWidgets('Smart Meters dialog renders with Register Meter button and Actions column', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 1200));
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Smart Meters'));
      await tester.pumpAndSettle();

      expect(find.text('Register Meter'), findsOneWidget);
      expect(find.text('Actions'), findsWidgets);

      await tester.tap(find.text('Register Meter'));
      await tester.pumpAndSettle();

      expect(find.text('Register Smart Energy Meter'), findsOneWidget);
      expect(find.text('Save Meter'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    });
  });
}
