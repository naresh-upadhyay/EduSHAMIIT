import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

void main() {
  testWidgets('ChatRichText formats bold, italic, underline and bullets cleanly without raw asterisks', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ChatRichText(
            text: '**Welcome** to *EduSHAMIIT*!\n- **Automated** *Campus*\n- <u>Live</u> Support',
            baseStyle: TextStyle(fontSize: 13, color: Colors.black),
          ),
        ),
      ),
    );

    final richTexts = tester.widgetList<RichText>(find.byType(RichText)).toList();
    expect(richTexts, isNotEmpty);
    final combined = richTexts.map((r) => r.text.toPlainText()).join('\n');
    expect(combined, contains('Welcome to EduSHAMIIT!'));
    expect(combined, contains('Automated Campus'));
    expect(combined, contains('Live Support'));
    expect(combined, isNot(contains('**')));
    expect(combined, isNot(contains('<u>')));
  });
}
