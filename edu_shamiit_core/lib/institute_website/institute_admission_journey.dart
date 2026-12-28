import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../services/api_service.dart';
import '../services/tenant_domain_service.dart';
import 'institute_website_provider.dart';
import 'institute_website_shell.dart';

class _BandHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget? trailing;

  const _BandHeader({
    required this.icon,
    required this.title,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12, top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFEAF2FE),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFCEE0FC)),
      ),
      child: Builder(
        builder: (context) {
          final maxW = WebsiteAvailableWidth.of(context);
          final header = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: WebsiteColors.primaryBlue),
              const SizedBox(width: 9),
              Flexible(
                child: Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
              ),
            ],
          );
          if (trailing == null) return header;
          if (maxW >= 500) {
            return Row(
              children: [
                Expanded(child: header),
                const SizedBox(width: 10),
                trailing!,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              const SizedBox(height: 6),
              trailing!,
            ],
          );
        },
      ),
    );
  }
}

class _WhiteSectionCard extends StatelessWidget {
  final Widget child;
  final Color? color;
  final EdgeInsetsGeometry padding;
  const _WhiteSectionCard({required this.child, this.color, this.padding = const EdgeInsets.all(20)});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: WebsiteColors.border),
        boxShadow: [
          BoxShadow(color: WebsiteColors.navyDark.withValues(alpha: 0.035), blurRadius: 8, offset: const Offset(0, 2)),
        ],
      ),
      child: child,
    );
  }
}

/// 7-Step Online Admission Application Wizard (`/admissions/apply`)
class InstituteAdmissionWizardScreen extends ConsumerStatefulWidget {
  const InstituteAdmissionWizardScreen({super.key});

  @override
  ConsumerState<InstituteAdmissionWizardScreen> createState() => _InstituteAdmissionWizardScreenState();
}

class _InstituteAdmissionWizardScreenState extends ConsumerState<InstituteAdmissionWizardScreen> {
  int _step = 0; // 0..6
  bool _saving = false;
  String? _error;
  String? _appNumber;
  String? _trackingToken;

  // Step 1: Student Info
  String _session = '2026-27';
  String _applyingGrade = 'Class V';
  final _fullName = TextEditingController();
  String _gender = 'Male';
  final _dob = TextEditingController(text: '2016-03-15');
  String _bloodGroup = 'B+';
  final _nationality = TextEditingController(text: 'Indian');
  String _category = 'General';
  final _aadhaar = TextEditingController();
  final _religion = TextEditingController();
  String _photoFileName = '';
  PlatformFile? _photoPicked;

  // Step 2: Parents & Guardian
  final _fatherName = TextEditingController();
  final _fatherQual = TextEditingController(text: 'Post Graduate');
  final _fatherOcc = TextEditingController(text: 'Private Employee');
  final _fatherOrg = TextEditingController();
  final _fatherDesig = TextEditingController();
  final _fatherIncome = TextEditingController();
  final _fatherPhone = TextEditingController();
  final _fatherEmail = TextEditingController();

  final _motherName = TextEditingController();
  final _motherQual = TextEditingController(text: 'Graduate');
  final _motherOcc = TextEditingController(text: 'Homemaker');
  final _motherOrg = TextEditingController();
  final _motherDesig = TextEditingController();
  final _motherIncome = TextEditingController();
  final _motherPhone = TextEditingController();
  final _motherEmail = TextEditingController();

  bool _hasGuardian = false;
  final _guardianName = TextEditingController();
  final _guardianRelation = TextEditingController();
  final _guardianPhone = TextEditingController();

  // Step 3: Address
  final _permAddress = TextEditingController();
  final _permAddress2 = TextEditingController();
  final _permCity = TextEditingController();
  final _permState = TextEditingController();
  final _permPin = TextEditingController();
  bool _sameAddress = true;
  final _commAddress = TextEditingController();
  final _commCity = TextEditingController();
  final _commState = TextEditingController();
  final _commPin = TextEditingController();
  String _residenceType = 'Owned';
  bool _transportRequired = false;

  // Step 4: Academic Info
  final _prevSchool = TextEditingController();
  final _prevBoard = TextEditingController(text: 'CBSE');
  final _prevClass = TextEditingController();
  final _prevYear = TextEditingController(text: '2025 – 26');
  final _tcNumber = TextEditingController();
  String _secondLang = 'Hindi';
  bool _hasLearningNeeds = false;
  final List<Map<String, TextEditingController>> _subjectMarks = [
    {'subject': TextEditingController(text: 'English'), 'max': TextEditingController(text: '100'), 'obt': TextEditingController(text: '90')},
    {'subject': TextEditingController(text: 'Hindi'), 'max': TextEditingController(text: '100'), 'obt': TextEditingController(text: '86')},
    {'subject': TextEditingController(text: 'Mathematics'), 'max': TextEditingController(text: '100'), 'obt': TextEditingController(text: '92')},
    {'subject': TextEditingController(text: 'EVS / Science'), 'max': TextEditingController(text: '100'), 'obt': TextEditingController(text: '84')},
    {'subject': TextEditingController(text: 'Social Studies'), 'max': TextEditingController(text: '100'), 'obt': TextEditingController(text: '80')},
  ];

  // Step 5: Documents map (`doc_code -> {file_name, status, size}`)
  final Map<String, Map<String, dynamic>> _uploadedDocs = {};
  bool _uploadingDoc = false;

  // Step 6: Additional
  bool _hasMedicalCondition = false;
  final _medicalDetails = TextEditingController();
  final Set<String> _cocurricular = {'Music', 'Art & Craft', 'Sports'};
  final _sportsPref = TextEditingController();
  final _hobbies = TextEditingController();
  final _remarks = TextEditingController();

  // Step 7: Review & Declaration
  bool _declarationAccepted = false;

  static const _stepTitles = [
    'Student Information',
    'Parent / Guardian Details',
    'Address Information',
    'Academic Information',
    'Documents Upload',
    'Additional Information',
    'Review & Submit',
  ];

  static const _stepSubtitles = [
    'Basic details of the applicant',
    'Contact and personal details',
    'Residential address details',
    'Previous school and class details',
    'Required supporting documents',
    'Other required details',
    'Verify and submit your application',
  ];

  @override
  void dispose() {
    for (final c in [
      _fullName, _dob, _nationality, _aadhaar, _religion,
      _fatherName, _fatherQual, _fatherOcc, _fatherOrg, _fatherDesig, _fatherIncome, _fatherPhone, _fatherEmail,
      _motherName, _motherQual, _motherOcc, _motherOrg, _motherDesig, _motherIncome, _motherPhone, _motherEmail,
      _guardianName, _guardianRelation, _guardianPhone,
      _permAddress, _permAddress2, _permCity, _permState, _permPin, _commAddress, _commCity, _commState, _commPin,
      _prevSchool, _prevBoard, _prevClass, _prevYear, _tcNumber,
      _medicalDetails, _sportsPref, _hobbies, _remarks,
    ]) {
      c.dispose();
    }
    for (final r in _subjectMarks) {
      for (final ctrl in r.values) {
        ctrl.dispose();
      }
    }
    super.dispose();
  }

  String _computedAgeAsOnApril() {
    final dt = DateTime.tryParse(_dob.text.trim());
    if (dt == null) return '—';
    final refDate = DateTime(2026, 4, 1);
    int years = refDate.year - dt.year;
    int months = refDate.month - dt.month;
    if (refDate.day < dt.day) months -= 1;
    if (months < 0) {
      years -= 1;
      months += 12;
    }
    return '$years Years $months Months';
  }

  double get _totalMaxMarks => _subjectMarks.fold(0.0, (s, r) => s + (double.tryParse(r['max']!.text) ?? 0));
  double get _totalObtainedMarks => _subjectMarks.fold(0.0, (s, r) => s + (double.tryParse(r['obt']!.text) ?? 0));
  double get _marksPercent => _totalMaxMarks > 0 ? (_totalObtainedMarks / _totalMaxMarks) * 100 : 0;

