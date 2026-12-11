/// Data models for student-related entities
library;

/// Student profile model
class StudentProfile {
  final String id;
  final String fullName;
  final String email;
  final String phone;
  final String? photoUrl;
  final String className;
  final String section;
  final String rollNumber;
  final int? xpPoints;
  final int? learningStreak;
  final DateTime? dateOfBirth;
  final String? parentName;
  final String? parentPhone;
  final String? parentEmail;
  final String? address;

  StudentProfile({
    required this.id,
    required this.fullName,
    required this.email,
    required this.phone,
    this.photoUrl,
    required this.className,
    required this.section,
    required this.rollNumber,
    this.xpPoints,
    this.learningStreak,
    this.dateOfBirth,
    this.parentName,
    this.parentPhone,
    this.parentEmail,
    this.address,
  });

  factory StudentProfile.fromJson(Map<String, dynamic> json) {
    return StudentProfile(
      id: json['id'] ?? '',
      fullName: json['full_name'] ?? json['name'] ?? '',
      email: json['email'] ?? '',
      phone: json['phone'] ?? '',
      photoUrl: json['photo_url'] ?? json['profile_photo'],
      className: json['class'] ?? '',
      section: json['section'] ?? '',
      rollNumber: json['roll_number'] ?? '',
      xpPoints: json['xp_points'],
      learningStreak: json['learning_streak'],
      dateOfBirth: json['date_of_birth'] != null
          ? DateTime.tryParse(json['date_of_birth'])
          : null,
      parentName: json['father_name'] ?? json['parent_name'],
      parentPhone: json['father_phone'] ?? json['parent_phone'],
      parentEmail: json['email'],
      address: json['address'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'full_name': fullName,
      'email': email,
      'phone': phone,
      'photo_url': photoUrl,
      'class': className,
      'section': section,
      'roll_number': rollNumber,
      'xp_points': xpPoints,
      'learning_streak': learningStreak,
      'date_of_birth': dateOfBirth?.toIso8601String(),
      'father_name': parentName,
      'parent_name': parentName,
      'father_phone': parentPhone,
      'parent_phone': parentPhone,
      'address': address,
    };
  }
}

/// Achievement model
class Achievement {
  final String id;
  final String title;
  final String description;
  final String category;
  final String rarity;
  final int xpReward;
  final String? icon;
  final String? iconUrl;
  final DateTime? earnedAt;
  final double progress;
  final bool isLocked;
  final String? targetClass;

  Achievement({
    required this.id,
    required this.title,
    required this.description,
    required this.category,
    required this.rarity,
    required this.xpReward,
    this.icon,
    this.iconUrl,
    this.earnedAt,
    required this.progress,
    required this.isLocked,
    this.targetClass,
  });

  factory Achievement.fromJson(Map<String, dynamic> json) {
    return Achievement(
      id: json['id'] ?? '',
      title: json['title'] ?? json['name'] ?? '',
      description: json['description'] ?? '',
      category: json['category'] ?? json['rarity'] ?? '',
      rarity: json['rarity'] ?? 'common',
      xpReward: json['xp_reward'] ?? 0,
      icon: json['icon'],
      iconUrl: json['icon_url'],
      earnedAt: json['earned_at'] != null
          ? DateTime.tryParse(json['earned_at'])
          : null,
      progress: (json['progress'] as num?)?.toDouble() ?? 0.0,
      isLocked: json['is_locked'] ?? true,
      targetClass: json['target_class'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'category': category,
      'rarity': rarity,
      'xp_reward': xpReward,
      'icon': icon,
      'icon_url': iconUrl,
      'earned_at': earnedAt?.toIso8601String(),
      'progress': progress,
      'is_locked': isLocked,
      'target_class': targetClass,
    };
  }
}



/// XP Transaction model
class XpTransaction {
  final String id;
  final int amount;
  final String sourceType;
  final String description;
  final DateTime createdAt;

  XpTransaction({
    required this.id,
    required this.amount,
    required this.sourceType,
    required this.description,
    required this.createdAt,
  });

  factory XpTransaction.fromJson(Map<String, dynamic> json) {
    return XpTransaction(
      id: json['id'] ?? '',
      amount: json['amount'] ?? 0,
      sourceType: json['source_type'] ?? '',
      description: json['description'] ?? '',
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at']) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'amount': amount,
      'source_type': sourceType,
      'description': description,
      'created_at': createdAt.toIso8601String(),
    };
  }
}

/// Student Achievements Dashboard model
class StudentAchievementsDashboard {
  final int xpPoints;
  final int learningStreak;
  final int bestStreak;
  final int classRank;
  final int instituteRank;
  final List<Achievement> unlockedAchievements;
  final List<Achievement> lockedAchievements;
  final List<LeaderboardEntry> classLeaderboard;
  final List<LeaderboardEntry> instituteLeaderboard;
  final List<XpTransaction> xpHistory;

  StudentAchievementsDashboard({
    required this.xpPoints,
    required this.learningStreak,
    required this.bestStreak,
    required this.classRank,
    required this.instituteRank,
    required this.unlockedAchievements,
    required this.lockedAchievements,
    required this.classLeaderboard,
    required this.instituteLeaderboard,
    required this.xpHistory,
  });

  factory StudentAchievementsDashboard.fromJson(Map<String, dynamic> json) {
    return StudentAchievementsDashboard(
      xpPoints: json['xp_points'] ?? 0,
      learningStreak: json['learning_streak'] ?? 0,
      bestStreak: json['best_streak'] ?? 0,
      classRank: json['class_rank'] ?? 1,
      instituteRank: json['institute_rank'] ?? 1,
      unlockedAchievements: (json['unlocked_achievements'] as List? ?? [])
          .map((e) => Achievement.fromJson(e as Map<String, dynamic>))
          .toList(),
      lockedAchievements: (json['locked_achievements'] as List? ?? [])
          .map((e) => Achievement.fromJson(e as Map<String, dynamic>))
          .toList(),
      classLeaderboard: (json['class_leaderboard'] as List? ?? [])
          .map((e) => LeaderboardEntry.fromJson(e as Map<String, dynamic>))
          .toList(),
      instituteLeaderboard: (json['institute_leaderboard'] as List? ?? [])
          .map((e) => LeaderboardEntry.fromJson(e as Map<String, dynamic>))
          .toList(),
      xpHistory: (json['xp_history'] as List? ?? [])
          .map((e) => XpTransaction.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'xp_points': xpPoints,
      'learning_streak': learningStreak,
      'best_streak': bestStreak,
      'class_rank': classRank,
      'institute_rank': instituteRank,
      'unlocked_achievements': unlockedAchievements.map((e) => e.toJson()).toList(),
      'locked_achievements': lockedAchievements.map((e) => e.toJson()).toList(),
      'class_leaderboard': classLeaderboard.map((e) => e.toJson()).toList(),
      'institute_leaderboard': instituteLeaderboard.map((e) => e.toJson()).toList(),
      'xp_history': xpHistory.map((e) => e.toJson()).toList(),
    };
  }
}

/// Attendance record model
class AttendanceRecord {
  final String id;
  final DateTime date;
  final bool present;
  final String? status; // 'present', 'absent', 'late', 'void'
  final String? remarks;
  final String? subjectName;
  final String? subjectId;
  final String? markedByName;

  AttendanceRecord({
    required this.id,
    required this.date,
    required this.present,
    this.status,
    this.remarks,
    this.subjectName,
    this.subjectId,
    this.markedByName,
  });

  factory AttendanceRecord.fromJson(Map<String, dynamic> json) {
    final statusVal = json['status']?.toString() ?? 'present';
    return AttendanceRecord(
      id: (json['id'] ?? '').toString(),
      date: DateTime.tryParse(json['date']?.toString() ?? '') ?? DateTime.now(),
      present: statusVal == 'present' || statusVal == 'late',
      status: statusVal,
      remarks: json['remarks']?.toString(),
      subjectName: json['subject_name']?.toString() ?? (json['subjects']?['name'] ?? json['subject'])?.toString(),
      subjectId: json['subject_id']?.toString(),
      markedByName: json['marked_by_name']?.toString() ?? (json['profiles']?['full_name'])?.toString() ?? 'Teacher',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'date': date.toIso8601String(),
      'present': present,
      'status': status,
      'remarks': remarks,
      'subject_name': subjectName,
      'subject_id': subjectId,
      'marked_by_name': markedByName,
    };
  }
}

/// Attendance summary model
class AttendanceSummary {
  final int totalDays;
  final int presentDays;
  final int absentDays;
  final int lateDays;
  final double percentage;

  AttendanceSummary({
    required this.totalDays,
    required this.presentDays,
    required this.absentDays,
    required this.lateDays,
    required this.percentage,
  });

  factory AttendanceSummary.fromJson(Map<String, dynamic> json) {
    return AttendanceSummary(
      totalDays: json['total_days'] ?? 0,
      presentDays: json['present_days'] ?? 0,
      absentDays: json['absent_days'] ?? 0,
      lateDays: json['late_days'] ?? 0,
      percentage: double.tryParse(json['percentage']?.toString() ?? '0') ?? 0,
    );
  }
}

/// Course model
class Course {
  final String id;
  final String title;
  final String subject;
  final String description;
  final String teacherName;
  final double progress;
  final int totalLessons;
  final int completedLessons;
  final String? thumbnailUrl;

  Course({
    required this.id,
    required this.title,
    required this.subject,
    required this.description,
    required this.teacherName,
    required this.progress,
    required this.totalLessons,
    required this.completedLessons,
    this.thumbnailUrl,
  });

  factory Course.fromJson(Map<String, dynamic> json) {
    return Course(
      id: json['id'] ?? '',
      title: json['title'] ?? '',
      subject: json['subject'] ?? '',
      description: json['description'] ?? '',
      teacherName: json['teacher_name'] ?? '',
      progress: double.tryParse(json['progress']?.toString() ?? '0') ?? 0,
      totalLessons: json['total_lessons'] ?? 0,
      completedLessons: json['completed_lessons'] ?? 0,
      thumbnailUrl: json['thumbnail_url'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'subject': subject,
      'description': description,
      'teacher_name': teacherName,
      'progress': progress,
      'total_lessons': totalLessons,
      'completed_lessons': completedLessons,
      'thumbnail_url': thumbnailUrl,
    };
  }
}



/// Exam result model
class ExamResult {
  final String id;
  final String examTitle;
  final String subject;
  final DateTime examDate;
  final double marksObtained;
  final double maxMarks;
  final String grade;
  final String? remarks;
  final double? classAverage;
  final int? rank;
  final String? examType;  // 'Mid-Term', 'End-Term', 'Class Test', 'General', etc.
  final bool? isPass;

