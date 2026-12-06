/// Data models for the Results & Assessment Enterprise Platform.
class RaLookupOption {
  final String code;
  final String label;
  final String? extra;

  const RaLookupOption({required this.code, required this.label, this.extra});

  factory RaLookupOption.fromJson(Map<String, dynamic> json) {
    return RaLookupOption(
      code: (json['code'] ?? json['id'] ?? json['name'] ?? '').toString(),
      label: (json['label'] ?? json['display_name'] ?? json['name'] ?? json['code'] ?? '').toString(),
      extra: json['category']?.toString() ?? json['class_name']?.toString() ?? json['role']?.toString(),
    );
  }
}

class RaSubjectOffering {
  final String subjectId;
  final String subjectName;
  final String subjectCode;
  final String className;
  final String sectionName;
  final String academicYear;

  const RaSubjectOffering({
    required this.subjectId,
    required this.subjectName,
    required this.subjectCode,
    required this.className,
    required this.sectionName,
    required this.academicYear,
  });

  factory RaSubjectOffering.fromJson(Map<String, dynamic> j) {
    return RaSubjectOffering(
      subjectId: (j['subject_id'] ?? j['id'] ?? '').toString(),
      subjectName: (j['subject_name'] ?? j['name'] ?? '').toString(),
      subjectCode: (j['subject_code'] ?? '').toString(),
      className: (j['class_name'] ?? '').toString(),
      sectionName: (j['section_name'] ?? 'ALL_SECTIONS').toString(),
      academicYear: (j['academic_year'] ?? '2026-27').toString(),
    );
  }
}

class RaFilterOptions {
  final List<RaLookupOption> financialYears;
  final List<RaLookupOption> terms;
  final List<RaLookupOption> marksEntryModes;
  final List<RaLookupOption> absentCodes;
  final List<RaLookupOption> roundingMethods;
  final List<RaLookupOption> calculationMethods;
  final List<RaLookupOption> revaluationTypes;
  final List<RaLookupOption> remedialTypes;
  final List<RaLookupOption> resultStatuses;
  final List<Map<String, dynamic>> assessmentTypes;
  final List<RaLookupOption> classes;
  final List<RaLookupOption> sections;
  final List<RaLookupOption> subjects;
  final List<RaSubjectOffering> subjectOfferings;
  final List<RaLookupOption> evaluators;
  final List<Map<String, dynamic>> gradingSchemes;
  final List<RaLookupOption> campuses;
  final List<RaLookupOption> institutions;
  final List<RaLookupOption> roles;
  final Map<String, dynamic> settings;

  const RaFilterOptions({
    this.financialYears = const [],
    this.terms = const [],
    this.marksEntryModes = const [],
    this.absentCodes = const [],
    this.roundingMethods = const [],
    this.calculationMethods = const [],
    this.revaluationTypes = const [],
    this.remedialTypes = const [],
    this.resultStatuses = const [],
    this.assessmentTypes = const [],
    this.classes = const [],
    this.sections = const [],
    this.subjects = const [],
    this.subjectOfferings = const [],
    this.evaluators = const [],
    this.gradingSchemes = const [],
    this.campuses = const [],
    this.institutions = const [],
    this.roles = const [],
    this.settings = const {},
  });

  /// Assessment types applicable to Exams Management (excludes Work-Assignment-only categories like Assignment & Classwork).
  List<Map<String, dynamic>> get examCategoryTypes => assessmentTypes
      .where((t) =>
          (t['applies_to'] ?? 'EXAM').toString().toUpperCase() != 'WORK_ASSIGNMENT' &&
          (t['status'] ?? 'Active').toString().toLowerCase() == 'active')
      .toList();

  /// Assessment types applicable to Work Assignments.
  List<Map<String, dynamic>> get workAssignmentTypes => assessmentTypes
      .where((t) {
        final app = (t['applies_to'] ?? 'EXAM').toString().toUpperCase();
        return (app == 'WORK_ASSIGNMENT' || app == 'BOTH') &&
            (t['status'] ?? 'Active').toString().toLowerCase() == 'active';
      })
      .toList();