  Map<String, dynamic> _buildPayload(int stepNum) {
    return {
      'current_step': stepNum,
      'academic_session': _session,
      'applying_grade': _applyingGrade,
      'declaration_accepted': _declarationAccepted,
      'applicant_info': {
        'full_name': _fullName.text.trim(),
        'gender': _gender,
        'dob': _dob.text.trim(),
        'age_as_on_apr_2026': _computedAgeAsOnApril(),
        'blood_group': _bloodGroup,
        'nationality': _nationality.text.trim(),
        'category': _category,
        'aadhaar': _aadhaar.text.trim(),
        'religion': _religion.text.trim(),
        'email': _fatherEmail.text.trim().isNotEmpty ? _fatherEmail.text.trim() : _motherEmail.text.trim(),
        'phone': _fatherPhone.text.trim().isNotEmpty ? _fatherPhone.text.trim() : _motherPhone.text.trim(),
      },
      'parent_info': {
        'father': {
          'name': _fatherName.text.trim(),
          'qualification': _fatherQual.text.trim(),
          'occupation': _fatherOcc.text.trim(),
          'organization': _fatherOrg.text.trim(),
          'designation': _fatherDesig.text.trim(),
          'annual_income': _fatherIncome.text.trim(),
          'mobile': _fatherPhone.text.trim(),
          'email': _fatherEmail.text.trim(),
        },
        'mother': {
          'name': _motherName.text.trim(),
          'qualification': _motherQual.text.trim(),
          'occupation': _motherOcc.text.trim(),
          'organization': _motherOrg.text.trim(),
          'designation': _motherDesig.text.trim(),
          'annual_income': _motherIncome.text.trim(),
          'mobile': _motherPhone.text.trim(),
          'email': _motherEmail.text.trim(),
        },
        if (_hasGuardian)
          'guardian': {
            'name': _guardianName.text.trim(),
            'relation': _guardianRelation.text.trim(),
            'phone': _guardianPhone.text.trim(),
          },
      },
      'address_info': {
        'permanent': {
          'address': _permAddress.text.trim(),
          'address_line_2': _permAddress2.text.trim(),
          'city': _permCity.text.trim(),
          'state': _permState.text.trim(),
          'pin': _permPin.text.trim(),
        },
        'same_as_permanent': _sameAddress,
        'communication': _sameAddress
            ? {'address': _permAddress.text.trim(), 'city': _permCity.text.trim(), 'state': _permState.text.trim(), 'pin': _permPin.text.trim()}
            : {'address': _commAddress.text.trim(), 'city': _commCity.text.trim(), 'state': _commState.text.trim(), 'pin': _commPin.text.trim()},
        'residence_type': _residenceType,
        'transport_required': _transportRequired,
      },
      'academic_background': {
        'previous_school': _prevSchool.text.trim(),
        'board': _prevBoard.text.trim(),
        'last_class': _prevClass.text.trim(),
        'passing_year': _prevYear.text.trim(),
        'tc_number': _tcNumber.text.trim(),
        'second_language': _secondLang,
        'learning_support_needed': _hasLearningNeeds,
        'marks': _subjectMarks.map((r) => {'subject': r['subject']!.text.trim(), 'max': r['max']!.text.trim(), 'obtained': r['obt']!.text.trim()}).toList(),
        'percentage': _marksPercent.toStringAsFixed(2),
      },
      'additional_info': {
        'has_medical_condition': _hasMedicalCondition,
        'medical_details': _medicalDetails.text.trim(),
        'cocurricular_interests': _cocurricular.toList(),
        'sports_preference': _sportsPref.text.trim(),
        'hobbies': _hobbies.text.trim(),
        'remarks': _remarks.text.trim(),
      },
    };
  }

  String _hostSuffix() {
    final host = TenantDomainService.instance.activeHost;
    return host.isNotEmpty ? '?host=$host' : '';
  }

