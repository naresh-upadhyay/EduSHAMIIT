import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:edu_shamiit_core/providers/messaging_provider.dart';
import 'package:edu_shamiit_core/screens/classes/services/academic_lookup_helper.dart';
import 'package:edu_shamiit_core/screens/hostel/services/hostel_lookup_helper.dart';
import 'package:edu_shamiit_core/screens/live_classes/providers/live_class_management_provider.dart';
import 'package:edu_shamiit_core/screens/work_management/providers/work_management_provider.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _MockResponder = ({int status, Map<String, dynamic> body}) Function(
  String method,
  Uri uri,
  String requestBody,
);

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _map = {};
  @override
  ContentType? contentType;
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    _map.putIfAbsent(name.toLowerCase(), () => []).add(value.toString());
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _map[name.toLowerCase()] = [value.toString()];
  }

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _map.forEach(action);
  }

  @override
  List<String>? operator [](String name) => _map[name.toLowerCase()];

  @override
  String? value(String name) => _map[name.toLowerCase()]?.firstOrNull;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  final int _status;
  final List<int> _bytes;
  final HttpHeaders _headers = _FakeHttpHeaders();

  _FakeHttpClientResponse(this._status, this._bytes) {
    _headers.set('content-type', 'application/json');
  }

  @override
  int get statusCode => _status;
  @override
  int get contentLength => _bytes.length;
  @override
  HttpHeaders get headers => _headers;
  @override
  String get reasonPhrase => 'OK';
  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;
  @override
  bool get persistentConnection => false;
  @override
  bool get isRedirect => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  List<Cookie> get cookies => const [];

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable([_bytes]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest implements HttpClientRequest {
  final String _method;
  final Uri _uri;
  final _MockResponder _responder;
  final List<int> _body = [];
  @override
  final HttpHeaders headers = _FakeHttpHeaders();
  @override
  Encoding encoding = utf8;
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  bool persistentConnection = true;
  @override
  int contentLength = -1;

  _FakeHttpClientRequest(this._method, this._uri, this._responder);

  @override
  Uri get uri => _uri;
  @override
  String get method => _method;

  @override
  void add(List<int> data) => _body.addAll(data);

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      _body.addAll(chunk);
    }
  }

  @override
  Future<HttpClientResponse> close() async {
    final res = _responder(_method, _uri, utf8.decode(_body, allowMalformed: true));
    return _FakeHttpClientResponse(res.status, utf8.encode(jsonEncode(res.body)));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClient implements HttpClient {
  final _MockResponder _responder;
  _FakeHttpClient(this._responder);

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
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    return _FakeHttpClientRequest(method, url, _responder);
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _RecordingHttpOverrides extends HttpOverrides {
  final _MockResponder responder;
  _RecordingHttpOverrides(this.responder);
  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeHttpClient(responder);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final recorded = <({String method, String path, String query, String body})>[];

  setUp(() {
    recorded.clear();
    SharedPreferences.setMockInitialValues({'auth_token': 'test-token-123'});
    ApiService.isPlatformMode = false;
    HttpOverrides.global = _RecordingHttpOverrides((method, uri, reqBody) {
      recorded.add((method: method, path: uri.path, query: uri.query, body: reqBody));
      if (uri.path.endsWith('/lookups/batch')) {
        return (
          status: 200,
          body: {
            'success': true,
            'data': {
              'ACADEMIC_YEAR': {
                'values': [
                  {'id': '1', 'code': 'AY_26_27', 'label': '2026-27', 'status': 'ACTIVE'}
                ]
              },
              'HOSTEL_BED_TYPE': {
                'values': [
                  {'id': '2', 'code': 'SINGLE', 'label': 'Single Bed', 'status': 'ACTIVE'}
                ]
              },
            }
          }
        );
      }
      if (uri.path.endsWith('/departments')) {
        return (
          status: 200,
          body: {
            'success': true,
            'data': [
              {'id': 'd1', 'code': 'SCI', 'name': 'Science', 'status': 'ACTIVE'}
            ]
          }
        );
      }
      if (uri.path.endsWith('/live-classes/workspace')) {
        return (
          status: 200,
          body: {
            'success': true,
            'data': {
              'dropdowns': {'classes': [], 'sections': [], 'subjects': [], 'teachers': [], 'sessions': []},
              'academic_sessions': ['2026-27'],
              'join_conduct': {'stats': {}, 'upcoming_classes': []},
              'recordings_dashboard': {'stats': {}},
              'recordings_list': {'items': [], 'total_count': 0, 'total_pages': 1},
              'my_classes_dashboard': {'stats': {}},
              'my_classes_list': {'items': [], 'total_count': 0, 'total_pages': 1},
              'recent_codes': [],
              'upcoming_guest_sessions': [],
              'initial_details': null,
              'conduct_data': null,
            }
          }
        );
      }
      if (uri.path.endsWith('/groups/create')) {
        return (
          status: 200,
          body: {
            'success': true,
            'data': {'group': {'id': 'grp-1', 'name': 'Squad'}}
          }
        );
      }
      return (status: 200, body: {'success': true, 'data': {}});
    });
  });

  tearDown(() {
    HttpOverrides.global = null;
  });

  test('AcademicLookupHelper & HostelLookupHelper use single /lookups/batch calls', () async {
    AcademicLookupHelper.instance.clearCache();
    HostelLookupHelper.instance.clearCache();

    await AcademicLookupHelper.instance.preloadAllAcademicLookups();
    expect(recorded.where((r) => r.path.endsWith('/lookups/batch')).length, 1);
    expect(recorded.where((r) => r.path.contains('/lookups/code/')), isEmpty);

    recorded.clear();
    await HostelLookupHelper.instance.preloadAllHostelLookups();
    expect(recorded.where((r) => r.path.endsWith('/lookups/batch')).length, 1);
    expect(recorded.where((r) => r.path.contains('/lookups/code/')), isEmpty);
  });

  test('LiveClassManagementNotifier.loadInitialData uses single /live-classes/workspace bootstrap', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await container.read(liveClassManagementProvider.notifier).loadInitialData();

    final wsCalls = recorded.where((r) => r.path.endsWith('/live-classes/workspace')).toList();
    expect(wsCalls.length, 1);
    expect(recorded.length, 1);
  });

  test('MessagingNotifier.createGroup batches member_ids into POST /groups/create', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await container.read(messagingProvider.notifier).createGroup(
          'Test Group',
          'Batch Group Desc',
          memberIds: ['m1', 'm2', 'm3'],
        );

    final createCalls = recorded.where((r) => r.path.endsWith('/groups/create')).toList();
    final perMemberCalls = recorded.where((r) => r.path.contains('/groups/') && r.path.endsWith('/members')).toList();
    expect(createCalls.length, 1);
    expect(perMemberCalls, isEmpty);
    final payload = jsonDecode(createCalls.first.body) as Map<String, dynamic>;
    expect(payload['member_ids'], ['m1', 'm2', 'm3']);
  });

  test('WorkListState default pageSize is bounded at 100 (not 500)', () {
    const s = WorkListState();
    expect(s.pageSize, 100);
  });
}
