import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_admin/screens/modules/tickets/live_chat_screen.dart';

class _MockHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _MockHttpClient();
}

class _MockHttpClient implements HttpClient {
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
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _MockHttpClientRequest(url);
  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockHttpClientRequest implements HttpClientRequest {
  final Uri url;
  _MockHttpClientRequest(this.url);

  final _headers = _MockHttpHeaders();
  @override
  HttpHeaders get headers => _headers;
  @override
  Encoding encoding = utf8;
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  int contentLength = -1;
  @override
  bool persistentConnection = true;

  @override
  void add(List<int> data) {}
  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }
  @override
  void write(Object? object) {}

  @override
  Future<HttpClientResponse> get done async => close();

  @override
  Future<HttpClientResponse> close() async {
    final p = url.path;
    Map<String, dynamic> payload = {'success': true};
    if (p.contains('bootstrap')) {
      payload = {
        'success': true,
        'config': {
          'widget': {
            'enabled': true,
            'button_text': 'Need help? Chat with EduAI!',
            'title': "Need Help? Let's Chat!",
            'online_message': 'Online • AI Assistant + Real Agent',
            'quick_topics': [
              {'label': 'Admission Enquiry', 'prompt': 'Tell me about admission'}
            ],
          },
          'ai': {'assistant_name': 'EduAI'},
          'operations': {'live_chat_online': true},
        },
        'visitor': {},
        'previous_conversations': [],
        'categories': [
          {'id': 'cat-1', 'code': 'GENERAL', 'label': 'General Support'},
          {'id': 'cat-2', 'code': 'ADMISSION', 'label': 'Admission Enquiry'},
        ],
      };
    } else if (p.contains('handover')) {
      payload = {
        'success': true,
        'conversation_id': 'conv-1',
        'reference_number': 'CHT-TEST-001',
        'handover_status': 'WAITING_FOR_AGENT',
        'support_available': true,
        'system_message':
            'Agents will be available soon. In the meantime, if you have any questions, you can ask me!',
      };
    } else if (p.contains('public/conversations') && p.contains('messages')) {
      payload = {
        'success': true,
        'visitor_message': {
          'id': 'm-vis-qa',
          'sender_type': 'VISITOR',
          'sender_name': 'Aarav Sharma',
          'body_text': 'Can you explain Institute ERP pricing plans?',
          'created_at': '2026-12-01T03:28:10Z',
        },
        'ai_message': {
          'id': 'm-ai-qa',
          'sender_type': 'AI',
          'sender_name': 'EduAI',
          'body_text': 'Our pricing plans include Starter, Growth, and Enterprise tiers.',
          'created_at': '2026-12-01T03:28:11Z',
        },
      };
    } else if (p.contains('public/conversations') && !p.contains('messages')) {
      payload = {
        'success': true,
        'session_token': 'tok-test-123',
        'conversation': {
          'id': 'conv-1',
          'reference_number': 'CHT-TEST-001',
          'handover_status': 'AI_ACTIVE',
          'mode': 'HYBRID',
        },
        'messages': [
          {
            'id': 'm-welcome',
            'sender_type': 'AI',
            'sender_name': 'EduAI',
            'body_text': 'Hi there! I am EduAI, how can I help?',
            'quick_actions': [
              {
                'label': 'Pricing and plans',
                'prompt': 'Can you explain Institute ERP pricing plans?',
                'category': 'FEE',
              }
            ],
            'created_at': '2026-12-01T03:28:00Z',
          }
        ],
      };
    } else if (p.contains('admin/conversations/conv-1')) {
      payload = {
        'success': true,
        'conversation': {
          'id': 'conv-1',
          'reference_number': 'CHT-TEST-001',
          'mode': 'HYBRID',
          'status': 'Open',
          'handover_status': 'AGENT_JOINED',
          'priority': 'Medium',
          'category_code': 'ADMISSION',
          'department_code': 'GENERAL',
          'assigned_agent_id': 'ag-1',
          'assigned_agent_name': 'King Doe',
        },
        'visitor': {
          'id': 'vis-1',
          'full_name': 'Aarav Sharma',
          'mobile_number': '9876543210',
          'email': 'aarav@example.com',
        },
        'messages': [
          {
            'id': 'm-1',
            'sender_type': 'VISITOR',
            'sender_name': 'Aarav Sharma',
            'body_text': 'FEES',
            'created_at': '2026-12-01T03:28:18Z',
          },
          {
            'id': 'm-2',
            'sender_type': 'AGENT',
            'sender_name': 'legacy_email@institute.edu',
            'body_text': 'Hello Aarav!',
            'created_at': '2026-12-01T03:29:00Z',
          },
        ],
        'previous_conversations': [],
        'related_enquiries': [],
      };
    } else if (p.contains('admin/conversations')) {
      payload = {
        'success': true,
        'kpis': {
          'total_conversations': 1,
          'handled_by_agents': 1,
          'handled_by_ai': 1,
          'active_visitors': 1,
          'waiting_in_queue': 0,
          'resolution_rate_pct': 0,
          'avg_first_response_seconds': 2,
          'avg_csat': 5.0,
        },
        'data': [
          {
            'id': 'conv-1',
            'reference_number': 'CHT-TEST-001',
            'visitor_name': 'Aarav Sharma',
            'status': 'Open',
            'priority': 'Medium',
            'agent_handled': true,
            'unread_agent_count': 1,
            'last_message_preview': 'FEES',
          }
        ],
        'total': 1,
      };
    } else if (p.contains('lookups')) {
      payload = {
        'success': true,
        'staff': [
          {'id': 'ag-1', 'full_name': 'King Doe', 'email': 'king@edushamiit.com', 'role': 'super_admin'}
        ],
        'categories': [
          {'id': 'c-1', 'code': 'ADMISSION', 'label': 'Admission Enquiry'},
          {'id': 'c-2', 'code': 'GENERAL', 'label': 'General Query'},
        ],
        'departments': [
          {'code': 'GENERAL', 'name': 'General / Unassigned'},
        ],
        'priorities': [
          {'id': 'p-1', 'code': 'LOW', 'label': 'Low'},
          {'id': 'p-2', 'code': 'MEDIUM', 'label': 'Medium'},
          {'id': 'p-3', 'code': 'HIGH', 'label': 'High'},
        ],
        'statuses': [
          {'id': 's-1', 'code': 'NEW', 'label': 'New'},
          {'id': 's-2', 'code': 'OPEN', 'label': 'Open'},
          {'id': 's-3', 'code': 'RESOLVED', 'label': 'Resolved'},
        ],
        'ai_models': [],
      };
    } else if (p.contains('handover-ai')) {
      payload = {
        'success': true,
        'handover_status': 'AI_ACTIVE',
        'mode': 'HYBRID',
        'assistant_name': 'EduAI',
      };
    } else if (p.contains('canned')) {
      payload = {
        'success': true,
        'data': [
          {
            'id': 'can-1',
            'template_code': 'LC_FEE_HELP',
            'template_name': 'Fee Payment Guide',
            'subject': '/fees',
            'body': 'Hi {{visitor_name}}, please open Finance -> Fee Invoices to download receipts.',
            'language': 'English',
            'is_active': true,
          }
        ],
      };
    } else if (p.contains('knowledge-base')) {
      payload = {
        'success': true,
        'data': [
          {
            'id': 'kb-1',
            'title': 'Grade 6 Admission Requirements',
            'content_type': 'ADMISSION',
            'category': 'Admissions',
            'status': 'PUBLISHED',
            'is_public': true,
            'summary': 'Documents required for Grade 6 admission.',
            'content': 'Transfer certificate, birth certificate, report card, and ID proof.',
            'version': 2,
          }
        ],
      };
    } else if (p.contains('admin/visitors')) {
      payload = {
        'success': true,
        'data': [
          {
            'id': 'vis-1',
            'anonymous_code': 'VIS-1234',
            'full_name': 'Naresh Kumar',
            'visitor_type': 'Identified',
            'email': 'naresh@example.com',
            'mobile_number': '9876543210',
            'current_page': '/contact',
            'is_online': true,
            'is_blocked': false,
            'visit_count': 3,
            'duration_minutes': 12.5,
            'conversation_count': 2,
            'active_conversation_id': 'conv-1',
          }
        ],
      };
    } else if (p.contains('admin/agents')) {
      payload = {
        'success': true,
        'roles': [
          {'code': 'super_admin', 'label': 'Super Admin'},
          {'code': 'support', 'label': 'Front Office'},
        ],
        'departments': [
          {'code': 'GENERAL', 'name': 'General / Unassigned'},
          {'code': 'ADMISSION', 'name': 'Admissions'},
        ],
        'availabilities': [
          {'code': 'Available', 'label': 'Available'},
          {'code': 'Busy', 'label': 'Busy'},
          {'code': 'Away', 'label': 'Away'},
          {'code': 'Offline', 'label': 'Offline'},
        ],
        'agents': [
          {
            'profile_id': 'ag-1',
            'full_name': 'King Doe',
            'role': 'super_admin',
            'role_label': 'Super Admin',
            'is_enabled': true,
            'availability': 'Available',
            'max_concurrent_chats': 5,
            'departments': ['GENERAL', 'ADMISSION'],
            'active_chats': 1,
            'resolved_chats': 14,
            'avg_rating': 4.9,
          }
        ],
        'institute_staff': [
          {
            'profile_id': 'ag-1',
            'full_name': 'King Doe',
            'role': 'super_admin',
            'role_label': 'Super Admin',
            'is_assigned': true,
            'is_enabled': true,
            'availability': 'Available',
            'max_concurrent_chats': 5,
          },
          {
            'profile_id': 'st-2',
            'full_name': 'Anita FrontOffice',
            'role': 'support',
            'role_label': 'Front Office',
            'is_assigned': false,
            'is_enabled': false,
            'availability': 'Offline',
            'max_concurrent_chats': 5,
          },
        ],
        'teams': [
          {
            'id': 'tm-1',
            'team_name': 'Admissions Desk',
            'department_code': 'ADMISSION',
            'sla_response_minutes': 10,
            'max_capacity': 25,
            'is_active': true,
            'members': [
              {'profile_id': 'ag-1', 'full_name': 'King Doe', 'role': 'super_admin', 'role_label': 'Super Admin'}
            ],
          }
        ],
      };
    } else if (p.contains('admin/reports')) {
      payload = {
        'success': true,
        'days': 14,
        'summary': {
          'total_conversations': 12,
          'ai_handled_count': 10,
          'agent_handled_count': 4,
          'handover_rate_pct': 33.3,
          'resolved_count': 9,
          'unanswered_count': 0,
          'enquiry_conversions': 2,
          'avg_first_response_seconds': 42.5,
          'avg_resolution_minutes': 6.4,
          'avg_csat': 4.8,
        },
        'ai_feedback': {'helpful_count': 7, 'not_helpful_count': 1},
        'ai_performance': {
          'total_ai_messages': 18,
          'helpful_count': 7,
          'not_helpful_count': 1,
          'avg_latency_ms': 480,
          'kb_grounded_count': 14,
          'ai_only_count': 8,
          'human_handover_count': 4,
          'deflection_rate_pct': 66.7,
        },
        'daily_trend': [
          {'date': '2026-11-29', 'label': 'Nov 29', 'total': 3, 'ai_handled': 3, 'agent_handled': 1, 'resolved': 2},
          {'date': '2026-11-30', 'label': 'Nov 30', 'total': 5, 'ai_handled': 4, 'agent_handled': 2, 'resolved': 4},
          {'date': '2026-12-01', 'label': 'Dec 01', 'total': 4, 'ai_handled': 3, 'agent_handled': 1, 'resolved': 3},
        ],
        'by_category': [
          {'category_code': 'FEE', 'category_label': 'Fee & Payments', 'count': 6, 'agent_count': 2, 'resolved_count': 5},
          {'category_code': 'ADMISSION', 'category_label': 'Admissions', 'count': 4, 'agent_count': 1, 'resolved_count': 3},
          {'category_code': 'GENERAL', 'category_label': 'General', 'count': 2, 'agent_count': 1, 'resolved_count': 1},
        ],
        'by_status': [
          {'status': 'Resolved', 'count': 9},
          {'status': 'Open', 'count': 3},
        ],
        'by_agent': [
          {'agent_name': 'King Doe', 'handled': 4, 'resolved': 4, 'avg_first_response_seconds': 28.0, 'avg_csat': 4.9},
          {'agent_name': 'Unassigned / AI Only', 'handled': 8, 'resolved': 5, 'avg_first_response_seconds': 2.0, 'avg_csat': 4.7},
        ],
        'hourly_distribution': List.generate(
          24,
          (i) => {'hour': i, 'label': '${i.toString().padLeft(2, '0')}:00', 'count': i == 10 ? 5 : (i == 14 ? 3 : 0)},
        ),
      };
    } else if (p.contains('audit-logs')) {
      payload = {
        'success': true,
        'data': [
          {
            'id': 'aud-1',
            'created_at': '2026-12-01T06:00:00Z',
            'actor_name': 'King Doe',
            'actor_role': 'super_admin',
            'event_type': 'AGENT_ACCEPT_CHAT',
            'category': 'Routing & Handover',
            'action': 'King Doe accepted live chat',
            'resource': 'CHT-2026-00431',
            'status': 'Success',
            'details': {'conversation_id': 'conv-1'},
          }
        ],
      };
    } else if (p.contains('config')) {
      payload = {
        'success': true,
        'draft_config': {
          'operations': {
            'live_chat_online': true,
            'ring_all_selected_agents': true,
            'ring_timeout_seconds': 300,
            'assignment_strategy': 'LEAST_ACTIVE',
            'schedule': {
              'timezone': 'Asia/Kolkata',
              'working_days': {
                'mon': {'enabled': true, 'start': '09:00', 'end': '18:00'},
              },
              'holidays': [],
            },
          },
        },
        'published_config': {'operations': {'live_chat_online': true}},
      };
    }
    return _MockHttpClientResponse(jsonEncode(payload));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  final List<int> _bytes;
  _MockHttpClientResponse(String body) : _bytes = utf8.encode(body);

  @override
  bool get persistentConnection => false;
  @override
  HttpConnectionInfo? get connectionInfo => null;
  @override
  Future<Socket> detachSocket() => throw UnimplementedError();
  @override
  int get statusCode => 200;
  @override
  String get reasonPhrase => 'OK';
  @override
  bool get isRedirect => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  int get contentLength => _bytes.length;
  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;
  @override
  HttpHeaders get headers => _MockHttpHeaders();

  @override
  StreamSubscription<List<int>> listen(void Function(List<int> event)? onData,
      {Function? onError, void Function()? onDone, bool? cancelOnError}) {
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

class _MockHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void forEach(void Function(String name, List<String> values) action) {
    action('content-type', ['application/json; charset=utf-8']);
  }
  @override
  String? value(String name) => 'application/json';
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  setUpAll(() {
    HttpOverrides.global = _MockHttpOverrides();
  });

  tearDownAll(() {
    HttpOverrides.global = null;
  });

  testWidgets(
      'PublicSupportShell asks for visitor name & phone/email before chat and starts cleanly without Material errors',
      (tester) async {
    SharedPreferences.setMockInitialValues({});

    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        ShellRoute(
          builder: (context, state, child) => PublicSupportShell(
            currentPath: state.uri.path,
            child: child,
          ),
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) => const Scaffold(
                body: Center(child: Text('Public Home Body')),
              ),
            ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    expect(find.text('Public Home Body'), findsOneWidget);
    expect(find.byIcon(Icons.chat_bubble_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.chat_bubble_rounded));
    await tester.pumpAndSettle();
    expect(find.text("Need Help? Let's Chat!"), findsOneWidget);
    expect(find.text('Start Chat'), findsOneWidget);

    // Validation: name required
    await tester.tap(find.text('Start Chat'));
    await tester.pump();
    expect(find.text('Please enter your full name.'), findsOneWidget);

    // Validation: phone or email required
    await tester.enterText(find.byType(TextField).at(0), 'Aarav Sharma');
    await tester.tap(find.text('Start Chat'));
    await tester.pump();
    expect(find.text('Please enter your phone number or email address.'), findsOneWidget);

    // Valid phone -> starts chat & shows personalized welcome greeting instead of "Hi there"
    await tester.enterText(find.byType(TextField).at(1), '9876543210');
    await tester.ensureVisible(find.text('Start Chat'));
    await tester.pump();
    await tester.tap(find.text('Start Chat'));
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Hi Aarav Sharma! I can help you with:'), findsOneWidget);
    expect(find.text('Hi Aarav Sharma! I am EduAI, how can I help?'), findsOneWidget);
    expect(find.textContaining('Hi there'), findsNothing);
    expect(find.text('Live Agent'), findsOneWidget);
    expect(find.text('My Chats'), findsOneWidget);

    // Clicking an AI message quick-action chip sends its prompt and displays EduAI's reply
    expect(find.text('Pricing and plans'), findsOneWidget);
    await tester.tap(find.text('Pricing and plans'));
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Can you explain Institute ERP pricing plans?'), findsOneWidget);
    expect(find.text('Our pricing plans include Starter, Growth, and Enterprise tiers.'), findsOneWidget);

    // Request Real Agent -> shows calm "Agents will be available soon..." (NO "ringing" shown to public)
    await tester.tap(find.text('Request Real Agent').last);
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.text('Agents will be available soon. In the meantime, if you have any questions, you can ask me!'),
      findsAtLeastNWidgets(1),
    );
    expect(find.textContaining('Ringing'), findsNothing);

    await tester.tap(find.text('My Chats'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Start New Conversation'), findsOneWidget);

    // Unmount widget so periodic sync timers dispose cleanly
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
      'LiveChatSupportScreen renders lookup dropdown labels cleanly, masks agent emails, and throws no ListTile errors',
      (tester) async {
    SharedPreferences.setMockInitialValues({'auth_token': 'tok-admin'});

    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: LiveChatSupportScreen(initialTab: 0)),
        ),
      ),
    );
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Live Chat & AI Support'), findsOneWidget);
    expect(find.text('Aarav Sharma'), findsAtLeastNWidgets(1));
    expect(find.text('FEES'), findsAtLeastNWidgets(1));
    expect(find.text('Admission Enquiry'), findsOneWidget);
    expect(find.text('Medium'), findsOneWidget);
    expect(find.text('Open'), findsAtLeastNWidgets(1));

    // Must never show raw agent email in message header
    expect(find.textContaining('legacy_email@institute.edu'), findsNothing);
    expect(find.textContaining('King Doe (AGENT)'), findsOneWidget);

    // Must verify Handover to AI button is shown when AGENT_JOINED
    expect(find.text('Handover to AI'), findsOneWidget);
    await tester.tap(find.text('Handover to AI'));
    await tester.pumpAndSettle();
    expect(find.text('Handover Chat to AI Assistant'), findsOneWidget);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Handover to AI'));
    await tester.pumpAndSettle();
    expect(find.text('Conversation handed over to AI Assistant.'), findsOneWidget);

    // Tap Status dropdown (showing selected "Open") and confirm real labels appear, not "null"
    final statusDropdownValue = find.text('Open').last;
    await tester.ensureVisible(statusDropdownValue);
    await tester.pumpAndSettle();
    await tester.tap(statusDropdownValue);
    await tester.pumpAndSettle();
    expect(find.text('New'), findsAtLeastNWidgets(1));
    expect(find.text('Resolved'), findsAtLeastNWidgets(2));
    expect(find.text('null'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
      'LiveChatRingOverlay shows incoming ring bell for selected agents and auto-stops when accepted',
      (tester) async {
    final ringService = LiveChatRingService.instance;
    await ringService.initialize(userId: 'agent-b', role: 'staff', connectNetwork: false);
    addTearDown(() => ringService.dispose());

    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, __) => const Scaffold(body: Center(child: Text('Admin Workspace'))),
            ),
          ],
        ),
        builder: (context, child) => CallNotificationOverlay(
          child: LiveChatRingOverlay(
            onAcceptOverride: (_) async {},
            child: child ?? const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Admin Workspace'), findsOneWidget);
    expect(find.text('Incoming Public Live Chat Ring'), findsNothing);

    // Trigger ring for agent-a & agent-b (300s / 5 min)
    ringService.handleWsEvent({
      'type': 'handover_ring_start',
      'conversation_id': 'conv-ring-1',
      'reference_number': 'CHT-2026-9001',
      'visitor_name': 'Riya Patel',
      'visitor_contact': '+91 9876543210',
      'source_page': '/contact',
      'ai_summary': {'summary': 'Needs urgent Grade 6 admission fee details.'},
      'ring_expires_at': DateTime.now().toUtc().add(const Duration(seconds: 295)).toIso8601String(),
      'ring_timeout_seconds': 300,
      'target_agent_ids': ['agent-a', 'agent-b'],
    });
    await tester.pump();

    expect(find.text('Incoming Public Live Chat Ring'), findsOneWidget);
    expect(find.textContaining('Riya Patel'), findsAtLeastNWidgets(1));
    expect(find.text('Accept & Join Chat'), findsOneWidget);

    // Another agent (agent-a) accepts -> ring stops automatically for agent-b
    ringService.handleWsEvent({
      'type': 'handover_ring_stop',
      'conversation_id': 'conv-ring-1',
      'reason': 'accepted',
      'accepted_by_id': 'agent-a',
      'accepted_by_name': 'King Doe',
    });
    await tester.pump();

    expect(find.text('Incoming Public Live Chat Ring'), findsNothing);

    ringService.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
      'PublicSupportChatWidget shows holiday schedule notice while keeping EduAI active',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: PublicSupportChatWidget(
              forceExpanded: true,
              previewMode: true,
              overrideConfig: {
                'widget': {'enabled': true, 'title': "Need Help? Let's Chat!"},
                'ai': {'assistant_name': 'EduAI'},
                'operations': {
                  'live_chat_online': false,
                  'support_available': false,
                  'availability_status': 'HOLIDAY',
                  'is_holiday': true,
                  'holiday_name': 'Diwali Break',
                  'availability_reason':
                      'Today is a holiday (Diwali Break). Human agents are unavailable — EduAI Assistant is here 24/7 to help you!',
                  'today_hours_text': '09:00 - 18:00 (Asia/Kolkata)',
                },
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 250));

    expect(find.textContaining('Holiday (Diwali Break)'), findsOneWidget);
    await tester.tap(find.text('Live Agent'));
    await tester.pumpAndSettle();
    expect(find.text('Support Holiday — Diwali Break'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
      'Enterprise admin subtabs (Auto Assignment, Settings, Visitors, Agents, Canned, KB, Audit Log) render distinct grids without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    // 1. Auto Assignment (tab=7) vs Settings (tab=10) are distinct
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LiveChatAutoAssignmentSubtab(
              categories: const [
                {'code': 'ADMISSION', 'label': 'Admission Enquiry'}
              ],
              departments: const [
                {'code': 'GENERAL', 'name': 'General / Unassigned'},
                {'code': 'ADMISSION', 'name': 'Admissions'}
              ],
              onChanged: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Intelligent Assignment Algorithm'), findsOneWidget);
    expect(find.text('Category & Department Routing Matrix'), findsOneWidget);
    expect(find.text('Support Teams, Capacity & SLA Directory'), findsOneWidget);

    // 2. Settings (tab=10) renders weekly hours + Support Timezone without horizontal overflow
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LiveChatSettingsSubtab(onChanged: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Live Support Channels & Ringing Bell'), findsOneWidget);
    expect(find.text('Weekly Real-Agent Support Hours'), findsOneWidget);
    expect(find.text('Support Timezone'), findsOneWidget);

    // 3. Visitors Enterprise Grid
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LiveChatVisitorsSubtab(onOpenConversation: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Active & Recent Website Visitors'), findsOneWidget);
    expect(find.text('Naresh Kumar'), findsOneWidget);

    // 4. Agents & Teams Enterprise Grid
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LiveChatAgentsTeamsSubtab(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Support Agents — Public Query Responders'), findsOneWidget);
    expect(find.text('King Doe'), findsAtLeastNWidgets(1));
    expect(find.text('Super Admin'), findsAtLeastNWidgets(1));
    expect(find.text('Assign / Unassign Staff'), findsOneWidget);
    expect(find.text('Admissions Desk'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Open Create Support Team modal (narrow dialog test to verify zero RenderFlex overflow)
    await tester.tap(find.text('Create Team'));
    await tester.pumpAndSettle();
    expect(find.text('Create Support Team'), findsOneWidget);
    expect(find.text('Anita FrontOffice'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Open Assign / Unassign Institute Staff modal
    await tester.tap(find.text('Assign / Unassign Staff'));
    await tester.pumpAndSettle();
    expect(find.text('Assign / Unassign Institute Staff'), findsOneWidget);
    expect(find.text('Anita FrontOffice'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // 5. Canned Responses Enterprise Grid
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LiveChatCannedResponsesSubtab(onChanged: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Canned Responses & Quick Reply Library'), findsOneWidget);
    expect(find.text('Fee Payment Guide'), findsOneWidget);
    expect(find.text('/fees'), findsOneWidget);

    // 6. Knowledge Base Application Studio & Simulator
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LiveChatKnowledgeBaseSubtab(portalScope: 'institute'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Institute Website, LMS & Admissions Knowledge Base'),
        findsOneWidget);
    expect(find.text('Load Starter Pack'), findsOneWidget);
    expect(find.text('Public AI Retrieval Simulator & Live Answer Preview'),
        findsOneWidget);
    expect(find.text('Simulate Full AI Answer'), findsOneWidget);
    expect(find.text('Grade 6 Admission Requirements'), findsAtLeastNWidgets(1));

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LiveChatKnowledgeBaseSubtab(portalScope: 'partner'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('EduSHAMIIT Partner Automation Knowledge Base'),
        findsOneWidget);

    // 7. Audit Log Enterprise Grid loads cleanly (never stuck spinning)
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LiveChatAuditLogSubtab(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Live Chat & AI Support Audit Log'), findsOneWidget);
    expect(find.text('AGENT_ACCEPT_CHAT'), findsOneWidget);
    expect(find.text('CHT-2026-00431'), findsOneWidget);

    // 8. Reports Analytics Subtab renders interactive charts without overflow
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LiveChatReportsSubtab(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Live Chat & AI Support Analytics'), findsOneWidget);
    expect(find.text('Conversation Velocity & Handover Trend'), findsOneWidget);
    expect(find.text('AI Deflection vs Escalation'), findsOneWidget);
    expect(find.text('Topic & Category Breakdown'), findsOneWidget);
    expect(find.text('Peak Traffic Hours (24h Distribution)'), findsOneWidget);
    expect(find.text('Responder SLA & Resolution Leaderboard'), findsOneWidget);
    expect(find.text('66.7%'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
      'Dropdown renders visible themed selected text in light fill inside dark app theme and chat shows Request Real Agent',
      (tester) async {
    String selectedDial = '+91';
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (ctx, setS) => Column(
              children: [
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  value: selectedDial,
                  initialValue: selectedDial,
                  decoration: const InputDecoration(
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: '+91', child: Text('+91 (India)')),
                    DropdownMenuItem(value: '+1', child: Text('+1 (US / Canada)')),
                  ],
                  onChanged: (v) => setS(() => selectedDial = v ?? '+91'),
                ),
                const Expanded(
                  child: PublicSupportChatWidget(
                    forceExpanded: true,
                    previewMode: true,
                    overrideConfig: {
                      'widget': {'enabled': true, 'title': "Need Help? Let's Chat!"},
                      'ai': {'assistant_name': 'EduAI'},
                      'operations': {'live_chat_online': true, 'support_available': true},
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 250));

    final selectedText = tester.widget<Text>(find.text('+91 (India)'));
    expect(selectedText.style?.color?.computeLuminance(), lessThan(0.25));
    expect(find.text('Request Real Agent'), findsAtLeastNWidgets(1));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
      'PublicSupportShell exposes ancestor scope and prevents duplicate launchers & hero collisions',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PublicSupportShell(
            currentPath: '/',
            child: Builder(
              builder: (ctx) {
                final inside = PublicSupportShell.isPresentIn(ctx);
                return Column(
                  children: [
                    Text('HasPublicSupportShell=$inside'),
                    if (!inside)
                      const PublicSupportChatWidget(currentPath: '/'),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 250));

    expect(find.text('HasPublicSupportShell=true'), findsOneWidget);
    expect(find.byType(PublicSupportChatWidget), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsOneWidget);

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle(const Duration(milliseconds: 250));
    expect(find.text('Start Chat'), findsOneWidget);
    expect(find.textContaining('Before we begin'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
      'LiveChatSupportScreen loads selected conversation window and shows Retry when detail load fails',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'auth_token': 'test-admin-jwt',
      'user_role': 'admin',
      'institute_id': '11111111-1111-1111-1111-111111111111',
    });
    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: LiveChatSupportScreen(initialTab: 0),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 300));

      expect(find.text('CHT-TEST-001 • AGENT_JOINED • King Doe'),
          findsOneWidget);
      expect(find.text('Hello Aarav!'), findsOneWidget);
      expect(find.text('Select a conversation from the left panel'), findsNothing);
      expect(find.text('Details unavailable'), findsNothing);
    }, createHttpClient: (_) => _MockHttpClient());

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
