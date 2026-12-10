import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/screens/exams/exams_management_screen.dart';

/// Student Examinations Portal Screen
/// Reuses the enterprise Examinations module in strict Student Mode:
/// - Scopes exams to only published/scheduled assessments assigned to the student/class/section
/// - Exposes Student-only actions: Take Exam / Resume, View Syllabus Details, and View Result/Review after exam completion/publication
/// - Hides all Admin/Invigilator controls (Create Exam, Paper Builder, Question Bank, Live Monitoring, Delete)
class StudentExamsScreen extends StatelessWidget {
  const StudentExamsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const ExamsManagementScreen(isStudentMode: true);
  }
}