  ExamResult({
    required this.id,
    required this.examTitle,
    required this.subject,
    required this.examDate,
    required this.marksObtained,
    required this.maxMarks,
    required this.grade,
    this.remarks,
    this.classAverage,
    this.rank,
    this.examType,
    this.isPass,
  });

  factory ExamResult.fromJson(Map<String, dynamic> json) {
    // max_marks can come as 'max_marks' or 'total_marks' from different sources
    final maxM = double.tryParse(
          (json['max_marks'] ?? json['total_marks'])?.toString() ?? '0') ?? 0;
    final marksO = double.tryParse(json['marks_obtained']?.toString() ?? '0') ?? 0;
    // Auto-calculate grade if not provided
    String grade = json['grade']?.toString() ?? '';
    if (grade.isEmpty && maxM > 0) {
      final pct = marksO / maxM * 100;
      if (pct >= 90) {
        grade = 'A+';
      } else if (pct >= 80) {
        grade = 'A';
      } else if (pct >= 70) {
        grade = 'B+';
      } else if (pct >= 60) {
        grade = 'B';
      } else if (pct >= 50) {
        grade = 'C';
      } else if (pct >= 40) {
        grade = 'D';
      } else {
        grade = 'F';
      }
    }
    return ExamResult(
      id: json['id'] ?? '',
      examTitle: json['exam_title'] ?? json['title'] ?? 'Exam',
      subject: json['subject'] ?? 'Unknown',
      examDate: DateTime.tryParse(json['exam_date'] ?? '') ?? DateTime.now(),
      marksObtained: marksO,
      maxMarks: maxM,
      grade: grade,
      remarks: json['remarks']?.toString(),
      classAverage: json['class_average'] != null
          ? double.tryParse(json['class_average'].toString())
          : null,
      rank: json['rank'] is int ? json['rank'] : int.tryParse(json['rank']?.toString() ?? ''),
      examType: json['exam_type']?.toString(),
      isPass: json['is_pass'] as bool?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'exam_title': examTitle,
      'subject': subject,
      'exam_date': examDate.toIso8601String(),
      'marks_obtained': marksObtained,
      'max_marks': maxMarks,
      'grade': grade,
      'remarks': remarks,
      'class_average': classAverage,
      'rank': rank,
      'exam_type': examType,
      'is_pass': isPass,
    };
  }
}

/// Fee record model
class FeeRecord {
  final String id;
  final String month;
  final double amount;
  final double paidAmount;
  final double dueAmount;
  final String status; // 'pending', 'paid', 'partial', 'overdue'
  final DateTime dueDate;
  final DateTime? paidDate;
  final String? transactionId;
  final String? receiptUrl;
  final String? feePeriod;
  final double lateFine;
  final double discount;
  final String? description;
  final String? paymentMethod;

  FeeRecord({
    required this.id,
    required this.month,
    required this.amount,
    required this.paidAmount,
    required this.dueAmount,
    required this.status,
    required this.dueDate,
    this.paidDate,
    this.transactionId,
    this.receiptUrl,
    this.feePeriod,
    this.lateFine = 0.0,
    this.discount = 0.0,
    this.description,
    this.paymentMethod,
  });

  factory FeeRecord.fromJson(Map<String, dynamic> json) {
    final amount = double.tryParse(json['amount']?.toString() ?? '0') ?? 0.0;
    final paidAmount = double.tryParse((json['paid_amount'] ?? json['amount_paid'])?.toString() ?? '0') ?? 0.0;
    final discount = double.tryParse(json['discount']?.toString() ?? '0') ?? 0.0;
    final lateFine = double.tryParse(json['late_fine']?.toString() ?? '0') ?? 0.0;
    final computedDue = amount + lateFine - discount - paidAmount;
    final dueAmount = double.tryParse(json['due_amount']?.toString() ?? '') ?? (computedDue < 0 ? 0.0 : computedDue);

    // Handle both paid_at (backend DB field) and paid_date (older format)
    final paidAtStr = json['paid_at'] ?? json['paid_date'];

    return FeeRecord(
      id: json['id'] ?? '',
      month: json['month'] ?? json['fee_type'] ?? '',
      amount: amount,
      paidAmount: paidAmount,
      dueAmount: dueAmount,
      status: json['status'] ?? 'pending',
      dueDate: DateTime.tryParse(json['due_date'] ?? '') ?? DateTime.now(),
      paidDate: paidAtStr != null ? DateTime.tryParse(paidAtStr.toString()) : null,
      transactionId: json['transaction_id'],
      receiptUrl: json['receipt_url'],
      feePeriod: json['fee_period'],
      lateFine: lateFine,
      discount: discount,
      description: json['description'],
      paymentMethod: json['payment_method'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'month': month,
      'amount': amount,
      'paid_amount': paidAmount,
      'due_amount': dueAmount,
      'status': status,
      'due_date': dueDate.toIso8601String(),
      'paid_date': paidDate?.toIso8601String(),
      'transaction_id': transactionId,
      'receipt_url': receiptUrl,
      'fee_period': feePeriod,
      'late_fine': lateFine,
      'discount': discount,
      'description': description,
      'payment_method': paymentMethod,
    };
  }
}

/// Homework assignment model (student view)
class HomeworkAssignment {
  final String id;
  final String title;
  final String description;
  final String subject;
  final DateTime assignedDate;
  final DateTime dueDate;
  final String status; // 'pending', 'submitted', 'graded', 'late'
  final int? maxMarks;
  final double? marksObtained;
  final String? grade;
  final String? teacherRemarks;
  final String? submissionUrl;
  final String? submissionText;
  final DateTime? submittedAt;
  final String? attachmentUrl;

  HomeworkAssignment({
    required this.id,
    required this.title,
    required this.description,
    required this.subject,
    required this.assignedDate,
    required this.dueDate,
    required this.status,
    this.maxMarks,
    this.marksObtained,
    this.grade,
    this.teacherRemarks,
    this.submissionUrl,
    this.submissionText,
    this.submittedAt,
    this.attachmentUrl,
  });

  factory HomeworkAssignment.fromJson(Map<String, dynamic> json) {
    return HomeworkAssignment(
      id: json['id'] ?? '',
      title: json['title'] ?? '',
      description: json['description'] ?? '',
      subject: json['subject'] ?? '',
      assignedDate:
          DateTime.tryParse(json['assigned_date'] ?? '') ?? DateTime.now(),
      dueDate: DateTime.tryParse(json['due_date'] ?? '') ?? DateTime.now(),
      status: json['status'] ?? 'pending',
      maxMarks: json['max_marks'],
      marksObtained: json['marks_obtained'] != null
          ? double.tryParse(json['marks_obtained'].toString())
          : null,
      grade: json['grade'],
      teacherRemarks: json['teacher_remarks'],
      submissionUrl: json['submission_url'],
      submissionText: json['submission_text'],
      submittedAt: json['submitted_at'] != null
          ? DateTime.tryParse(json['submitted_at'])
          : null,
      attachmentUrl: json['attachment_url'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'subject': subject,
      'assigned_date': assignedDate.toIso8601String(),
      'due_date': dueDate.toIso8601String(),
      'status': status,
      'max_marks': maxMarks,
      'marks_obtained': marksObtained,
      'grade': grade,
      'teacher_remarks': teacherRemarks,
      'submission_url': submissionUrl,
      'submission_text': submissionText,
      'submitted_at': submittedAt?.toIso8601String(),
      'attachment_url': attachmentUrl,
    };
  }
}

/// Leaderboard entry model
class LeaderboardEntry {
  final int rank;
  final String studentId;
  final String studentName;
  final String className;
  final int xpPoints;
  final String? photoUrl;
  final int learningStreak;

  LeaderboardEntry({
    required this.rank,
    required this.studentId,
    required this.studentName,
    required this.className,
    required this.xpPoints,
    this.photoUrl,
    required this.learningStreak,
  });

  // Alias for backward compatibility / different screens
  String get fullName => studentName;

  factory LeaderboardEntry.fromJson(Map<String, dynamic> json) {
    return LeaderboardEntry(
      rank: json['rank'] ?? 0,
      studentId: json['student_id'] ?? '',
      studentName: json['student_name'] ?? json['full_name'] ?? '',
      className: json['class_name'] ?? json['class'] ?? '',
      xpPoints: json['xp_points'] ?? 0,
      photoUrl: json['photo_url'] ?? json['avatar_url'],
      learningStreak: json['learning_streak'] ?? 0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'rank': rank,
      'student_id': studentId,
      'student_name': studentName,
      'class_name': className,
      'xp_points': xpPoints,
      'photo_url': photoUrl,
      'learning_streak': learningStreak,
    };
  }
}

/// Leave application model (student view)
class StudentLeaveApplication {
  final String id;
  final String leaveType; // 'sick', 'personal', 'emergency'
  final DateTime startDate;
  final DateTime endDate;
  final String reason;
  final String status; // 'pending', 'approved', 'rejected'
  final DateTime createdAt;
  final String? reviewedBy;
  final String? reviewRemarks;

  StudentLeaveApplication({
    required this.id,
    required this.leaveType,
    required this.startDate,
    required this.endDate,
    required this.reason,
    required this.status,
    required this.createdAt,
    this.reviewedBy,
    this.reviewRemarks,
  });

  factory StudentLeaveApplication.fromJson(Map<String, dynamic> json) {
    return StudentLeaveApplication(
      id: json['id'] ?? '',
      leaveType: json['leave_type'] ?? 'personal',
      startDate: DateTime.tryParse(json['start_date'] ?? '') ?? DateTime.now(),
      endDate: DateTime.tryParse(json['end_date'] ?? '') ?? DateTime.now(),
      reason: json['reason'] ?? '',
      status: json['status'] ?? 'pending',
      createdAt: DateTime.tryParse(json['created_at'] ?? '') ?? DateTime.now(),
      reviewedBy: json['reviewed_by'],
      reviewRemarks: json['review_remarks'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'leave_type': leaveType,
      'start_date': startDate.toIso8601String(),
      'end_date': endDate.toIso8601String(),
      'reason': reason,
      'status': status,
      'created_at': createdAt.toIso8601String(),
      'reviewed_by': reviewedBy,
      'review_remarks': reviewRemarks,
    };
  }
}

/// Library book model
class LibraryBook {
  final String id;
  final String title;
  final String author;
  final String isbn;
  final String category;
  final int totalCopies;
  final int availableCopies;
  final String? coverUrl;
  final DateTime? dueDate;
  final bool isIssued;
  final bool isDigital;
  final String? digitalUrl;
  final String? description;
  final String? shelfLocation;
  final String? recommendationReason;