  Future<bool> _ensureDraftAndSave(int targetStep) async {
    if (_fullName.text.trim().isEmpty) {
      setState(() => _error = 'Please enter Student Full Name before continuing.');
      return false;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final api = ApiService();
      if (_appNumber == null) {
        final res = await api.post('/v1/public/admission-applications${_hostSuffix()}', {
          'academic_session': _session,
          'applying_grade': _applyingGrade,
          'applicant_info': _buildPayload(targetStep)['applicant_info'],
        });
        if (res['success'] == true && res['data'] is Map) {
          _appNumber = (res['data']['application']['application_number'] ?? '').toString();
          _trackingToken = (res['data']['tracking_token'] ?? '').toString();
        }
      }
      if (_appNumber != null && _trackingToken != null) {
        await api.put(
          '/v1/public/admission-applications/$_appNumber${_hostSuffix()}',
          _buildPayload(targetStep)..['tracking_token'] = _trackingToken,
        );
        if (_photoPicked != null && _photoPicked!.bytes != null && _uploadedDocs['student_photo'] == null) {
          await _uploadDocumentBytes('student_photo', 'Student Photograph', _photoPicked!);
        }
      }
      return true;
    } catch (e) {
      setState(() => _error = 'Could not save draft: $e');
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _uploadDocumentBytes(String docCode, String docLabel, PlatformFile pf) async {
    if (_appNumber == null) {
      final ok = await _ensureDraftAndSave(_step + 1);
      if (!ok) return;
    }
    if (pf.bytes == null) return;
    setState(() => _uploadingDoc = true);
    try {
      final uri = Uri.parse('${AppConfig.baseUrl}/api/v1/public/admission-applications/$_appNumber/documents${_hostSuffix()}');
      final req = http.MultipartRequest('POST', uri)
        ..fields['doc_code'] = docCode
        ..fields['doc_label'] = docLabel
        ..fields['tracking_token'] = _trackingToken ?? ''
        ..files.add(http.MultipartFile.fromBytes('file', pf.bytes!, filename: pf.name));
      final streamed = await req.send();
      final respBody = await streamed.stream.bytesToString();
      if (streamed.statusCode >= 300) {
        if (mounted) {
          setState(() => _error = 'Failed to upload "$docLabel" (HTTP ${streamed.statusCode}). Please verify file format/size.');
        }
        return;
      }
      setState(() {
        _error = null;
        _uploadedDocs[docCode] = {'file_name': pf.name, 'size': pf.size, 'status': 'uploaded', 'response': respBody};
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Document upload failed for "$docLabel": $e');
      }
    } finally {
      if (mounted) setState(() => _uploadingDoc = false);
    }
  }

  Future<void> _pickAndUploadDoc(String docCode, String docLabel) async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
      withData: true,
    );
    if (res == null || res.files.isEmpty) return;
    await _uploadDocumentBytes(docCode, docLabel, res.files.first);
  }

  Future<void> _pickStudentPhoto() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
      withData: true,
    );
    if (res == null || res.files.isEmpty) return;
    setState(() {
      _photoPicked = res.files.first;
      _photoFileName = res.files.first.name;
    });
  }

  Future<void> _nextStep() async {
    final ok = await _ensureDraftAndSave(_step + 2);
    if (ok && mounted) setState(() => _step = (_step + 1).clamp(0, 6));
  }

  Future<void> _submitFinal() async {
    if (!_declarationAccepted) {
      setState(() => _error = 'Please accept the Applicant Declaration before submitting.');
      return;
    }
    final saved = await _ensureDraftAndSave(7);
    if (!saved || _appNumber == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final res = await ApiService().post(
        '/v1/public/admission-applications/$_appNumber/submit${_hostSuffix()}',
        {'tracking_token': _trackingToken, 'declaration_accepted': true},
      );
      if (res['success'] == true && mounted) {
        context.go('/admissions/apply/success?app=$_appNumber&token=${Uri.encodeComponent(_trackingToken ?? '')}');
      }
    } catch (e) {
      setState(() => _error = 'Submission error: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _buildWizardLeftPanel() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: WebsiteColors.border),
        boxShadow: [BoxShadow(color: WebsiteColors.navyDark.withValues(alpha: 0.03), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Admission Application', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
          Text('Session $_session', style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
          const Divider(height: 18, color: WebsiteColors.border),
          for (int i = 0; i < _stepTitles.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: InkWell(
                onTap: i <= _step ? () => setState(() => _step = i) : null,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  decoration: BoxDecoration(
                    color: i == _step ? WebsiteColors.softBlueBg : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 12,
                        backgroundColor: i == _step ? WebsiteColors.primaryBlue : (i < _step ? WebsiteColors.emerald : WebsiteColors.pageBg),
                        child: i < _step
                            ? const Icon(Icons.check, size: 13, color: Colors.white)
                            : Text('${i + 1}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: i == _step ? Colors.white : WebsiteColors.textMuted)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_stepTitles[i], style: TextStyle(fontSize: 12.5, fontWeight: i == _step ? FontWeight.w800 : FontWeight.w600, color: i == _step ? WebsiteColors.primaryBlue : WebsiteColors.navyDark)),
                            Text(_stepSubtitles[i], maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.5, color: WebsiteColors.textMuted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final adm = ref.watch(instituteAdmissionsProvider).valueOrNull ?? const {};
    final docReqs = (adm['document_requirements'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

    return InstituteSubpageFrame(
      slug: 'admissions/apply',
      fallbackTitle: 'Online Admission Application',
      fallbackSubtitle: 'Apply for admission for Session $_session in 7 guided steps.',
      fallbackHeroIcon: Icons.edit_document,
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Admissions', '/admissions'),
        WebsiteBreadcrumbItem('Apply Online'),
      ],
      showLeftSidebar: false,
      customRightRailTop: _WizardProgressRailCard(
        step: _step,
        appNumber: _appNumber,
        applyingGrade: _applyingGrade,
        session: _session,
        studentName: _fullName.text.trim(),
        fatherName: _fatherName.text.trim(),
        motherName: _motherName.text.trim(),
      ),
      child: Builder(
        builder: (context) {
          final isWide = MediaQuery.sizeOf(context).width >= 900;
          final formCard = _WhiteSectionCard(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!isWide) ...[
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (int i = 0; i < _stepTitles.length; i++) ...[
                          InkWell(
                            onTap: i <= _step ? () => setState(() => _step = i) : null,
                            child: Chip(
                              avatar: CircleAvatar(radius: 10, child: Text('${i + 1}', style: const TextStyle(fontSize: 10))),
                              label: Text(_stepTitles[i], style: TextStyle(fontSize: 11.5, color: i == _step ? Colors.white : WebsiteColors.navyDark)),
                              backgroundColor: i == _step ? WebsiteColors.primaryBlue : WebsiteColors.pageBg,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                  const Divider(height: 22),
                ] else ...[
                  Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(10)),
                        child: const Icon(Icons.assignment_ind_rounded, color: WebsiteColors.primaryBlue, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Step ${_step + 1}: ${_stepTitles[_step]}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            Text(_stepSubtitles[_step], style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 24, color: WebsiteColors.border),
                ],
                if (_error != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFFCA5A5))),
                    child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w600)),
                  ),
                ],
                if (_step == 0) _buildStep1Student(),
                if (_step == 1) _buildStep2Parents(),
                if (_step == 2) _buildStep3Address(),
                if (_step == 3) _buildStep4Academics(),
                if (_step == 4) _buildStep5Documents(docReqs),
                if (_step == 5) _buildStep6Additional(),
                if (_step == 6) _buildStep7Review(),
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    runAlignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _saving ? null : () => _ensureDraftAndSave(_step + 1),
                        icon: const Icon(Icons.save_outlined, size: 16),
                        label: const Text('Save Draft'),
                      ),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (_step > 0)
                            OutlinedButton.icon(
                              onPressed: _saving ? null : () => setState(() => _step -= 1),
                              icon: const Icon(Icons.arrow_back_rounded, size: 17),
                              label: const Text('Previous'),
                            ),
                          if (_step < 6)
                            ElevatedButton.icon(
                              onPressed: _saving ? null : _nextStep,
                              icon: _saving
                                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : const Icon(Icons.arrow_forward_rounded, size: 17),
                              label: Text(_saving ? 'Saving...' : 'Next: ${_stepTitles[_step + 1]}'),
                              style: ElevatedButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14)),
                            )
                          else
                            ElevatedButton.icon(
                              onPressed: _saving ? null : _submitFinal,
                              icon: const Icon(Icons.send_rounded, size: 17),
                              label: Text(_saving ? 'Submitting...' : 'Submit Application'),
                              style: ElevatedButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14)),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );

          if (isWide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 225, child: _buildWizardLeftPanel()),
                const SizedBox(width: 18),
                Expanded(child: formCard),
              ],
            );
          }
          return formCard;
        },
      ),
    );
  }

  Widget _buildStep1Student() {
    final isWide = MediaQuery.sizeOf(context).width >= 820;
    final photoBox = Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
          child: Column(
            children: [
              const Text('Student Photograph *', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
              const SizedBox(height: 8),
              Container(
                width: 124,
                height: 140,
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: WebsiteColors.border)),
                child: _photoPicked?.bytes != null
                    ? ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(_photoPicked!.bytes!, fit: BoxFit.cover))
                    : const Icon(Icons.person_outline_rounded, size: 52, color: WebsiteColors.textMuted),
              ),
              const SizedBox(height: 10),
              Text(_photoFileName.isEmpty ? 'Passport size (Max 5 MB)\nJPG, PNG format' : _photoFileName, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
              const SizedBox(height: 8),
              OutlinedButton.icon(onPressed: _pickStudentPhoto, icon: const Icon(Icons.upload_rounded, size: 15), label: const Text('Upload Photo')),
            ],
          ),
        );

        final fields = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _twoCol(
              Padding(
                padding: const EdgeInsets.only(bottom: 11),
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _applyingGrade,
                  decoration: const InputDecoration(labelText: 'Applying for Class *', border: OutlineInputBorder()),
                  items: const ['Nursery', 'LKG', 'UKG', 'Class I', 'Class II', 'Class III', 'Class IV', 'Class V', 'Class VI', 'Class VII', 'Class VIII', 'Class IX', 'Class XI (Science)', 'Class XI (Commerce)']
                      .map((g) => DropdownMenuItem(value: g, child: Text(g, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (v) => setState(() => _applyingGrade = v ?? 'Class V'),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 11),
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _session,
                  decoration: const InputDecoration(labelText: 'Academic Session *', border: OutlineInputBorder()),
                  items: const ['2026-27', '2027-28'].map((s) => DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) => setState(() => _session = v ?? '2026-27'),
                ),
              ),
            ),
            _tf(_fullName, 'Full Name of Student *'),
            Wrap(
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Gender *:', style: TextStyle(fontWeight: FontWeight.w700)),
                for (final g in const ['Male', 'Female', 'Other'])
                  ChoiceChip(label: Text(g), selected: _gender == g, onSelected: (_) => setState(() => _gender = g)),
              ],
            ),
            const SizedBox(height: 12),
            _twoCol(
              Padding(
                padding: const EdgeInsets.only(bottom: 11),
                child: TextField(controller: _dob, decoration: const InputDecoration(labelText: 'Date of Birth (YYYY-MM-DD) *', border: OutlineInputBorder()), onChanged: (_) => setState(() {})),
              ),
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 11),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
                decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(10)),
                child: Text('Age (1 Apr 2026): ${_computedAgeAsOnApril()}', style: const TextStyle(fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue, fontSize: 12)),
              ),
            ),
            _threeCol(
              Padding(
                padding: const EdgeInsets.only(bottom: 11),
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _bloodGroup,
                  decoration: const InputDecoration(labelText: 'Blood Group', border: OutlineInputBorder()),
                  items: const ['A+', 'A-', 'B+', 'B-', 'O+', 'O-', 'AB+', 'AB-'].map((b) => DropdownMenuItem(value: b, child: Text(b))).toList(),
                  onChanged: (v) => setState(() => _bloodGroup = v ?? 'B+'),
                ),
              ),
              _tf(_nationality, 'Nationality *'),
              Padding(
                padding: const EdgeInsets.only(bottom: 11),
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _category,
                  decoration: const InputDecoration(labelText: 'Category', border: OutlineInputBorder()),
                  items: const ['General', 'OBC', 'SC', 'ST', 'EWS'].map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                  onChanged: (v) => setState(() => _category = v ?? 'General'),
                ),
              ),
            ),
            _twoCol(
              TextField(controller: _aadhaar, decoration: const InputDecoration(labelText: 'Aadhaar Number (Optional)', prefixIcon: Icon(Icons.fingerprint_rounded), border: OutlineInputBorder())),
              TextField(controller: _religion, decoration: const InputDecoration(labelText: 'Religion', border: OutlineInputBorder())),
            ),
          ],
        );

        if (isWide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: fields),
              const SizedBox(width: 18),
              SizedBox(width: 178, child: photoBox),
            ],
          );
        }
        return Column(children: [photoBox, const SizedBox(height: 14), fields]);
  }

  Widget _buildStep2Parents() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _BandHeader(icon: Icons.person_outline_rounded, title: "Father's Details"),
        _threeCol(_tf(_fatherName, "Father's Full Name *"), _tf(_fatherQual, 'Qualification *'), _tf(_fatherOcc, 'Occupation *')),
        _threeCol(_tf(_fatherOrg, 'Organization / Company'), _tf(_fatherDesig, 'Designation'), _tf(_fatherIncome, 'Annual Income (₹)')),
        _twoCol(_tf(_fatherPhone, 'Mobile Number *'), _tf(_fatherEmail, 'Email Address *')),
        const _BandHeader(icon: Icons.person_outline_rounded, title: "Mother's Details"),
        _threeCol(_tf(_motherName, "Mother's Full Name *"), _tf(_motherQual, 'Qualification *'), _tf(_motherOcc, 'Occupation *')),
        _threeCol(_tf(_motherOrg, 'Organization / Company'), _tf(_motherDesig, 'Designation'), _tf(_motherIncome, 'Annual Income (₹)')),
        _twoCol(_tf(_motherPhone, 'Mobile Number *'), _tf(_motherEmail, 'Email Address')),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Guardian Details (Optional — if different from parents)', style: TextStyle(fontWeight: FontWeight.w700)),
          value: _hasGuardian,
          onChanged: (v) => setState(() => _hasGuardian = v),
        ),
        if (_hasGuardian) ...[
          _threeCol(_tf(_guardianName, 'Guardian Name'), _tf(_guardianRelation, 'Relationship'), _tf(_guardianPhone, 'Contact Number')),
        ],
      ],
    );
  }

  Widget _buildStep3Address() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _BandHeader(icon: Icons.location_on_outlined, title: 'Permanent Address (as per official records)'),
        _twoCol(_tf(_permAddress, 'Address Line 1 *'), _tf(_permAddress2, 'Address Line 2')),
        _threeCol(_tf(_permCity, 'City / District *'), _tf(_permState, 'State *'), _tf(_permPin, 'PIN Code *')),
        _BandHeader(
          icon: Icons.home_outlined,
          title: 'Communication Address',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Checkbox(value: _sameAddress, onChanged: (v) => setState(() => _sameAddress = v ?? true)),
              const Text('Same as Permanent Address', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
        if (!_sameAddress) ...[
          _tf(_commAddress, 'Communication Address Line 1'),
          _threeCol(_tf(_commCity, 'City'), _tf(_commState, 'State'), _tf(_commPin, 'PIN Code')),
        ],
        const _BandHeader(icon: Icons.apartment_rounded, title: 'Residence Details'),
        _twoCol(
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _residenceType,
              decoration: const InputDecoration(labelText: 'Type of Residence *', border: OutlineInputBorder()),
              items: const ['Owned', 'Rented', 'Company Provided'].map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
              onChanged: (v) => setState(() => _residenceType = v ?? 'Owned'),
            ),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('School Transport Required?'),
            value: _transportRequired,
            onChanged: (v) => setState(() => _transportRequired = v ?? false),
          ),
        ),
      ],
    );
  }

  Widget _buildStep4Academics() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _BandHeader(icon: Icons.menu_book_rounded, title: 'Previous School Details'),
        _twoCol(_tf(_prevSchool, 'Name of Previous School *'), _tf(_prevBoard, 'Board *')),
        _threeCol(_tf(_prevClass, 'Class Last Attended *'), _tf(_prevYear, 'Academic Session *'), _tf(_tcNumber, 'TC Number (Optional)')),
        const _BandHeader(icon: Icons.analytics_outlined, title: 'Academic Performance (Last Exam)'),
        Table(
          border: TableBorder.all(color: WebsiteColors.border),
          children: [
            const TableRow(
              decoration: BoxDecoration(color: WebsiteColors.pageBg),
              children: [
                Padding(padding: EdgeInsets.all(8), child: Text('Subject', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5))),
                Padding(padding: EdgeInsets.all(8), child: Text('Max Marks', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5))),
                Padding(padding: EdgeInsets.all(8), child: Text('Marks Obtained', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5))),
              ],
            ),
            for (final r in _subjectMarks)
              TableRow(
                children: [
                  Padding(padding: const EdgeInsets.all(6), child: TextField(controller: r['subject'], decoration: const InputDecoration(isDense: true, border: InputBorder.none))),
                  Padding(padding: const EdgeInsets.all(6), child: TextField(controller: r['max'], keyboardType: TextInputType.number, onChanged: (_) => setState(() {}), decoration: const InputDecoration(isDense: true, border: InputBorder.none))),
                  Padding(padding: const EdgeInsets.all(6), child: TextField(controller: r['obt'], keyboardType: TextInputType.number, onChanged: (_) => setState(() {}), decoration: const InputDecoration(isDense: true, border: InputBorder.none))),
                ],
              ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFFDCFCE7), borderRadius: BorderRadius.circular(10)),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Total Marks: ${_totalObtainedMarks.toStringAsFixed(0)} / ${_totalMaxMarks.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('Percentage: ${_marksPercent.toStringAsFixed(2)}%', style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF166534), fontSize: 15)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const _BandHeader(icon: Icons.check_circle_outline_rounded, title: 'Admission Preference & Learning Needs'),
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: _secondLang,
          decoration: const InputDecoration(labelText: 'Preferred Second Language', border: OutlineInputBorder()),
          items: const ['Hindi', 'Sanskrit', 'French', 'German'].map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
          onChanged: (v) => setState(() => _secondLang = v ?? 'Hindi'),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Does the student have any special educational needs?'),
          value: _hasLearningNeeds,
          onChanged: (v) => setState(() => _hasLearningNeeds = v),
        ),
      ],
    );
  }

  Widget _buildStep5Documents(List<Map<String, dynamic>> reqs) {
    final rows = reqs.isNotEmpty
        ? reqs
        : const [
            {'doc_code': 'student_photo', 'doc_label': 'Student Photograph', 'is_mandatory': true, 'description': 'Recent passport size photo'},
            {'doc_code': 'birth_certificate', 'doc_label': 'Birth Certificate', 'is_mandatory': true, 'description': 'Proof of date of birth'},
            {'doc_code': 'report_card', 'doc_label': 'Previous Class Report Card', 'is_mandatory': true, 'description': 'Last academic year marksheet'},
            {'doc_code': 'address_proof', 'doc_label': 'Address Proof', 'is_mandatory': true, 'description': 'Aadhaar / Utility Bill / Rent Agreement'},
            {'doc_code': 'aadhaar_student', 'doc_label': 'Aadhaar Card (Student)', 'is_mandatory': true, 'description': 'Aadhaar card if available'},
            {'doc_code': 'aadhaar_parent', 'doc_label': 'Aadhaar Card (Parent/Guardian)', 'is_mandatory': false, 'description': 'Parent ID proof'},
          ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _BandHeader(icon: Icons.info_outline_rounded, title: 'Please upload clear and valid documents. Accepted: PDF, JPG, PNG (Max 5 MB per file).'),
        if (_uploadingDoc) const LinearProgressIndicator(),
        for (int i = 0; i < rows.length; i++)
          Builder(
            builder: (_) {
              final code = (rows[i]['doc_code'] ?? 'doc_$i').toString();
              final label = (rows[i]['doc_label'] ?? '').toString();
              final desc = (rows[i]['description'] ?? '').toString();
              final mandatory = rows[i]['is_mandatory'] == true;
              final up = _uploadedDocs[code];
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(11), border: Border.all(color: WebsiteColors.border)),
                child: Row(
                  children: [
                    CircleAvatar(radius: 13, backgroundColor: WebsiteColors.softBlueBg, child: Text('${i + 1}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: WebsiteColors.primaryBlue))),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5))),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(color: mandatory ? const Color(0xFFFEE2E2) : const Color(0xFFE0F2FE), borderRadius: BorderRadius.circular(999)),
                                child: Text(mandatory ? 'Mandatory' : 'Optional', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: mandatory ? const Color(0xFFB91C1C) : WebsiteColors.primaryBlue)),
                              ),
                            ],
                          ),
                          if (desc.isNotEmpty) Text(desc, style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                          if (up != null) Text('Uploaded: ${up['file_name']}', style: const TextStyle(fontSize: 12, color: WebsiteColors.emerald, fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                    if (up != null)
                      IconButton(
                        tooltip: 'Remove',
                        icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                        onPressed: () => setState(() => _uploadedDocs.remove(code)),
                      ),
                    OutlinedButton.icon(
                      onPressed: () => _pickAndUploadDoc(code, label),
                      icon: const Icon(Icons.upload_file_rounded, size: 16),
                      label: Text(up != null ? 'Replace' : 'Choose File'),
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildStep6Additional() {
    const interests = ['Music', 'Dance', 'Art & Craft', 'Drama', 'Sports', 'Debate', 'Quiz', 'Writing'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _BandHeader(icon: Icons.favorite_outline_rounded, title: 'Health Information'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Any medical condition / allergies?'),
          value: _hasMedicalCondition,
          onChanged: (v) => setState(() => _hasMedicalCondition = v),
        ),
        if (_hasMedicalCondition) _tf(_medicalDetails, 'Please provide medical / allergy details'),
        const _BandHeader(icon: Icons.star_outline_rounded, title: 'Interests & Activities'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: interests
              .map((i) => FilterChip(label: Text(i), selected: _cocurricular.contains(i), onSelected: (sel) => setState(() => sel ? _cocurricular.add(i) : _cocurricular.remove(i))))
              .toList(),
        ),
        const SizedBox(height: 12),
        _twoCol(_tf(_sportsPref, 'Sports Preference (if any)'), _tf(_hobbies, 'Other Interests / Hobbies')),
        const _BandHeader(icon: Icons.notes_rounded, title: 'Additional Remarks (Optional)'),
        TextField(controller: _remarks, maxLines: 3, maxLength: 500, decoration: const InputDecoration(hintText: 'Any additional information for the admissions team...', border: OutlineInputBorder())),
      ],
    );
  }

  Widget _buildStep7Review() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(color: const Color(0xFFECFDF5), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFF6EE7B7))),
          child: const Row(
            children: [
              Icon(Icons.check_circle_rounded, color: WebsiteColors.emerald, size: 19),
              SizedBox(width: 10),
              Expanded(child: Text('Your application is almost complete! Review every section below before submitting.', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF065F46)))),
            ],
          ),
        ),
        _BandHeader(
          icon: Icons.badge_outlined,
          title: 'Application Summary',
          trailing: Text('Class: $_applyingGrade • $_session', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue)),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
          child: Row(
            children: [
              Container(
                width: 68,
                height: 78,
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(9), border: Border.all(color: WebsiteColors.border)),
                child: _photoPicked?.bytes != null
                    ? ClipRRect(borderRadius: BorderRadius.circular(9), child: Image.memory(_photoPicked!.bytes!, fit: BoxFit.cover))
                    : const Icon(Icons.person_rounded, size: 36, color: WebsiteColors.textMuted),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Wrap(
                  spacing: 24,
                  runSpacing: 8,
                  children: [
                    _miniKv('Student Name', _fullName.text),
                    _miniKv('Date of Birth', '${_dob.text} (${_computedAgeAsOnApril()})'),
                    _miniKv('Gender / Category', '$_gender • $_category'),
                    _miniKv("Father's Name", _fatherName.text),
                    _miniKv("Mother's Name", _motherName.text),
                    _miniKv('Contact', _fatherPhone.text),
                  ],
                ),
              ),
            ],
          ),
        ),
        _reviewSection('1. Student Information', 0, ['Name: ${_fullName.text}', 'Applying Class: $_applyingGrade ($_session) • DOB: ${_dob.text} • Blood Group: $_bloodGroup']),
        _reviewSection('2. Parent / Guardian Details', 1, ["Father: ${_fatherName.text} (${_fatherPhone.text})", "Mother: ${_motherName.text} (${_motherPhone.text})"]),
        _reviewSection('3. Address Information', 2, ['Permanent: ${_permAddress.text}, ${_permCity.text}, ${_permState.text} - ${_permPin.text}']),
        _reviewSection('4. Academic Information', 3, ['Previous School: ${_prevSchool.text} (${_prevBoard.text}) • Percentage: ${_marksPercent.toStringAsFixed(2)}%']),
        _reviewSection('5. Documents Upload', 4, [if (_uploadedDocs.isEmpty) 'No documents uploaded yet' else '${_uploadedDocs.length} Document(s): ${_uploadedDocs.keys.join(", ")}']),
        _reviewSection('6. Additional Information', 5, ['Interests: ${_cocurricular.join(", ")} • Transport: ${_transportRequired ? "Yes" : "No"}']),
        const _BandHeader(icon: Icons.verified_user_outlined, title: 'Applicant Declaration'),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'I hereby declare that all the information provided in this application is true, complete and correct to the best of my knowledge.',
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
          ),
          value: _declarationAccepted,
          onChanged: (v) => setState(() => _declarationAccepted = v ?? false),
        ),
      ],
    );
  }

  Widget _miniKv(String k, String v) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(k, style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
        Text(v.isNotEmpty ? v : '—', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
      ],
    );
  }

  Widget _reviewSection(String title, int targetStep, List<String> lines) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11), side: const BorderSide(color: WebsiteColors.border)),
      child: ExpansionTile(
        initiallyExpanded: true,
        title: Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
        trailing: TextButton.icon(onPressed: () => setState(() => _step = targetStep), icon: const Icon(Icons.edit_outlined, size: 15), label: const Text('Edit')),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: lines.map((l) => Text(l, style: const TextStyle(fontSize: 12.8, color: WebsiteColors.textMuted))).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tf(TextEditingController c, String label) {
    final isReq = label.trim().endsWith('*');
    final cleanLabel = isReq ? label.trim().substring(0, label.trim().length - 1).trim() : label.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 11),
      child: WebsiteLabeledField(
        label: cleanLabel,
        required: isReq,
        child: TextField(
          controller: c,
          decoration: InputDecoration(hintText: 'Enter ${cleanLabel.toLowerCase()}'),
        ),
      ),
    );
  }

  Widget _twoCol(Widget a, Widget b) {
    return WebsiteFormPair(left: a, right: b, breakpoint: 780, spacing: 11);
  }

  Widget _threeCol(Widget a, Widget b, Widget d) {
    return WebsiteFormTriple(first: a, second: b, third: d, breakpoint: 920, spacing: 10);
  }
}

