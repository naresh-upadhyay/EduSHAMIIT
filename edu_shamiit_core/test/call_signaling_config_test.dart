import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/screens/call/call_screen.dart';
import 'package:edu_shamiit_core/services/call_service.dart';
import 'package:edu_shamiit_core/widgets/call_notification_overlay.dart';

void _mockWebRtcChannel() {
  const channel = MethodChannel('FlutterWebRTC.Method');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'createVideoRenderer') {
      return {'textureId': 1};
    }
    return null;
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EduSHAMIIT Call Signaling, Overlay & CallScreen Widget Tests', () {
    setUp(() {
      _mockWebRtcChannel();
      CallService.instance.incomingCall.value = null;
      CallService.instance.activeCall.value = null;
      CallService.instance.remoteMediaState.value = const RemoteMediaState();
    });

    tearDown(() {
      AppConfig.resetForTesting();
      CallService.instance.incomingCall.value = null;
      CallService.instance.activeCall.value = null;
    });

    test('Production builds use valid JWT supabaseAnonKey for Kong/Realtime', () {
      AppConfig.configureForTesting(
        useLiveApi: true,
        webSameOrigin: 'https://edu.shamiit.com',
      );
      expect(AppConfig.supabaseAnonKey.startsWith('eyJ'), isTrue);
    });

    test('callsWebSocketUrl uses wss:// on production and passes mode/institute_id', () {
      AppConfig.configureForTesting(
        useLiveApi: true,
        webSameOrigin: 'https://academic.shamiit.com',
      );
      expect(
        AppConfig.callsWebSocketUrl(token: 'jwt-123'),
        'wss://${Uri.parse(AppConfig.baseUrl).host}/api/ws/calls?token=jwt-123',
      );
      expect(
        AppConfig.callsWebSocketUrl(
          token: 'jwt-123',
          baseUrlOverride: 'https://academic.shamiit.com',
          mode: 'institute',
          instituteId: 'inst-42',
        ),
        'wss://academic.shamiit.com/api/ws/calls?token=jwt-123&mode=institute&institute_id=inst-42',
      );

      AppConfig.configureForTesting(
        useLiveApi: false,
        webSameOrigin: 'http://127.0.0.1:8082',
      );
      expect(
        AppConfig.callsWebSocketUrl(token: 'jwt-456'),
        'ws://${Uri.parse(AppConfig.baseUrl).authority}/api/ws/calls?token=jwt-456',
      );
    });

    testWidgets('CallNotificationOverlay pops up on group call inside MaterialApp.builder & Decline dismisses', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => CallNotificationOverlay(
            child: child ?? const SizedBox.shrink(),
          ),
          home: const Scaffold(body: Center(child: Text('Edu Home'))),
        ),
      );
      expect(find.byKey(const Key('call_overlay_accept_btn')), findsNothing);

      CallService.instance.incomingCall.value = IncomingCallInfo(
        sessionId: 'sess-edu-1',
        callerId: 'caller-1',
        callerName: 'Principal Sharma',
        callType: CallType.audio,
        channelName: 'call_signal_sess-edu-1',
        offer: RTCSessionDescription('v=0\r\n', 'offer'),
        isGroup: true,
        groupName: 'Faculty Room',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Principal Sharma'), findsOneWidget);
      expect(find.text('Group Voice Call • Faculty Room'), findsOneWidget);
      expect(find.byKey(const Key('call_overlay_accept_btn')), findsOneWidget);
      expect(find.byKey(const Key('call_overlay_decline_btn')), findsOneWidget);

      final callCardRect = tester.getRect(find.text('Principal Sharma'));
      expect(callCardRect.top, greaterThanOrEqualTo(58.0));
      expect(callCardRect.right, greaterThan(450.0));

      await tester.tap(find.byKey(const Key('call_overlay_decline_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(CallService.instance.incomingCall.value, isNull);
    });

    testWidgets('CallScreen mounts audio RTCVideoView & supports Voice<->Video and Screen Share controls', (tester) async {
      CallService.instance.activeCall.value = ActiveCallInfo(
        sessionId: 'sess-edu-audio-1',
        peerId: 'peer-1',
        peerName: 'Manisha Sharma',
        callType: CallType.audio,
        isOutgoing: true,
        state: CallState.ringing,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: CallScreen(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Manisha Sharma'), findsAtLeastNWidgets(1));
      expect(find.text('Ringing...'), findsAtLeastNWidgets(1));
      expect(find.text('Mute'), findsOneWidget);
      expect(find.textContaining('Video '), findsOneWidget);
      expect(find.text('Share Screen'), findsOneWidget);
      expect(find.text('End Call'), findsOneWidget);
      expect(find.byType(RTCVideoView), findsAtLeastNWidgets(1));
    });
  });
}
