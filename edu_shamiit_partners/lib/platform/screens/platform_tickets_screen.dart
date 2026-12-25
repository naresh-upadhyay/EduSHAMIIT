import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';


/// Platform Console IT Support Helpdesk screen hosting the full split-pane
/// [SupportTab] connected directly to `/api/platform/tickets*`.
class PlatformTicketsScreen extends StatelessWidget {
  final String? initialTicketId;
  const PlatformTicketsScreen({super.key, this.initialTicketId});

  @override
  Widget build(BuildContext context) {
    return SupportTab(initialTicketId: initialTicketId);
  }
}