  /// Cascading subjects: filters offered subjects dynamically by selected Class & Section.
  List<String> subjectsFor(
    String? className,
    String? sectionName, {
    String? academicYear,
    bool includeAllOption = true,
  }) {
    final cls = (className ?? '').trim();
    final sec = (sectionName ?? '').trim();
    final allNames = <String>{
      ...subjects.map((s) => s.label.trim()).where((s) => s.isNotEmpty),
      ...subjectOfferings.map((o) => o.subjectName.trim()).where((s) => s.isNotEmpty),
    }.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    if (cls.isEmpty || cls == 'All Classes' || cls == 'ALL') {
      return includeAllOption ? ['All Subjects', ...allNames] : allNames;
    }

    var scoped = subjectOfferings.where((o) => o.className.toLowerCase() == cls.toLowerCase()).toList();
    if (academicYear != null && academicYear.trim().isNotEmpty) {
      final fyMatched = scoped.where((o) => o.academicYear == academicYear.trim()).toList();
      if (fyMatched.isNotEmpty) scoped = fyMatched;
    }

    if (sec.isNotEmpty && sec != 'All' && sec != 'ALL') {
      final secLow = sec.toLowerCase();
      final secMatched = scoped.where((o) {
        final oSec = o.sectionName.toLowerCase();
        return oSec == 'all_sections' ||
            oSec == 'all' ||
            oSec == secLow ||
            secLow.endsWith('-$oSec') ||
            oSec.endsWith('-$secLow');
      }).toList();
      if (secMatched.isNotEmpty) {
        scoped = secMatched;
      } else if (subjectOfferings.any((o) => o.className.toLowerCase() == cls.toLowerCase())) {
        scoped = const [];
      }
    }

    final names = scoped.isNotEmpty
        ? (scoped.map((o) => o.subjectName.trim()).where((s) => s.isNotEmpty).toSet().toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())))
        : (subjectOfferings.isEmpty ? allNames : <String>[]);

    return includeAllOption ? ['All Subjects', ...names] : names;
  }

  factory RaFilterOptions.fromJson(Map<String, dynamic> json) {
    List<RaLookupOption> parseList(dynamic raw) {
      if (raw is! List) return const [];
      return raw.whereType<Map>().map((e) => RaLookupOption.fromJson(Map<String, dynamic>.from(e))).toList();
    }

    List<Map<String, dynamic>> parseMapList(dynamic raw) {
      if (raw is! List) return const [];
      return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }

    List<RaSubjectOffering> parseOfferings(dynamic raw) {
      if (raw is! List) return const [];
      return raw.whereType<Map>().map((e) => RaSubjectOffering.fromJson(Map<String, dynamic>.from(e))).toList();
    }

    return RaFilterOptions(
      financialYears: parseList(json['academic_years'] ?? json['financial_years']),
      terms: parseList(json['terms']),
      marksEntryModes: parseList(json['marks_entry_modes']),
      absentCodes: parseList(json['absent_codes']),
      roundingMethods: parseList(json['rounding_methods']),
      calculationMethods: parseList(json['calculation_methods']),
      revaluationTypes: parseList(json['revaluation_types']),
      remedialTypes: parseList(json['remedial_types']),
      resultStatuses: parseList(json['result_statuses']),
      assessmentTypes: parseMapList(json['assessment_types']),
      classes: parseList(json['classes']),
      sections: parseList(json['sections']),
      subjects: parseList(json['subjects']),
      subjectOfferings: parseOfferings(json['subject_offerings']),
      evaluators: parseList(json['evaluators']),
      gradingSchemes: parseMapList(json['grading_schemes']),
      campuses: parseList(json['campuses']),
      institutions: parseList(json['institutions']),
      roles: parseList(json['roles']),
      settings: json['settings'] is Map ? Map<String, dynamic>.from(json['settings'] as Map) : const {},
    );
  }
}

class RaAssessment {
  final String id;
  final String assessmentSource;
  final String assessmentCode;
  final String title;
  final String assessmentTypeCode;
  final String academicYear;
  final String termCode;
  final String className;
  final String sectionName;
  final String subjectName;
  final double maxMarks;
  final double passingMarks;
  final double weightagePct;
  final String assessmentDate;
  final String? evaluationDeadline;
  final String instructions;
  final String evaluationMethod;
  final String? assignedEvaluatorId;
  final String assignedEvaluatorName;
  final String evaluationStatus;
  final String moderationStatus;
  final bool isLocked;
  final int totalStudents;
  final int evaluatedStudents;
  final double avgPercentage;