  LibraryBook({
    required this.id,
    required this.title,
    required this.author,
    required this.isbn,
    required this.category,
    required this.totalCopies,
    required this.availableCopies,
    this.coverUrl,
    this.dueDate,
    required this.isIssued,
    required this.isDigital,
    this.digitalUrl,
    this.description,
    this.shelfLocation,
    this.recommendationReason,
  });

  static String getDefaultDescription(String title, String category) {
    final lowerTitle = title.toLowerCase();
    if (lowerTitle.contains('algorithm')) {
      return "A comprehensive guide to the analysis and design of computer algorithms, widely used as a standard textbook.";
    } else if (lowerTitle.contains('clean code')) {
      return "A handbook of agile software craftsmanship, containing code examples to help developers write cleaner, more readable code.";
    } else if (lowerTitle.contains('history of time')) {
      return "A landmark volume in science writing by Stephen Hawking, exploring cosmology, black holes, space, and time.";
    } else if (lowerTitle.contains('mockingbird')) {
      return "Harper Lee's Pulitzer Prize-winning classic novel addressing themes of racial injustice and the destruction of innocence.";
    } else if (lowerTitle.contains('quantum')) {
      return "A standard undergraduate physics textbook by David J. Griffiths, introducing quantum theory and concepts.";
    } else if (lowerTitle.contains('design pattern')) {
      return "The classic 'Gang of Four' book outlining reusable object-oriented software design solutions.";
    } else if (lowerTitle.contains('pragmatic')) {
      return "A book about software engineering by Andrew Hunt and David Thomas, full of practical tips and career advice.";
    } else if (lowerTitle.contains('architecture')) {
      return "A professional software design book by Robert C. Martin on building robust, modular, and maintainable systems.";
    } else if (lowerTitle.contains('refactoring')) {
      return "Martin Fowler's guide to improving the internal structure of code without changing its external behavior.";
    } else {
      return "An educational resource on $category, focusing on key topics and detailed case studies to support student curriculum.";
    }
  }

  factory LibraryBook.fromJson(Map<String, dynamic> json) {
    final title = json['title'] ?? '';
    final category = json['category'] ?? 'General';
    return LibraryBook(
      id: json['id'] ?? '',
      title: title,
      author: json['author'] ?? '',
      isbn: json['isbn'] ?? '',
      category: category,
      totalCopies: json['total_copies'] ?? 0,
      availableCopies: json['available_copies'] ?? 0,
      coverUrl: json['cover_url'],
      dueDate: json['due_date'] != null
          ? DateTime.tryParse(json['due_date'])
          : null,
      isIssued: json['is_issued'] ?? false,
      isDigital: json['is_digital'] ?? false,
      digitalUrl: json['digital_url'],
      description: json['description'] ?? getDefaultDescription(title, category),
      shelfLocation: json['shelf_location'],
      recommendationReason: json['recommendation_reason'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'author': author,
      'isbn': isbn,
      'category': category,
      'total_copies': totalCopies,
      'available_copies': availableCopies,
      'cover_url': coverUrl,
      'due_date': dueDate?.toIso8601String(),
      'is_issued': isIssued,
      'is_digital': isDigital,
      'digital_url': digitalUrl,
      'description': description,
      'shelf_location': shelfLocation,
      'recommendation_reason': recommendationReason,
    };
  }

  bool get hasPhysicalEdition => totalCopies > 0;
  bool get hasDigitalEdition =>
      isDigital || (digitalUrl != null && digitalUrl!.trim().isNotEmpty);
  bool get hasBothEditions => hasPhysicalEdition && hasDigitalEdition;
  bool get isUnrestrictedDigital => hasDigitalEdition;
}

/// Live class model (student view)
class StudentLiveClass {
  final String id;
  final String title;
  final String subject;
  final String teacherName;
  final DateTime scheduledAt;
  final int durationMinutes;
  final String? meetingLink;
  final String status; // 'live', 'scheduled', 'completed', 'recorded'
  final String? recordingUrl;

  StudentLiveClass({
    required this.id,
    required this.title,
    required this.subject,
    required this.teacherName,
    required this.scheduledAt,
    required this.durationMinutes,
    this.meetingLink,
    required this.status,
    this.recordingUrl,
  });

  factory StudentLiveClass.fromJson(Map<String, dynamic> json) {
    return StudentLiveClass(
      id: json['id'] ?? '',
      title: json['title'] ?? '',
      subject: json['subject'] ?? '',
      teacherName: json['teacher_name'] ?? '',
      scheduledAt:
          DateTime.tryParse(json['scheduled_at'] ?? '') ?? DateTime.now(),
      durationMinutes: json['duration_minutes'] ?? 60,
      meetingLink: json['meeting_link'] ?? json['join_url'],
      status: json['status'] ?? 'scheduled',
      recordingUrl: json['recording_url'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'subject': subject,
      'teacher_name': teacherName,
      'scheduled_at': scheduledAt.toIso8601String(),
      'duration_minutes': durationMinutes,
      'meeting_link': meetingLink,
      'status': status,
      'recording_url': recordingUrl,
    };
  }
}

/// Message model
class Message {
  final String id;
  final String senderId;
  final String senderName;
  final String? senderPhoto;
  final String content;
  final DateTime sentAt;
  final bool isRead;
  final String? attachmentUrl;

  Message({
    required this.id,
    required this.senderId,
    required this.senderName,
    this.senderPhoto,
    required this.content,
    required this.sentAt,
    required this.isRead,
    this.attachmentUrl,
  });

  factory Message.fromJson(Map<String, dynamic> json) {
    return Message(
      id: json['id'] ?? '',
      senderId: json['sender_id'] ?? '',
      senderName: json['sender_name'] ?? '',
      senderPhoto: json['sender_photo'],
      content: json['content'] ?? '',
      sentAt: DateTime.tryParse(json['sent_at'] ?? '') ?? DateTime.now(),
      isRead: json['is_read'] ?? false,
      attachmentUrl: json['attachment_url'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'sender_id': senderId,
      'sender_name': senderName,
      'sender_photo': senderPhoto,
      'content': content,
      'sent_at': sentAt.toIso8601String(),
      'is_read': isRead,
      'attachment_url': attachmentUrl,
    };
  }
}

/// Notice model
class Notice {
  final String id;
  final String title;
  final String content;
  final String category; // 'urgent', 'general', 'exam', 'event'
  final DateTime createdAt;
  final DateTime? expiresAt;
  final String? attachmentUrl;
  final String? authorName;
  final bool registered;
  final int registrationCount;

  Notice({
    required this.id,
    required this.title,
    required this.content,
    required this.category,
    required this.createdAt,
    this.expiresAt,
    this.attachmentUrl,
    this.authorName,
    this.registered = false,
    this.registrationCount = 0,
  });

  factory Notice.fromJson(Map<String, dynamic> json) {
    return Notice(
      id: json['id'] ?? '',
      title: json['title'] ?? '',
      content: json['content'] ?? '',
      category: json['category'] ?? 'general',
      createdAt: DateTime.tryParse(json['created_at'] ?? json['published_at'] ?? '') ?? DateTime.now(),
      expiresAt: json['expires_at'] != null
          ? DateTime.tryParse(json['expires_at'])
          : null,
      attachmentUrl: json['attachment_url'],
      authorName: json['author_name'],
      registered: json['registered'] ?? false,
      registrationCount: json['registration_count'] ?? 0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'content': content,
      'category': category,
      'created_at': createdAt.toIso8601String(),
      'expires_at': expiresAt?.toIso8601String(),
      'attachment_url': attachmentUrl,
      'author_name': authorName,
      'registered': registered,
      'registration_count': registrationCount,
    };
  }
}

/// Notification model (student view)
class StudentNotification {
  final String id;
  final String title;
  final String message;
  final String type; // 'academic', 'administrative', 'event', 'reminder'
  final DateTime createdAt;
  final bool isRead;
  final String? actionUrl;

  StudentNotification({
    required this.id,
    required this.title,
    required this.message,
    required this.type,
    required this.createdAt,
    required this.isRead,
    this.actionUrl,
  });

  factory StudentNotification.fromJson(Map<String, dynamic> json) {
    return StudentNotification(
      id: json['id'] ?? '',
      title: json['title'] ?? '',
      message: json['message'] ?? json['content'] ?? '',
      type: json['type'] ?? 'academic',
      createdAt: DateTime.tryParse(json['created_at'] ?? '') ?? DateTime.now(),
      isRead: json['is_read'] ?? false,
      actionUrl: json['action_url'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'message': message,
      'type': type,
      'created_at': createdAt.toIso8601String(),
      'is_read': isRead,
      'action_url': actionUrl,
    };
  }
}

/// Online exam question model
class ExamQuestion {
  final int questionNumber;
  final String questionText;
  final List<String> options;
  final int? correctOption;
  final int? selectedOption;
  final bool isAnswered;
  final bool isMarkedForReview;

  ExamQuestion({
    required this.questionNumber,
    required this.questionText,
    required this.options,
    this.correctOption,
    this.selectedOption,
    required this.isAnswered,
    required this.isMarkedForReview,
  });

  factory ExamQuestion.fromJson(Map<String, dynamic> json) {
    return ExamQuestion(
      questionNumber: json['question_number'] ?? 0,
      questionText: json['question_text'] ?? '',
      options: (json['options'] as List?)?.map((e) => e.toString()).toList() ?? [],
      correctOption: json['correct_option'],
      selectedOption: json['selected_option'],
      isAnswered: json['is_answered'] ?? false,
      isMarkedForReview: json['is_marked_for_review'] ?? false,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'question_number': questionNumber,
      'question_text': questionText,
      'options': options,
      'correct_option': correctOption,
      'selected_option': selectedOption,
      'is_answered': isAnswered,
      'is_marked_for_review': isMarkedForReview,
    };
  }
}

/// Timetable period model
class TimetablePeriod {
  final String? id;
  final String subject;
  final String teacherName;
  final String roomNumber;
  final String startTime;
  final String endTime;
  final String day;
  final String? periodNumber;
  final String? platform;
  final String? meetingLink;
  final String? status;

