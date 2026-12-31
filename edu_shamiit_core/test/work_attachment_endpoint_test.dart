import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/services/api_service.dart';

void main() {
  group('Work attachment endpoint rewriting & contract', () {
    tearDown(() {
      ApiService.isPlatformMode = false;
    });

    test('rewrites work attachment upload, download, and delete in platform mode', () {
      ApiService.isPlatformMode = true;
      expect(
        ApiService.rewriteEndpoint('/v1/work/items/item-123/attachments/upload'),
        '/platform/compat/v1-work/items/item-123/attachments/upload',
      );
      expect(
        ApiService.rewriteEndpoint('/v1/work/attachments/att-456/download'),
        '/platform/compat/v1-work/attachments/att-456/download',
      );
      expect(
        ApiService.rewriteEndpoint('/v1/work/attachments/att-456'),
        '/platform/compat/v1-work/attachments/att-456',
      );
    });

    test('keeps institute work attachment endpoints unchanged outside platform mode', () {
      ApiService.isPlatformMode = false;
      expect(
        ApiService.rewriteEndpoint('/v1/work/items/item-123/attachments/upload'),
        '/v1/work/items/item-123/attachments/upload',
      );
      expect(
        ApiService.rewriteEndpoint('/v1/work/attachments/att-456/download'),
        '/v1/work/attachments/att-456/download',
      );
    });
  });
}
