import 'package:flutter/material.dart';

/// Compact `(i)` trigger button that opens [WorkAssignmentRulesDialog].
class WorkAssignmentRulesInfoButton extends StatelessWidget {
  final String tooltip;
  final String? label;
  final Color? accentColor;
  final bool compact;

  const WorkAssignmentRulesInfoButton({
    super.key,
    this.tooltip = 'Work Assignment & Hierarchy Rules',
    this.label,
    this.accentColor,
    this.compact = false,
  });

  static Future<void> show(BuildContext context, {Color? accentColor}) {
    return showDialog<void>(
      context: context,
      builder: (_) => WorkAssignmentRulesDialog(accentColor: accentColor),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = accentColor ?? Theme.of(context).colorScheme.primary;
    if (label != null && label!.trim().isNotEmpty) {
      return Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: () => show(context, accentColor: accent),
          borderRadius: BorderRadius.circular(20),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: accent.withValues(alpha: 0.28)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.info_outline_rounded, size: 15, color: accent),
                const SizedBox(width: 5),
                Text(
                  label!,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: accent,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: () => show(context, accentColor: accent),
        borderRadius: BorderRadius.circular(999),
        child: Container(
          width: compact ? 24 : 28,
          height: compact ? 24 : 28,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.1),
            shape: BoxShape.circle,
            border: Border.all(color: accent.withValues(alpha: 0.32)),
          ),
          child: Icon(
            Icons.info_outline_rounded,
            size: compact ? 14 : 16,
            color: accent,
          ),
        ),
      ),
    );
  }
}

/// Interactive visual guide explaining hierarchical work-item tagging,
/// cycle-free tree structure, single-parent exclusion, and related work links.
class WorkAssignmentRulesDialog extends StatelessWidget {
  final Color? accentColor;

  const WorkAssignmentRulesDialog({super.key, this.accentColor});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = accentColor ?? const Color(0xFF7C3AED);
    final surface = isDark ? const Color(0xFF131624) : Colors.white;
    final cardBg = isDark ? const Color(0xFF1B1F32) : const Color(0xFFF8FAFC);
    final borderColor =
        isDark ? const Color(0xFF2B314A) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final textSecondary =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 740),
        child: Container(
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: borderColor),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.22),
                blurRadius: 32,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Premium gradient banner
              Container(
                padding: const EdgeInsets.fromLTRB(22, 18, 16, 18),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      accent,
                      const Color(0xFF4F46E5),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.account_tree_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Work Assignment & Hierarchy Rules',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                            ),
                          ),
                          SizedBox(height: 3),
                          Text(
                            'Tree structure, allowed parent-child attachments, and cross-type related links',
                            style: TextStyle(
                              color: Color(0xFFE0E7FF),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, color: Colors.white),
                      tooltip: 'Close',
                    ),
                  ],
                ),
              ),

              // Body
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _SectionHeader(
                        icon: Icons.layers_rounded,
                        title: '3-Tier Work Item Hierarchy',
                        accent: accent,
                        textColor: textPrimary,
                      ),
                      const SizedBox(height: 10),
                      _TierCard(
                        tierBadge: 'TIER 1 • TOP LEVEL',
                        title: 'EPIC',
                        color: const Color(0xFF7C3AED),
                        description:
                            'Strategic initiative or large deliverable at the root of the tree.',
                        allowedChildren: 'Can contain: Story, Feature, Task, Bug, Issue, or Sub-Epic',
                        blockedNote: 'Cannot be a child of Story, Task, or Bug',
                        isDark: isDark,
                        borderColor: borderColor,
                      ),
                      const SizedBox(height: 8),
                      _TierConnector(isDark: isDark),
                      const SizedBox(height: 8),
                      _TierCard(
                        tierBadge: 'TIER 2 • MID LEVEL',
                        title: 'STORY / FEATURE',
                        color: const Color(0xFF2563EB),
                        description:
                            'User-facing capability under an Epic (or standalone in Backlog).',
                        allowedChildren: 'Can contain: Task, Bug, Issue, or Sub-Story',
                        blockedNote: 'Cannot have an Epic as a child item',
                        isDark: isDark,
                        borderColor: borderColor,
                      ),
                      const SizedBox(height: 8),
                      _TierConnector(isDark: isDark),
                      const SizedBox(height: 8),
                      _TierCard(
                        tierBadge: 'TIER 3 • EXECUTION LEVEL',
                        title: 'TASK / BUG / ISSUE',
                        color: const Color(0xFF059669),
                        description:
                            'Concrete engineering or defect work item that can sit directly under an Epic or Story.',
                        allowedChildren: 'Can contain: Same-level subtasks (Task, Bug, Issue)',
                        blockedNote: 'Cannot have an Epic or Story as a child item',
                        isDark: isDark,
                        borderColor: borderColor,
                      ),
                      const SizedBox(height: 20),

                      _SectionHeader(
                        icon: Icons.verified_user_rounded,
                        title: 'Core Governance Rules',
                        accent: accent,
                        textColor: textPrimary,
                      ),
                      const SizedBox(height: 10),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final twoCol = constraints.maxWidth >= 520;
                          final cards = [
                            _RuleTile(
                              icon: Icons.arrow_downward_rounded,
                              iconColor: const Color(0xFF2563EB),
                              title: 'Top-Down + Same-Level',
                              body:
                                  'Upper tiers can adopt same-level or lower-tier items (parent tier ≤ child tier). Lower tiers can never adopt upper tiers.',
                              cardBg: cardBg,
                              borderColor: borderColor,
                              textPrimary: textPrimary,
                              textSecondary: textSecondary,
                            ),
                            _RuleTile(
                              icon: Icons.mediation_rounded,
                              iconColor: const Color(0xFFDC2626),
                              title: 'Acyclic Tree (No Loops)',
                              body:
                                  'Same-level nesting is allowed cleanly in a tree, but self-links and closed loops (ancestor ↔ descendant cycles) are automatically blocked.',
                              cardBg: cardBg,
                              borderColor: borderColor,
                              textPrimary: textPrimary,
                              textSecondary: textSecondary,
                            ),
                            _RuleTile(
                              icon: Icons.person_pin_circle_outlined,
                              iconColor: const Color(0xFFD97706),
                              title: 'Already-Tagged Exclusion',
                              body:
                                  'Any work item already assigned to a parent is hidden from child attachment lists of other items until you unlink its current parent.',
                              cardBg: cardBg,
                              borderColor: borderColor,
                              textPrimary: textPrimary,
                              textSecondary: textSecondary,
                            ),
                            _RuleTile(
                              icon: Icons.link_rounded,
                              iconColor: const Color(0xFF059669),
                              title: 'Related Work (Any Type)',
                              body:
                                  'RELATED, BLOCKS, and BLOCKED BY links do not change hierarchy—any work item type can be linked even if it already has a parent.',
                              cardBg: cardBg,
                              borderColor: borderColor,
                              textPrimary: textPrimary,
                              textSecondary: textSecondary,
                            ),
                          ];
                          if (!twoCol) {
                            return Column(
                              children: cards
                                  .map((c) => Padding(
                                        padding: const EdgeInsets.only(bottom: 10),
                                        child: c,
                                      ))
                                  .toList(),
                            );
                          }
                          return Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: cards
                                .map((c) => SizedBox(
                                      width: (constraints.maxWidth - 10) / 2,
                                      child: c,
                                    ))
                                .toList(),
                          );
                        },
                      ),
                      const SizedBox(height: 18),

                      // Quick Examples Matrix
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: borderColor),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Quick Examples',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: textPrimary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            const Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _ExamplePill(
                                  allowed: true,
                                  text: 'Epic → Story / Task / Bug',
                                ),
                                _ExamplePill(
                                  allowed: true,
                                  text: 'Story → Task / Bug / Sub-Story',
                                ),
                                _ExamplePill(
                                  allowed: true,
                                  text: 'Task → Bug / Sub-Task',
                                ),
                                _ExamplePill(
                                  allowed: true,
                                  text: 'Task ⇄ Related Epic',
                                ),
                                _ExamplePill(
                                  allowed: false,
                                  text: 'Task / Bug → Child Epic',
                                ),
                                _ExamplePill(
                                  allowed: false,
                                  text: 'Task → Child Story',
                                ),
                                _ExamplePill(
                                  allowed: false,
                                  text: 'Story A → Story B → Story A',
                                ),
                                _ExamplePill(
                                  allowed: false,
                                  text: 'Attach Already-Parented Child',
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Footer
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                decoration: BoxDecoration(
                  color: cardBg,
                  border: Border(top: BorderSide(color: borderColor)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        'Enforced automatically in Backlog, Dialogs, Detail Drawer, and API.',
                        style: TextStyle(fontSize: 11.5, color: textSecondary),
                      ),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton.icon(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.check_rounded, size: 16),
                      label: const Text('Got it'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 10,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final Color accent;
  final Color textColor;

  const _SectionHeader({
    required this.icon,
    required this.title,
    required this.accent,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 17, color: accent),
        const SizedBox(width: 7),
        Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: textColor,
          ),
        ),
      ],
    );
  }
}

