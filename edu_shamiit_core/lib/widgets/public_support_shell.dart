import 'package:flutter/material.dart';
import '../screens/live_chat/widgets/public_support_chat_widget.dart';

/// Wraps public-facing GoRoutes in a ShellRoute so the floating Public Live Chat
/// & AI Support widget persists across public page navigation and stays strictly
/// isolated from authenticated ERP routes.
class PublicSupportShell extends StatelessWidget {
  final String currentPath;
  final Widget child;

  const PublicSupportShell({
    super.key,
    required this.currentPath,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: child),
        Positioned(
          right: 20,
          bottom: 20,
          child: Material(
            type: MaterialType.transparency,
            child: PublicSupportChatWidget(currentPath: currentPath),
          ),
        ),
      ],
    );
  }
}