  const RaAssessment({
    required this.id,
    required this.assessmentSource,
    required this.assessmentCode,
    required this.title,
    required this.assessmentTypeCode,
    required this.academicYear,
    required this.termCode,
    required this.className,
    required this.sectionName,
    required this.subjectName,
    required this.maxMarks,
    required this.passingMarks,
    required this.weightagePct,
    required this.assessmentDate,
    this.evaluationDeadline,
    required this.instructions,
    required this.evaluationMethod,
    this.assignedEvaluatorId,
    required this.assignedEvaluatorName,
    required this.evaluationStatus,
    required this.moderationStatus,
    required this.isLocked,
    required this.totalStudents,
    required this.evaluatedStudents,
    required this.avgPercentage,
  });

  factory RaAssessment.fromJson(Map<String, dynamic> j) {
    return RaAssessment(
      id: (j['id'] ?? '').toString(),
      assessmentSource: (j['assessment_source'] ?? 'DIRECT').toString(),
      assessmentCode: (j['assessment_code'] ?? '').toString(),
      title: (j['title'] ?? '').toString(),
      assessmentTypeCode: (j['assessment_type_code'] ?? 'TERM_EXAM').toString(),
      academicYear: (j['academic_year'] ?? '2026-27').toString(),
      termCode: (j['term_code'] ?? 'TERM_1').toString(),
      className: (j['class_name'] ?? 'Class 10').toString(),
      sectionName: (j['section_name'] ?? 'All').toString(),
      subjectName: (j['subject_name'] ?? 'General').toString(),
      maxMarks: double.tryParse((j['max_marks'] ?? 100).toString()) ?? 100.0,
      passingMarks: double.tryParse((j['passing_marks'] ?? 40).toString()) ?? 40.0,
      weightagePct: double.tryParse((j['weightage_pct'] ?? 20).toString()) ?? 20.0,
      assessmentDate: (j['assessment_date'] ?? '').toString(),
      evaluationDeadline: j['evaluation_deadline']?.toString(),
      instructions: (j['instructions'] ?? '').toString(),
      evaluationMethod: (j['evaluation_method'] ?? 'NUMERICAL').toString(),
      assignedEvaluatorId: j['assigned_evaluator_id']?.toString(),
      assignedEvaluatorName: (j['assigned_evaluator_name'] ?? 'Unassigned').toString(),
      evaluationStatus: (j['evaluation_status'] ?? 'IN_PROGRESS').toString(),
      moderationStatus: (j['moderation_status'] ?? 'PENDING').toString(),
      isLocked: j['is_locked'] == true,
      totalStudents: int.tryParse((j['total_students'] ?? 0).toString()) ?? 0,
      evaluatedStudents: int.tryParse((j['evaluated_students'] ?? 0).toString()) ?? 0,
      avgPercentage: double.tryParse((j['avg_percentage'] ?? 0).toString()) ?? 0.0,
    );
  }
}

class RaStudentMark {
  final String studentId;
  final String? markId;
  final String studentName;
  final String admissionNumber;
  final String rollNumber;
  final String avatarUrl;
  final String className;
  final String sectionName;
  final String attendanceStatus;
  final double? obtainedMarks;
  final double graceMarks;
  final double? finalMarks;
  final double maxMarks;
  final double? percentage;
  final String grade;
  final double gradePoint;
  final String evaluationStatus;
  final String remarks;
  final String evidenceUrl;
  final bool isLocked;

  const RaStudentMark({
    required this.studentId,
    this.markId,
    required this.studentName,
    required this.admissionNumber,
    required this.rollNumber,
    required this.avatarUrl,
    required this.className,
    required this.sectionName,
    required this.attendanceStatus,
    this.obtainedMarks,
    required this.graceMarks,
    this.finalMarks,
    required this.maxMarks,
    this.percentage,
    required this.grade,
    required this.gradePoint,
    required this.evaluationStatus,
    required this.remarks,
    required this.evidenceUrl,
    required this.isLocked,
  });