class _TierConnector extends StatelessWidget {
  final bool isDark;
  const _TierConnector({required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 22),
      child: Row(
        children: [
          Icon(
            Icons.subdirectory_arrow_right_rounded,
            size: 16,
            color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8),
          ),
          const SizedBox(width: 6),
          Text(
            'Parent can contain items at same or lower tiers',
            style: TextStyle(
              fontSize: 11,
              fontStyle: FontStyle.italic,
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
            ),
          ),
        ],
      ),
    );
  }
}

class _TierCard extends StatelessWidget {
  final String tierBadge;
  final String title;
  final Color color;
  final String description;
  final String allowedChildren;
  final String blockedNote;
  final bool isDark;
  final Color borderColor;

  const _TierCard({
    required this.tierBadge,
    required this.title,
    required this.color,
    required this.description,
    required this.allowedChildren,
    required this.blockedNote,
    required this.isDark,
    required this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: isDark
            ? color.withValues(alpha: 0.12)
            : color.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  tierBadge,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            description,
            style: TextStyle(
              fontSize: 12,
              color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.check_circle_rounded,
                      size: 13.5, color: Color(0xFF16A34A)),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      allowedChildren,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF15803D),
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.block_rounded,
                      size: 13.5, color: Color(0xFFDC2626)),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      blockedNote,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFB91C1C),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RuleTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String body;
  final Color cardBg;
  final Color borderColor;
  final Color textPrimary;
  final Color textSecondary;

  const _RuleTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.body,
    required this.cardBg,
    required this.borderColor,
    required this.textPrimary,
    required this.textSecondary,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 17, color: iconColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  body,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.38,
                    color: textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ExamplePill extends StatelessWidget {
  final bool allowed;
  final String text;

  const _ExamplePill({required this.allowed, required this.text});

  @override
  Widget build(BuildContext context) {
    final bg = allowed ? const Color(0xFFDCFCE7) : const Color(0xFFFEE2E2);
    final fg = allowed ? const Color(0xFF166534) : const Color(0xFF991B1B);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            allowed ? Icons.check_circle_rounded : Icons.cancel_rounded,
            size: 13,
            color: fg,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