  TimetablePeriod({
    this.id,
    required this.subject,
    required this.teacherName,
    required this.roomNumber,
    required this.startTime,
    required this.endTime,
    required this.day,
    this.periodNumber,
    this.platform,
    this.meetingLink,
    this.status,
  });

  factory TimetablePeriod.fromJson(Map<String, dynamic> json) {
    return TimetablePeriod(
      id: json['id']?.toString(),
      subject: json['subject'] ?? '',
      teacherName: json['teacher_name'] ?? '',
      roomNumber: json['room_number'] ?? '',
      startTime: json['start_time'] ?? '',
      endTime: json['end_time'] ?? '',
      day: json['day'] ?? '',
      periodNumber: json['period_number']?.toString(),
      platform: json['platform']?.toString(),
      meetingLink: json['meeting_link']?.toString(),
      status: json['status']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'subject': subject,
      'teacher_name': teacherName,
      'room_number': roomNumber,
      'start_time': startTime,
      'end_time': endTime,
      'day': day,
      'period_number': periodNumber,
      'platform': platform,
      'meeting_link': meetingLink,
      'status': status,
    };
  }
}

/// Transport route model
class TransportRoute {
  final String id;
  final String routeName;
  final String busNumber;
  final String driverName;
  final String driverPhone;
  final List<TransportStop> stops;
  final DateTime? departureTime;
  final DateTime? arrivalTime;
  final String? studentStopName;
  final String? seatNumber;
  final DateTime? estimatedArrival;
  final String? vehicleNumber;

  // Dynamic API fields
  final String? nextStop;
  final double? nextStopDistance;
  final String? arrivalTimeStr;
  final int? timeLeftMinutes;
  final double? distanceLeftKm;
  final Map<String, dynamic>? myStopRaw;
  final double? liveLatitude;
  final double? liveLongitude;
  final String status;
  final String attendantName;
  final String attendantPhone;
  final DateTime? lastUpdated;

  TransportRoute({
    required this.id,
    required this.routeName,
    required this.busNumber,
    required this.driverName,
    required this.driverPhone,
    required this.stops,
    this.departureTime,
    this.arrivalTime,
    this.studentStopName,
    this.seatNumber,
    this.estimatedArrival,
    this.vehicleNumber,
    this.nextStop,
    this.nextStopDistance,
    this.arrivalTimeStr,
    this.timeLeftMinutes,
    this.distanceLeftKm,
    this.myStopRaw,
    this.liveLatitude,
    this.liveLongitude,
    this.status = 'OFFLINE',
    this.attendantName = '',
    this.attendantPhone = '',
    this.lastUpdated,
  });

  factory TransportRoute.fromJson(Map<String, dynamic> json) {
    double? liveLat;
    double? liveLng;
    if (json['live_location'] != null) {
      liveLat = double.tryParse(json['live_location']['latitude'].toString());
      liveLng = double.tryParse(json['live_location']['longitude'].toString());
    }

    return TransportRoute(
      id: json['route_id'] ?? json['id'] ?? '',
      routeName: json['route_name'] ?? '',
      busNumber: json['bus_number'] ?? '',
      driverName: json['driver_name'] ?? '',
      driverPhone: json['driver_phone'] ?? '',
      stops: (json['stops'] as List?)
          ?.map((e) => TransportStop.fromJson(e))
          .toList() ?? [],
      departureTime: json['departure_time'] != null
          ? DateTime.tryParse(json['departure_time'])
          : null,
      arrivalTime: json['arrival_time'] != null
          ? DateTime.tryParse(json['arrival_time'])
          : null,
      studentStopName: json['student_stop_name'] ?? (json['my_stop'] != null ? json['my_stop']['stop_name'] : null),
      seatNumber: json['seat_number'],
      estimatedArrival: json['estimated_arrival'] != null
          ? DateTime.tryParse(json['estimated_arrival'])
          : null,
      vehicleNumber: json['vehicle_number'],
      nextStop: json['next_stop'],
      nextStopDistance: json['next_stop_distance'] != null
          ? double.tryParse(json['next_stop_distance'].toString())
          : null,
      arrivalTimeStr: json['estimated_arrival'],
      timeLeftMinutes: json['time_left_minutes'] != null
          ? int.tryParse(json['time_left_minutes'].toString())
          : null,
      distanceLeftKm: json['distance_left_km'] != null
          ? double.tryParse(json['distance_left_km'].toString())
          : null,
      myStopRaw: json['my_stop'] as Map<String, dynamic>?,
      liveLatitude: liveLat,
      liveLongitude: liveLng,
      status: (json['status'] ?? 'OFFLINE').toString(),
      attendantName: (json['attendant_name'] ?? '').toString(),
      attendantPhone: (json['attendant_phone'] ?? '').toString(),
      lastUpdated: json['last_updated'] != null
          ? DateTime.tryParse(json['last_updated'].toString())
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'route_name': routeName,
      'bus_number': busNumber,
      'driver_name': driverName,
      'driver_phone': driverPhone,
      'stops': stops.map((e) => e.toJson()).toList(),
      'departure_time': departureTime?.toIso8601String(),
      'arrival_time': arrivalTime?.toIso8601String(),
      'student_stop_name': studentStopName,
      'seat_number': seatNumber,
      'estimated_arrival': estimatedArrival?.toIso8601String(),
      'vehicle_number': vehicleNumber,
      'next_stop': nextStop,
      'next_stop_distance': nextStopDistance,
      'time_left_minutes': timeLeftMinutes,
      'distance_left_km': distanceLeftKm,
      'my_stop': myStopRaw,
      'live_location': liveLatitude != null && liveLongitude != null
          ? {'latitude': liveLatitude, 'longitude': liveLongitude}
          : null,
    };
  }
}

/// Transport stop model
class TransportStop {
  final String id;
  final String stopName;
  final String? arrivalTime;
  final bool isBoarded;
  final double? latitude;
  final double? longitude;
  final int? stopOrder;

  TransportStop({
    required this.id,
    required this.stopName,
    this.arrivalTime,
    required this.isBoarded,
    this.latitude,
    this.longitude,
    this.stopOrder,
  });

  factory TransportStop.fromJson(Map<String, dynamic> json) {
    return TransportStop(
      id: json['id'] ?? '',
      stopName: json['stop_name'] ?? '',
      arrivalTime: json['arrival_time'],
      isBoarded: json['is_boarded'] ?? false,
      latitude: json['latitude'] != null ? double.tryParse(json['latitude'].toString()) : null,
      longitude: json['longitude'] != null ? double.tryParse(json['longitude'].toString()) : null,
      stopOrder: json['stop_order'] != null ? int.tryParse(json['stop_order'].toString()) : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'stop_name': stopName,
      'arrival_time': arrivalTime,
      'is_boarded': isBoarded,
      'latitude': latitude,
      'longitude': longitude,
      'stop_order': stopOrder,
    };
  }
}

class ExamSchedule {
  final String id;
  final String subject;
  final String examType;
  final String examCategory;
  final DateTime dateTime;
  final String duration;
  final String venue;
  final String title;
  final DateTime endTime;
  final int totalMarks;
  final String? syllabus;
  final String? instructions;
  final String? submissionStatus;
  final double? obtainedScore;
  final bool hasPasscode;
  final DateTime? releaseTime;
  final bool hasSession;
  final String? sessionStatus;

  ExamSchedule({
    required this.id,
    required this.subject,
    required this.examType,
    required this.examCategory,
    required this.dateTime,
    required this.duration,
    required this.venue,
    required this.title,
    required this.endTime,
    required this.totalMarks,
    this.syllabus,
    this.instructions,
    this.submissionStatus,
    this.obtainedScore,
    this.hasPasscode = false,
    this.releaseTime,
    this.hasSession = false,
    this.sessionStatus,
  });

  factory ExamSchedule.fromJson(Map<String, dynamic> json) {
    String subName = json['subject'] ?? '';
    if (subName.isEmpty && json['subjects'] != null) {
      subName = (json['subjects'] as Map)['name'] ?? '';
    }
    final start = DateTime.tryParse(json['start_time']?.toString() ?? json['date_time']?.toString() ?? json['datetime']?.toString() ?? '') ?? DateTime.now();
    final durationMins = int.tryParse(json['duration_minutes']?.toString() ?? '') ?? 90;
    final end = json['end_time'] != null 
        ? (DateTime.tryParse(json['end_time'].toString()) ?? start.add(Duration(minutes: durationMins)))
        : start.add(Duration(minutes: durationMins));
        
    return ExamSchedule(
      id: json['id'] ?? '',
      subject: subName,
      examType: json['exam_type'] ?? 'offline',
      examCategory: (json['exam_category'] ?? json['exam_type'] ?? 'Unit Test').toString(),
      dateTime: start,
      duration: json['duration']?.toString() ?? '${json['duration_minutes'] ?? 90} mins',
      venue: json['venue'] ?? '',
      title: json['title'] ?? '',
      endTime: end,
      totalMarks: json['total_marks'] as int? ?? 100,
      syllabus: json['syllabus'] as String?,
      instructions: json['instructions'] as String?,
      submissionStatus: json['submission_status'] as String?,
      obtainedScore: json['obtained_score'] != null ? double.tryParse(json['obtained_score'].toString()) : null,
      hasPasscode: json['has_passcode'] as bool? ?? false,
      releaseTime: json['release_time'] != null ? DateTime.tryParse(json['release_time'].toString()) : null,
      hasSession: json['has_session'] as bool? ?? false,
      sessionStatus: json['session_status'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'subject': subject,
      'exam_type': examType,
      'exam_category': examCategory,
      'date_time': dateTime.toIso8601String(),
      'duration': duration,
      'venue': venue,
      'title': title,
      'end_time': endTime.toIso8601String(),
      'total_marks': totalMarks,
      'syllabus': syllabus,
      'instructions': instructions,
      'submission_status': submissionStatus,
      'obtained_score': obtainedScore,
      'has_passcode': hasPasscode,
      'release_time': releaseTime?.toIso8601String(),
    };
  }
}

/// Performance analytics model
class PerformanceAnalytics {
  final String subject;
  final double averageScore;
  final double highestScore;
  final double lowestScore;
  final String trend; // 'up', 'down', 'stable'
  final List<MonthlyPerformance> monthlyData;