class _WizardProgressRailCard extends StatelessWidget {
  final int step;
  final String? appNumber;
  final String applyingGrade;
  final String session;
  final String studentName;
  final String fatherName;
  final String motherName;

  const _WizardProgressRailCard({
    required this.step,
    required this.appNumber,
    required this.applyingGrade,
    required this.session,
    required this.studentName,
    required this.fatherName,
    required this.motherName,
  });

  @override
  Widget build(BuildContext context) {
    final pct = (((step + 1) / 7) * 100).round();
    return Column(
      children: [
        _WhiteSectionCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text('Application Progress', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                  ),
                  const SizedBox(width: 8),
                  Text('Step ${step + 1} of 7', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: WebsiteColors.textMuted)),
                ],
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(value: (step + 1) / 7, minHeight: 8, borderRadius: BorderRadius.circular(999)),
              const SizedBox(height: 6),
              Text('$pct% Completed', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue)),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _WhiteSectionCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Application Summary', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
              const Divider(height: 18, color: WebsiteColors.border),
              _row('Academic Session', session),
              _row('Applying for Class', applyingGrade),
              if (studentName.isNotEmpty) _row('Student Name', studentName),
              if (fatherName.isNotEmpty) _row("Father's Name", fatherName),
              if (motherName.isNotEmpty) _row("Mother's Name", motherName),
              if (appNumber != null) _row('Draft ID', appNumber!),
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(child: Text(k, style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted))),
          const SizedBox(width: 8),
          Flexible(child: Text(v, textAlign: TextAlign.right, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
        ],
      ),
    );
  }
}

