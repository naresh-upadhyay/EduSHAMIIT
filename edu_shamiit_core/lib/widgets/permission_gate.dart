import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/permission_provider.dart';

/// Declarative RBAC widget guard that renders [child] only when the user holds
/// [permissionKey], any of [anyOf], or all of [allOf]. Otherwise renders [fallback].
class PermissionGate extends ConsumerWidget {
  final String? permissionKey;
  final List<String>? anyOf;
  final List<String>? allOf;
  final Widget child;
  final Widget fallback;

  const PermissionGate({
    super.key,
    this.permissionKey,
    this.anyOf,
    this.allOf,
    required this.child,
    this.fallback = const SizedBox.shrink(),
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
