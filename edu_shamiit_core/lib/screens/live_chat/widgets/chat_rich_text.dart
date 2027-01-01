import 'package:flutter/material.dart';

/// Renders clean, crisp chat messages with **bold**, *italic*, __underline__ / <u>underline</u>,
/// `inline code`, and structured bullet/numbered points — without leaking raw markdown asterisks.
class ChatRichText extends StatelessWidget {
  final String text;
  final TextStyle baseStyle;
  final Color? accentColor;

  const ChatRichText({
    super.key,
    required this.text,
    required this.baseStyle,
    this.accentColor,
  });

  static final RegExp _tokenRe = RegExp(
    r'(\*\*[^*\n]+?\*\*|\*[^*\n]+?\*|__[^_\n]+?__|<u>[^<\n]+?</u>|`[^`\n]+?`)',
  );

  List<InlineSpan> _parseInline(String line) {
    final spans = <InlineSpan>[];
    var idx = 0;
    for (final m in _tokenRe.allMatches(line)) {
      if (m.start > idx) {
        spans.add(TextSpan(text: line.substring(idx, m.start)));
      }
      final tok = m.group(0) ?? '';
      if (tok.startsWith('**') && tok.endsWith('**') && tok.length > 4) {
        spans.add(TextSpan(
          text: tok.substring(2, tok.length - 2),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ));
      } else if (tok.startsWith('*') && tok.endsWith('*') && tok.length > 2) {
        spans.add(TextSpan(
          text: tok.substring(1, tok.length - 1),
          style: const TextStyle(fontStyle: FontStyle.italic),
        ));
      } else if (tok.startsWith('__') && tok.endsWith('__') && tok.length > 4) {
        spans.add(TextSpan(
          text: tok.substring(2, tok.length - 2),
          style: const TextStyle(decoration: TextDecoration.underline),
        ));
      } else if (tok.startsWith('<u>') && tok.endsWith('</u>') && tok.length > 7) {
        spans.add(TextSpan(
          text: tok.substring(3, tok.length - 4),
          style: const TextStyle(decoration: TextDecoration.underline),
        ));
      } else if (tok.startsWith('`') && tok.endsWith('`') && tok.length > 2) {
        spans.add(TextSpan(
          text: tok.substring(1, tok.length - 1),
          style: TextStyle(
            fontFamily: 'monospace',
            fontWeight: FontWeight.w600,
            color: accentColor,
          ),
        ));
      } else {
        spans.add(TextSpan(text: tok));
      }
      idx = m.end;
    }
    if (idx < line.length) {
      spans.add(TextSpan(text: line.substring(idx)));
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final normalized = text.replaceAll('\r\n', '\n').trim();
    if (normalized.isEmpty) return const SizedBox.shrink();

    final lines = normalized.split('\n');
    final children = <Widget>[];
    final bulletColor = accentColor ?? baseStyle.color ?? const Color(0xFF4F46E5);

    for (final rawLine in lines) {
      final line = rawLine.trimRight();
      if (line.trim().isEmpty) {
        children.add(const SizedBox(height: 5));
        continue;
      }
      final trimmed = line.trimLeft();
      if (trimmed.startsWith('### ') || trimmed.startsWith('## ') || trimmed.startsWith('# ')) {
        final heading = trimmed.replaceFirst(RegExp(r'^#{1,3}\s+'), '');
        children.add(Padding(
          padding: const EdgeInsets.only(top: 3, bottom: 2),
          child: Text.rich(
            TextSpan(
              style: baseStyle.copyWith(fontWeight: FontWeight.w800),
              children: _parseInline(heading),
            ),
          ),
        ));
        continue;
      }
      final bulletMatch = RegExp(r'^(?:[-*•]\s+|(\d+)\.\s+)(.+)$').firstMatch(trimmed);
      if (bulletMatch != null) {
        final numPrefix = bulletMatch.group(1);
        final body = bulletMatch.group(2) ?? '';
        children.add(Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: numPrefix != null ? 0 : 1, right: 6),
                child: Text(
                  numPrefix != null ? '$numPrefix.' : '•',
                  style: baseStyle.copyWith(
                    fontWeight: FontWeight.w800,
                    color: bulletColor,
                  ),
                ),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(style: baseStyle, children: _parseInline(body)),
                ),
              ),
            ],
          ),
        ));
        continue;
      }
      children.add(Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Text.rich(
          TextSpan(style: baseStyle, children: _parseInline(line)),
        ),
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }
}