/// Application Submitted Success Screen matching `Greenwood Admission Application Submitted.png`
class InstituteAdmissionSuccessScreen extends ConsumerWidget {
  final String appNumber;
  final String trackingToken;

  const InstituteAdmissionSuccessScreen({
    super.key,
    required this.appNumber,
    required this.trackingToken,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final displayApp = appNumber.isNotEmpty ? appNumber : 'ADM2026-000001';
    return InstituteSubpageFrame(
      slug: 'admissions/apply',
      fallbackTitle: 'Online Admission Application',
      fallbackSubtitle: 'Your admission application has been submitted successfully.',
      fallbackHeroIcon: Icons.fact_check_rounded,
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Admissions', '/admissions'),
        WebsiteBreadcrumbItem('Application Submitted'),
      ],
      showLeftSidebar: false,
      showRightRail: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _WhiteSectionCard(
            child: Column(
              children: [
                const Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 14,
                  runSpacing: 12,
                  children: [
                    CircleAvatar(radius: 26, backgroundColor: WebsiteColors.emerald, child: Icon(Icons.check_rounded, color: Colors.white, size: 32)),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Application Submitted Successfully!', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                        Text('Your admission application has been received by our admissions office.', style: TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted)),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.primaryBlue.withValues(alpha: 0.25))),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      const Text('Your Application Number  |  ', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue)),
                      Text(displayApp, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                      IconButton(
                        tooltip: 'Copy Application Number',
                        icon: const Icon(Icons.copy_rounded, size: 18, color: WebsiteColors.primaryBlue),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: displayApp));
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Copied $displayApp')));
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Builder(
            builder: (context) {
              final maxW = WebsiteAvailableWidth.of(context);
              final nextSteps = _WhiteSectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('What Happens Next?', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                    const SizedBox(height: 14),
                    for (final s in const [
                      ('Application Submitted', 'Your application has been received.', true),
                      ('Application Review', 'Admissions team will verify your details & documents within 3–5 days.', false),
                      ('Interaction / Assessment', 'You will be notified via SMS & email.', false),
                      ('Admission Decision', 'Selection status will be published on your portal.', false),
                      ('Fee & Enrollment', 'Complete fee payment to secure seat.', false),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CircleAvatar(
                              radius: 12,
                              backgroundColor: s.$3 ? WebsiteColors.emerald : WebsiteColors.softBlueBg,
                              child: Icon(s.$3 ? Icons.check : Icons.circle, size: 12, color: s.$3 ? Colors.white : WebsiteColors.primaryBlue),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(s.$1, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                                  Text(s.$2, style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              );

              final actions = Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  ElevatedButton.icon(
                    onPressed: () => openWebsiteDocumentUrl(context, '/api/v1/public/admission-applications/$displayApp/acknowledgement.pdf?token=${Uri.encodeComponent(trackingToken)}'),
                    icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
                    label: const Text('Download Application (PDF)'),
                    style: ElevatedButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15)),
                  ),
                  ElevatedButton.icon(
                    onPressed: () => context.go('/admissions/track?app=$displayApp&token=${Uri.encodeComponent(trackingToken)}'),
                    icon: const Icon(Icons.track_changes_rounded, size: 17),
                    label: const Text('Track Application Status'),
                    style: ElevatedButton.styleFrom(backgroundColor: WebsiteColors.navyDark, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15)),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => context.go('/'),
                    icon: const Icon(Icons.home_outlined, size: 17),
                    label: const Text('Back to Home'),
                  ),
                ],
              );

              if (maxW >= 700) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 6,
                          child: Column(
                            children: [
                              _WhiteSectionCard(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Application Details', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                    const Divider(height: 18, color: WebsiteColors.border),
                                    Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        WebsiteMediaImage(
                                          url: '',
                                          width: 82,
                                          height: 92,
                                          borderRadius: BorderRadius.circular(11),
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text('Application No: $displayApp', style: const TextStyle(fontWeight: FontWeight.w800, color: WebsiteColors.primaryBlue)),
                                              const SizedBox(height: 6),
                                              const Text('Admission Type: New Admission', style: TextStyle(fontSize: 12.5, color: WebsiteColors.textDark)),
                                              const SizedBox(height: 4),
                                              const Chip(
                                                label: Text('Under Review', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF92400E))),
                                                backgroundColor: Color(0xFFFEF3C7),
                                                visualDensity: VisualDensity.compact,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 14),
                              const _WhiteSectionCard(
                                color: Color(0xFFF8FAFF),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Important Information', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                    SizedBox(height: 8),
                                    Text('• Confirmation SMS and email have been sent with your application number.', style: TextStyle(fontSize: 12.5, height: 1.5)),
                                    Text('• Review and document verification normally completes within 3–5 working days.', style: TextStyle(fontSize: 12.5, height: 1.5)),
                                    Text('• You can track status anytime using your application number or email.', style: TextStyle(fontSize: 12.5, height: 1.5)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(flex: 5, child: nextSteps),
                      ],
                    ),
                    const SizedBox(height: 16),
                    actions,
                  ],
                );
              }
              return Column(children: [nextSteps, const SizedBox(height: 16), actions]);
            },
          ),
        ],
      ),
    );
  }
}

/// Application Tracking Dashboard (`/admissions/track`) matching all 4 Track / Offer mockups
class InstituteAdmissionTrackScreen extends ConsumerStatefulWidget {
  const InstituteAdmissionTrackScreen({super.key});

  @override
  ConsumerState<InstituteAdmissionTrackScreen> createState() => _InstituteAdmissionTrackScreenState();
}

class _InstituteAdmissionTrackScreenState extends ConsumerState<InstituteAdmissionTrackScreen> {
  final _appCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _dobCtrl = TextEditingController();
  bool _byEmailDob = true;
  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _bundle;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final qp = Uri.base.queryParameters;
    if (_appCtrl.text.isEmpty && (qp['app'] ?? '').isNotEmpty) {
      _appCtrl.text = qp['app']!;
    }
    if (_tokenCtrl.text.isEmpty && (qp['token'] ?? '').isNotEmpty) {
      _tokenCtrl.text = qp['token']!;
      _byEmailDob = false;
    }
  }

