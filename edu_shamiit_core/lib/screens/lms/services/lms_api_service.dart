import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../../config/app_config.dart';
import '../../../services/api_service.dart';
import '../../../utils/download_helper.dart';
import '../widgets/lms_palette.dart';

/// Enterprise LMS API Service backed strictly by EduSHAMIIT PostgreSQL stored
/// procedures (`/api/lms/*`) and native upload/download/notification infrastructure.
class LmsApiService {
  static final LmsApiService instance = LmsApiService._internal();
  factory LmsApiService() => instance;
  LmsApiService._internal();

  final http.Client _client = http.Client();
  String get baseUrl => AppConfig.apiBaseUrl;

  Future<Map<String, String>> _headers() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('platform_auth_token') ?? prefs.getString('shamiit_master_token') ?? prefs.getString('auth_token');
    final instituteId = prefs.getString('institute_id') ?? prefs.getString('selected_institute_id');
    if (token != null && token.isNotEmpty) LmsPalette.cachedAuthToken = token;
    if (instituteId != null && instituteId.isNotEmpty) LmsPalette.cachedInstituteId = instituteId;
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      if (instituteId != null && instituteId.isNotEmpty) 'X-Institute-Id': instituteId,
    };
  }

  String _err(http.Response res, String fallback) {
    try {
      final d = json.decode(res.body);
      if (d is Map && d['detail'] != null) return d['detail'].toString();
      if (d is Map && d['message'] != null) return d['message'].toString();
    } catch (_) {}
    return '$fallback (HTTP ${res.statusCode})';
  }

  Future<Map<String, dynamic>> _get(String path, {Map<String, String>? query}) async {
    final qs = (query != null && query.isNotEmpty)
        ? '?${query.entries.where((e) => e.value.isNotEmpty).map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}').join('&')}'
        : '';
    final urls = ['$baseUrl/lms$path$qs', '$baseUrl/v1/lms$path$qs'];
    String? lastError;
    for (final url in urls) {
      try {
        final res = await _client.get(Uri.parse(url), headers: await _headers());
        if (res.statusCode == 200) {
          final decoded = json.decode(res.body);
          if (decoded is Map<String, dynamic>) {
            if (decoded['data'] is Map) return Map<String, dynamic>.from(decoded['data'] as Map);
            return decoded;
          }
          return {'items': decoded};
        }
        lastError = _err(res, 'Request failed');
        if (res.statusCode == 403) throw Exception(lastError);
      } catch (e) {
        if (e.toString().contains('ACCESS_DENIED') || e.toString().contains('cannot access')) rethrow;
        lastError = e.toString().replaceFirst('Exception: ', '');
      }
    }
    throw Exception(lastError ?? 'Failed to reach LMS server');
  }

  Future<Map<String, dynamic>> _send(String method, String path, {Map<String, dynamic>? body}) async {
    final urls = ['$baseUrl/lms$path', '$baseUrl/v1/lms$path'];
    final headers = await _headers();
    final encoded = body != null ? json.encode(body) : null;
    String? lastError;
    for (final url in urls) {
      try {
        final uri = Uri.parse(url);
        late http.Response res;
        if (method == 'POST') {
          res = await _client.post(uri, headers: headers, body: encoded);
        } else if (method == 'PUT') {
          res = await _client.put(uri, headers: headers, body: encoded);
        } else {
          res = await _client.delete(uri, headers: headers);
        }
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final decoded = json.decode(res.body);
          if (decoded is Map<String, dynamic>) {
            if (decoded['data'] is Map) return Map<String, dynamic>.from(decoded['data'] as Map);
            return decoded;
          }
          return {'success': true};
        }
        lastError = _err(res, 'Operation failed');
        if (res.statusCode == 400 || res.statusCode == 403) throw Exception(lastError);
      } catch (e) {
        if (lastError != null) rethrow;
        lastError = e.toString().replaceFirst('Exception: ', '');
      }
    }
    throw Exception(lastError ?? 'Operation failed');
  }

  // ---- Discovery & Context ----
  Future<Map<String, dynamic>> getContext() => _get('/context');
  Future<Map<String, dynamic>> getFilters() => _get('/filters');

  Future<Map<String, dynamic>> discoverCatalog({
    String mode = 'general',
    String contentTab = 'all',
    String? category,
    String? contentType,
    String? difficulty,
    String? language,
    String? subjectId,
    String? classId,
    String? sectionId,
    String classNav = 'my_class',
    bool myLearningOnly = false,
    String? search,
    String sort = 'recently_added',
    int page = 1,
    int pageSize = 12,
  }) =>
      _get('/discover', query: {
        'mode': mode,
        'content_tab': contentTab,
        if (category != null && category.isNotEmpty) 'category': category,
        if (contentType != null && contentType.isNotEmpty) 'content_type': contentType,
        if (difficulty != null && difficulty.isNotEmpty) 'difficulty': difficulty,
        if (language != null && language.isNotEmpty) 'language': language,
        if (subjectId != null && subjectId.isNotEmpty) 'subject_id': subjectId,
        if (classId != null && classId.isNotEmpty) 'class_id': classId,
        if (sectionId != null && sectionId.isNotEmpty) 'section_id': sectionId,
        'class_nav': classNav,
        'my_learning_only': myLearningOnly.toString(),
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
        'sort': sort,
        'page': page.toString(),
        'page_size': pageSize.toString(),
      });

  // ---- Course & Lesson Player ----
  Future<Map<String, dynamic>> getCourseDetail(String courseId) => _get('/courses/$courseId');
  Future<Map<String, dynamic>> getLessonDetail(String courseId, String topicId) =>
      _get('/courses/$courseId/lessons/$topicId');

  Future<Map<String, dynamic>> saveLessonProgress(
    String courseId,
    String topicId, {
    int positionSec = 0,
    int lastPage = 0,
    int lastSlide = 0,
    double scrollPct = 0,
    int timeDeltaSec = 0,
    bool markComplete = false,
  }) =>
      _send('POST', '/courses/$courseId/lessons/$topicId/progress', body: {
        'position_sec': positionSec,
        'last_page': lastPage,
        'last_slide': lastSlide,
        'scroll_pct': scrollPct,
        'time_delta_sec': timeDeltaSec,
        'mark_complete': markComplete,
      });

  // ---- Embedded Quiz ----
  Future<Map<String, dynamic>> getTopicQuiz(String courseId, String topicId) =>
      _get('/courses/$courseId/lessons/$topicId/quiz');

  Future<Map<String, dynamic>> submitTopicQuiz(
    String courseId,
    String topicId, {
    required Map<String, dynamic> answers,
    int timeTakenSeconds = 0,
  }) =>
      _send('POST', '/courses/$courseId/lessons/$topicId/quiz/submit', body: {
        'answers': answers,
        'time_taken_seconds': timeTakenSeconds,
      });

  // ---- Bookmarks, Notes, Discussions, Q&A, Ratings & Issues ----
  Future<Map<String, dynamic>> toggleBookmark({
    required String itemId,
    String itemType = 'lms_course',
    String? title,
    Map<String, dynamic>? metadata,
  }) =>
      _send('POST', '/bookmarks/toggle', body: {
        'item_type': itemType,
        'item_id': itemId,
        if (title != null) 'title': title,
        'metadata': metadata ?? {},
      });

  Future<List<Map<String, dynamic>>> getNotes({String? courseId, String? topicId, String? search}) async {
    final res = await _get('/notes', query: {
      if (courseId != null && courseId.isNotEmpty) 'course_id': courseId,
      if (topicId != null && topicId.isNotEmpty) 'topic_id': topicId,
      if (search != null && search.isNotEmpty) 'search': search,
    });
    return (res['notes'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<Map<String, dynamic>> createNote({
    String? courseId,
    String? topicId,
    String? title,
    String? noteText,
    String? sectionAnchor,
    String? highlightText,
    String highlightColor = '#FEF08A',
    int? videoTimestampSec,
    bool isPinned = false,
  }) =>
      _send('POST', '/notes', body: {
        if (courseId != null) 'course_id': courseId,
        if (topicId != null) 'topic_id': topicId,
        if (title != null) 'title': title,
        if (noteText != null) 'note_text': noteText,
        if (sectionAnchor != null) 'section_anchor': sectionAnchor,
        if (highlightText != null) 'highlight_text': highlightText,
        'highlight_color': highlightColor,
        if (videoTimestampSec != null) 'video_timestamp_sec': videoTimestampSec,
        'is_pinned': isPinned,
      });

  Future<Map<String, dynamic>> updateNote(String noteId, {String? title, String? noteText, bool? isPinned}) =>
      _send('PUT', '/notes/$noteId', body: {
        if (title != null) 'title': title,
        if (noteText != null) 'note_text': noteText,
        if (isPinned != null) 'is_pinned': isPinned,
      });

  Future<Map<String, dynamic>> deleteNote(String noteId) => _send('DELETE', '/notes/$noteId');

  Future<List<Map<String, dynamic>>> getDiscussions(String courseId, {String? postKind, String? search}) async {
    final res = await _get('/courses/$courseId/discussions', query: {
      if (postKind != null) 'post_kind': postKind,
      if (search != null && search.isNotEmpty) 'search': search,
    });
    return (res['posts'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<Map<String, dynamic>> createDiscussion(
    String courseId, {
    String? topicId,
    String? parentId,
    String postKind = 'discussion',
    String? title,
    required String body,
  }) =>
      _send('POST', '/courses/$courseId/discussions', body: {
        if (topicId != null) 'topic_id': topicId,
        if (parentId != null) 'parent_id': parentId,
        'post_kind': postKind,
        if (title != null && title.isNotEmpty) 'title': title,
        'body': body,
      });

  Future<Map<String, dynamic>> reactDiscussion(String discussionId, String reactionType, {String? reason}) =>
      _send('POST', '/discussions/$discussionId/react', body: {
        'reaction_type': reactionType,
        if (reason != null) 'reason': reason,
      });

  Future<Map<String, dynamic>> deleteDiscussion(String discussionId) => _send('DELETE', '/discussions/$discussionId');

  Future<Map<String, dynamic>> rateCourse(String courseId, double rating, {String? review}) =>
      _send('POST', '/courses/$courseId/rating', body: {'rating': rating, if (review != null) 'review': review});

  Future<Map<String, dynamic>> reportIssue({
    String? courseId,
    String? topicId,
    required String issueType,
    required String description,
  }) =>
      _send('POST', '/report-issue', body: {
        if (courseId != null) 'course_id': courseId,
        if (topicId != null) 'topic_id': topicId,
        'issue_type': issueType,
        'description': description,
      });

  Future<Map<String, dynamic>> updateDailyGoal(int target) =>
      _send('POST', '/preferences/daily-goal', body: {'daily_goal_target': target});

  // ---- Notifications Integration (Existing ERP notifications API) ----
  Future<List<Map<String, dynamic>>> getNotifications() async {
    try {
      final res = await _client.get(Uri.parse('$baseUrl/notifications'), headers: await _headers());
      if (res.statusCode == 200) {
        final d = json.decode(res.body);
        final list = d is List ? d : (d['notifications'] ?? d['data'] ?? []);
        if (list is List) return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (_) {}
    return [];
  }

  Future<void> markNotificationRead(String id) async {
    try {
      await _client.patch(Uri.parse('$baseUrl/notifications/$id/read'), headers: await _headers());
    } catch (_) {}
  }

  // ---- Teacher / Admin Studio & Assignments ----
  Future<List<Map<String, dynamic>>> listManagedCourses() async {
    final res = await _get('/manage/courses');
    final list = res['items'] ?? res['data'] ?? [];
    if (list is List) return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    return [];
  }

  Future<Map<String, dynamic>> createCourse(Map<String, dynamic> payload) =>
      _send('POST', '/manage/courses', body: payload);

  Future<Map<String, dynamic>> updateCourse(String courseId, Map<String, dynamic> payload) =>
      _send('PUT', '/manage/courses/$courseId', body: payload);

  Future<Map<String, dynamic>> deleteCourse(String courseId) =>
      _send('DELETE', '/manage/courses/$courseId');

  Future<Map<String, dynamic>> createChapter(String courseId, Map<String, dynamic> payload) =>
      _send('POST', '/manage/courses/$courseId/chapters', body: payload);

  Future<Map<String, dynamic>> createLesson(String courseId, Map<String, dynamic> payload) =>
      _send('POST', '/manage/courses/$courseId/lessons', body: payload);

  Future<Map<String, dynamic>> updateLesson(String topicId, Map<String, dynamic> payload) =>
      _send('PUT', '/manage/lessons/$topicId', body: payload);

  Future<Map<String, dynamic>> deleteLesson(String topicId) =>
      _send('DELETE', '/manage/lessons/$topicId');

  Future<Map<String, dynamic>> addResource(String courseId, Map<String, dynamic> payload) =>
      _send('POST', '/manage/courses/$courseId/resources', body: payload);

  Future<Map<String, dynamic>> attachQuizToLesson(
    String courseId,
    String topicId,
    Map<String, dynamic> payload,
  ) =>
      _send('POST', '/manage/courses/$courseId/lessons/$topicId/quiz', body: payload);

  Future<List<Map<String, dynamic>>> listAssignments() async {
    final res = await _get('/manage/assignments');
    return (res['assignments'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<Map<String, dynamic>> createAssignment(Map<String, dynamic> payload) =>
      _send('POST', '/manage/assignments', body: payload);

  Future<Map<String, dynamic>> updateAssignment(String assignmentId, Map<String, dynamic> payload) =>
      _send('PUT', '/manage/assignments/$assignmentId', body: payload);

  Future<Map<String, dynamic>> duplicateAssignment(String assignmentId) =>
      _send('POST', '/manage/assignments/$assignmentId/duplicate', body: {});

  Future<Map<String, dynamic>> deleteAssignment(String assignmentId) =>
      _send('DELETE', '/manage/assignments/$assignmentId');

  // ---- Enterprise LMS Studio Platform Endpoints ----
  Future<Map<String, dynamic>> getStudioDashboard() => _get('/studio/dashboard');

  Future<Map<String, dynamic>> listStudioCourses({
    String scope = 'all',
    String? search,
    String? academicSession,
    String? classId,
    String? sectionId,
    String? subjectId,
    String? categoryCode,
    String? difficultyLevel,
    String? status,
    String? instructorId,
    String sort = 'recently_added',
    int page = 1,
    int pageSize = 10,
  }) =>
      _get('/studio/courses', query: {
        'scope': scope,
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
        if (academicSession != null && academicSession.isNotEmpty) 'academic_session': academicSession,
        if (classId != null && classId.isNotEmpty) 'class_id': classId,
        if (sectionId != null && sectionId.isNotEmpty) 'section_id': sectionId,
        if (subjectId != null && subjectId.isNotEmpty) 'subject_id': subjectId,
        if (categoryCode != null && categoryCode.isNotEmpty) 'category_code': categoryCode,
        if (difficultyLevel != null && difficultyLevel.isNotEmpty) 'difficulty_level': difficultyLevel,
        if (status != null && status.isNotEmpty) 'status': status,
        if (instructorId != null && instructorId.isNotEmpty) 'instructor_id': instructorId,
        'sort': sort,
        'page': page.toString(),
        'page_size': pageSize.toString(),
      });

  Future<Map<String, dynamic>> getStudioCourseWorkspace(String courseId) =>
      _get('/studio/courses/$courseId/workspace');

  Future<Map<String, dynamic>> saveStudioCourseFull(Map<String, dynamic> payload) =>
      _send('POST', '/studio/courses/save', body: payload);

  Future<Map<String, dynamic>> runCourseLifecycle(
    String courseId,
    String action, {
    Map<String, dynamic>? payload,
  }) =>
      _send('POST', '/studio/courses/$courseId/lifecycle/$action', body: payload ?? {});

  Future<Map<String, dynamic>> bulkStudioCourses(Map<String, dynamic> payload) =>
      _send('POST', '/studio/courses/bulk-action', body: payload);

  Future<Map<String, dynamic>> runCurriculumOp(String action, Map<String, dynamic> payload) =>
      _send('POST', '/studio/curriculum/$action', body: payload);

  Future<Map<String, dynamic>> runContentLibraryOp(String action, {Map<String, dynamic>? payload}) =>
      _send('POST', '/studio/content-library/$action', body: payload ?? {});

  Future<Map<String, dynamic>> runEnrolmentsOp(String action, {Map<String, dynamic>? payload}) =>
      _send('POST', '/studio/enrolments/$action', body: payload ?? {});

  Future<Map<String, dynamic>> runQuizBridgeOp(String action, {Map<String, dynamic>? payload}) =>
      _send('POST', '/studio/quiz-bridge/$action', body: payload ?? {});

  Future<Map<String, dynamic>> getStudioAnalytics({String? courseId, String? classId}) =>
      _get('/studio/analytics', query: {
        if (courseId != null && courseId.isNotEmpty) 'course_id': courseId,
        if (classId != null && classId.isNotEmpty) 'class_id': classId,
      });

  Future<Map<String, dynamic>> runStudioDiscussionsOp(String action, {Map<String, dynamic>? payload}) =>
      _send('POST', '/studio/discussions/$action', body: payload ?? {});

  Future<Map<String, dynamic>> runStudioXpSettingsOp(String action, {Map<String, dynamic>? payload}) =>
      _send('POST', '/studio/xp-settings/$action', body: payload ?? {});

  // ---- Unified Work Management Assignments, Enrolment Import/Export, 7 Reports & Certificates ----
  Future<Map<String, dynamic>> runWorkAssignmentOp(String action, {Map<String, dynamic>? payload}) =>
      _send('POST', '/studio/work-assignments/$action', body: payload ?? {});

  Future<Map<String, dynamic>> submitAssignment(
    String assignmentId, {
    String? submissionText,
    String? submissionLink,
    List<dynamic>? attachments,
  }) =>
      runWorkAssignmentOp('submit_assignment', payload: {
        'work_item_id': assignmentId,
        if (submissionText != null && submissionText.trim().isNotEmpty) 'submission_text': submissionText.trim(),
        if (submissionLink != null && submissionLink.trim().isNotEmpty) 'submission_link': submissionLink.trim(),
        if (attachments != null) 'attachments': attachments,
      });

  Future<List<Map<String, dynamic>>> myCertificates() async {
    final res = await _send('POST', '/studio/certificates/my_certificates', body: {});
    final list = (res['data'] is Map ? res['data']['certificates'] : res['certificates']) as List? ?? [];
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<Map<String, dynamic>> importEnrolmentsSpreadsheet(String courseId, Uint8List bytes, String filename) async {
    final res = await ApiService().multipartPostBytes(
      '/lms/studio/enrolments/import',
      bytes,
      filename,
      'file',
      fields: {'course_id': courseId},
    );
    if (res['data'] is Map) return Map<String, dynamic>.from(res['data'] as Map);
    return res;
  }

  Future<void> exportEnrolments(String format, {String? courseId, String? status}) async {
    final q = <String>[
      'format=$format',
      if (courseId != null && courseId.isNotEmpty) 'course_id=${Uri.encodeQueryComponent(courseId)}',
      if (status != null && status.isNotEmpty) 'status=${Uri.encodeQueryComponent(status)}',
    ].join('&');
    await _downloadAuthorizedGet('/studio/enrolments/export?$q', 'lms_enrolments.$format');
  }

  Future<Map<String, dynamic>> getEnterpriseReport(String reportKind, {Map<String, dynamic>? payload}) =>
      _send('POST', '/studio/reports/$reportKind', body: payload ?? {});

  Future<void> exportEnterpriseReport(String reportKind, String format, {Map<String, dynamic>? payload}) async {
    await _downloadAuthorizedPost(
      '/studio/reports/$reportKind/export?format=$format',
      payload ?? {},
      'lms_$reportKind.$format',
    );
  }

  Future<void> sendStudentReminder(String studentId, {String? title, String? message, String? courseId}) =>
      _send('POST', '/studio/students/$studentId/remind', body: {
        if (title != null) 'title': title,
        if (message != null) 'message': message,
        if (courseId != null) 'course_id': courseId,
      });

  Future<Map<String, dynamic>> runCertificateOp(String action, {Map<String, dynamic>? payload}) =>
      _send('POST', '/studio/certificates/$action', body: payload ?? {});

  Future<Map<String, dynamic>> verifyCertificatePublic(String code) =>
      _get('/certificates/verify/${Uri.encodeComponent(code)}');

  Future<void> downloadCertificatePdf(String certId, String filename) =>
      _downloadAuthorizedGet('/certificates/$certId/pdf', filename);

  Future<void> _downloadAuthorizedGet(String path, String filename) async {
    final url = '$baseUrl/lms$path';
    final res = await _client.get(Uri.parse(url), headers: await _headers());
    if (res.statusCode == 200) {
      await getDownloadHelper().downloadBytes(res.bodyBytes, filename);
    } else {
      throw Exception(_err(res, 'Export failed'));
    }
  }

  Future<void> _downloadAuthorizedPost(String path, Map<String, dynamic> body, String filename) async {
    final url = '$baseUrl/lms$path';
    final res = await _client.post(Uri.parse(url), headers: await _headers(), body: json.encode(body));
    if (res.statusCode == 200) {
      await getDownloadHelper().downloadBytes(res.bodyBytes, filename);
    } else {
      throw Exception(_err(res, 'Export failed'));
    }
  }

  Future<List<Map<String, dynamic>>> getAssignmentProgress(String assignmentId) async {
    final res = await _get('/manage/assignments/$assignmentId/progress');
    return (res['students'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  /// Reuse existing Document Vault upload endpoint for course thumbnails/PDFs/videos/audio
  Future<String?> uploadLmsFile(Uint8List bytes, String filename) async {
    final res = await ApiService().multipartPostBytes(
      '/documents/upload',
      bytes,
      filename,
      'file',
      fields: {'category': 'LMS Learning Material', 'visibility': 'institute'},
    );
    return (res['file_url'] ?? res['url'] ?? res['download_url'] ?? res['data']?['file_url'])?.toString();
  }

  // ---------------------------------------------------------------------------
  // Phase 3: Content Library V2, Content Health Engine, Question Bank & Paper Builder
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> runContentLibraryV2Op(String action, {Map<String, dynamic>? payload}) =>
      _send('POST', '/studio/content-library-v2/$action', body: payload ?? {});

  Future<Map<String, dynamic>> uploadContentLibraryResource(
    Uint8List bytes,
    String filename, {
    Map<String, String>? fields,
  }) async {
    final res = await ApiService().multipartPostBytes(
      '/lms/studio/content-library-v2/upload',
      bytes,
      filename,
      'file',
      fields: fields ?? {},
    );
    if (res['data'] is Map) return Map<String, dynamic>.from(res['data'] as Map);
    return res;
  }

  Future<void> exportContentLibraryMetadata(String format, {Map<String, dynamic>? payload}) =>
      _downloadAuthorizedPost('/studio/content-library-v2/export?format=$format', payload ?? {}, 'lms_content_library.$format');

  Future<Map<String, dynamic>> runContentHealthOp(String action, {Map<String, dynamic>? payload}) =>
      _send('POST', '/studio/content-health/$action', body: payload ?? {});

  Future<void> exportContentHealthReport(String format, {Map<String, dynamic>? payload}) =>
      _downloadAuthorizedPost('/studio/content-health/export?format=$format', payload ?? {}, 'lms_content_health.$format');

  Future<Map<String, dynamic>> runStudioQbOp(String action, {Map<String, dynamic>? payload}) =>
      _send('POST', '/studio/question-bank/$action', body: payload ?? {});

  Future<Map<String, dynamic>> importStudioQuestionsSpreadsheet(
    Uint8List bytes,
    String filename, {
    String action = 'commit',
    String? courseId,
    String? subjectId,
  }) async {
    final res = await ApiService().multipartPostBytes(
      '/lms/studio/question-bank/import',
      bytes,
      filename,
      'file',
      fields: {
        'action': action,
        if (courseId != null && courseId.isNotEmpty) 'course_id': courseId,
        if (subjectId != null && subjectId.isNotEmpty) 'subject_id': subjectId,
      },
    );
    if (res['data'] is Map) return Map<String, dynamic>.from(res['data'] as Map);
    return res;
  }

  Future<void> exportStudioQuestions(String format, {bool includeAnswers = false, Map<String, dynamic>? payload}) =>
      _downloadAuthorizedPost(
        '/studio/question-bank/export?format=$format&include_answers=$includeAnswers',
        payload ?? {},
        'lms_question_bank.$format',
      );

  Future<Map<String, dynamic>> runStudioPaperBuilderOp(String action, {Map<String, dynamic>? payload}) =>
      _send('POST', '/studio/paper-builder/$action', body: payload ?? {});

  Future<void> downloadStudioPaperPdf(String examId, {String copyType = 'student'}) =>
      _downloadAuthorizedGet('/studio/paper-builder/$examId/pdf?copy_type=$copyType', 'assessment_${examId.substring(0, 8)}_$copyType.pdf');

  Future<void> downloadResourceFile(String url, String filename) async {
    final abs = url.contains('?') ? '$url&download=1' : '$url?download=1';
    final res = await _client.get(Uri.parse(abs), headers: await _headers());
    if (res.statusCode == 200) {
      await getDownloadHelper().downloadBytes(res.bodyBytes, filename);
    } else {
      await getDownloadHelper().downloadFile(abs, filename);
    }
  }

  static String courseWebSocketUrl(String courseId, {String? token, String? instituteId}) {
    final httpBase = AppConfig.baseUrl;
    final wsBase = httpBase.startsWith('https://')
        ? httpBase.replaceFirst('https://', 'wss://')
        : httpBase.replaceFirst('http://', 'ws://');
    final tok = token ?? LmsPalette.cachedAuthToken;
    final sch = instituteId ?? LmsPalette.cachedInstituteId;
    final q = <String>[
      if (tok != null && tok.isNotEmpty) 'token=${Uri.encodeQueryComponent(tok)}',
      if (sch != null && sch.isNotEmpty) 'institute_id=${Uri.encodeQueryComponent(sch)}',
    ];
    return '$wsBase/api/ws/lms/$courseId${q.isNotEmpty ? '?${q.join('&')}' : ''}';
  }

  static Future<String> courseWebSocketUrlAsync(String courseId) async {
    final prefs = await SharedPreferences.getInstance();
    final tok = prefs.getString('auth_token') ?? LmsPalette.cachedAuthToken;
    final sch = prefs.getString('institute_id') ?? prefs.getString('selected_institute_id') ?? LmsPalette.cachedInstituteId;
    if (tok != null && tok.isNotEmpty) LmsPalette.cachedAuthToken = tok;
    if (sch != null && sch.isNotEmpty) LmsPalette.cachedInstituteId = sch;
    return courseWebSocketUrl(courseId, token: tok, instituteId: sch);
  }

  static bool get supportsEmbeddedWebMedia => kIsWeb;
}