  PerformanceAnalytics({
    required this.subject,
    required this.averageScore,
    required this.highestScore,
    required this.lowestScore,
    required this.trend,
    required this.monthlyData,
  });

  factory PerformanceAnalytics.fromJson(Map<String, dynamic> json) {
    return PerformanceAnalytics(
      subject: json['subject'] ?? '',
      averageScore:
          double.tryParse(json['average_score']?.toString() ?? '0') ?? 0,
      highestScore:
          double.tryParse(json['highest_score']?.toString() ?? '0') ?? 0,
      lowestScore:
          double.tryParse(json['lowest_score']?.toString() ?? '0') ?? 0,
      trend: json['trend'] ?? 'stable',
      monthlyData: (json['monthly_data'] as List?)
              ?.map((e) => MonthlyPerformance.fromJson(e))
              .toList() ??
          [],
    );
  }
}

class MonthlyPerformance {
  final String month;
  final double score;

  MonthlyPerformance({required this.month, required this.score});

  factory MonthlyPerformance.fromJson(Map<String, dynamic> json) {
    return MonthlyPerformance(
      month: json['month'] ?? '',
      score: double.tryParse(json['score']?.toString() ?? '0') ?? 0,
    );
  }
}

class StudentSubject {
  final String id;
  final String name;
  final String? icon;
  final String? color;
  final String? className;

  StudentSubject({
    required this.id,
    required this.name,
    this.icon,
    this.color,
    this.className,
  });

  factory StudentSubject.fromJson(Map<String, dynamic> json) {
    return StudentSubject(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Unknown',
      icon: json['icon']?.toString(),
      color: json['color']?.toString(),
      className: json['class']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'icon': icon,
      'color': color,
      'class': className,
    };
  }
}

// =============================================================================
// ENTERPRISE STUDENT / GUARDIAN INSTITUTE BUS & TRANSPORT MODELS
// =============================================================================

double? _tDouble(dynamic v) => v == null ? null : double.tryParse(v.toString());
int? _tInt(dynamic v) => v == null ? null : num.tryParse(v.toString())?.toInt();
bool _tBool(dynamic v, [bool fallback = false]) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    final l = v.toLowerCase().trim();
    if (l == 'true' || l == '1' || l == 'yes') return true;
    if (l == 'false' || l == '0' || l == 'no') return false;
  }
  return fallback;
}

DateTime? _tDate(dynamic v) =>
    v == null || v.toString().trim().isEmpty ? null : DateTime.tryParse(v.toString());

class WardSummary {
  final String id;
  final String fullName;
  final String className;
  final String rollNumber;
  final String? avatarUrl;

  WardSummary({
    required this.id,
    required this.fullName,
    this.className = '',
    this.rollNumber = '',
    this.avatarUrl,
  });

  factory WardSummary.fromJson(Map<String, dynamic> json) => WardSummary(
        id: (json['id'] ?? '').toString(),
        fullName: (json['full_name'] ?? 'Student').toString(),
        className: (json['class_name'] ?? '').toString(),
        rollNumber: (json['roll_number'] ?? '').toString(),
        avatarUrl: json['avatar_url']?.toString(),
      );
}

class TransportGpsState {
  final double? latitude;
  final double? longitude;
  final double speed;
  final double heading;
  final DateTime? lastUpdated;
  final int? ageSeconds;
  final bool isStale;
  final String gpsStatus;
  final String? warningMessage;

  TransportGpsState({
    this.latitude,
    this.longitude,
    this.speed = 0,
    this.heading = 0,
    this.lastUpdated,
    this.ageSeconds,
    this.isStale = true,
    this.gpsStatus = 'unavailable',
    this.warningMessage,
  });

  bool get hasCoordinates => latitude != null && longitude != null;
  bool get isLive => !isStale && (gpsStatus == 'live' || gpsStatus == 'paused');

  factory TransportGpsState.fromJson(Map<String, dynamic> json) => TransportGpsState(
        latitude: _tDouble(json['latitude']),
        longitude: _tDouble(json['longitude']),
        speed: _tDouble(json['speed']) ?? 0.0,
        heading: _tDouble(json['heading']) ?? 0.0,
        lastUpdated: _tDate(json['last_updated']),
        ageSeconds: _tInt(json['age_seconds']),
        isStale: _tBool(json['is_stale'], true),
        gpsStatus: (json['gps_status'] ?? 'unavailable').toString(),
        warningMessage: json['warning_message']?.toString(),
      );
}

class TransportCalculatedStatus {
  final String code;
  final String label;
  final String sublabel;
  final String tone;

  TransportCalculatedStatus({
    this.code = 'trip_not_started',
    this.label = 'Trip not started yet',
    this.sublabel = '',
    this.tone = 'neutral',
  });

  factory TransportCalculatedStatus.fromJson(Map<String, dynamic> json) =>
      TransportCalculatedStatus(
        code: (json['code'] ?? 'trip_not_started').toString(),
        label: (json['label'] ?? 'Trip not started yet').toString(),
        sublabel: (json['sublabel'] ?? '').toString(),
        tone: (json['tone'] ?? 'neutral').toString(),
      );
}

class TransportEtaInfo {
  final int? etaMyStopMinutes;
  final int? etaInstituteMinutes;
  final String nextStopName;
  final int? nextStopEtaMinutes;
  final double? distanceToMyStopKm;
  final double? distanceToInstituteKm;
  final String instituteEtaClock;
  final DateTime? lastUpdated;

  TransportEtaInfo({
    this.etaMyStopMinutes,
    this.etaInstituteMinutes,
    this.nextStopName = '',
    this.nextStopEtaMinutes,
    this.distanceToMyStopKm,
    this.distanceToInstituteKm,
    this.instituteEtaClock = '',
    this.lastUpdated,
  });

  factory TransportEtaInfo.fromJson(Map<String, dynamic> json) => TransportEtaInfo(
        etaMyStopMinutes: _tInt(json['eta_my_stop_minutes']),
        etaInstituteMinutes: _tInt(json['eta_institute_minutes']),
        nextStopName: (json['next_stop_name'] ?? '').toString(),
        nextStopEtaMinutes: _tInt(json['next_stop_eta_minutes']),
        distanceToMyStopKm: _tDouble(json['distance_to_my_stop_km']),
        distanceToInstituteKm: _tDouble(json['distance_to_institute_km']),
        instituteEtaClock: (json['institute_eta_clock'] ?? '').toString(),
        lastUpdated: _tDate(json['last_updated']),
      );
}

class TransportTimelineStep {
  final String key;
  final String label;
  final String time;
  final bool completed;
  final bool active;

  TransportTimelineStep({
    required this.key,
    required this.label,
    required this.time,
    this.completed = false,
    this.active = false,
  });

  factory TransportTimelineStep.fromJson(Map<String, dynamic> json) =>
      TransportTimelineStep(
        key: (json['key'] ?? '').toString(),
        label: (json['label'] ?? '').toString(),
        time: (json['time'] ?? '--').toString(),
        completed: _tBool(json['completed']),
        active: _tBool(json['active']),
      );
}

class TransportStopItem {
  final String id;
  final String stopName;
  final String stopCode;
  final int stopOrder;
  final int sequence;
  final String stopType;
  final String landmark;
  final String? scheduledTime;
  final String? scheduledTimeRaw;
  final DateTime? actualArrival;
  final String status;
  final bool isCompleted;
  final bool isSkipped;
  final bool isMyStop;
  final bool isMyPickupStop;
  final bool isMyDropStop;
  final double? latitude;
  final double? longitude;
  final double? distanceKm;
  final int? etaMinutes;

  TransportStopItem({
    required this.id,
    required this.stopName,
    this.stopCode = '',
    this.stopOrder = 0,
    this.sequence = 0,
    this.stopType = 'Pickup & Drop',
    this.landmark = '',
    this.scheduledTime,
    this.scheduledTimeRaw,
    this.actualArrival,
    this.status = 'pending',
    this.isCompleted = false,
    this.isSkipped = false,
    this.isMyStop = false,
    this.isMyPickupStop = false,
    this.isMyDropStop = false,
    this.latitude,
    this.longitude,
    this.distanceKm,
    this.etaMinutes,
  });

  factory TransportStopItem.fromJson(Map<String, dynamic> json) => TransportStopItem(
        id: (json['id'] ?? '').toString(),
        stopName: (json['stop_name'] ?? '').toString(),
        stopCode: (json['stop_code'] ?? '').toString(),
        stopOrder: _tInt(json['stop_order']) ?? 0,
        sequence: _tInt(json['sequence']) ?? (_tInt(json['stop_order']) ?? 0),
        stopType: (json['stop_type'] ?? 'Pickup & Drop').toString(),
        landmark: (json['landmark'] ?? '').toString(),
        scheduledTime: json['scheduled_time']?.toString(),
        scheduledTimeRaw: json['scheduled_time_raw']?.toString(),
        actualArrival: _tDate(json['actual_arrival']),
        status: (json['status'] ?? 'pending').toString(),
        isCompleted: _tBool(json['is_completed']),
        isSkipped: _tBool(json['is_skipped']),
        isMyStop: _tBool(json['is_my_stop']),
        isMyPickupStop: _tBool(json['is_my_pickup_stop']),
        isMyDropStop: _tBool(json['is_my_drop_stop']),
        latitude: _tDouble(json['latitude']),
        longitude: _tDouble(json['longitude']),
        distanceKm: _tDouble(json['distance_km']),
        etaMinutes: _tInt(json['eta_minutes']),
      );
}

class StudentAvailabilityState {
  final String status; // going | at_stop | not_travelling
  final String note;
  final bool shareLocation;
  final double? latitude;
  final double? longitude;
  final DateTime? locationUpdatedAt;

  StudentAvailabilityState({
    this.status = 'going',
    this.note = '',
    this.shareLocation = false,
    this.latitude,
    this.longitude,
    this.locationUpdatedAt,
  });