  factory RaStudentMark.fromJson(Map<String, dynamic> j) {
    return RaStudentMark(
      studentId: (j['student_id'] ?? '').toString(),
      markId: j['mark_id']?.toString(),
      studentName: (j['student_name'] ?? 'Student').toString(),
      admissionNumber: (j['admission_number'] ?? '').toString(),
      rollNumber: (j['roll_number'] ?? '0').toString(),
      avatarUrl: (j['avatar_url'] ?? '').toString(),
      className: (j['class_name'] ?? '').toString(),
      sectionName: (j['section_name'] ?? '').toString(),
      attendanceStatus: (j['attendance_status'] ?? 'PRESENT').toString(),
      obtainedMarks: j['obtained_marks'] != null ? double.tryParse(j['obtained_marks'].toString()) : null,
      graceMarks: double.tryParse((j['grace_marks'] ?? 0).toString()) ?? 0.0,
      finalMarks: j['final_marks'] != null ? double.tryParse(j['final_marks'].toString()) : null,
      maxMarks: double.tryParse((j['max_marks'] ?? 100).toString()) ?? 100.0,
      percentage: j['percentage'] != null ? double.tryParse(j['percentage'].toString()) : null,
      grade: (j['grade'] ?? '—').toString(),
      gradePoint: double.tryParse((j['grade_point'] ?? 0).toString()) ?? 0.0,
      evaluationStatus: (j['evaluation_status'] ?? 'PENDING').toString(),
      remarks: (j['remarks'] ?? '').toString(),
      evidenceUrl: (j['evidence_url'] ?? '').toString(),
      isLocked: j['is_locked'] == true,
    );
  }
}

class RaResultRecord {
  final String id;
  final String studentId;
  final String studentName;
  final String admissionNumber;
  final String avatarUrl;
  final String academicYear;
  final String termCode;
  final String className;
  final String sectionName;
  final double totalMaxMarks;
  final double totalObtainedMarks;
  final double percentage;
  final String grade;
  final double gradePoint;
  final double cgpa;
  final String resultStatus;
  final String promotionStatus;
  final int? classRank;
  final int? sectionRank;
  final String approvalStatus;
  final bool isPublished;
  final bool isLocked;
  final int currentVersionNo;
  final String? publishedAt;
  final String teacherRemarks;
  final List<Map<String, dynamic>> subjectBreakdown;

  const RaResultRecord({
    required this.id,
    required this.studentId,
    required this.studentName,
    required this.admissionNumber,
    required this.avatarUrl,
    required this.academicYear,
    required this.termCode,
    required this.className,
    required this.sectionName,
    required this.totalMaxMarks,
    required this.totalObtainedMarks,
    required this.percentage,
    required this.grade,
    required this.gradePoint,
    required this.cgpa,
    required this.resultStatus,
    required this.promotionStatus,
    this.classRank,
    this.sectionRank,
    required this.approvalStatus,
    required this.isPublished,
    required this.isLocked,
    required this.currentVersionNo,
    this.publishedAt,
    required this.teacherRemarks,
    required this.subjectBreakdown,
  });

