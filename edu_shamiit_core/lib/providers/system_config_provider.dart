import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/providers/public_website_config.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/services/tenant_domain_service.dart';
import 'package:edu_shamiit_core/utils/date_formatter.dart';

class SystemConfig {
  final String systemName;
  final String systemTitle;
  final String? systemLogo;
  final String? favicon;
  final String primaryColor;
  final String secondaryColor;
  final String theme;
  final String defaultTimezone;
  final String dateFormat;
  final String timeFormat;
  final String loginPageMessage;
  final String loginTitle;
  final String loginSubtitle;
  final String loginDesc;
  final String loginFeature1;
  final String loginFeature2;
  final String loginFeature3;
  final String loginFeature4;
  final String loginIllustration;
  final String forgotPasswordIllustration;
  final String resetPasswordIllustration;
  final String otpVerificationIllustration;
  final String contactEmail;
  final String contactPhone;
  final String contactAddress;
  final String liveChatInfo;
  final PublicWebsiteConfig publicWebsite;

  SystemConfig({
    required this.systemName,
    required this.systemTitle,
    this.systemLogo,
    this.favicon,
    required this.primaryColor,
    this.secondaryColor = '#6366F1',
    required this.theme,
    required this.defaultTimezone,
    required this.dateFormat,
    required this.timeFormat,
    required this.loginPageMessage,
    required this.loginTitle,
    required this.loginSubtitle,
    required this.loginDesc,
    required this.loginFeature1,
    required this.loginFeature2,
    required this.loginFeature3,
    required this.loginFeature4,
    required this.loginIllustration,
    required this.forgotPasswordIllustration,
    required this.resetPasswordIllustration,
    required this.otpVerificationIllustration,
    required this.contactEmail,
    required this.contactPhone,
    required this.contactAddress,
    required this.liveChatInfo,
    this.publicWebsite = const PublicWebsiteConfig(),
  });

  SystemConfig copyWith({
    String? defaultTimezone,
    String? dateFormat,
    String? timeFormat,
    PublicWebsiteConfig? publicWebsite,
  }) {
    return SystemConfig(
      systemName: systemName,
      systemTitle: systemTitle,
      systemLogo: systemLogo,
      favicon: favicon,
      primaryColor: primaryColor,
      secondaryColor: secondaryColor,
      theme: theme,
      defaultTimezone: defaultTimezone ?? this.defaultTimezone,
      dateFormat: dateFormat ?? this.dateFormat,
      timeFormat: timeFormat ?? this.timeFormat,
      loginPageMessage: loginPageMessage,
      loginTitle: loginTitle,
      loginSubtitle: loginSubtitle,
      loginDesc: loginDesc,
      loginFeature1: loginFeature1,
      loginFeature2: loginFeature2,
      loginFeature3: loginFeature3,
      loginFeature4: loginFeature4,
      loginIllustration: loginIllustration,
      forgotPasswordIllustration: forgotPasswordIllustration,
      resetPasswordIllustration: resetPasswordIllustration,
      otpVerificationIllustration: otpVerificationIllustration,
      contactEmail: contactEmail,
      contactPhone: contactPhone,
      contactAddress: contactAddress,
      liveChatInfo: liveChatInfo,
      publicWebsite: publicWebsite ?? this.publicWebsite,
    );
  }

