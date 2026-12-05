import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    AppConfig.resetForTesting();
  });

  group('AppConfig URL & Environment Resolution', () {
    test(
      'defaults safely to live cloud API before initialize() on native',
      () {
        AppConfig.resetForTesting();
        expect(AppConfig.isUsingLiveApi, isTrue);
        expect(AppConfig.baseUrl, 'https://eduapi.shamiit.com');
        expect(AppConfig.apiBaseUrl, 'https://eduapi.shamiit.com/api');
        expect(AppConfig.supabaseUrl, 'https://eduapi.shamiit.com');
      },
      skip: kIsWeb ? 'Native-only pre-init default' : false,
    );

    test(
      'web initialize() on localhost resolves to local gateway and local supabase',
      () async {
        AppConfig.resetForTesting();
        await AppConfig.initialize(forceRefresh: true);
        expect(AppConfig.isUsingLiveApi, isFalse);
        expect(AppConfig.baseUrl, anyOf('http://localhost:8082', 'http://127.0.0.1:8082'));
        expect(AppConfig.apiBaseUrl, '${AppConfig.baseUrl}/api');
        expect(AppConfig.supabaseUrl, startsWith('http://'));
        expect(AppConfig.supabaseUrl, isNot(contains('eduapi.shamiit.com')));
      },
      skip: !kIsWeb ? 'Web-only test' : false,
    );

    test('physical Android phone uses live cloud API instead of 127.0.0.1', () {
      AppConfig.configureForTesting(
        useLiveApi: true,
        isEmulator: false,
      );
      expect(AppConfig.isUsingLiveApi, isTrue);
      expect(AppConfig.isEmulator, isFalse);
      expect(AppConfig.baseUrl, 'https://eduapi.shamiit.com');
      expect(AppConfig.apiBaseUrl, 'https://eduapi.shamiit.com/api');
    });

    test('local desktop/host mode resolves to local gateway and supabase URL', () {
      AppConfig.configureForTesting(
        useLiveApi: false,
        isEmulator: false,
        supabaseUrl: 'http://127.0.0.1:8000',
      );
      expect(AppConfig.isUsingLiveApi, isFalse);
      expect(AppConfig.baseUrl, 'http://127.0.0.1:8082');
      expect(AppConfig.apiBaseUrl, 'http://127.0.0.1:8082/api');
      expect(AppConfig.supabaseUrl, 'http://127.0.0.1:8000');
    });

    test('resolveUrl rewrites relative & internal URLs to live host in live mode', () {
      AppConfig.configureForTesting(useLiveApi: true, isEmulator: false);

      expect(AppConfig.resolveUrl(null), '');
      expect(AppConfig.resolveUrl('   '), '');
      expect(
        AppConfig.resolveUrl('/storage/v1/object/public/avatars/a b.png'),
        'https://eduapi.shamiit.com/storage/v1/object/public/avatars/a%20b.png',
      );
      expect(
        AppConfig.resolveUrl('uploads/doc.pdf'),
        'https://eduapi.shamiit.com/uploads/doc.pdf',
      );
      expect(
        AppConfig.resolveUrl('http://127.0.0.1:8082/storage/v1/object/public/x.jpg'),
        'https://eduapi.shamiit.com/storage/v1/object/public/x.jpg',
      );
      expect(
        AppConfig.resolveUrl('http://10.0.2.2:8000/api/files/1'),
        'https://eduapi.shamiit.com/api/files/1',
      );
      expect(
        AppConfig.resolveUrl('https://cdn.example.com/logo.png'),
        'https://cdn.example.com/logo.png',
      );
    });

    test('resolveUrl rewrites internal hosts to local gateway in local mode', () {
      AppConfig.configureForTesting(useLiveApi: false, isEmulator: false);

      expect(
        AppConfig.resolveUrl('/uploads/avatar.png'),
        'http://127.0.0.1:8082/uploads/avatar.png',
      );
      expect(
        AppConfig.resolveUrl('http://kong:8000/storage/v1/object/public/a.png'),
        'http://127.0.0.1:8082/storage/v1/object/public/a.png',
      );
      expect(
        AppConfig.resolveUrl('http://localhost:8082/files/b.pdf'),
        'http://127.0.0.1:8082/files/b.pdf',
      );
    });

    test('resolveSfuUrl resolves LiveKit WebSocket URLs for live and local modes', () {
      AppConfig.configureForTesting(useLiveApi: true, isEmulator: false);
      expect(AppConfig.resolveSfuUrl(null), 'wss://eduapi.shamiit.com');
      expect(
        AppConfig.resolveSfuUrl('ws://livekit:7880'),
        'wss://eduapi.shamiit.com',
      );
      expect(
        AppConfig.resolveSfuUrl('http://127.0.0.1:7880'),
        'wss://eduapi.shamiit.com',
      );

      AppConfig.configureForTesting(useLiveApi: false, isEmulator: false);
      expect(AppConfig.resolveSfuUrl(''), 'ws://127.0.0.1:8082');
      expect(
        AppConfig.resolveSfuUrl('ws://livekit:7880'),
        'ws://127.0.0.1:8082',
      );
    });

    test('isWebLocalHost distinguishes localhost/LAN from live server hosts', () {
      expect(AppConfig.isWebLocalHost('localhost'), isTrue);
      expect(AppConfig.isWebLocalHost('127.0.0.1'), isTrue);
      expect(AppConfig.isWebLocalHost('::1'), isTrue);
      expect(AppConfig.isWebLocalHost('[::1]'), isTrue);
      expect(AppConfig.isWebLocalHost('192.168.1.42'), isTrue);
      expect(AppConfig.isWebLocalHost('10.0.0.15'), isTrue);
      expect(AppConfig.isWebLocalHost('172.16.0.5'), isTrue);
      expect(AppConfig.isWebLocalHost('172.31.255.1'), isTrue);
      expect(AppConfig.isWebLocalHost('mybox.local'), isTrue);

      expect(AppConfig.isWebLocalHost('edu.shamiit.com'), isFalse);
      expect(AppConfig.isWebLocalHost('admin.shamiit.com'), isFalse);
      expect(AppConfig.isWebLocalHost('eduapi.shamiit.com'), isFalse);
      expect(AppConfig.isWebLocalHost('172.32.0.1'), isFalse);
    });
  });
}
