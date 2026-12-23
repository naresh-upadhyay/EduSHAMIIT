import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/config/app_config.dart';

void main() {
  tearDown(() => AppConfig.resetForTesting());

  test('AppConfig dynamic URL helpers follow active portal origin', () {
    AppConfig.configureForTesting(
      useLiveApi: true,
      webSameOrigin: 'https://school.example.org/',
    );

    expect(AppConfig.portalOrigin, 'https://school.example.org');
    expect(
      AppConfig.buildPortalUrl('/notices/abc-123'),
      'https://school.example.org/notices/abc-123',
    );
    expect(
      AppConfig.buildPortalUrl('notices/abc-123'),
      'https://school.example.org/notices/abc-123',
    );
    expect(
      AppConfig.isSameOriginUrl('https://school.example.org/notices/1'),
      isTrue,
    );
    expect(
      AppConfig.isSameOriginUrl('https://other.example.net/notices/1'),
      isFalse,
    );
    expect(
      AppConfig.toRelativeIfSameOrigin(
        'https://school.example.org/notices/1?view=full',
      ),
      '/notices/1?view=full',
    );
  });
}
