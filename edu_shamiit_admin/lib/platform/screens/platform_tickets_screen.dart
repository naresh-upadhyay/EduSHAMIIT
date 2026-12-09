import 'package:flutter/material.dart';
import 'package:edu_shamiit_admin/screens/tabs/support_tab.dart';

/// Platform Console IT Support Helpdesk screen hosting the full split-pane
/// [SupportTab] connected directly to `/api/platform/tickets*`.
class PlatformTicketsScreen extends StatelessWidget {
  const PlatformTicketsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const SupportTab();
  }
}