  @override
  void dispose() {
    for (final c in [_appCtrl, _tokenCtrl, _emailCtrl, _dobCtrl]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _lookup() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final host = TenantDomainService.instance.activeHost;
      final res = await ApiService().post(
        '/v1/public/application-tracking${host.isNotEmpty ? '?host=$host' : ''}',
        {
          'application_number': _appCtrl.text.trim(),
          if (!_byEmailDob) 'tracking_token': _tokenCtrl.text.trim(),
          if (_byEmailDob) 'email': _emailCtrl.text.trim(),
          if (_byEmailDob) 'dob': _dobCtrl.text.trim(),
        },
      );
      if (res['success'] == true && res['data'] is Map) {
        setState(() => _bundle = Map<String, dynamic>.from(res['data'] as Map));
      } else {
        setState(() => _error = 'Application could not be verified.');
      }
    } catch (e) {
      setState(() => _error = 'Verification failed: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = _bundle?['application'] is Map ? Map<String, dynamic>.from(_bundle!['application'] as Map) : null;
    final docs = (_bundle?['documents'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final timeline = (_bundle?['timeline'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final offer = _bundle?['offer'] is Map ? Map<String, dynamic>.from(_bundle!['offer'] as Map) : null;
    final instName = (ref.watch(instituteWebsiteProvider).valueOrNull?.displayBrandName ?? 'Campus Admissions').trim();
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isWide = screenWidth >= 1120;

    return InstituteSubpageFrame(
      slug: 'admissions/track',
      fallbackTitle: 'Track Application Status',
      fallbackSubtitle: 'Check the real-time status of your admission application.',
      fallbackHeroIcon: Icons.search_rounded,
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Admissions', '/admissions'),
        WebsiteBreadcrumbItem('Track Application'),
      ],
      showLeftSidebar: false,
      showRightRail: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _WhiteSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isWide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      _trackModeToggle(),
                      const SizedBox(width: 16),
                      Expanded(
                        child: WebsiteLabeledField(
                          label: 'Application Number',
                          required: true,
                          child: TextField(
                            controller: _appCtrl,
                            decoration: const InputDecoration(hintText: 'e.g. ADM2026-000348'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      if (_byEmailDob) ...[
                        Expanded(
                          child: WebsiteLabeledField(
                            label: 'Registered Email',
                            required: true,
                            child: TextField(
                              controller: _emailCtrl,
                              decoration: const InputDecoration(hintText: 'parent@example.com'),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 175,
                          child: WebsiteLabeledField(
                            label: 'DOB (YYYY-MM-DD)',
                            required: true,
                            child: TextField(
                              controller: _dobCtrl,
                              decoration: const InputDecoration(hintText: '2016-03-15'),
                            ),
                          ),
                        ),
                      ] else
                        Expanded(
                          flex: 2,
                          child: WebsiteLabeledField(
                            label: 'Tracking Token',
                            required: true,
                            child: TextField(
                              controller: _tokenCtrl,
                              decoration: const InputDecoration(hintText: 'Enter secure tracking token'),
                            ),
                          ),
                        ),
                      const SizedBox(width: 12),
                      SizedBox(
                        height: 46,
                        child: ElevatedButton.icon(
                          onPressed: _loading ? null : _lookup,
                          icon: const Icon(Icons.search_rounded, size: 18),
                          label: Text(_loading ? 'Checking...' : 'Track Application', style: const TextStyle(fontWeight: FontWeight.w700)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: WebsiteColors.primaryBlue,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 22),
                          ),
                        ),
                      ),
                    ],
                  )
                else ...[
                  _trackModeToggle(),
                  const SizedBox(height: 14),
                  WebsiteLabeledField(
                    label: 'Application Number',
                    required: true,
                    child: TextField(
                      controller: _appCtrl,
                      decoration: const InputDecoration(hintText: 'e.g. ADM2026-000348'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (_byEmailDob) ...[
                    WebsiteFormPair(
                      left: WebsiteLabeledField(
                        label: 'Registered Email',
                        required: true,
                        child: TextField(
                          controller: _emailCtrl,
                          decoration: const InputDecoration(hintText: 'parent@example.com'),
                        ),
                      ),
                      right: WebsiteLabeledField(
                        label: 'DOB (YYYY-MM-DD)',
                        required: true,
                        child: TextField(
                          controller: _dobCtrl,
                          decoration: const InputDecoration(hintText: '2016-03-15'),
                        ),
                      ),
                    ),
                  ] else
                    WebsiteLabeledField(
                      label: 'Tracking Token',
                      required: true,
                      child: TextField(
                        controller: _tokenCtrl,
                        decoration: const InputDecoration(hintText: 'Enter secure tracking token'),
                      ),
                    ),
                  const SizedBox(height: 14),
                  SizedBox(
                    height: 46,
                    child: ElevatedButton.icon(
                      onPressed: _loading ? null : _lookup,
                      icon: const Icon(Icons.search_rounded, size: 18),
                      label: Text(_loading ? 'Checking...' : 'Track Application', style: const TextStyle(fontWeight: FontWeight.w700)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: WebsiteColors.primaryBlue,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(9), border: Border.all(color: const Color(0xFFFECACA))),
                    child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w600, fontSize: 12.5)),
                  ),
                ],
              ],
            ),
          ),
          if (app == null) ...[
            const SizedBox(height: 16),
            _WhiteSectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.timeline_rounded, color: WebsiteColors.primaryBlue, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('Admission Evaluation Workflow ($instName)', style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                      ),
                      TextButton.icon(
                        onPressed: () => context.go('/admissions/apply'),
                        icon: const Icon(Icons.edit_document, size: 15),
                        label: const Text('New Application'),
                      ),
                    ],
                  ),
                  const Divider(height: 22, color: WebsiteColors.border),
                  const _TrackerProgressBar(activeStep: 0),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(11), border: Border.all(color: const Color(0xFFBFDBFE))),
                    child: isWide
                        ? Row(
                            children: [
                              const Icon(Icons.info_outline_rounded, color: WebsiteColors.primaryBlue, size: 20),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Text(
                                  'Enter your Application Number along with your Registered Email & Date of Birth (or Tracking Token from your confirmation email) above to view real-time document verification, interview schedule, and fee payment status.',
                                  style: TextStyle(fontSize: 12.5, color: WebsiteColors.navyDark, height: 1.45),
                                ),
                              ),
                              const SizedBox(width: 12),
                              OutlinedButton(
                                onPressed: () => context.go('/admissions/contact'),
                                child: const Text('Need Help?'),
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(Icons.info_outline_rounded, color: WebsiteColors.primaryBlue, size: 20),
                                  SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Enter your Application Number along with your Registered Email & Date of Birth (or Tracking Token from your confirmation email) above to view real-time document verification, interview schedule, and fee payment status.',
                                      style: TextStyle(fontSize: 12.5, color: WebsiteColors.navyDark, height: 1.45),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              OutlinedButton(
                                onPressed: () => context.go('/admissions/contact'),
                                child: const Text('Need Help?'),
                              ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ],
          if (app != null) ...[
            const SizedBox(height: 16),
            _WhiteSectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.assignment_turned_in_outlined, color: WebsiteColors.primaryBlue, size: 19),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('Application Status', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                      OutlinedButton.icon(
                        onPressed: _loading ? null : _lookup,
                        icon: const Icon(Icons.refresh_rounded, size: 15),
                        label: const Text('Refresh', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  const Divider(height: 22, color: WebsiteColors.border),
                  Builder(
                    builder: (_) {
                      final photo = WebsiteMediaImage(
                        url: (app['student_photo_url'] ?? '').toString(),
                        width: 82,
                        height: 92,
                        borderRadius: BorderRadius.circular(11),
                      );
                      final info = Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${app['applicant_full_name'] ?? ''}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                          const SizedBox(height: 4),
                          Text('Applying for: ${app['applying_grade'] ?? ''}  •  Session: ${app['academic_session'] ?? ''}', style: const TextStyle(fontSize: 13, color: WebsiteColors.textMuted)),
                          const SizedBox(height: 3),
                          Text('Application No: ${app['application_number']}  •  ${app['applicant_email'] ?? ''}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue)),
                        ],
                      );
                      final statusBadge = Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(color: const Color(0xFFF0FDF4), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFBBF7D0))),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Current Status', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: WebsiteColors.textMuted)),
                            const SizedBox(height: 3),
                            Text(
                              (app['status'] ?? 'submitted').toString().replaceAll('_', ' ').toUpperCase(),
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Color(0xFF166534)),
                            ),
                          ],
                        ),
                      );
                      if (screenWidth >= 700) {
                        return Row(
                          children: [
                            photo,
                            const SizedBox(width: 16),
                            Expanded(child: info),
                            const SizedBox(width: 14),
                            statusBadge,
                          ],
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, crossAxisAlignment: CrossAxisAlignment.start, children: [photo, statusBadge]),
                          const SizedBox(height: 12),
                          info,
                        ],
                      );
                    },
                  ),
                  const Divider(height: 28, color: WebsiteColors.border),
                  _TrackerProgressBar(activeStep: _statusStepIndex((app['status'] ?? '').toString())),
                ],
              ),
            ),
            if (offer != null) ...[
              const SizedBox(height: 16),
              _WhiteSectionCard(
                child: Builder(
                  builder: (_) {
                    final offerBox = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Admission Offer & Fee Breakdown', style: TextStyle(fontSize: 17.5, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                        const SizedBox(height: 6),
                        Text('Offer Code: ${offer['offer_code'] ?? ''}  •  Class: ${offer['offered_grade'] ?? app['applying_grade']}', style: const TextStyle(fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue)),
                        const SizedBox(height: 10),
                        Text('Total Payable Admission Fee: ₹${offer['total_payable'] ?? offer['admission_fee_due'] ?? 75000}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF166534))),
                      ],
                    );
                    final payBtn = ElevatedButton.icon(
                      onPressed: () => context.go(
                        '/admissions/pay?app=${app['application_number']}&amount=${offer['total_payable'] ?? offer['admission_fee_due'] ?? 75000}&token=${Uri.encodeComponent(_tokenCtrl.text.trim())}',
                      ),
                      icon: const Icon(Icons.credit_card_rounded, size: 18),
                      label: const Text('Pay Admission Fee Online'),
                      style: ElevatedButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16)),
                    );
                    if (screenWidth >= 680) {
                      return Row(children: [Expanded(child: offerBox), const SizedBox(width: 16), payBtn]);
                    }
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [offerBox, const SizedBox(height: 12), payBtn]);
                  },
                ),
              ),
            ],
            const SizedBox(height: 16),
            Builder(
              builder: (_) {
                final docsCard = _WhiteSectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Document Verification', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                      const Divider(height: 20),
                      for (final d in docs)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              Expanded(child: Text((d['doc_label'] ?? '').toString(), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                              Chip(
                                label: Text((d['verification_status'] ?? 'verified').toString().toUpperCase(), style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800)),
                                backgroundColor: const Color(0xFFDCFCE7),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                );

                final activityCard = _WhiteSectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Application Activity', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                      const Divider(height: 20),
                      for (final t in timeline)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.check_circle_rounded, size: 17, color: WebsiteColors.emerald),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text((t['title'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                                    Text((t['description'] ?? '').toString(), style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                );

                final quickActionsCard = _WhiteSectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Quick Actions', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                      const Divider(height: 20),
                      OutlinedButton.icon(
                        onPressed: () => openWebsiteDocumentUrl(context, '/api/v1/public/admission-applications/${app['application_number']}/acknowledgement.pdf?token=${Uri.encodeComponent(_tokenCtrl.text.trim())}'),
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Download Application (PDF)'),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () => context.go('/admissions/contact'),
                        icon: const Icon(Icons.support_agent_rounded, size: 16),
                        label: const Text('Contact Admissions Office'),
                      ),
                    ],
                  ),
                );

                if (screenWidth >= 1040) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 4, child: docsCard),
                      const SizedBox(width: 14),
                      Expanded(flex: 5, child: activityCard),
                      const SizedBox(width: 14),
                      Expanded(flex: 3, child: quickActionsCard),
                    ],
                  );
                }
                return Column(children: [docsCard, const SizedBox(height: 14), activityCard, const SizedBox(height: 14), quickActionsCard]);
              },
            ),
          ],
        ],
      ),
    );
  }

  int _statusStepIndex(String status) {
    final s = status.toLowerCase();
    if (s.contains('enroll') || s.contains('paid')) return 5;
    if (s.contains('offer') || s.contains('select') || s.contains('decision')) return 4;
    if (s.contains('assess') || s.contains('inter')) return 3;
    if (s.contains('review') || s.contains('verif')) return 2;
    return 1;
  }

  Widget _trackModeToggle() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: WebsiteColors.pageBg,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: WebsiteColors.border),
      ),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          _modePill('Email & DOB', Icons.mail_outline_rounded, _byEmailDob, () => setState(() => _byEmailDob = true)),
          _modePill('Tracking Token', Icons.vpn_key_outlined, !_byEmailDob, () => setState(() => _byEmailDob = false)),
        ],
      ),
    );
  }

  Widget _modePill(String label, IconData icon, bool selected, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? WebsiteColors.primaryBlue : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: selected ? Colors.white : WebsiteColors.primaryBlue),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: selected ? Colors.white : WebsiteColors.navyDark)),
          ],
        ),
      ),
    );
  }
}

