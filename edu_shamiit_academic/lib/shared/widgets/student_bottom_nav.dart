import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_academic/app_router.dart';
import 'package:edu_shamiit_core/constants/app_fonts.dart';

class StudentBottomNav extends StatelessWidget {
  final String? currentLocation;
  const StudentBottomNav({super.key, this.currentLocation});

  bool _isRouteActive(String location, String route) {
    if (location.isEmpty) return false;
    final path = Uri.tryParse(location)?.path ?? location;
    if (path == route || path.startsWith('$route/')) return true;
    if (route == '/student/achievements' &&
        (path == '/student/leaderboard' ||
            path.startsWith('/student/leaderboard/'))) {
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    String location = currentLocation ?? '';
    if (location.isEmpty) {
      try {
        location = GoRouterState.of(context).uri.toString();
      } catch (_) {
        try {
          location = GoRouter.of(context)
              .routeInformationProvider
              .value
              .uri
              .toString();
        } catch (_) {}
      }
    }

    return Container(
      decoration: BoxDecoration(
        color: theme.cardColor,
        border: Border(
          top: BorderSide(
            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
            width: 0.6,
          ),
        ),
        boxShadow: [
          if (!isDark)
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 10,
              offset: const Offset(0, -2),
            ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 58,
          child: Row(
            children: [
              Expanded(
                child: _buildNavItem(
                  context,
                  '🏠',
                  'Home',
                  '/student/dashboard',
                  location,
                  isDark: isDark,
                ),
              ),
              Expanded(
                child: _buildNavItem(
                  context,
                  '🎓',
                  'LMS',
                  '/student/lms',
                  location,
                  isDark: isDark,
                ),
              ),
              Expanded(
                child: _buildNavItem(
                  context,
                  '📊',
                  'Results',
                  '/student/results',
                  location,
                  isDark: isDark,
                ),
              ),
              Expanded(
                child: _buildNavItem(
                  context,
                  '🏆',
                  'Achieve',
                  '/student/achievements',
                  location,
                  isDark: isDark,
                ),
              ),
              Expanded(
                child: _buildNavItem(
                  context,
                  '👤',
                  'Profile',
                  '/student/profile',
                  location,
                  isDark: isDark,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem(
    BuildContext context,
    String emoji,
    String label,
    String route,
    String currentLocation, {
    required bool isDark,
  }) {
    final isActive = _isRouteActive(currentLocation, route);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        final shellNav = studentShellKey.currentState;
        if (shellNav != null) {
          while (shellNav.canPop()) {
            shellNav.pop();
          }
        }
        context.go(route);
      },
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 40,
            height: 28,
            decoration: BoxDecoration(
              color: isActive
                  ? (isDark
                      ? const Color(0xFF4F46E5).withValues(alpha: 0.24)
                      : const Color(0xFFEEF2FF))
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Center(
              child: Text(emoji, style: const TextStyle(fontSize: 16)),
            ),
          ),
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontFamily: AppFonts.body,
                  fontSize: 10,
                  fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                  color: isActive
                      ? (isDark ? const Color(0xFFA5B4FC) : const Color(0xFF4F46E5))
                      : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