  factory StudentAvailabilityState.fromJson(Map<String, dynamic> json) =>
      StudentAvailabilityState(
        status: (json['status'] ?? 'going').toString(),
        note: (json['note'] ?? '').toString(),
        shareLocation: _tBool(json['share_location']),
        latitude: _tDouble(json['latitude']),
        longitude: _tDouble(json['longitude']),
        locationUpdatedAt: _tDate(json['location_updated_at']),
      );
}

class StudentStopCard {
  final String pickupStopId;
  final String pickupStopName;
  final String pickupTime;
  final String dropStopId;
  final String dropStopName;
  final String dropTime;
  final String landmark;
  final double? latitude;
  final double? longitude;

  StudentStopCard({
    this.pickupStopId = '',
    this.pickupStopName = '',
    this.pickupTime = '--',
    this.dropStopId = '',
    this.dropStopName = '',
    this.dropTime = '--',
    this.landmark = '',
    this.latitude,
    this.longitude,
  });

  factory StudentStopCard.fromJson(Map<String, dynamic> json) => StudentStopCard(
        pickupStopId: (json['pickup_stop_id'] ?? '').toString(),
        pickupStopName: (json['pickup_stop_name'] ?? '').toString(),
        pickupTime: (json['pickup_time'] ?? '--').toString(),
        dropStopId: (json['drop_stop_id'] ?? '').toString(),
        dropStopName: (json['drop_stop_name'] ?? '').toString(),
        dropTime: (json['drop_time'] ?? '--').toString(),
        landmark: (json['landmark'] ?? '').toString(),
        latitude: _tDouble(json['latitude']),
        longitude: _tDouble(json['longitude']),
      );
}

class EmergencyContactItem {
  final String id;
  final String title;
  final String roleName;
  final String phoneNumber;
  final bool isPrimary;
  final String iconType;

  EmergencyContactItem({
    required this.id,
    required this.title,
    this.roleName = '',
    required this.phoneNumber,
    this.isPrimary = false,
    this.iconType = 'phone',
  });

