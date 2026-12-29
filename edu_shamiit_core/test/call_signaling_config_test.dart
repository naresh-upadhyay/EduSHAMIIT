import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/config/app_config.dart';

void main() {
  group('Call Signaling & Production Anon Key Config Tests', () {
    tearDown(() => AppConfig.resetForTesting());

    test('Production builds use valid JWT supabaseAnonKey for Kong/Realtime', () {
      AppConfig.configureForTesting(
        useLiveApi: true,
        webSameOrigin: 'https://edu.shamiit.com',
      );
      expect(AppConfig.supabaseAnonKey.startsWith('eyJ'), isTrue);
    });

    test('callsWebSocketUrl uses wss:// on production and ws:// locally', () {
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
        ),
        'wss://academic.shamiit.com/api/ws/calls?token=jwt-123',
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
  });
}
