import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/utils/storage_quota_guard.dart';

void main() {
  group('StorageQuotaGuard (EduSHAMIIT)', () {
    test('compactUserForStorage strips bloated RBAC keys and huge base64 avatars', () {
      final hugeAvatar = 'data:image/png;base64,${'A' * 6000}';
      final raw = <String, dynamic>{
        'id': 'u-456',
        'email': 'admin@school.edu',
        'full_name': 'Principal',
        'role': 'admin',
        'avatar_url': hugeAvatar,
        'permissions': List.generate(400, (i) => 'perm.$i'),
        'effective_rbac': {'screens': ['a', 'b']},
        'crud': {'x': true},
      };

      final compact = StorageQuotaGuard.compactUserForStorage(raw);
      expect(compact['id'], 'u-456');
      expect(compact['email'], 'admin@school.edu');
      expect(compact.containsKey('avatar_url'), isFalse);
      expect(compact.containsKey('permissions'), isFalse);
      expect(compact.containsKey('effective_rbac'), isFalse);
      expect(compact.containsKey('crud'), isFalse);
    });

    test('flushOldStorageOnLogin clears stale user data but preserves device theme prefs', () async {
      SharedPreferences.setMockInitialValues({
        'user_data': '{"id":"old-user"}',
        'platform_user_json': '{"id":"old-user"}',
        'old_cached_blob': 'x' * 1000,
        'theme_mode': 'dark',
      });
      final prefs = await SharedPreferences.getInstance();
      await StorageQuotaGuard.flushOldStorageOnLogin(prefs);

      expect(prefs.getString('user_data'), isNull);
      expect(prefs.getString('platform_user_json'), isNull);
      expect(prefs.getString('old_cached_blob'), isNull);
      expect(prefs.getString('theme_mode'), 'dark');
    });
  });
}
