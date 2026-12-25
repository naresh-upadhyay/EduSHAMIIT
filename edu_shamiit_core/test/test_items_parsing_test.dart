import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/screens/work_management/models/work_models.dart';

void main() {
  test('Test parsing work items from API response', () {
    const sampleJson = '''
    {
      "items": [
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "item_number": "TK-101",
          "title": "Audit Attendance Exports",
          "description": "Verify CSV/XLSX parity",
          "work_type": "TASK",
          "status": "ACTIVE",
          "priority": "HIGH",
          "board_name": "IT & Infra Board",
          "labels": ["ops", "qa"],
          "xp_reward": 25
        },
        {
          "id": "22222222-2222-2222-2222-222222222222",
          "item_number": "HW-102",
          "title": "Algebra Worksheet",
          "work_type": "HOMEWORK",
          "status": "NEW",
          "priority": "MEDIUM",
          "counts_toward_result": true,
          "max_marks": 50,
          "subject_name": "Mathematics"
        }
      ]
    }
    ''';

    final json = jsonDecode(sampleJson) as Map<String, dynamic>;
    final itemsJson = json['items'] as List;

    int parsedCount = 0;
    for (int i = 0; i < itemsJson.length; i++) {
      WorkItemModel.fromJson(itemsJson[i] as Map<String, dynamic>);
      parsedCount++;
    }
    expect(parsedCount, itemsJson.length);
  });
}