  factory RaResultRecord.fromJson(Map<String, dynamic> j) {
    final sb = j['subject_breakdown'];
    return RaResultRecord(
      id: (j['id'] ?? '').toString(),
      studentId: (j['student_id'] ?? '').toString(),
      studentName: (j['student_name'] ?? 'Student').toString(),
      admissionNumber: (j['admission_number'] ?? '').toString(),
      avatarUrl: (j['avatar_url'] ?? '').toString(),
      academicYear: (j['academic_year'] ?? '2026-27').toString(),
      termCode: (j['term_code'] ?? 'TERM_1').toString(),
      className: (j['class_name'] ?? '').toString(),
      sectionName: (j['section_name'] ?? '').toString(),
      totalMaxMarks: double.tryParse((j['total_max_marks'] ?? 0).toString()) ?? 0.0,
      totalObtainedMarks: double.tryParse((j['total_obtained_marks'] ?? 0).toString()) ?? 0.0,
      percentage: double.tryParse((j['percentage'] ?? 0).toString()) ?? 0.0,
      grade: (j['grade'] ?? '—').toString(),
      gradePoint: double.tryParse((j['grade_point'] ?? 0).toString()) ?? 0.0,
      cgpa: double.tryParse((j['cgpa'] ?? 0).toString()) ?? 0.0,
      resultStatus: (j['result_status'] ?? 'PASS').toString(),
      promotionStatus: (j['promotion_status'] ?? '').toString(),
      classRank: j['class_rank'] != null ? int.tryParse(j['class_rank'].toString()) : null,
      sectionRank: j['section_rank'] != null ? int.tryParse(j['section_rank'].toString()) : null,
      approvalStatus: (j['approval_status'] ?? 'DRAFT').toString(),
      isPublished: j['is_published'] == true,
      isLocked: j['is_locked'] == true,
      currentVersionNo: int.tryParse((j['current_version_no'] ?? 1).toString()) ?? 1,
      publishedAt: j['published_at']?.toString(),
      teacherRemarks: (j['teacher_remarks'] ?? '').toString(),
      subjectBreakdown: sb is List ? sb.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [],
    );
  }
}

class RaRevaluationRequest {
  final String id;
  final String requestNo;
  final String studentId;
  final String studentName;
  final String admissionNumber;
  final String className;
  final String sectionName;
  final String subjectName;
  final String examLabel;
  final String requestType;
  final double originalMarks;
  final double? revisedMarks;
  final double maxMarks;
  final String reason;
  final String? supportingDocUrl;
  final double feeAmount;
  final String paymentStatus;
  final String? assignedReviewerId;
  final String assignedReviewerName;
  final String reviewerRemarks;
  final String? decision;
  final String status;
  final String submittedAt;

  const RaRevaluationRequest({
    required this.id,
    required this.requestNo,
    required this.studentId,
    required this.studentName,
    required this.admissionNumber,
    required this.className,
    required this.sectionName,
    required this.subjectName,
    required this.examLabel,
    required this.requestType,
    required this.originalMarks,
    this.revisedMarks,
    required this.maxMarks,
    required this.reason,
    this.supportingDocUrl,
    required this.feeAmount,
    required this.paymentStatus,
    this.assignedReviewerId,
    required this.assignedReviewerName,
    required this.reviewerRemarks,
    this.decision,
    required this.status,
    required this.submittedAt,
  });

  factory RaRevaluationRequest.fromJson(Map<String, dynamic> j) {
    return RaRevaluationRequest(
      id: (j['id'] ?? '').toString(),
      requestNo: (j['request_no'] ?? '').toString(),
      studentId: (j['student_id'] ?? '').toString(),
      studentName: (j['student_name'] ?? 'Student').toString(),
      admissionNumber: (j['admission_number'] ?? '').toString(),
      className: (j['class_name'] ?? '').toString(),
      sectionName: (j['section_name'] ?? '').toString(),
      subjectName: (j['subject_name'] ?? '').toString(),
      examLabel: (j['exam_label'] ?? '').toString(),
      requestType: (j['request_type'] ?? 'REVALUATION').toString(),
      originalMarks: double.tryParse((j['original_marks'] ?? 0).toString()) ?? 0.0,
      revisedMarks: j['revised_marks'] != null ? double.tryParse(j['revised_marks'].toString()) : null,
      maxMarks: double.tryParse((j['max_marks'] ?? 100).toString()) ?? 100.0,
      reason: (j['reason'] ?? '').toString(),
      supportingDocUrl: j['supporting_doc_url']?.toString(),
      feeAmount: double.tryParse((j['fee_amount'] ?? 0).toString()) ?? 0.0,
      paymentStatus: (j['fee_status'] ?? j['payment_status'] ?? 'WAIVED').toString(),
      assignedReviewerId: j['assigned_reviewer_id']?.toString(),
      assignedReviewerName: (j['assigned_reviewer_name'] ?? 'Unassigned').toString(),
      reviewerRemarks: (j['reviewer_remarks'] ?? '').toString(),
      decision: j['decision']?.toString(),
      status: (j['status'] ?? 'UNDER_REVIEW').toString(),
      submittedAt: (j['submitted_at'] ?? '').toString(),
    );
  }
}
