import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/providers/public_website_config.dart';
import 'package:edu_shamiit_core/screens/contact_management/models/contact_models.dart';
import 'package:edu_shamiit_core/screens/contact_management/services/contact_api_service.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/widgets/public_brand_widgets.dart';
import 'package:edu_shamiit_core/widgets/public_drawer.dart';

class SharedContactUsScreen extends StatefulWidget {
  final String? systemName;
  final String? systemLogo;
  final String? illustrationUrl;
  final String? initialTrackRef;
  final bool previewMode;
  final Map<String, dynamic>? overrideConfig;
  final PublicWebsiteConfig? websiteConfig;

  const SharedContactUsScreen({
    super.key,
    this.systemName,
    this.systemLogo,
    this.illustrationUrl,
    this.initialTrackRef,
    this.previewMode = false,
    this.overrideConfig,
    this.websiteConfig,
  });

  @override
  State<SharedContactUsScreen> createState() => _SharedContactUsScreenState();
}

class _SharedContactUsScreenState extends State<SharedContactUsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _mobileController = TextEditingController();
  final _subjectController = TextEditingController();
  final _messageController = TextEditingController();

  // Track Enquiry controllers
  final _trackFormKey = GlobalKey<FormState>();
  final _trackRefController = TextEditingController();
  final _trackContactController = TextEditingController();
  final _trackOtpController = TextEditingController();

  bool _isLoadingMetadata = true;
  bool _isSubmitting = false;
  bool _isUploadingAttachment = false;
  bool _isDarkForm = false;
  bool _consentAccepted = true;
  bool _isTrackMode = false;
  bool _isTrackingLoading = false;
  bool _trackOtpSent = false;
  String? _trackMaskedDest;
  String _selectedLanguage = 'English';
  int _charCount = 0;

  String? _instituteId;
  Map<String, dynamic> _institution = {};
  Map<String, dynamic> _config = {};
  List<ContactLookupOption> _categories = [];
  List<ContactLookupOption> _dialCodes = [];
  List<ContactLookupOption> _departments = [];
  List<ContactCampusOption> _campuses = [];
  List<Map<String, dynamic>> _deptMappings = [];

  String? _selectedCategoryCode;
  String? _selectedDepartmentCode;
  String? _selectedCampusId;
  String _selectedCountryCode = '+91';

  final List<ContactAttachmentItem> _uploadedAttachments = [];
  Map<String, dynamic>? _submittedReceipt;
  Map<String, dynamic>? _duplicatePrompt;
  Map<String, dynamic>? _trackedResult;

  static const Map<String, Map<String, String>> _i18n = {
    'English': {
      'title': 'Contact Us',
      'subtitle': "Send us a message and our support desk will get back to you quickly.",
      'send_tab': 'Send Enquiry',
      'track_tab': 'Track Enquiry',
      'send_btn': 'Send Message',
      'ways': 'Other Ways to Reach Us',
      'office': 'Our Office Locations',
    },
    'Hindi': {
      'title': 'संपर्क करें',
      'subtitle': 'अपना संदेश भेजें, हमारी सहायता टीम शीघ्र उत्तर देगी।',
      'send_tab': 'संदेश भेजें',
      'track_tab': 'स्थिति जांचें',
      'send_btn': 'संदेश भेजें',
      'ways': 'संपर्क के अन्य माध्यम',
      'office': 'कार्यालय एवं परिसर',
    },
    'Spanish': {
      'title': 'Contáctenos',
      'subtitle': 'Envíenos su consulta y nuestro equipo responderá a la brevedad.',
      'send_tab': 'Enviar Consulta',
      'track_tab': 'Rastrear Consulta',
      'send_btn': 'Enviar Mensaje',
      'ways': 'Otras formas de contacto',
      'office': 'Nuestras Sedes',
    },
  };

  String _tr(String key) => _i18n[_selectedLanguage]?[key] ?? _i18n['English']![key]!;

  @override
  void initState() {
    super.initState();
    _messageController.addListener(() {
      if (mounted) setState(() => _charCount = _messageController.text.length);
    });
    if (widget.initialTrackRef != null && widget.initialTrackRef!.trim().isNotEmpty) {
      _isTrackMode = true;
      _trackRefController.text = widget.initialTrackRef!.trim();
    }
    _loadMetadata();
  }

  @override
  void didUpdateWidget(covariant SharedContactUsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.overrideConfig != null && widget.overrideConfig != oldWidget.overrideConfig) {
      setState(() {
        _config = Map<String, dynamic>.from(widget.overrideConfig!);
      });
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _mobileController.dispose();
    _subjectController.dispose();
    _messageController.dispose();
    _trackRefController.dispose();
    _trackContactController.dispose();
    _trackOtpController.dispose();
    super.dispose();
  }

  Future<void> _loadMetadata() async {
    try {
      final res = await ContactApiService.instance.fetchPublicMetadata();
      if (!mounted) return;
      final cats = (res['categories'] as List? ?? [])
          .whereType<Map>()
          .map((e) => ContactLookupOption.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final dials = (res['dial_codes'] as List? ?? [])
          .whereType<Map>()
          .map((e) => ContactLookupOption.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final depts = (res['departments'] as List? ?? [])
          .whereType<Map>()
          .map((e) => ContactLookupOption.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final camps = (res['campuses'] as List? ?? [])
          .whereType<Map>()
          .map((e) => ContactCampusOption.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final mappings = (res['department_mappings'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      setState(() {
        _instituteId = res['institute_id']?.toString();
        _institution = res['institution'] is Map ? Map<String, dynamic>.from(res['institution']) : {};
        _config = widget.overrideConfig != null
            ? Map<String, dynamic>.from(widget.overrideConfig!)
            : (res['config'] is Map ? Map<String, dynamic>.from(res['config']) : {});
        _categories = cats;
        _dialCodes = dials;
        _departments = depts;
        _campuses = camps;
        _deptMappings = mappings;
        if (_categories.isNotEmpty) {
          _selectedCategoryCode ??= _categories.first.code;
          _syncDepartmentForCategory(_selectedCategoryCode!);
        }
        if (_dialCodes.isNotEmpty) {
          _selectedCountryCode = _config['default_country_code']?.toString() ?? _dialCodes.first.code;
        }
        _isLoadingMetadata = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoadingMetadata = false);
    }
  }

  void _syncDepartmentForCategory(String categoryCode) {
    final match = _deptMappings.where((m) => (m['category_code']?.toString().toUpperCase() ?? '') == categoryCode.toUpperCase()).toList();
    if (match.isNotEmpty) {
      final deptCode = match.first['department_code']?.toString();
      if (deptCode != null && deptCode.isNotEmpty && _departments.any((d) => d.code == deptCode)) {
        _selectedDepartmentCode = deptCode;
      }
      if (_subjectController.text.trim().isEmpty && (match.first['subject_label']?.toString().isNotEmpty ?? false)) {
        _subjectController.text = match.first['subject_label'].toString();
      }
    }
  }

  Map<String, dynamic> get _effectiveConfig => widget.overrideConfig ?? _config;

  bool _fieldVisible(String key) {
    final fields = _effectiveConfig['fields'];
    if (fields is Map && fields[key] is Map) {
      return fields[key]['visible'] != false;
    }
    return true;
  }

  bool _fieldRequired(String key) {
    final fields = _effectiveConfig['fields'];
    if (fields is Map && fields[key] is Map) {
      return fields[key]['required'] == true;
    }
    return key == 'category';
  }

  String _fieldLabel(String key, String fallback) {
    final fields = _effectiveConfig['fields'];
    if (fields is Map && fields[key] is Map && (fields[key]['label']?.toString().trim().isNotEmpty ?? false)) {
      return fields[key]['label'].toString();
    }
    return fallback;
  }

  Future<void> _pickAndUploadAttachments() async {
    if (widget.previewMode) return;
    final maxCount = (_effectiveConfig['max_attachments_count'] as num?)?.toInt() ?? 5;
    if (_uploadedAttachments.length >= maxCount) {
      _showSnackBar('Maximum $maxCount attachments allowed per enquiry.', Colors.orange);
      return;
    }
    final allowed = (_effectiveConfig['allowed_extensions'] as List?)
            ?.map((e) => e.toString().toLowerCase())
            .toList() ??
        ['pdf', 'jpg', 'jpeg', 'png', 'doc', 'docx'];

    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      withData: true,
      type: FileType.custom,
      allowedExtensions: allowed,
    );
    if (result == null || result.files.isEmpty) return;

    setState(() => _isUploadingAttachment = true);
    try {
      for (final file in result.files) {
        if (_uploadedAttachments.length >= maxCount) break;
        final bytes = file.bytes;
        if (bytes == null) continue;
        final uploaded = await ContactApiService.instance.uploadPublicAttachment(
          bytes,
          file.name,
          instituteId: _instituteId,
        );
        if (mounted) {
          setState(() => _uploadedAttachments.add(uploaded));
        }
      }
    } catch (e) {
      if (mounted) _showSnackBar(e.toString().replaceFirst('Exception: ', ''), Colors.red);
    } finally {
      if (mounted) setState(() => _isUploadingAttachment = false);
    }
  }

  Future<void> _submitForm({bool allowDuplicate = false}) async {
    if (widget.previewMode) {
      _showSnackBar('Preview Mode — live submissions happen on the published /contact page.', Colors.indigo);
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    if (_fieldVisible('consent') && _fieldRequired('consent') && !_consentAccepted) {
      _showSnackBar('Please accept the privacy consent checkbox to proceed.', Colors.orange);
      return;
    }

    setState(() {
      _isSubmitting = true;
      _duplicatePrompt = null;
    });

    try {
      final selectedCat = _categories.where((c) => c.code == _selectedCategoryCode).firstOrNull;
      final subjectText = _subjectController.text.trim().isNotEmpty
          ? _subjectController.text.trim()
          : (selectedCat?.name ?? 'General Enquiry');

      final res = await ContactApiService.instance.submitPublicEnquiry({
        if (_instituteId != null) 'institute_id': _instituteId,
        if (_selectedCampusId != null && _selectedCampusId!.isNotEmpty) 'campus_id': _selectedCampusId,
        'full_name': _nameController.text.trim(),
        'email': _emailController.text.trim(),
        'country_code': _selectedCountryCode,
        if (_mobileController.text.trim().isNotEmpty) 'mobile_number': _mobileController.text.trim(),
        'category_code': _selectedCategoryCode ?? 'GENERAL',
        if (_selectedDepartmentCode != null) 'department_code': _selectedDepartmentCode,
        'subject': subjectText,
        'message': _messageController.text.trim(),
        'language_code': _selectedLanguage == 'Hindi' ? 'hi' : (_selectedLanguage == 'Spanish' ? 'es' : 'en'),
        'consent_accepted': _consentAccepted,
        'attachment_ids': _uploadedAttachments.map((a) => a.id).toList(),
        'allow_duplicate': allowDuplicate,
      });

      if (!mounted) return;
      if (res['success'] == true) {
        final data = Map<String, dynamic>.from(res['data'] as Map);
        setState(() {
          _submittedReceipt = data;
          _duplicatePrompt = null;
        });
        _showSnackBar('Enquiry submitted! Reference: ${data['reference_number']}', Colors.green);
      } else if (res['statusCode'] == 409) {
        setState(() {
          _duplicatePrompt = {'message': res['detail'] ?? 'Duplicate enquiry detected.'};
        });
      } else {
        _showSnackBar(res['detail']?.toString() ?? 'Failed to submit enquiry.', Colors.red);
      }
    } catch (e) {
      if (mounted) _showSnackBar('Network error while submitting enquiry: $e', Colors.red);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _requestTrackOtp() async {
    if (!_trackFormKey.currentState!.validate()) return;
    setState(() {
      _isTrackingLoading = true;
      _trackedResult = null;
    });
    try {
      final res = await ContactApiService.instance.requestTrackingOtp(
        _trackRefController.text.trim(),
        _trackContactController.text.trim(),
      );
      if (!mounted) return;
      if (res['otp_required'] == false) {
        setState(() {
          _trackedResult = res;
          _trackOtpSent = false;
        });
      } else {
        setState(() {
          _trackOtpSent = true;
          _trackMaskedDest = res['masked_destination']?.toString();
        });
        _showSnackBar(res['message']?.toString() ?? 'Verification OTP sent.', Colors.indigo);
      }
    } catch (e) {
      if (mounted) _showSnackBar(e.toString().replaceFirst('Exception: ', ''), Colors.red);
    } finally {
      if (mounted) setState(() => _isTrackingLoading = false);
    }
  }

  Future<void> _verifyTrackOtp() async {
    setState(() => _isTrackingLoading = true);
    try {
      final res = await ContactApiService.instance.verifyTrackingOtp(
        referenceNumber: _trackRefController.text.trim(),
        contactIdentifier: _trackContactController.text.trim(),
        otpCode: _trackOtpController.text.trim(),
      );
      if (!mounted) return;
      setState(() => _trackedResult = res);
    } catch (e) {
      if (mounted) _showSnackBar(e.toString().replaceFirst('Exception: ', ''), Colors.red);
    } finally {
      if (mounted) setState(() => _isTrackingLoading = false);
    }
  }

  void _resetForNewEnquiry() {
    _nameController.clear();
    _emailController.clear();
    _mobileController.clear();
    _subjectController.clear();
    _messageController.clear();
    setState(() {
      _uploadedAttachments.clear();
      _submittedReceipt = null;
      _duplicatePrompt = null;
      _isTrackMode = false;
    });
  }

  Future<void> _launchUri(String uriStr) async {
    final uri = Uri.tryParse(uriStr);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _showSnackBar(String message, Color backgroundColor) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: const TextStyle(fontWeight: FontWeight.w600)),
        backgroundColor: backgroundColor,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  String _firstNonEmpty(List<dynamic> candidates, String fallback) {
    for (final c in candidates) {
      final s = c?.toString().trim() ?? '';
      if (s.isNotEmpty && s.toLowerCase() != 'null') return s;
    }
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    final wc = widget.websiteConfig;
    final instName = _institution['name']?.toString().trim() ?? '';
    final wcBrand = wc?.brandName.trim() ?? '';
    final name = (wcBrand.isNotEmpty && wcBrand != 'Institute ERP')
        ? wcBrand
        : (instName.isNotEmpty
            ? instName
            : PublicBrandHelper.brandName(wc, widget.systemName));
    final brandColor = PublicBrandHelper.primaryColor(widget.websiteConfig);
    final bgColor = _isDarkForm ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);

    final formTheme = Theme.of(context).copyWith(
      brightness: _isDarkForm ? Brightness.dark : Brightness.light,
      colorScheme: ColorScheme.fromSeed(
        seedColor: brandColor,
        brightness: _isDarkForm ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: brandColor,
        surface: _isDarkForm ? const Color(0xFF1E293B) : Colors.white,
        onSurface: _isDarkForm ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A),
      ),
    );

    Widget buildResponsiveBody(BuildContext ctx) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final availWidth = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : MediaQuery.sizeOf(context).width;
          final isDesktop = availWidth >= 900;

          if (isDesktop) {
            final desktopBody = Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [const Color(0xFF1B1D3A), bgColor],
                  stops: const [0.44, 0.44],
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 5, child: _buildLeftBanner()),
                  Expanded(flex: 6, child: _buildRightForm(isMobile: false)),
                ],
              ),
            );
            return widget.previewMode
                ? desktopBody
                : SingleChildScrollView(child: desktopBody);
          }

          final isNarrow = availWidth < 460;
          final mobileBody = Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF0F1026), Color(0xFF1B1D3A)],
              ),
            ),
            padding: EdgeInsets.symmetric(
              horizontal: isNarrow ? 12 : 16,
              vertical: isNarrow ? 16 : 24,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 540),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: _isDarkForm ? const Color(0xFF1E293B) : Colors.white,
                        borderRadius: BorderRadius.circular(isNarrow ? 18 : 24),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.25),
                            blurRadius: 24,
                          ),
                        ],
                      ),
                      child: _buildRightForm(isMobile: true),
                    ),
                    const SizedBox(height: 18),
                    _buildLeftBanner(compact: true),
                    const SizedBox(height: 16),
                    _buildPrivacyAndHelpRow(Colors.white70),
                    SizedBox(height: widget.previewMode ? 12 : 72),
                  ],
                ),
              ),
            ),
          );

          return widget.previewMode
              ? mobileBody
              : SingleChildScrollView(child: mobileBody);
        },
      );
    }

    if (widget.previewMode) {
      return Theme(
        data: formTheme,
        child: Material(color: bgColor, child: Builder(builder: buildResponsiveBody)),
      );
    }

    final viewportIsDesktop = MediaQuery.sizeOf(context).width >= 900;
    return Theme(
      data: formTheme,
      child: Scaffold(
        backgroundColor: bgColor,
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(70),
          child: _buildNavbar(viewportIsDesktop, name),
        ),
        drawer: viewportIsDesktop
            ? null
            : PublicDrawer(
                systemName: name,
                systemLogo: PublicBrandHelper.brandLogo(
                    widget.websiteConfig, widget.systemLogo),
                websiteConfig: widget.websiteConfig,
              ),
        body: Builder(builder: buildResponsiveBody),
      ),
    );
  }

  Widget _buildNavbar(bool isDesktop, String name) {
    final logoUrl =
        PublicBrandHelper.brandLogo(widget.websiteConfig, widget.systemLogo);
    final brandColor = PublicBrandHelper.primaryColor(widget.websiteConfig);
    final canGoBack = context.canPop();
    return Container(
      decoration: BoxDecoration(
        color: _isDarkForm ? const Color(0xFF0B1120) : Colors.white,
        border: Border(bottom: BorderSide(color: _isDarkForm ? Colors.white12 : const Color(0xFFE2E8F0))),
      ),
      padding: EdgeInsets.symmetric(horizontal: isDesktop ? 24 : 12, vertical: 10),
      child: SafeArea(
        child: Row(
          children: [
            if (canGoBack) ...[
              IconButton(
                tooltip: 'Back',
                onPressed: () => context.pop(),
                icon: Icon(Icons.arrow_back_rounded, color: _isDarkForm ? Colors.white : const Color(0xFF0F172A), size: 20),
              ),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: InkWell(
                onTap: () => context.go('/'),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: brandColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: (logoUrl != null && logoUrl.isNotEmpty)
                          ? Image.network(AppConfig.resolveUrl(logoUrl), fit: BoxFit.contain, errorBuilder: (_, __, ___) => Icon(Icons.school_outlined, color: brandColor, size: 20))
                          : Icon(Icons.school_outlined, color: brandColor, size: 20),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold, color: _isDarkForm ? Colors.white : const Color(0xFF0F172A)),
                          ),
                          Text(
                            widget.websiteConfig?.tagline.isNotEmpty == true
                                ? widget.websiteConfig!.tagline
                                : 'Smart Management. Better Education.',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.outfit(fontSize: 9, color: _isDarkForm ? Colors.white60 : const Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (isDesktop) ...[
              TextButton(onPressed: () => context.go('/'), child: Text('Home', style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w600, color: _isDarkForm ? Colors.white70 : const Color(0xFF475569)))),
              TextButton(onPressed: () => context.go('/modules'), child: Text('Modules', style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w600, color: _isDarkForm ? Colors.white70 : const Color(0xFF475569)))),
              TextButton(onPressed: () => context.go('/help-center'), child: Text('Help Center', style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w600, color: _isDarkForm ? Colors.white70 : const Color(0xFF475569)))),
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: () => context.go('/login'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _isDarkForm ? Colors.white : const Color(0xFF0F172A),
                  side: BorderSide(color: _isDarkForm ? Colors.white24 : const Color(0xFFCBD5E1)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                ),
                child: Text('Login', style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.bold)),
              ),
              if (widget.websiteConfig?.isSectionVisible('get_started_btn') ?? true) ...[
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: () => context.go('/get-started'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: brandColor,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  ),
                  child: Text('Get Started', style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.bold)),
                ),
              ],
            ] else
              Builder(
                builder: (ctx) => IconButton(
                  icon: Icon(Icons.menu, color: _isDarkForm ? Colors.white : const Color(0xFF0F172A)),
                  onPressed: () => Scaffold.of(ctx).openDrawer(),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLeftBanner({bool compact = false}) {
    final wc = widget.websiteConfig;
    final cMap = wc?.contact ?? const <String, dynamic>{};
    final email = _firstNonEmpty(
      [_effectiveConfig['contact_email'], _institution['email'], cMap['email']],
      AppConfig.contactEmail,
    );
    final phone = _firstNonEmpty(
      [_effectiveConfig['contact_phone'], _institution['phone'], cMap['phone']],
      AppConfig.contactPhone,
    );
    final hours = _firstNonEmpty(
      [_effectiveConfig['support_hours'], cMap['support_hours'], cMap['hours']],
      AppConfig.supportHours,
    );
    final liveChat = _firstNonEmpty(
      [_effectiveConfig['live_chat_info'], cMap['live_chat_info']],
      AppConfig.liveChatInfo,
    );
    final whatsapp = _firstNonEmpty(
      [_effectiveConfig['whatsapp_number'], cMap['whatsapp']],
      phone,
    );
    final heroTitle = cMap['hero_title']?.toString();
    final heroSubRaw = _firstNonEmpty(
      [_effectiveConfig['hero_subtitle'], cMap['hero_subtitle']],
      '',
    );
    final heroSub = heroSubRaw.isNotEmpty
        ? PublicBrandHelper.resolveText(wc, heroSubRaw, widget.systemName)
        : null;

    return Container(
      decoration: BoxDecoration(
        borderRadius: compact ? BorderRadius.circular(20) : BorderRadius.zero,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0F1026), Color(0xFF1B1D3A)],
        ),
      ),
      padding: EdgeInsets.symmetric(vertical: compact ? 24 : 40, horizontal: compact ? 20 : 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (heroTitle != null && heroTitle.trim().isNotEmpty)
            Text(
              PublicBrandHelper.resolveText(wc, heroTitle, widget.systemName),
              style: GoogleFonts.outfit(fontSize: compact ? 24 : 32, fontWeight: FontWeight.bold, color: Colors.white),
            )
          else
            RichText(
              text: TextSpan(
                style: GoogleFonts.outfit(fontSize: compact ? 24 : 32, fontWeight: FontWeight.bold, color: Colors.white),
                children: const [
                  TextSpan(text: "We're Here to "),
                  TextSpan(text: 'Help You!', style: TextStyle(color: Color(0xFF818CF8))),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Text(
            heroSub ??
                'Have a question about admissions, fees, portal support, or campus services? Reach out or track your enquiry anytime.',
            style: GoogleFonts.dmSans(fontSize: 13, color: Colors.white70, height: 1.5),
          ),
          if (!compact) ...[
            const SizedBox(height: 24),
            Center(
              child: Image.asset(
                'assets/images/contact_illustration.png',
                height: 190,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => Container(
                  height: 150,
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(16)),
                  child: const Center(child: Icon(Icons.contact_support_outlined, color: Colors.white30, size: 56)),
                ),
              ),
            ),
          ],
          const SizedBox(height: 24),
          Text(_tr('ways'), style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
          const SizedBox(height: 14),
          _buildContactInfoRow(Icons.email_outlined, 'Email Us', email, 'Auto-acknowledgement & SLA tracked replies', onTap: () => _launchUri('mailto:$email')),
          const SizedBox(height: 12),
          _buildContactInfoRow(Icons.phone_outlined, 'Call Us', phone, hours, onTap: () => _launchUri('tel:${phone.replaceAll(' ', '')}')),
          const SizedBox(height: 12),
          _buildContactInfoRow(Icons.chat_outlined, 'WhatsApp Support Desk', whatsapp, 'Instant support during working hours', onTap: () {
            final d = whatsapp.replaceAll(RegExp(r'[^0-9]'), '');
            if (d.isNotEmpty) _launchUri('https://wa.me/$d');
          }),
          if (_effectiveConfig['live_chat_enabled'] != false) ...[
            const SizedBox(height: 12),
            _buildContactInfoRow(Icons.chat_bubble_outline, 'Live Chat', liveChat, 'Guides, FAQs and guided portal assistance', onTap: () => context.go('/help-center')),
          ],
          const SizedBox(height: 12),
          _buildContactInfoRow(Icons.help_outline, 'Help Center', 'Visit our Help Center & FAQs', '24/7 Self-service articles', onTap: () => context.go('/help-center')),
          const SizedBox(height: 22),
          _buildCampusesPanel(),
        ],
      ),
    );
  }

  Widget _buildCampusesPanel() {
    final cMap = widget.websiteConfig?.contact ?? const <String, dynamic>{};
    final fallbackAddr = _firstNonEmpty(
      [_institution['address'], _effectiveConfig['contact_address'], cMap['address']],
      AppConfig.contactAddress,
    );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.location_on_outlined, color: Color(0xFF818CF8), size: 17),
              const SizedBox(width: 6),
              Text(_tr('office'), style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
            ],
          ),
          const SizedBox(height: 8),
          if (_campuses.isEmpty)
            Text(fallbackAddr, style: GoogleFonts.dmSans(fontSize: 12, color: Colors.white70, height: 1.4))
          else
            ..._campuses.take(3).map((c) {
              final line = [c.address, c.city, c.state, c.postalCode].where((s) => s != null && s.trim().isNotEmpty).join(', ');
              final hrs = c.metadata['support_hours']?.toString() ?? _effectiveConfig['support_hours']?.toString() ?? '';
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${c.name} (${c.code})', style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
                    if (line.isNotEmpty) Text(line, style: GoogleFonts.dmSans(fontSize: 11, color: Colors.white70)),
                    if (hrs.isNotEmpty) Text(hrs, style: GoogleFonts.dmSans(fontSize: 10, color: const Color(0xFFA5B4FC))),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildContactInfoRow(IconData icon, String title, String value, String desc, {VoidCallback? onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.08), shape: BoxShape.circle),
              child: Icon(icon, color: Colors.white, size: 18),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: GoogleFonts.dmSans(fontSize: 11, color: Colors.white60)),
                  Text(value, style: GoogleFonts.outfit(fontSize: 13.5, fontWeight: FontWeight.bold, color: Colors.white)),
                  Text(desc, style: GoogleFonts.dmSans(fontSize: 11, color: Colors.white38)),
                ],
              ),
            ),
            if (onTap != null) const Icon(Icons.arrow_forward_ios, size: 12, color: Colors.white30),
          ],
        ),
      ),
    );
  }

  Widget _buildRightForm({required bool isMobile}) {
    final textPrimary = _isDarkForm ? Colors.white : const Color(0xFF0F172A);
    final textMuted = _isDarkForm ? Colors.white60 : const Color(0xFF64748B);
    final cardBg = _isDarkForm ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = _isDarkForm ? Colors.white12 : const Color(0xFFE2E8F0);

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: isMobile ? 16 : 40, vertical: isMobile ? 20 : 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top utility controls: Track Switcher, Language & Theme
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: borderColor),
                    ),
                    child: Wrap(
                      spacing: 2,
                      children: [
                        _segmentBtn(_tr('send_tab'), !_isTrackMode, () => setState(() => _isTrackMode = false), compact: isMobile),
                        _segmentBtn(_tr('track_tab'), _isTrackMode, () => setState(() => _isTrackMode = true), compact: isMobile),
                      ],
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PopupMenuButton<String>(
                        onSelected: (lang) => setState(() => _selectedLanguage = lang),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'English', child: Text('English')),
                          PopupMenuItem(value: 'Hindi', child: Text('हिन्दी (Hindi)')),
                          PopupMenuItem(value: 'Spanish', child: Text('Español (Spanish)')),
                        ],
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(20), border: Border.all(color: borderColor)),
                          child: Row(
                            children: [
                              Icon(Icons.language_outlined, size: 14, color: textMuted),
                              const SizedBox(width: 5),
                              Text(_selectedLanguage, style: GoogleFonts.dmSans(fontSize: 11, fontWeight: FontWeight.w600, color: textPrimary)),
                              Icon(Icons.keyboard_arrow_down, size: 14, color: textMuted),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () => setState(() => _isDarkForm = !_isDarkForm),
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.all(7),
                          decoration: BoxDecoration(color: cardBg, shape: BoxShape.circle, border: Border.all(color: borderColor)),
                          child: Icon(_isDarkForm ? Icons.dark_mode_outlined : Icons.wb_sunny_outlined, size: 15, color: textPrimary),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),

              if (_isTrackMode)
                _buildTrackingPanel(textPrimary, textMuted, cardBg, borderColor)
              else if (_submittedReceipt != null)
                _buildSuccessConfirmation(textPrimary, textMuted, cardBg, borderColor)
              else
                _buildSubmissionForm(textPrimary, textMuted, cardBg, borderColor),

              if (!isMobile) ...[
                const SizedBox(height: 20),
                _buildPrivacyAndHelpRow(textMuted),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _segmentBtn(String label, bool active, VoidCallback onTap, {bool compact = false}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: compact ? 6 : 7),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF4F46E5) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: GoogleFonts.dmSans(
            fontSize: compact ? 11.5 : 12,
            fontWeight: FontWeight.bold,
            color: active ? Colors.white : (_isDarkForm ? Colors.white70 : const Color(0xFF475569)),
          ),
        ),
      ),
    );
  }

  Widget _buildSubmissionForm(Color textPrimary, Color textMuted, Color cardBg, Color borderColor) {
    final nameField = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildInputLabel('Full Name *', textPrimary),
        const SizedBox(height: 6),
        _buildTextField(
          controller: _nameController,
          hint: 'Your full name',
          icon: Icons.person_outline,
          cardBg: cardBg,
          borderColor: borderColor,
          textPrimary: textPrimary,
          validator: (v) => (v == null || v.trim().isEmpty) ? 'Full name is required' : null,
        ),
      ],
    );

    final emailField = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildInputLabel('Email Address *', textPrimary),
        const SizedBox(height: 6),
        _buildTextField(
          controller: _emailController,
          hint: 'you@example.com',
          icon: Icons.email_outlined,
          cardBg: cardBg,
          borderColor: borderColor,
          textPrimary: textPrimary,
          keyboardType: TextInputType.emailAddress,
          validator: (v) {
            if (v == null || v.trim().isEmpty) return 'Email is required';
            if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v.trim())) return 'Enter a valid email';
            return null;
          },
        ),
      ],
    );

    Widget buildDialDropdown() {
      final dialList = <ContactLookupOption>[];
      final seenCodes = <String>{};
      for (final d in (_dialCodes.isNotEmpty
          ? _dialCodes
          : const [ContactLookupOption(code: '+91', name: '+91 (IN)')])) {
        if (seenCodes.add(d.code)) dialList.add(d);
      }
      final safeDial = dialList.any((d) => d.code == _selectedCountryCode)
          ? _selectedCountryCode
          : (dialList.isNotEmpty ? dialList.first.code : '+91');
      return AppSearchableDropdownFormField<String>.fromMenuItems(
        value: safeDial,
        initialValue: safeDial,
        style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w500, color: textPrimary),
        dropdownColor: cardBg,
        items: dialList
            .map((d) => DropdownMenuItem(value: d.code, child: Text(d.name, style: GoogleFonts.dmSans(fontSize: 12.5, color: textPrimary), overflow: TextOverflow.ellipsis)))
            .toList(),
        onChanged: (v) => setState(() => _selectedCountryCode = v ?? safeDial),
        decoration: _dropdownDecoration(cardBg, borderColor, prefixIcon: Icons.flag_outlined, compactPrefix: true),
      );
    }

    final mobileInputField = _buildTextField(
      controller: _mobileController,
      hint: '10-digit mobile number',
      icon: Icons.phone_android_outlined,
      cardBg: cardBg,
      borderColor: borderColor,
      textPrimary: textPrimary,
      keyboardType: TextInputType.phone,
      validator: (v) {
        final trimmed = (v ?? '').trim();
        if (_fieldRequired('mobile_number') && trimmed.isEmpty) return 'Mobile number is required';
        if (trimmed.isNotEmpty) {
          final digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
          if (digits.length < 7 || digits.length > 15) return 'Enter 7-15 digits';
        }
        return null;
      },
    );

    final categoryField = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildInputLabel(
          '${_fieldLabel('category', 'Enquiry Category')}${_fieldRequired('category') ? ' *' : ''}',
          textPrimary,
        ),
        const SizedBox(height: 6),
        _isLoadingMetadata
            ? const LinearProgressIndicator(minHeight: 2)
            : AppSearchableDropdownFormField<String>.fromMenuItems(
                value: _categories.any((c) => c.code == _selectedCategoryCode) ? _selectedCategoryCode : null,
                initialValue: _selectedCategoryCode,
                style: GoogleFonts.dmSans(fontSize: 13, color: textPrimary),
                dropdownColor: cardBg,
                items: _categories
                    .map((c) => DropdownMenuItem(value: c.code, child: Text(c.name, style: GoogleFonts.dmSans(fontSize: 13, color: textPrimary), overflow: TextOverflow.ellipsis)))
                    .toList(),
                onChanged: (v) {
                  setState(() {
                    _selectedCategoryCode = v;
                    if (v != null) _syncDepartmentForCategory(v);
                  });
                },
                validator: (v) => (_fieldRequired('category') && (v == null || v.isEmpty)) ? 'Category required' : null,
                decoration: _dropdownDecoration(cardBg, borderColor, prefixIcon: Icons.category_outlined),
              ),
      ],
    );

    final departmentField = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildInputLabel(
          '${_fieldLabel('department', 'Related Department')}${_fieldRequired('department') ? ' *' : ''}',
          textPrimary,
        ),
        const SizedBox(height: 6),
        AppSearchableDropdownFormField<String>.fromMenuItems(
          value: _departments.any((d) => d.code == _selectedDepartmentCode) ? _selectedDepartmentCode : null,
          initialValue: _selectedDepartmentCode,
          style: GoogleFonts.dmSans(fontSize: 13, color: textPrimary),
          dropdownColor: cardBg,
          items: _departments
              .map((d) => DropdownMenuItem(value: d.code, child: Text(d.name, style: GoogleFonts.dmSans(fontSize: 13, color: textPrimary), overflow: TextOverflow.ellipsis)))
              .toList(),
          onChanged: (v) => setState(() => _selectedDepartmentCode = v),
          validator: (v) => (_fieldRequired('department') && (v == null || v.isEmpty)) ? 'Department required' : null,
          decoration: _dropdownDecoration(cardBg, borderColor, prefixIcon: Icons.apartment_outlined),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, formConstraints) {
        final stackTwoCol = formConstraints.maxWidth < 460;
        final stackPhone = formConstraints.maxWidth < 340;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_tr('title'), style: GoogleFonts.outfit(fontSize: 22, fontWeight: FontWeight.bold, color: textPrimary)),
            const SizedBox(height: 4),
            Text(_tr('subtitle'), style: GoogleFonts.dmSans(fontSize: 13, color: textMuted)),
            const SizedBox(height: 16),

            if (_duplicatePrompt != null)
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.amber.shade600),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_duplicatePrompt!['message'].toString(), style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w600, color: textPrimary)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: () => _submitForm(allowDuplicate: true),
                          child: const Text('Submit Again Anyway'),
                        ),
                        TextButton(
                          onPressed: () => setState(() => _duplicatePrompt = null),
                          child: const Text('Dismiss'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

            Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (stackTwoCol) ...[
                    nameField,
                    const SizedBox(height: 12),
                    emailField,
                  ] else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: nameField),
                        const SizedBox(width: 12),
                        Expanded(child: emailField),
                      ],
                    ),
                  if (_fieldVisible('mobile_number')) ...[
                    const SizedBox(height: 14),
                    _buildInputLabel(
                      '${_fieldLabel('mobile_number', 'Mobile Number')}${_fieldRequired('mobile_number') ? ' *' : ''}',
                      textPrimary,
                    ),
                    const SizedBox(height: 6),
                    if (stackPhone) ...[
                      buildDialDropdown(),
                      const SizedBox(height: 8),
                      mobileInputField,
                    ] else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(width: 136, child: buildDialDropdown()),
                          const SizedBox(width: 10),
                          Expanded(child: mobileInputField),
                        ],
                      ),
                  ],
                  if (_fieldVisible('category') || _fieldVisible('department')) ...[
                    const SizedBox(height: 14),
                    if (stackTwoCol) ...[
                      if (_fieldVisible('category')) categoryField,
                      if (_fieldVisible('category') && _fieldVisible('department')) const SizedBox(height: 12),
                      if (_fieldVisible('department')) departmentField,
                    ] else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_fieldVisible('category')) Expanded(child: categoryField),
                          if (_fieldVisible('category') && _fieldVisible('department')) const SizedBox(width: 12),
                          if (_fieldVisible('department')) Expanded(child: departmentField),
                        ],
                      ),
                  ],
              if (_fieldVisible('campus') && _campuses.isNotEmpty) ...[
                const SizedBox(height: 14),
                _buildInputLabel('${_fieldLabel('campus', 'Related Campus')}${_fieldRequired('campus') ? ' *' : ''}', textPrimary),
                const SizedBox(height: 6),
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  value: _campuses.any((c) => c.id == _selectedCampusId) ? _selectedCampusId : null,
                  initialValue: _selectedCampusId,
                  style: GoogleFonts.dmSans(fontSize: 13, color: textPrimary),
                  dropdownColor: cardBg,
                  items: _campuses
                      .map((c) => DropdownMenuItem(value: c.id, child: Text('${c.name} (${c.city ?? c.code})', style: GoogleFonts.dmSans(fontSize: 13, color: textPrimary))))
                      .toList(),
                  onChanged: (v) => setState(() => _selectedCampusId = v),
                  validator: (v) => (_fieldRequired('campus') && (v == null || v.isEmpty)) ? 'Campus required' : null,
                  decoration: _dropdownDecoration(cardBg, borderColor, prefixIcon: Icons.location_city_outlined),
                ),
              ],
              const SizedBox(height: 14),
              _buildInputLabel('Enquiry Subject *', textPrimary),
              const SizedBox(height: 6),
              _buildTextField(
                controller: _subjectController,
                hint: 'Brief subject of your enquiry',
                icon: Icons.subject,
                cardBg: cardBg,
                borderColor: borderColor,
                textPrimary: textPrimary,
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Subject is required' : null,
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _buildInputLabel('Message *', textPrimary),
                  Text('$_charCount / 1000', style: GoogleFonts.dmSans(fontSize: 11, color: textMuted)),
                ],
              ),
              const SizedBox(height: 6),
              _buildTextField(
                controller: _messageController,
                hint: 'Describe your question, reference or requirements...',
                icon: Icons.message_outlined,
                cardBg: cardBg,
                borderColor: borderColor,
                textPrimary: textPrimary,
                maxLines: 4,
                maxLength: 1000,
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Message is required' : null,
              ),
              if (_fieldVisible('attachments')) ...[
                const SizedBox(height: 14),
                _buildAttachmentBox(cardBg, borderColor, textPrimary, textMuted),
              ],
              if (_fieldVisible('consent')) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Checkbox(
                      value: _consentAccepted,
                      onChanged: (v) => setState(() => _consentAccepted = v ?? false),
                      activeColor: const Color(0xFF4F46E5),
                    ),
                    Expanded(
                      child: Builder(builder: (_) {
                        final consentLabel = _fieldLabel('consent', 'I agree to receive updates about my enquiry.');
                        final hasPolicyWord = consentLabel.toLowerCase().contains('privacy policy');
                        return Wrap(
                          spacing: 4,
                          children: [
                            Text(consentLabel, style: GoogleFonts.dmSans(fontSize: 11.5, color: textMuted)),
                            InkWell(
                              onTap: () => context.push(_effectiveConfig['privacy_policy_url']?.toString() ?? '/privacy-policy'),
                              child: Text(
                                hasPolicyWord ? '(Read Policy)' : 'Privacy Policy',
                                style: GoogleFonts.dmSans(fontSize: 11.5, color: const Color(0xFF6366F1), fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        );
                      }),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: _isSubmitting ? null : () => _submitForm(),
                icon: _isSubmitting
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, valueColor: AlwaysStoppedAnimation(Colors.white)))
                    : const Icon(Icons.send, size: 16),
                label: Text(_tr('send_btn'), style: GoogleFonts.dmSans(fontSize: 15, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: const Color(0xFF4F46E5),
                  elevation: 0,
                  minimumSize: const Size(double.infinity, 48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildAttachmentBox(Color cardBg, Color borderColor, Color textPrimary, Color textMuted) {
    final maxMb = _effectiveConfig['max_attachment_mb'] ?? 5;
    final allowed = (_effectiveConfig['allowed_extensions'] as List?)?.join(', ').toUpperCase() ?? 'PDF, JPG, PNG, DOC, DOCX';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.attach_file, size: 17, color: Color(0xFF6366F1)),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_fieldLabel('attachments', 'Attachments'), style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.bold, color: textPrimary)),
                        Text('Allowed: $allowed (max ${maxMb}MB each)', style: GoogleFonts.dmSans(fontSize: 10.5, color: textMuted)),
                      ],
                    ),
                  ),
                ],
              ),
              OutlinedButton.icon(
                onPressed: _isUploadingAttachment ? null : _pickAndUploadAttachments,
                icon: _isUploadingAttachment
                    ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.upload_file, size: 15),
                label: Text(_isUploadingAttachment ? 'Uploading...' : 'Add Files', style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
          if (_uploadedAttachments.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _uploadedAttachments
                  .map((a) => Chip(
                        avatar: const Icon(Icons.insert_drive_file_outlined, size: 14, color: Color(0xFF4F46E5)),
                        label: Text('${a.originalFilename} (${(a.fileSize / 1024).ceil()} KB)', style: const TextStyle(fontSize: 11)),
                        onDeleted: () => setState(() => _uploadedAttachments.removeWhere((x) => x.id == a.id)),
                      ))
                  .toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSuccessConfirmation(Color textPrimary, Color textMuted, Color cardBg, Color borderColor) {
    final refNo = _submittedReceipt!['reference_number']?.toString() ?? '';
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.green.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.green.withValues(alpha: 0.12), shape: BoxShape.circle),
            child: const Icon(Icons.check_circle_outline, color: Colors.green, size: 42),
          ),
          const SizedBox(height: 14),
          Text('Enquiry Received!', style: GoogleFonts.outfit(fontSize: 22, fontWeight: FontWeight.bold, color: textPrimary)),
          const SizedBox(height: 6),
          Text(
            'A confirmation email has been queued to ${_submittedReceipt!['email'] ?? 'your email'}.',
            textAlign: TextAlign.center,
            style: GoogleFonts.dmSans(fontSize: 13, color: textMuted),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF4F46E5).withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF4F46E5).withValues(alpha: 0.3)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    'Reference: $refNo',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold, color: const Color(0xFF4F46E5)),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Copy Reference',
                  icon: const Icon(Icons.copy, size: 17, color: Color(0xFF4F46E5)),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: refNo));
                    _showSnackBar('Copied $refNo', Colors.indigo);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _resetForNewEnquiry,
                  icon: const Icon(Icons.add_comment_outlined, size: 16),
                  label: const Text('New Enquiry'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () {
                    _trackRefController.text = refNo;
                    _trackContactController.text = _submittedReceipt!['email']?.toString() ?? '';
                    setState(() {
                      _isTrackMode = true;
                      _trackedResult = null;
                      _trackOtpSent = false;
                    });
                  },
                  icon: const Icon(Icons.track_changes, size: 16),
                  label: const Text('Track Status'),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4F46E5), foregroundColor: Colors.white),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTrackingPanel(Color textPrimary, Color textMuted, Color cardBg, Color borderColor) {
    final enq = _trackedResult?['enquiry'] as Map<String, dynamic>?;
    final timeline = (_trackedResult?['timeline'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(18), border: Border.all(color: borderColor)),
      child: Form(
        key: _trackFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Track Your Enquiry', style: GoogleFonts.outfit(fontSize: 20, fontWeight: FontWeight.bold, color: textPrimary)),
            const SizedBox(height: 4),
            Text('Enter your Enquiry Reference Number and registered Email or Mobile to check live progress.', style: GoogleFonts.dmSans(fontSize: 12.5, color: textMuted)),
            const SizedBox(height: 16),
            _buildTextField(
              controller: _trackRefController,
              hint: 'Reference Number (e.g. CT-2026-001001)',
              icon: Icons.confirmation_number_outlined,
              cardBg: cardBg,
              borderColor: borderColor,
              textPrimary: textPrimary,
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Reference number required' : null,
            ),
            const SizedBox(height: 12),
            _buildTextField(
              controller: _trackContactController,
              hint: 'Registered Email or Mobile Number',
              icon: Icons.alternate_email,
              cardBg: cardBg,
              borderColor: borderColor,
              textPrimary: textPrimary,
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Email or mobile required' : null,
            ),
            const SizedBox(height: 12),
            if (_trackOtpSent) ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: const Color(0xFF4F46E5).withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10)),
                child: Text('Enter the 6-digit OTP sent to ${_trackMaskedDest ?? 'your email'}.', style: GoogleFonts.dmSans(fontSize: 12, color: const Color(0xFF4F46E5), fontWeight: FontWeight.w600)),
              ),
              const SizedBox(height: 10),
              _buildTextField(
                controller: _trackOtpController,
                hint: '6-digit verification OTP',
                icon: Icons.lock_clock_outlined,
                cardBg: cardBg,
                borderColor: borderColor,
                textPrimary: textPrimary,
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _isTrackingLoading ? null : _verifyTrackOtp,
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4F46E5), foregroundColor: Colors.white, minimumSize: const Size(double.infinity, 44)),
                child: Text(_isTrackingLoading ? 'Verifying...' : 'Verify OTP & View Status'),
              ),
            ] else
              ElevatedButton.icon(
                onPressed: _isTrackingLoading ? null : _requestTrackOtp,
                icon: const Icon(Icons.search, size: 17),
                label: Text(_isTrackingLoading ? 'Looking up...' : 'Verify & Track Enquiry'),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4F46E5), foregroundColor: Colors.white, minimumSize: const Size(double.infinity, 44)),
              ),

            if (enq != null) ...[
              const Divider(height: 28),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(enq['subject']?.toString() ?? '', style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold, color: textPrimary)),
                        Text('${enq['reference_number']} • ${enq['category_label'] ?? ''}', style: GoogleFonts.dmSans(fontSize: 12, color: textMuted)),
                      ],
                    ),
                  ),
                  Chip(
                    label: Text(enq['status']?.toString() ?? 'Pending', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
                    backgroundColor: const Color(0xFF4F46E5),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ...timeline.map((m) => Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: m['sender_type'] == 'VISITOR' ? const Color(0xFF6366F1).withValues(alpha: 0.08) : (_isDarkForm ? Colors.white10 : const Color(0xFFF8FAFC)),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: borderColor),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(m['sender_label']?.toString() ?? 'Support Desk', style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.bold, color: textPrimary)),
                            Text((m['created_at']?.toString() ?? '').split('.').first.replaceAll('T', ' '), style: GoogleFonts.dmSans(fontSize: 10.5, color: textMuted)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(m['body_text']?.toString() ?? '', style: GoogleFonts.dmSans(fontSize: 12.5, color: textPrimary)),
                      ],
                    ),
                  )),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPrivacyAndHelpRow(Color textMuted) {
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 4,
      children: [
        Icon(Icons.headset_mic_outlined, size: 13, color: textMuted),
        InkWell(
          onTap: () => context.push('/help-center'),
          child: Text('Need help faster? Visit Help Center', style: GoogleFonts.dmSans(fontSize: 11.5, color: const Color(0xFF6366F1), fontWeight: FontWeight.w600)),
        ),
        Text('•', style: TextStyle(color: textMuted, fontSize: 11)),
        InkWell(
          onTap: () => context.push('/privacy-policy'),
          child: Text('Privacy Policy', style: GoogleFonts.dmSans(fontSize: 11.5, color: textMuted)),
        ),
      ],
    );
  }

  Widget _buildInputLabel(String label, Color color) => Text(label, style: GoogleFonts.outfit(fontSize: 12.5, fontWeight: FontWeight.bold, color: color));

  InputDecoration _dropdownDecoration(
    Color cardBg,
    Color borderColor, {
    required IconData prefixIcon,
    bool compactPrefix = false,
  }) {
    return InputDecoration(
      prefixIcon: Icon(prefixIcon, color: const Color(0xFF94A3B8), size: compactPrefix ? 16 : 18),
      prefixIconConstraints: compactPrefix ? const BoxConstraints(minWidth: 34, minHeight: 34) : null,
      filled: true,
      fillColor: cardBg,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: borderColor)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: borderColor)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF6366F1), width: 1.5)),
      contentPadding: EdgeInsets.symmetric(horizontal: compactPrefix ? 8 : 12, vertical: 12),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    required Color cardBg,
    required Color borderColor,
    required Color textPrimary,
    int maxLines = 1,
    int? maxLength,
    TextInputType? keyboardType,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      maxLines: maxLines,
      maxLength: maxLength,
      buildCounter: maxLength != null ? (_, {required currentLength, required isFocused, maxLength}) => null : null,
      keyboardType: keyboardType,
      validator: validator,
      style: GoogleFonts.dmSans(fontSize: 13.5, color: textPrimary),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: GoogleFonts.dmSans(color: const Color(0xFF94A3B8), fontSize: 12.5),
        prefixIcon: Icon(icon, color: const Color(0xFF94A3B8), size: 18),
        filled: true,
        fillColor: cardBg,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: borderColor)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: borderColor)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF6366F1), width: 1.5)),
        errorStyle: const TextStyle(color: Color(0xFFFF5252), fontSize: 11),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
    );
  }
}
