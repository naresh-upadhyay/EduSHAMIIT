import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/screens/payment_management/models/staff_salary_models.dart';
import 'package:edu_shamiit_core/widgets/charts/app_donut_chart.dart';

void main() {
  test('StaffSalary models default missing values cleanly to zero instead of fabricated pay', () {
    final roster = StaffSalaryRosterItem.fromJson({'staff_id': 's-1', 'staff_name': 'Ada'});
    expect(roster.basicPay, 0.0);
    expect(roster.grossSalary, 0.0);
    expect(roster.actualNetPay, 0.0);
    expect(roster.bankName ?? '', '');

    final structure = StaffSalaryStructureItem.fromJson({'staff_id': 's-1'});
    expect(structure.basicPay, 0.0);
    expect(structure.netSalary, 0.0);
    expect(structure.bankName, '');

    final slip = StaffPayslipItem.fromJson({'id': 'p-1'});
    expect(slip.basicPay, 0.0);
    expect(slip.paymentStatus, 'Pending');
  });

  testWidgets('AppDonutChart renders segments and center widget cleanly', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AppDonutChart(
            size: 120,
            segments: [
              AppDonutSegment(value: 40, color: Colors.blue),
              AppDonutSegment(value: 60, color: Colors.green),
            ],
            center: Text('100%'),
          ),
        ),
      ),
    );
    expect(find.text('100%'), findsOneWidget);
  });
}
