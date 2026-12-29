import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/permission_provider.dart';
import '../services/api_service.dart';

/// Declarative RBAC widget guard that renders [child] only when the user holds
/// [permissionKey], any of [anyOf], or all of [allOf]. Otherwise renders [fallback].
/// Automatically supports both Institute ERP (`permissionProvider`) and Partners
/// Console (`PlatformRbacHelper` when `ApiService.isPlatformMode == true`).
class PermissionGate extends ConsumerWidget {
  final String? permissionKey;
  final List<String>? anyOf;
  final List<String>? allOf;
  final String? platformPermissionKey;
  final List<String>? platformAnyOf;
  final Widget child;
  final Widget fallback;

  const PermissionGate({
    super.key,
    this.permissionKey,
    this.anyOf,
    this.allOf,
    this.platformPermissionKey,
    this.platformAnyOf,
    required this.child,
    this.fallback = const SizedBox.shrink(),
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ApiService.isPlatformMode) {
      ref.watch(platformRbacTickProvider);
      final pUser =
          ref.watch(platformUserRbacProvider) ?? ApiService.platformUser;
      final plat = PlatformRbacHelper.fromUser(pUser);
      if (plat.isRootPlatformOwner) return child;

      String? mapAdminToPlatform(String key) {
        if (key.startsWith('platform.')) return key;
        if (key.startsWith('roles_permissions.feature.create_role')) {
          return 'platform.roles.screen.main.create';
        }
        if (key.startsWith('roles_permissions.')) {
          return 'platform.roles.${key.substring('roles_permissions.'.length)}';
        }
        if (key.startsWith('users.')) {
          return 'platform.users.${key.substring('users.'.length)}';
        }
        if (key.startsWith('modules_mgmt.')) {
          return 'platform.modules.${key.substring('modules_mgmt.'.length)}';
        }
        if (key.startsWith('vault_secrets.')) {
          return 'platform.vault.${key.substring('vault_secrets.'.length)}';
        }
        if (key.startsWith('work_management.')) {
          return 'platform.work.${key.substring('work_management.'.length)}';
        }
        if (key.startsWith('notices.')) {
          return 'platform.announcements.${key.substring('notices.'.length)}';
        }
        if (key.startsWith('calendar.')) {
          return 'platform.calendar.${key.substring('calendar.'.length)}';
        }
        return null;
      }

      final pSingle = platformPermissionKey ??
          (permissionKey != null ? mapAdminToPlatform(permissionKey!) : null);
      final pAny = platformAnyOf ??
          anyOf
              ?.map(mapAdminToPlatform)
              .whereType<String>()
              .toList(growable: false);
      final pAll = allOf
          ?.map(mapAdminToPlatform)
          .whereType<String>()
          .toList(growable: false);

      bool allowed = true;
      if (permissionKey != null && permissionKey!.isNotEmpty) {
        allowed = allowed && (pSingle != null && plat.hasPermission(pSingle));
      } else if (platformPermissionKey != null &&
          platformPermissionKey!.isNotEmpty) {
        allowed = allowed && plat.hasPermission(platformPermissionKey!);
      }
      if ((anyOf != null && anyOf!.isNotEmpty) ||
          (platformAnyOf != null && platformAnyOf!.isNotEmpty)) {
        allowed = allowed && (pAny != null && pAny.isNotEmpty && plat.hasAnyPermission(pAny));
      }
      if (allOf != null && allOf!.isNotEmpty) {
        allowed = allowed && (pAll != null && pAll.length == allOf!.length && plat.hasAllPermissions(pAll));
      }
      return allowed ? child : fallback;
    }

    final perm = ref.watch(permissionProvider);
    if (perm.isSystemRoot) return child;

    bool allowed = true;
    if (permissionKey != null && permissionKey!.isNotEmpty) {
      allowed = allowed && perm.hasPermission(permissionKey!);
    }
    if (anyOf != null && anyOf!.isNotEmpty) {
      allowed = allowed && perm.hasAnyPermission(anyOf!);
    }
    if (allOf != null && allOf!.isNotEmpty) {
      allowed = allowed && perm.hasAllPermissions(allOf!);
    }
    return allowed ? child : fallback;
  }
}