class _TrackerProgressBar extends StatelessWidget {
  final int activeStep;
  const _TrackerProgressBar({this.activeStep = 4});

  @override
  Widget build(BuildContext context) {
    final nodes = [
      ('Application\nSubmitted', activeStep >= 1 ? 'Completed' : 'Pending', activeStep >= 1),
      ('Application\nReview', activeStep >= 2 ? 'Completed' : (activeStep == 1 ? 'In Review' : 'Pending'), activeStep >= 2),
      ('Interaction /\nAssessment', activeStep >= 3 ? 'Completed' : (activeStep == 2 ? 'Scheduled' : 'Pending'), activeStep >= 3),
      ('Admission\nDecision', activeStep >= 4 ? 'Offered' : 'Pending', activeStep >= 4),
      ('Fee &\nEnrollment', activeStep >= 5 ? 'Enrolled' : (activeStep == 4 ? 'Action Needed' : 'Pending'), activeStep >= 5),
    ];
    final w = MediaQuery.sizeOf(context).width;
    final barWidth = w < 640 ? 520.0 : null;
    final content = Row(
      children: [
        for (int i = 0; i < nodes.length; i++) ...[
          Expanded(
            child: Column(
              children: [
                CircleAvatar(
                  radius: 17,
                  backgroundColor: nodes[i].$3
                      ? WebsiteColors.emerald
                      : (i == activeStep ? WebsiteColors.primaryBlue : const Color(0xFFE2E8F0)),
                  child: Icon(
                    nodes[i].$3 ? Icons.check_rounded : (i == 4 ? Icons.credit_card_rounded : Icons.schedule_rounded),
                    size: 17,
                    color: nodes[i].$3 || i == activeStep ? Colors.white : WebsiteColors.textMuted,
                  ),
                ),
                const SizedBox(height: 6),
                Text(nodes[i].$1, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                Text(
                  nodes[i].$2,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: nodes[i].$3 ? WebsiteColors.emerald : (i == activeStep ? WebsiteColors.primaryBlue : WebsiteColors.textMuted),
                  ),
                ),
              ],
            ),
          ),
          if (i < nodes.length - 1)
            Expanded(child: Container(height: 3, color: nodes[i].$3 ? WebsiteColors.emerald : WebsiteColors.border)),
        ],
      ],
    );
    if (barWidth != null) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(width: barWidth, child: content),
      );
    }
    return content;
  }
}

/// Pay Admission Fee (`/admissions/pay`) matching `Greenwood School Admission Fee Dashboard.png`
class InstituteAdmissionPayScreen extends ConsumerStatefulWidget {
  final String appNumber;
  final String trackingToken;
  final String amount;

  const InstituteAdmissionPayScreen({
    super.key,
    required this.appNumber,
    required this.trackingToken,
    required this.amount,
  });

  @override
  ConsumerState<InstituteAdmissionPayScreen> createState() => _InstituteAdmissionPayScreenState();
}

class _InstituteAdmissionPayScreenState extends ConsumerState<InstituteAdmissionPayScreen> {
  String _method = 'Credit / Debit Card';
  bool _processing = false;