  factory SystemConfig.fromJson(Map<String, dynamic> json) {
    final appearance = json['appearance_settings'] ?? {};
    final email = json['contact_email'] ?? '';
    final phone = json['contact_phone'] ?? '';
    final address = json['contact_address'] ?? '';
    final chatInfo = json['live_chat_info'] ?? 'Available in the application';

    final tz = json['default_timezone']?.toString().trim();
    final df = json['date_format']?.toString().trim();
    final tf = json['time_format']?.toString().trim();

    final resolvedTz =
        (tz != null && tz.isNotEmpty) ? tz : AppConfig.defaultTimezone;
    final resolvedDf = (df != null && df.isNotEmpty) ? df : AppConfig.dateFormat;
    final resolvedTf = (tf != null && tf.isNotEmpty) ? tf : AppConfig.timeFormat;

    DateFormatter.configure(
      timezone: resolvedTz,
      dateFormat: resolvedDf,
      timeFormat: resolvedTf,
    );

    // Update AppConfig static fields dynamically
    final pwMap = json['public_website'] is Map
        ? Map<String, dynamic>.from(json['public_website'] as Map)
        : <String, dynamic>{};
    final pwCfg = PublicWebsiteConfig.fromJson({
      if (json['system_name'] != null) 'brand_name': json['system_name'],
      if (json['system_title'] != null) 'brand_tagline': json['system_title'],
      if (json['system_logo'] != null) 'logo_url': json['system_logo'],
      if (json['favicon'] != null) 'favicon_url': json['favicon'],
      ...pwMap,
    });

    AppConfig.contactEmail = email;
    AppConfig.contactPhone = phone;
    AppConfig.contactAddress = address;
    AppConfig.liveChatInfo = chatInfo;
    AppConfig.supportHours =
        pwCfg.contact['support_hours']?.toString().trim().isNotEmpty == true
            ? pwCfg.contact['support_hours'].toString().trim()
            : 'Mon - Sat: 9:00 AM - 6:00 PM';
    AppConfig.primaryAccentHex =
        (appearance['primary_color'] ?? pwCfg.primaryColor).toString();

    final footer = appearance['footer'] ?? {};
    AppConfig.footerDesc = footer['description'] ??
        'An all-in-one institute management system designed to simplify administration, improve communication and enhance overall efficiency.';
    AppConfig.footerCopyright =
        footer['copyright'] ?? '© 2026 \$name. All rights reserved.';
    if (footer['quick_links'] != null) {
      AppConfig.footerQuickLinks = (footer['quick_links'] as List)
          .map((item) => FooterLink.fromJson(Map<String, dynamic>.from(item)))
          .toList();
      if (!AppConfig.footerQuickLinks.any((link) =>
          link.url.contains('careers') ||
          link.label.toLowerCase() == 'careers')) {
        final aboutIndex = AppConfig.footerQuickLinks
            .indexWhere((link) => link.label.toLowerCase().contains('about'));
        final insertIndex = aboutIndex != -1
            ? aboutIndex + 1
            : AppConfig.footerQuickLinks.length;
        AppConfig.footerQuickLinks
            .insert(insertIndex, FooterLink(label: 'Careers', url: '/careers'));
      }
    }
    if (footer['modules'] != null) {
      AppConfig.footerModules = (footer['modules'] as List)
          .map((item) => FooterLink.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    }
    if (footer['support'] != null) {
      AppConfig.footerSupport = (footer['support'] as List)
          .map((item) => FooterLink.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    }
    if (footer['social_links'] != null) {
      AppConfig.footerSocialLinks = (footer['social_links'] as List)
          .map((item) =>
              FooterSocialLink.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    }

    return SystemConfig(
      systemName: json['system_name'] ?? 'Institute ERP',
      systemTitle: json['system_title'] ?? 'Next Generation Institute Management',
      systemLogo: json['system_logo'],
      favicon: json['favicon'],
      primaryColor: appearance['primary_color'] ?? pwCfg.primaryColor,
      secondaryColor: appearance['secondary_color'] ?? pwCfg.secondaryColor,
      theme: appearance['theme'] ?? 'Dark',
      defaultTimezone: resolvedTz,
      dateFormat: resolvedDf,
      timeFormat: resolvedTf,
      loginPageMessage: json['login_page_message'] ?? '',
      loginTitle: appearance['login_title'] ?? 'Welcome Back!',
      loginSubtitle: appearance['login_subtitle'] ?? 'your account',
      loginDesc: appearance['login_desc'] ??
          'Access your dashboard and manage your institution with ease.',
      loginFeature1: appearance['login_feature1'] ?? 'Secure Access',
      loginFeature2: appearance['login_feature2'] ?? 'Smart Insights',
      loginFeature3: appearance['login_feature3'] ?? 'Role Based Dashboard',
      loginFeature4: appearance['login_feature4'] ?? 'Centralized Management',
      loginIllustration: appearance['login_illustration'] ?? '',
      forgotPasswordIllustration:
          appearance['forgot_password_illustration'] ?? '',
      resetPasswordIllustration: appearance['reset_password_illustration'] ?? '',
      otpVerificationIllustration:
          appearance['otp_verification_illustration'] ?? '',
      contactEmail: email,
      contactPhone: phone,
      contactAddress: address,
      liveChatInfo: chatInfo,
      publicWebsite: pwCfg,
    );
  }
}

class SystemConfigNotifier extends StateNotifier<SystemConfig?> {
  SystemConfigNotifier() : super(null) {
    loadConfig();
  }

  Future<void> loadConfig({String? instituteId, String? partnerId}) async {
    try {
      final td = TenantDomainService.instance;
      final effectivePartnerId = (partnerId != null && partnerId.isNotEmpty)
          ? partnerId
          : (td.isPartnerDomain && (td.partnerId?.isNotEmpty ?? false)
              ? td.partnerId
              : null);
      final effectiveInstituteId = (instituteId != null &&
              instituteId.isNotEmpty &&
              instituteId != 'All Institutions')
          ? instituteId
          : (!td.isPartnerDomain && td.isTenantDomain
              ? td.instituteId
              : null);
      final params = <String, String>{};
      if (effectivePartnerId != null && effectivePartnerId.isNotEmpty) {
        params['partner_id'] = effectivePartnerId;
      } else if (effectiveInstituteId != null && effectiveInstituteId.isNotEmpty) {
        params['institute_id'] = effectiveInstituteId;
      }
      if (td.activeHost.isNotEmpty) {
        params['host'] = td.activeHost;
      }
      final q = params.isEmpty
          ? ''
          : '?${Uri(queryParameters: params).query}';
      final res =
          await ApiService().get('/admin/system-config/public$q', useCache: false);
      if (res['success'] == true && res['data'] != null) {
        state = SystemConfig.fromJson(res['data']);
      }
    } catch (e) {
      // Ignore or log error
    }
  }

  void applyDateTimeSettings({
    required String timezone,
    required String dateFormat,
    required String timeFormat,
  }) {
    DateFormatter.configure(
      timezone: timezone,
      dateFormat: dateFormat,
      timeFormat: timeFormat,
    );
    if (state != null) {
      state = state!.copyWith(
        defaultTimezone: timezone,
        dateFormat: dateFormat,
        timeFormat: timeFormat,
      );
    }
  }

  void updateConfig(SystemConfig newConfig) {
    DateFormatter.configure(
      timezone: newConfig.defaultTimezone,
      dateFormat: newConfig.dateFormat,
      timeFormat: newConfig.timeFormat,
    );
    state = newConfig;
  }
}

final systemConfigProvider =
    StateNotifierProvider<SystemConfigNotifier, SystemConfig?>((ref) {
  return SystemConfigNotifier();
});
