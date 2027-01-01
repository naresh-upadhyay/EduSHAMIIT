import 'package:edu_shamiit_core/providers/auth_provider.dart';
import 'package:edu_shamiit_core/providers/role_provider.dart';
import 'package:edu_shamiit_core/screens/auth/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubAuthNotifier extends StateNotifier<AuthState>
    implements AuthNotifier {
  _StubAuthNotifier() : super(AuthState());

  @override
  Ref get ref => throw UnimplementedError();

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> signIn({
    required String email,
    required String password,
    UserRole? role,
  }) async =>
      true;

  @override
  Future<bool> signInWithGoogleToken(
    String accessToken, {
    bool isTicket = false,
  }) async =>
      true;

  @override
  Future<bool> signInWithOtp({
    required String email,
    required String otp,
    UserRole? role,
  }) async =>
      true;

  @override
  Future<bool> verifyMfaLogin({required String code}) async => true;

  @override
  void cancelMfa() {}

  @override
  Future<void> updateUserData(Map<String, dynamic> patch) async {}

  @override
  void syncExternalSession({
    required String token,
    required Map<String, dynamic> userData,
    UserRole? role,
  }) {}

  @override
  Future<void> signOut() async {}

  Future<bool> refreshToken() async => true;
}

const List<Size> _kSmokeViewports = [
  Size(360, 780),
  Size(768, 1024),
  Size(1280, 800),
];

bool _isBenignNetworkError(String msg) {
  return msg.contains('ClientException') ||
      msg.contains('SocketException') ||
      msg.contains('HttpException') ||
      msg.contains('NetworkImage') ||
      msg.contains('HTTP request failed') ||
      msg.contains('Connection refused');
}

Future<void> _verifyViewports(
  WidgetTester tester,
  Widget Function() builder,
) async {
  for (final size in _kSmokeViewports) {
    final errors = <String>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      final msg = details.exceptionAsString();
      if (_isBenignNetworkError(msg)) return;
      errors.add(msg);
      prevOnError?.call(details);
    };

    try {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith((_) => _StubAuthNotifier()),
          ],
          child: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: const TextScaler.linear(1.2),
            ),
            child: MaterialApp(home: builder()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      final ex = tester.takeException();
      if (ex != null && !_isBenignNetworkError(ex.toString())) {
        errors.add(ex.toString());
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    } finally {
      FlutterError.onError = prevOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    expect(
      errors,
      isEmpty,
      reason: 'Overflow/layout errors at $size: $errors',
    );
  }
}

void main() {
  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('SharedLoginScreen (admin & academic) renders cleanly across phone/tablet/desktop',
      (tester) async {
    await _verifyViewports(tester, () => const SharedLoginScreen(isAdmin: true));
    await _verifyViewports(
        tester, () => const SharedLoginScreen(isAdmin: false));
  });
}
