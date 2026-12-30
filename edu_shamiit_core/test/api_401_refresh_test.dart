import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ApiService 401 refresh & retry helpers', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      ApiService.isPlatformMode = false;
    });

    test('isAuthOrPublicEndpoint prevents infinite logout/refresh loops', () {
      expect(ApiService.isAuthOrPublicEndpoint('/api/auth/login'), isTrue);
      expect(ApiService.isAuthOrPublicEndpoint('/api/auth/refresh'), isTrue);
      expect(ApiService.isAuthOrPublicEndpoint('/api/public/website'), isTrue);
      expect(ApiService.isAuthOrPublicEndpoint('/api/health'), isTrue);
      expect(ApiService.isAuthOrPublicEndpoint('/api/exams'), isFalse);
      expect(ApiService.isAuthOrPublicEndpoint('/api/hostel/rooms'), isFalse);
    });

    test('tryRefreshTokenOnce returns null cleanly when no refresh token stored', () async {
      final tok = await ApiService().tryRefreshTokenOnce();
      expect(tok, isNull);
    });
  });
}
