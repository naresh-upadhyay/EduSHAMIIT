import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

void main() {
  tearDown(() {
    TenantDomainService.instance.resetForTest();
  });

  test('TenantDomainService blocks unregistered non-local portal domains like unregistered edu.shamiit.com', () {
    TenantDomainService.instance.configureForTest(
      host: 'edu.shamiit.com',
      isTenantDomain: false,
      isPartnerDomain: false,
      isPlatformHost: false,
      isUnregistered: true,
      isActive: false,
    );
    expect(TenantDomainService.instance.isBlockedPortal, isTrue);
  });

  test('TenantDomainService blocks deactivated/archived partner or institute domains', () {
    TenantDomainService.instance.configureForTest(
      host: 'partner-archived.shamiit.com',
      isTenantDomain: true,
      isPartnerDomain: true,
      isPlatformHost: false,
      isUnregistered: false,
      isActive: false,
      instituteId: '11111111-1111-1111-1111-111111111111',
    );
    expect(TenantDomainService.instance.isBlockedPortal, isTrue);
  });

  test('TenantDomainService allows active registered partner portal domains', () {
    TenantDomainService.instance.configureForTest(
      host: 'edu.shamiit.com',
      isTenantDomain: true,
      isPartnerDomain: true,
      isPlatformHost: false,
      isUnregistered: false,
      isActive: true,
      instituteId: '11111111-1111-1111-1111-111111111111',
    );
    expect(TenantDomainService.instance.isBlockedPortal, isFalse);
  });

  test('TenantDomainService allows localhost development hosts', () {
    TenantDomainService.instance.configureForTest(
      host: 'localhost',
      isPlatformHost: true,
      isUnregistered: false,
      isActive: true,
    );
    expect(TenantDomainService.instance.isBlockedPortal, isFalse);
  });
}