  factory EmergencyContactItem.fromJson(Map<String, dynamic> json) =>
      EmergencyContactItem(
        id: (json['id'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        roleName: (json['role_name'] ?? '').toString(),
        phoneNumber: (json['phone_number'] ?? '').toString(),
        isPrimary: _tBool(json['is_primary']),
        iconType: (json['icon_type'] ?? 'phone').toString(),
      );
}

class TransportDriverInfo {
  final String id;
  final String name;
  final String phone;
  final String licenseNo;
  final int experienceYears;
  final String? photoUrl;
  final String status;
  final bool canContact;

  TransportDriverInfo({
    required this.id,
    this.name = '',
    this.phone = '',
    this.licenseNo = '',
    this.experienceYears = 0,
    this.photoUrl,
    this.status = 'active',
    this.canContact = false,
  });

  factory TransportDriverInfo.fromJson(Map<String, dynamic> json) =>
      TransportDriverInfo(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        phone: (json['phone'] ?? '').toString(),
        licenseNo: (json['license_no'] ?? '').toString(),
        experienceYears: _tInt(json['experience_years']) ?? 0,
        photoUrl: json['photo_url']?.toString(),
        status: (json['status'] ?? 'active').toString(),
        canContact: _tBool(json['can_contact'], (json['phone'] ?? '').toString().trim().isNotEmpty),
      );
}

class TransportVehicleInfo {
  final String id;
  final String busNumber;
  final String registrationNo;
  final String vehicleType;
  final String makeModel;
  final int seatingCapacity;
  final String fuelType;
  final String color;
  final String permitNo;
  final String pucNo;
  final String liveStatus;
  final double speed;
  final double heading;

  TransportVehicleInfo({
    required this.id,
    this.busNumber = '',
    this.registrationNo = '',
    this.vehicleType = 'Bus',
    this.makeModel = '',
    this.seatingCapacity = 40,
    this.fuelType = '',
    this.color = '',
    this.permitNo = '',
    this.pucNo = '',
    this.liveStatus = 'offline',
    this.speed = 0,
    this.heading = 0,
  });

  factory TransportVehicleInfo.fromJson(Map<String, dynamic> json) =>
      TransportVehicleInfo(
        id: (json['id'] ?? '').toString(),
        busNumber: (json['bus_number'] ?? '').toString(),
        registrationNo: (json['registration_no'] ?? '').toString(),
        vehicleType: (json['vehicle_type'] ?? 'Bus').toString(),
        makeModel: (json['make_model'] ?? '').toString(),
        seatingCapacity: _tInt(json['seating_capacity']) ?? 40,
        fuelType: (json['fuel_type'] ?? '').toString(),
        color: (json['color'] ?? '').toString(),
        permitNo: (json['permit_no'] ?? '').toString(),
        pucNo: (json['puc_no'] ?? '').toString(),
        liveStatus: (json['live_status'] ?? 'offline').toString(),
        speed: _tDouble(json['speed']) ?? 0,
        heading: _tDouble(json['heading']) ?? 0,
      );
}

class TransportActiveTripInfo {
  final String id;
  final String status;
  final String tripType;
  final DateTime? scheduledStart;
  final DateTime? actualStart;
  final DateTime? actualEnd;
  final int delayMinutes;
  final double busPositionRatio;
  final int currentStopIndex;
  final int elapsedSeconds;

  TransportActiveTripInfo({
    required this.id,
    this.status = 'scheduled',
    this.tripType = 'pickup',
    this.scheduledStart,
    this.actualStart,
    this.actualEnd,
    this.delayMinutes = 0,
    this.busPositionRatio = 0,
    this.currentStopIndex = 0,
    this.elapsedSeconds = 0,
  });

  factory TransportActiveTripInfo.fromJson(Map<String, dynamic> json) =>
      TransportActiveTripInfo(
        id: (json['id'] ?? '').toString(),
        status: (json['status'] ?? 'scheduled').toString(),
        tripType: (json['trip_type'] ?? 'pickup').toString(),
        scheduledStart: _tDate(json['scheduled_start']),
        actualStart: _tDate(json['actual_start']),
        actualEnd: _tDate(json['actual_end']),
        delayMinutes: _tInt(json['delay_minutes']) ?? 0,
        busPositionRatio: _tDouble(json['bus_position_ratio']) ?? 0.0,
        currentStopIndex: _tInt(json['current_stop_index']) ?? 0,
        elapsedSeconds: _tInt(json['elapsed_seconds']) ?? 0,
      );
}

class TransportRouteSummary {
  final String id;
  final String routeCode;
  final String routeName;
  final String routeType;
  final double distanceKm;
  final int estimatedDurationMins;
  final String startTime;
  final String endTime;
  final String liveStatus;
  final String nextStop;
  final String nextStopEta;
  final int delayMinutes;
  final String assistantName;
  final String assistantPhone;
  final int totalStops;
  final int completedStops;

  TransportRouteSummary({
    required this.id,
    this.routeCode = '',
    this.routeName = '',
    this.routeType = 'Pickup & Drop',
    this.distanceKm = 0,
    this.estimatedDurationMins = 0,
    this.startTime = '',
    this.endTime = '',
    this.liveStatus = 'offline',
    this.nextStop = '',
    this.nextStopEta = '',
    this.delayMinutes = 0,
    this.assistantName = '',
    this.assistantPhone = '',
    this.totalStops = 0,
    this.completedStops = 0,
  });

  factory TransportRouteSummary.fromJson(Map<String, dynamic> json) =>
      TransportRouteSummary(
        id: (json['id'] ?? '').toString(),
        routeCode: (json['route_code'] ?? '').toString(),
        routeName: (json['route_name'] ?? '').toString(),
        routeType: (json['route_type'] ?? 'Pickup & Drop').toString(),
        distanceKm: _tDouble(json['distance_km']) ?? 0.0,
        estimatedDurationMins: _tInt(json['estimated_duration_mins']) ?? 0,
        startTime: (json['start_time'] ?? '').toString(),
        endTime: (json['end_time'] ?? '').toString(),
        liveStatus: (json['live_status'] ?? 'offline').toString(),
        nextStop: (json['next_stop'] ?? '').toString(),
        nextStopEta: (json['next_stop_eta'] ?? '').toString(),
        delayMinutes: _tInt(json['delay_minutes']) ?? 0,
        assistantName: (json['assistant_name'] ?? '').toString(),
        assistantPhone: (json['assistant_phone'] ?? '').toString(),
        totalStops: _tInt(json['total_stops']) ?? 0,
        completedStops: _tInt(json['completed_stops']) ?? 0,
      );
}

class TransportAssignmentInfo {
  final String routeId;
  final String pickupStopId;
  final String dropStopId;
  final String? seatNo;
  final String status;
  final bool pickupEnabled;
  final bool dropEnabled;

  TransportAssignmentInfo({
    this.routeId = '',
    this.pickupStopId = '',
    this.dropStopId = '',
    this.seatNo,
    this.status = 'active',
    this.pickupEnabled = true,
    this.dropEnabled = true,
  });

  factory TransportAssignmentInfo.fromJson(Map<String, dynamic> json) =>
      TransportAssignmentInfo(
        routeId: (json['route_id'] ?? '').toString(),
        pickupStopId: (json['pickup_stop_id'] ?? '').toString(),
        dropStopId: (json['drop_stop_id'] ?? '').toString(),
        seatNo: json['seat_no']?.toString(),
        status: (json['status'] ?? 'active').toString(),
        pickupEnabled: _tBool(json['pickup_enabled'], true),
        dropEnabled: _tBool(json['drop_enabled'], true),
      );
}

class StudentTransportOverview {
  final bool assigned;
  final String? message;
  final String? requesterRole;
  final List<WardSummary> wards;
  final WardSummary? student;
  final TransportAssignmentInfo? assignment;
  final TransportRouteSummary? route;
  final TransportVehicleInfo? vehicle;
  final TransportDriverInfo? driver;
  final TransportActiveTripInfo? activeTrip;
  final String tripDirection;
  final TransportGpsState gps;
  final TransportCalculatedStatus calculatedStatus;
  final TransportEtaInfo eta;
  final List<TransportTimelineStep> timeline;
  final StudentStopCard? myStopCard;
  final String studentTripStatus;
  final bool onLeaveToday;
  final Map<String, dynamic>? leaveDetails;
  final StudentAvailabilityState availability;
  final List<TransportStopItem> stops;
  final List<Map<String, dynamic>> recentUpdates;
  final List<EmergencyContactItem> emergencyContacts;

  StudentTransportOverview({
    required this.assigned,
    this.message,
    this.requesterRole,
    this.wards = const [],
    this.student,
    this.assignment,
    this.route,
    this.vehicle,
    this.driver,
    this.activeTrip,
    this.tripDirection = 'pickup',
    TransportGpsState? gps,
    TransportCalculatedStatus? calculatedStatus,
    TransportEtaInfo? eta,
    this.timeline = const [],
    this.myStopCard,
    this.studentTripStatus = 'yet_to_pick',
    this.onLeaveToday = false,
    this.leaveDetails,
    StudentAvailabilityState? availability,
    this.stops = const [],
    this.recentUpdates = const [],
    this.emergencyContacts = const [],
  })  : gps = gps ?? TransportGpsState(),
        calculatedStatus = calculatedStatus ?? TransportCalculatedStatus(),
        eta = eta ?? TransportEtaInfo(),
        availability = availability ?? StudentAvailabilityState();

  factory StudentTransportOverview.fromJson(Map<String, dynamic> json) =>
      StudentTransportOverview(
        assigned: _tBool(json['assigned']),
        message: json['message']?.toString(),
        requesterRole: json['requester_role']?.toString(),
        wards: (json['wards'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(WardSummary.fromJson)
            .toList(),
        student: json['student'] is Map<String, dynamic>
            ? WardSummary.fromJson(json['student'])
            : null,
        assignment: json['assignment'] is Map<String, dynamic>
            ? TransportAssignmentInfo.fromJson(json['assignment'])
            : null,
        route: json['route'] is Map<String, dynamic>
            ? TransportRouteSummary.fromJson(json['route'])
            : null,
        vehicle: json['vehicle'] is Map<String, dynamic>
            ? TransportVehicleInfo.fromJson(json['vehicle'])
            : null,
        driver: json['driver'] is Map<String, dynamic>
            ? TransportDriverInfo.fromJson(json['driver'])
            : null,
        activeTrip: json['active_trip'] is Map<String, dynamic>
            ? TransportActiveTripInfo.fromJson(json['active_trip'])
            : null,
        tripDirection: (json['trip_direction'] ?? 'pickup').toString(),
        gps: json['gps'] is Map<String, dynamic>
            ? TransportGpsState.fromJson(json['gps'])
            : TransportGpsState(),
        calculatedStatus: json['calculated_status'] is Map<String, dynamic>
            ? TransportCalculatedStatus.fromJson(json['calculated_status'])
            : TransportCalculatedStatus(),
        eta: json['eta'] is Map<String, dynamic>
            ? TransportEtaInfo.fromJson(json['eta'])
            : TransportEtaInfo(),
        timeline: (json['timeline'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(TransportTimelineStep.fromJson)
            .toList(),
        myStopCard: json['my_stop_card'] is Map<String, dynamic>
            ? StudentStopCard.fromJson(json['my_stop_card'])
            : null,
        studentTripStatus: (json['student_trip_status'] ?? 'yet_to_pick').toString(),
        onLeaveToday: _tBool(json['on_leave_today']),
        leaveDetails: json['leave_details'] is Map<String, dynamic>
            ? Map<String, dynamic>.from(json['leave_details'])
            : null,
        availability: json['availability'] is Map<String, dynamic>
            ? StudentAvailabilityState.fromJson(json['availability'])
            : StudentAvailabilityState(),
        stops: (json['stops'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(TransportStopItem.fromJson)
            .toList(),
        recentUpdates: (json['recent_updates'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
        emergencyContacts: (json['emergency_contacts'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(EmergencyContactItem.fromJson)
            .toList(),
      );
}

class AvailableRouteStopOption {
  final String id;
  final String stopName;
  final int stopOrder;
  final String stopType;
  final String? scheduledTime;
  final double? latitude;
  final double? longitude;

  AvailableRouteStopOption({
    required this.id,
    required this.stopName,
    this.stopOrder = 0,
    this.stopType = 'Pickup & Drop',
    this.scheduledTime,
    this.latitude,
    this.longitude,
  });

  factory AvailableRouteStopOption.fromJson(Map<String, dynamic> json) =>
      AvailableRouteStopOption(
        id: (json['id'] ?? '').toString(),
        stopName: (json['stop_name'] ?? '').toString(),
        stopOrder: _tInt(json['stop_order']) ?? 0,
        stopType: (json['stop_type'] ?? 'Pickup & Drop').toString(),
        scheduledTime: json['scheduled_time']?.toString(),
        latitude: _tDouble(json['latitude']),
        longitude: _tDouble(json['longitude']),
      );
}

class AvailableRouteOption {
  final String id;
  final String routeCode;
  final String routeName;
  final String routeType;
  final double distanceKm;
  final String busNumber;
  final String driverName;
  final List<AvailableRouteStopOption> stops;

  AvailableRouteOption({
    required this.id,
    this.routeCode = '',
    required this.routeName,
    this.routeType = 'Pickup & Drop',
    this.distanceKm = 0,
    this.busNumber = '',
    this.driverName = '',
    this.stops = const [],
  });

  factory AvailableRouteOption.fromJson(Map<String, dynamic> json) =>
      AvailableRouteOption(
        id: (json['id'] ?? '').toString(),
        routeCode: (json['route_code'] ?? '').toString(),
        routeName: (json['route_name'] ?? '').toString(),
        routeType: (json['route_type'] ?? 'Pickup & Drop').toString(),
        distanceKm: _tDouble(json['distance_km']) ?? 0,
        busNumber: (json['bus_number'] ?? '').toString(),
        driverName: (json['driver_name'] ?? '').toString(),
        stops: (json['stops'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(AvailableRouteStopOption.fromJson)
            .toList(),
      );
}

class RouteChangeRequestItem {
  final String id;
  final String status;
  final String effectiveFrom;
  final String reason;
  final String notes;
  final String reviewRemarks;
  final DateTime? reviewedAt;
  final DateTime? createdAt;
  final String currentRouteName;
  final String currentStopName;
  final String requestedRouteId;
  final String requestedRouteName;
  final String requestedStopId;
  final String requestedStopName;
  final String? requestedDropStopId;

  RouteChangeRequestItem({
    required this.id,
    required this.status,
    required this.effectiveFrom,
    required this.reason,
    this.notes = '',
    this.reviewRemarks = '',
    this.reviewedAt,
    this.createdAt,
    this.currentRouteName = '',
    this.currentStopName = '',
    this.requestedRouteId = '',
    this.requestedRouteName = '',
    this.requestedStopId = '',
    this.requestedStopName = '',
    this.requestedDropStopId,
  });

  factory RouteChangeRequestItem.fromJson(Map<String, dynamic> json) =>
      RouteChangeRequestItem(
        id: (json['id'] ?? '').toString(),
        status: (json['status'] ?? 'submitted').toString(),
        effectiveFrom: (json['effective_from'] ?? '').toString(),
        reason: (json['reason'] ?? '').toString(),
        notes: (json['notes'] ?? '').toString(),
        reviewRemarks: (json['review_remarks'] ?? '').toString(),
        reviewedAt: _tDate(json['reviewed_at']),
        createdAt: _tDate(json['created_at']),
        currentRouteName: (json['current_route_name'] ?? '').toString(),
        currentStopName: (json['current_stop_name'] ?? '').toString(),
        requestedRouteId: (json['requested_route_id'] ?? '').toString(),
        requestedRouteName: (json['requested_route_name'] ?? '').toString(),
        requestedStopId: (json['requested_stop_id'] ?? '').toString(),
        requestedStopName: (json['requested_stop_name'] ?? '').toString(),
        requestedDropStopId: json['requested_drop_stop_id']?.toString(),
      );
}

class StudentTransportRoutesData {
  final StudentTransportOverview overview;
  final List<AvailableRouteOption> availableRoutes;
  final List<RouteChangeRequestItem> changeRequests;
  final List<WardSummary> wards;
  final String? requesterRole;

  StudentTransportRoutesData({
    required this.overview,
    this.availableRoutes = const [],
    this.changeRequests = const [],
    this.wards = const [],
    this.requesterRole,
  });

  factory StudentTransportRoutesData.fromJson(Map<String, dynamic> json) =>
      StudentTransportRoutesData(
        overview: json['overview'] is Map<String, dynamic>
            ? StudentTransportOverview.fromJson(json['overview'])
            : StudentTransportOverview(assigned: false),
        availableRoutes: (json['available_routes'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(AvailableRouteOption.fromJson)
            .toList(),
        changeRequests: (json['change_requests'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(RouteChangeRequestItem.fromJson)
            .toList(),
        wards: (json['wards'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(WardSummary.fromJson)
            .toList(),
        requesterRole: json['requester_role']?.toString(),
      );
}

class TransportScheduleStopTime {
  final String stopId;
  final String stopName;
  final String time;
  final bool isMyStop;
  final int stopOrder;

  TransportScheduleStopTime({
    required this.stopId,
    required this.stopName,
    required this.time,
    this.isMyStop = false,
    this.stopOrder = 0,
  });

  factory TransportScheduleStopTime.fromJson(Map<String, dynamic> json) =>
      TransportScheduleStopTime(
        stopId: (json['stop_id'] ?? '').toString(),
        stopName: (json['stop_name'] ?? '').toString(),
        time: (json['time'] ?? '--').toString(),
        isMyStop: _tBool(json['is_my_stop']),
        stopOrder: _tInt(json['stop_order']) ?? 0,
      );
}

class TransportScheduleLeg {
  final bool enabled;
  final String stopName;
  final String time;
  final String direction;
  final String startTime;
  final String endTime;
  final List<TransportScheduleStopTime> stops;

  TransportScheduleLeg({
    this.enabled = true,
    this.stopName = '',
    this.time = '--',
    this.direction = '',
    this.startTime = '',
    this.endTime = '',
    this.stops = const [],
  });

  factory TransportScheduleLeg.fromJson(Map<String, dynamic> json) =>
      TransportScheduleLeg(
        enabled: _tBool(json['enabled'], true),
        stopName: (json['stop_name'] ?? '').toString(),
        time: (json['time'] ?? '--').toString(),
        direction: (json['direction'] ?? '').toString(),
        startTime: (json['start_time'] ?? '').toString(),
        endTime: (json['end_time'] ?? '').toString(),
        stops: (json['stops'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(TransportScheduleStopTime.fromJson)
            .toList(),
      );
}

class TransportScheduleDay {
  final String date;
  final String dayName;
  final String dayStatus;
  final String academicLabel;
  final bool isOperational;
  final bool onLeave;
  final String availabilityStatus;
  final String? holidayTitle;
  final String? cancellationReason;
  final bool effectiveRouteChange;
  final String busNumber;
  final String driverName;
  final String routeName;
  final TransportScheduleLeg? pickupSummary;
  final TransportScheduleLeg? dropSummary;

  TransportScheduleDay({
    required this.date,
    this.dayName = '',
    this.dayStatus = 'operational',
    this.academicLabel = 'Operational',
    this.isOperational = true,
    this.onLeave = false,
    this.availabilityStatus = 'going',
    this.holidayTitle,
    this.cancellationReason,
    this.effectiveRouteChange = false,
    this.busNumber = '',
    this.driverName = '',
    this.routeName = '',
    this.pickupSummary,
    this.dropSummary,
  });

  factory TransportScheduleDay.fromJson(Map<String, dynamic> json) =>
      TransportScheduleDay(
        date: (json['date'] ?? '').toString(),
        dayName: (json['day_name'] ?? '').toString(),
        dayStatus: (json['day_status'] ?? 'operational').toString(),
        academicLabel: (json['academic_label'] ?? 'Operational').toString(),
        isOperational: _tBool(json['is_operational'], true),
        onLeave: _tBool(json['on_leave']),
        availabilityStatus: (json['availability_status'] ?? 'going').toString(),
        holidayTitle: json['holiday_title']?.toString(),
        cancellationReason: json['cancellation_reason']?.toString(),
        effectiveRouteChange: _tBool(json['effective_route_change']),
        busNumber: (json['bus_number'] ?? '').toString(),
        driverName: (json['driver_name'] ?? '').toString(),
        routeName: (json['route_name'] ?? '').toString(),
        pickupSummary: json['pickup_summary'] is Map<String, dynamic>
            ? TransportScheduleLeg.fromJson(json['pickup_summary'])
            : null,
        dropSummary: json['drop_summary'] is Map<String, dynamic>
            ? TransportScheduleLeg.fromJson(json['drop_summary'])
            : null,
      );
}

class StudentTransportScheduleData {
  final bool assigned;
  final String routeId;
  final String routeName;
  final String notice;
  final List<TransportScheduleDay> days;
  final List<WardSummary> wards;
  final String? requesterRole;

  StudentTransportScheduleData({
    required this.assigned,
    this.routeId = '',
    this.routeName = '',
    this.notice = '',
    this.days = const [],
    this.wards = const [],
    this.requesterRole,
  });

  factory StudentTransportScheduleData.fromJson(Map<String, dynamic> json) =>
      StudentTransportScheduleData(
        assigned: _tBool(json['assigned']),
        routeId: (json['route_id'] ?? '').toString(),
        routeName: (json['route_name'] ?? '').toString(),
        notice: (json['notice'] ?? '').toString(),
        days: (json['days'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(TransportScheduleDay.fromJson)
            .toList(),
        wards: (json['wards'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(WardSummary.fromJson)
            .toList(),
        requesterRole: json['requester_role']?.toString(),
      );
}

class TransportAttendantInfo {
  final String name;
  final String phone;
  final bool assigned;

  TransportAttendantInfo({
    this.name = '',
    this.phone = '',
    this.assigned = false,
  });

  factory TransportAttendantInfo.fromJson(Map<String, dynamic> json) =>
      TransportAttendantInfo(
        name: (json['name'] ?? '').toString(),
        phone: (json['phone'] ?? '').toString(),
        assigned: _tBool(json['assigned'], (json['name'] ?? '').toString().trim().isNotEmpty),
      );
}

class StudentMyBusData {
  final bool assigned;
  final String instituteName;
  final StudentTransportOverview? overview;
  final TransportVehicleInfo? vehicleDetails;
  final TransportDriverInfo? driverDetails;
  final TransportAttendantInfo attendantDetails;
  final List<WardSummary> wards;
  final String? requesterRole;

  StudentMyBusData({
    required this.assigned,
    this.instituteName = 'EduSHAMIIT',
    this.overview,
    this.vehicleDetails,
    this.driverDetails,
    TransportAttendantInfo? attendantDetails,
    this.wards = const [],
    this.requesterRole,
  }) : attendantDetails = attendantDetails ?? TransportAttendantInfo();

  factory StudentMyBusData.fromJson(Map<String, dynamic> json) => StudentMyBusData(
        assigned: _tBool(json['assigned']),
        instituteName: (json['institute_name'] ?? 'EduSHAMIIT').toString(),
        overview: json['overview'] is Map<String, dynamic>
            ? StudentTransportOverview.fromJson(json['overview'])
            : null,
        vehicleDetails: json['vehicle_details'] is Map<String, dynamic>
            ? TransportVehicleInfo.fromJson(json['vehicle_details'])
            : null,
        driverDetails: json['driver_details'] is Map<String, dynamic>
            ? TransportDriverInfo.fromJson(json['driver_details'])
            : null,
        attendantDetails: json['attendant_details'] is Map<String, dynamic>
            ? TransportAttendantInfo.fromJson(json['attendant_details'])
            : TransportAttendantInfo(),
        wards: (json['wards'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(WardSummary.fromJson)
            .toList(),
        requesterRole: json['requester_role']?.toString(),
      );
}

class BusPassData {
  final String passCode;
  final String qrToken;
  final DateTime? issuedAt;
  final DateTime? expiresAt;
  final String instituteName;
  final String studentId;
  final String studentName;
  final String className;
  final String rollNumber;
  final String? avatarUrl;
  final String routeName;
  final String routeCode;
  final String busNumber;
  final String pickupStopName;
  final String pickupTime;
  final String dropStopName;
  final String dropTime;
  final String? seatNo;
  final String status;

  BusPassData({
    required this.passCode,
    required this.qrToken,
    this.issuedAt,
    this.expiresAt,
    this.instituteName = 'EduSHAMIIT',
    required this.studentId,
    required this.studentName,
    this.className = '',
    this.rollNumber = '',
    this.avatarUrl,
    this.routeName = '',
    this.routeCode = '',
    this.busNumber = '',
    this.pickupStopName = '',
    this.pickupTime = '--',
    this.dropStopName = '',
    this.dropTime = '--',
    this.seatNo,
    this.status = 'active',
  });

  factory BusPassData.fromJson(Map<String, dynamic> json) => BusPassData(
        passCode: (json['pass_code'] ?? '').toString(),
        qrToken: (json['qr_token'] ?? '').toString(),
        issuedAt: _tDate(json['issued_at']),
        expiresAt: _tDate(json['expires_at']),
        instituteName: (json['institute_name'] ?? 'EduSHAMIIT').toString(),
        studentId: (json['student_id'] ?? '').toString(),
        studentName: (json['student_name'] ?? '').toString(),
        className: (json['class_name'] ?? '').toString(),
        rollNumber: (json['roll_number'] ?? '').toString(),
        avatarUrl: json['avatar_url']?.toString(),
        routeName: (json['route_name'] ?? '').toString(),
        routeCode: (json['route_code'] ?? '').toString(),
        busNumber: (json['bus_number'] ?? '').toString(),
        pickupStopName: (json['pickup_stop_name'] ?? '').toString(),
        pickupTime: (json['pickup_time'] ?? '--').toString(),
        dropStopName: (json['drop_stop_name'] ?? '').toString(),
        dropTime: (json['drop_time'] ?? '--').toString(),
        seatNo: json['seat_no']?.toString(),
        status: (json['status'] ?? 'active').toString(),
      );
}

class TransportAlertItem {
  final String id;
  final String source;
  final String title;
  final String message;
  final String category;
  final String severity;
  final bool isRead;
  final String deepLinkTab;
  final DateTime? createdAt;

  TransportAlertItem({
    required this.id,
    this.source = 'notification',
    required this.title,
    this.message = '',
    this.category = 'trip_updates',
    this.severity = 'normal',
    this.isRead = false,
    this.deepLinkTab = 'live_tracking',
    this.createdAt,
  });

  factory TransportAlertItem.fromJson(Map<String, dynamic> json) =>
      TransportAlertItem(
        id: (json['id'] ?? '').toString(),
        source: (json['source'] ?? 'notification').toString(),
        title: (json['title'] ?? '').toString(),
        message: (json['message'] ?? '').toString(),
        category: (json['category'] ?? 'trip_updates').toString(),
        severity: (json['severity'] ?? 'normal').toString(),
        isRead: _tBool(json['is_read']),
        deepLinkTab: (json['deep_link_tab'] ?? 'live_tracking').toString(),
        createdAt: _tDate(json['created_at']),
      );
}

class TransportAlertPreferences {
  final bool tripUpdates;
  final bool delays;
  final bool routeChanges;
  final int arrivalReminderMinutes;
  final bool muteNonCritical;
  final bool emergencyAlerts;

  TransportAlertPreferences({
    this.tripUpdates = true,
    this.delays = true,
    this.routeChanges = true,
    this.arrivalReminderMinutes = 10,
    this.muteNonCritical = false,
    this.emergencyAlerts = true,
  });

  factory TransportAlertPreferences.fromJson(Map<String, dynamic> json) =>
      TransportAlertPreferences(
        tripUpdates: _tBool(json['trip_updates'], true),
        delays: _tBool(json['delays'], true),
        routeChanges: _tBool(json['route_changes'], true),
        arrivalReminderMinutes: _tInt(json['arrival_reminder_minutes']) ?? 10,
        muteNonCritical: _tBool(json['mute_non_critical']),
        emergencyAlerts: true,
      );

  Map<String, dynamic> toJson() => {
        'trip_updates': tripUpdates,
        'delays': delays,
        'route_changes': routeChanges,
        'arrival_reminder_minutes': arrivalReminderMinutes,
        'mute_non_critical': muteNonCritical,
        'emergency_alerts': true,
      };
}

class StudentTransportAlertsData {
  final int unreadCount;
  final List<TransportAlertItem> items;

  StudentTransportAlertsData({
    this.unreadCount = 0,
    this.items = const [],
  });

  factory StudentTransportAlertsData.fromJson(Map<String, dynamic> json) =>
      StudentTransportAlertsData(
        unreadCount: _tInt(json['unread_count']) ?? 0,
        items: (json['items'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(TransportAlertItem.fromJson)
            .toList(),
      );
}