  @override
  Widget build(BuildContext context) {
    final appNo = widget.appNumber.isNotEmpty ? widget.appNumber : 'ADM2026-000001';
    final amt = widget.amount.isNotEmpty ? widget.amount : '75000';

    return InstituteSubpageFrame(
      slug: 'admissions/pay',
      fallbackTitle: 'Pay Admission Fee',
      fallbackSubtitle: 'Complete the payment to confirm your admission and proceed with enrollment.',
      fallbackHeroIcon: Icons.credit_card_rounded,
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Admissions', '/admissions'),
        WebsiteBreadcrumbItem('Pay Admission Fee'),
      ],
      showLeftSidebar: false,
      showRightRail: false,
      child: Builder(
        builder: (context) {
          final payW = MediaQuery.sizeOf(context).width;
          final leftProfile = _WhiteSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Row(
                  children: [
                    Icon(Icons.assignment_ind_outlined, size: 18, color: WebsiteColors.primaryBlue),
                    SizedBox(width: 7),
                    Expanded(child: Text('Application Details', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                  ],
                ),
                const Divider(height: 20, color: WebsiteColors.border),
                Center(
                  child: WebsiteMediaImage(
                    url: '',
                    width: 96,
                    height: 104,
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
                const SizedBox(height: 14),
                const Text('Application No.', style: TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                const SizedBox(height: 2),
                Text(appNo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: WebsiteColors.primaryBlue)),
                const SizedBox(height: 8),
                _payMetaRow('Academic Session', '2026 – 27'),
                const SizedBox(height: 6),
                const Center(
                  child: Chip(
                    label: Text('Admission Offered', style: TextStyle(color: Color(0xFF166534), fontWeight: FontWeight.w800, fontSize: 11.5)),
                    backgroundColor: Color(0xFFDCFCE7),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
          );

          final centerPay = _WhiteSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Fee Payment', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                const SizedBox(height: 4),
                const Text('Review the fee details, choose a payment method and pay securely.', style: TextStyle(fontSize: 13, color: WebsiteColors.textMuted)),
                const _BandHeader(icon: Icons.receipt_long_rounded, title: 'Fee Details'),
                Container(
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: WebsiteColors.border)),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      Container(
                        color: WebsiteColors.pageBg,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Particulars', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            Text('Amount (₹)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                          ],
                        ),
                      ),
                      const Divider(height: 1, color: WebsiteColors.border),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        child: Builder(
                          builder: (_) {
                            final totalVal = int.tryParse(amt.replaceAll(RegExp(r'[^0-9]'), '')) ?? 75000;
                            final caution = totalVal >= 20000 ? 10000 : 0;
                            final annual = totalVal >= 35000 ? 15000 : 0;
                            final admission = (totalVal - caution - annual).clamp(0, totalVal);
                            return Column(
                              children: [
                                _feeLine('Admission Fee (One Time) & Registration', admission.toString()),
                                if (caution > 0) ...[const SizedBox(height: 8), _feeLine('Caution Money (Refundable)', caution.toString())],
                                if (annual > 0) ...[const SizedBox(height: 8), _feeLine('Annual Academic Charges', annual.toString())],
                              ],
                            );
                          },
                        ),
                      ),
                      Container(
                        color: WebsiteColors.softBlueBg,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Expanded(child: Text('Total Payable Now', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                            Text('₹ $amt', style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w900, color: WebsiteColors.primaryBlue)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                const _BandHeader(icon: Icons.account_balance_wallet_outlined, title: 'Select Payment Method'),
                WebsiteResponsiveGrid(
                  desktopCols: 4,
                  tabletCols: 2,
                  mobileCols: 2,
                  desktopBreakpoint: 560,
                  tabletBreakpoint: 300,
                  spacing: 10,
                  runSpacing: 10,
                  itemCount: 4,
                  itemBuilder: (_, idx) {
                    const methods = [
                      ('Credit / Debit Card', 'Visa, Mastercard, RuPay', Icons.credit_card_rounded),
                      ('UPI', 'Google Pay, PhonePe, Paytm', Icons.qr_code_2_rounded),
                      ('Net Banking', 'All major banks supported', Icons.account_balance_rounded),
                      ('Wallet', 'Paytm, Amazon Pay', Icons.account_balance_wallet_rounded),
                    ];
                    final m = methods[idx];
                    final sel = _method == m.$1;
                    return InkWell(
                      onTap: () => setState(() => _method = m.$1),
                      borderRadius: BorderRadius.circular(11),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 112),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                        decoration: BoxDecoration(
                          color: sel ? WebsiteColors.softBlueBg : Colors.white,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: sel ? WebsiteColors.primaryBlue : WebsiteColors.border, width: sel ? 2 : 1),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(m.$3, color: WebsiteColors.primaryBlue, size: 22),
                            const SizedBox(height: 6),
                            Text(m.$1, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 3),
                            Text(m.$2, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.5, color: WebsiteColors.textMuted, height: 1.25)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(color: const Color(0xFFF0FDF4), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFBBF7D0))),
                  child: const Wrap(
                    spacing: 14,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.verified_user_rounded, size: 15, color: WebsiteColors.emerald), SizedBox(width: 5), Text('Payment Security', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800))]),
                      Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.check_circle, size: 14, color: WebsiteColors.emerald), SizedBox(width: 4), Text('256-bit SSL Encryption', style: TextStyle(fontSize: 11.5))]),
                      Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.check_circle, size: 14, color: WebsiteColors.emerald), SizedBox(width: 4), Text('PCI-DSS Compliant', style: TextStyle(fontSize: 11.5))]),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    runAlignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      OutlinedButton.icon(onPressed: () => context.go('/admissions/track?app=$appNo'), icon: const Icon(Icons.chevron_left_rounded), label: const Text('Back to Application')),
                      ElevatedButton.icon(
                        onPressed: _processing
                            ? null
                            : () async {
                                setState(() => _processing = true);
                                try {
                                  final host = TenantDomainService.instance.activeHost;
                                  final res = await ApiService().post(
                                    '/v1/public/admission-payments/initiate${host.isNotEmpty ? '?host=$host' : ''}',
                                    {
                                      'application_number': appNo,
                                      'tracking_token': widget.trackingToken,
                                      'payment_method': _method.toLowerCase(),
                                      'idempotency_key': '${appNo}_${DateTime.now().minute}',
                                    },
                                  );
                                  final orderId = (res['gateway_order_id'] ?? res['data']?['gateway_order_id'] ?? '').toString();
                                  if (orderId.isEmpty) {
                                    throw Exception('Gateway did not return an order reference.');
                                  }
                                  if (!context.mounted) return;
                                  setState(() => _processing = false);
                                  context.go('/admissions/payment-success?app=$appNo&amount=$amt&order=$orderId&method=${Uri.encodeComponent(_method)}');
                                } catch (e) {
                                  if (!context.mounted) return;
                                  setState(() => _processing = false);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Payment initiation failed: $e'), backgroundColor: Colors.redAccent),
                                  );
                                }
                              },
                        icon: const Icon(Icons.lock_rounded, size: 17),
                        label: Text(_processing ? 'Connecting...' : 'Pay Now  ₹$amt'),
                        style: ElevatedButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 16)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );

          final rightSummary = Column(
            children: [
              _WhiteSectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.receipt_outlined, size: 18, color: WebsiteColors.primaryBlue),
                        SizedBox(width: 7),
                        Expanded(child: Text('Payment Summary', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                      ],
                    ),
                    const Divider(height: 18, color: WebsiteColors.border),
                    _feeLine('Total Fee Amount', '₹ $amt'),
                    const SizedBox(height: 8),
                    _feeLine('Convenience Fee', '₹ 0'),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(9)),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(child: Text('Amount Payable', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                          const SizedBox(width: 6),
                          Text('₹ $amt', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: WebsiteColors.primaryBlue)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              const _WhiteSectionCard(
                color: Color(0xFFFFFBEB),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.info_rounded, size: 18, color: WebsiteColors.amber),
                        SizedBox(width: 7),
                        Expanded(child: Text('Important Information', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                      ],
                    ),
                    SizedBox(height: 10),
                    Text('• The admission will be confirmed only after successful payment verification.', style: TextStyle(fontSize: 12, height: 1.45)),
                    SizedBox(height: 5),
                    Text('• Caution money is refundable as per school policy at the time of withdrawal.', style: TextStyle(fontSize: 12, height: 1.45)),
                    SizedBox(height: 5),
                    Text('• A digital payment receipt is generated immediately upon payment.', style: TextStyle(fontSize: 12, height: 1.45)),
                  ],
                ),
              ),
            ],
          );

          if (payW >= 980) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 225, child: leftProfile),
                const SizedBox(width: 16),
                Expanded(child: centerPay),
                const SizedBox(width: 16),
                SizedBox(width: 265, child: rightSummary),
              ],
            );
          }
          if (payW >= 700) {
            return Column(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 220, child: leftProfile),
                    const SizedBox(width: 16),
                    Expanded(child: centerPay),
                  ],
                ),
                const SizedBox(height: 16),
                rightSummary,
              ],
            );
          }
          return Column(children: [leftProfile, const SizedBox(height: 14), centerPay, const SizedBox(height: 14), rightSummary]);
        },
      ),
    );
  }

  Widget _payMetaRow(String k, String v, {bool highlight = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(child: Text(k, style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted))),
          const SizedBox(width: 6),
          Flexible(child: Text(v, textAlign: TextAlign.right, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: highlight ? WebsiteColors.primaryBlue : WebsiteColors.navyDark))),
        ],
      ),
    );
  }

  Widget _feeLine(String label, String val) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textDark))),
        Text(val, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
      ],
    );
  }
}

/// Payment Successful Screen (`/admissions/payment-success`) matching `Greenwood School Payment Success Dashboard.png`
class InstituteAdmissionPaymentSuccessScreen extends ConsumerWidget {
  final String appNumber;
  final String orderId;
  final String amount;
  final String method;

  const InstituteAdmissionPaymentSuccessScreen({
    super.key,
    required this.appNumber,
    required this.orderId,
    required this.amount,
    required this.method,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appNo = appNumber.isNotEmpty ? appNumber : '—';
    final amt = amount.isNotEmpty ? amount : '0';
    final ord = orderId.isNotEmpty ? orderId : 'PENDING-VERIFICATION';

    return InstituteSubpageFrame(
      slug: 'admissions/payment-success',
      fallbackTitle: 'Payment Successful',
      fallbackSubtitle: 'Your admission fee payment has been recorded and is under gateway verification.',
      fallbackHeroIcon: Icons.verified_rounded,
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Admissions', '/admissions'),
        WebsiteBreadcrumbItem('Payment Successful'),
      ],
      showLeftSidebar: false,
      showRightRail: false,
      child: _WhiteSectionCard(
        child: Column(
          children: [
            const CircleAvatar(radius: 28, backgroundColor: WebsiteColors.emerald, child: Icon(Icons.check_rounded, color: Colors.white, size: 34)),
            const SizedBox(height: 10),
            const Text('Payment Checkout Recorded!', style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
            const SizedBox(height: 6),
            const Text('Final enrollment unlocks automatically as soon as gateway settlement webhook is verified.', style: TextStyle(color: WebsiteColors.textMuted)),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(12)),
              child: Wrap(
                spacing: 32,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  _kv('Application No.', appNo),
                  _kv('Transaction ID', ord),
                  _kv('Amount Paid', '₹ $amt'),
                  _kv('Payment Method', method.isNotEmpty ? method : 'Online'),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                ElevatedButton.icon(
                  onPressed: () => context.go('/admissions/track?app=$appNo'),
                  icon: const Icon(Icons.track_changes_rounded, size: 17),
                  label: const Text('Track Application Status'),
                  style: ElevatedButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15)),
                ),
                OutlinedButton(
                  onPressed: () => context.go('/'),
                  child: const Text('Back to Home'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v) {
    return Column(
      children: [
        Text(k, style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
        const SizedBox(height: 2),
        Text(v, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
      ],
    );
  }
}
