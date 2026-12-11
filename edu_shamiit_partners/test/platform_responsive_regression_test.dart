import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:edu_shamiit_partners/platform/platform_providers.dart';
import 'package:edu_shamiit_partners/platform/platform_shell_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_ai_chat_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_analytics_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_announcements_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_apis_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_audit_logs_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_calendar_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_compliance_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_config_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_dashboard_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_data_backups_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_domains_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_infra_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_lookups_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_messages_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_notifications_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_roles_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_institute_detail_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_institute_register_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_institutes_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_subscriptions_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_support_sessions_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_tickets_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_users_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_vault_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_work_screen.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestPlatformAuthNotifier extends PlatformAuthNotifier {
  _TestPlatformAuthNotifier(PlatformAuthState initial) : super() {
    state = initial;
  }
  @override
  Future<void> restore() async {}
}

class _TestSupportSessionNotifier extends SupportSessionNotifier {
  _TestSupportSessionNotifier(SupportSessionState initial) : super() {
    state = initial;
  }
  @override
  Future<void> restoreFromStorage() async {}
}

Map<String, dynamic> _mockPayloadForPath(String path) {
  const sid = '11111111-1111-1111-1111-111111111111';
  if (path.contains('/platform/domains/hosting-info')) {
    return {
      'success': true,
      'data': {
        'platform_host': 'edu.shamiit.com',
        'cname_target': 'eduapi.shamiit.com',
        'server_public_ip': '187.127.158.6',
        'platform_points_to_server': false,
        'cname_target_points_to_server': true,
      },
    };
  }
  if (path.contains('/platform/domains')) {
    return {
      'success': true,
      'data': {
        'hosting_info': {
          'platform_host': 'edu.shamiit.com',
          'cname_target': 'eduapi.shamiit.com',
          'server_public_ip': '187.127.158.6',
          'cname_target_points_to_server': true,
        },
        'stats': {
          'total': 1,
          'verified': 1,
          'https_active': 1,
          'pending': 0,
          'institutes_with_domains': 1,
        },
        'institutes': [
          {
            'id': sid,
            'name': 'EduSHAMIIT Institute',
            'institute_code': 'EDU-01',
            'status': 'Active',
          }
        ],
        'domains': [
          {
            'id': 'dom-1',
            'institute_id': sid,
            'institute_name': 'EduSHAMIIT Institute',
            'institute_code': 'EDU-01',
            'domain': 'portal1.edu.shamiit.com',
            'portal_type': 'admin',
            'is_primary': true,
            'is_active': true,
            'enforce_https': true,
            'dns_status': 'verified',
            'tls_status': 'active',
            'verification_token': 'edushamiit-verify=abc123',
            'dns_instructions': {
              'is_apex': false,
              'records': [
                {
                  'type': 'CNAME',
                  'name': 'portal1.edu',
                  'value': 'eduapi.shamiit.com',
                  'ttl': '300 / Auto',
                  'note': 'Points custom subdomain to gateway.',
                }
              ],
            },
          }
        ],
      },
    };
  }
  if (path.contains('/platform/modules/institutes')) {
    return {
      'success': true,
      'data': {
        'institutes': [
          {
            'id': sid,
            'name': 'EduSHAMIIT Institute',
            'code': 'EDU-01',
            'status': 'Active',
            'module_toggles': {'students': true, 'fees': false},
          }
        ],
      },
    };
  }
  if (path.contains('/platform/modules/catalog')) {
    return {
      'success': true,
      'data': [
        {
          'id': 'students',
          'name': 'Student Management',
          'description': 'Core student records',
          'category': 'Core',
          'type': 'Core',
          'is_enabled': true,
          'icon': 'people',
          'version': '1.0.0',
          'developed_by': 'Institute ERP Team',
          'screens': ['StudentsScreen'],
          'endpoints': ['/api/students'],
        },
        {
          'id': 'fees',
          'name': 'Fee Collection',
          'description': 'Fees & Billing',
          'category': 'Finance',
          'type': 'Feature',
          'is_enabled': false,
          'icon': 'payments',
          'version': '1.0.0',
          'developed_by': 'Institute ERP Team',
          'screens': ['FeesTab'],
          'endpoints': ['/api/fees'],
        },
      ],
    };
  }
  if (path.contains('/platform/modules/categories')) {
    return {
      'success': true,
      'data': [
        {'name': 'Core', 'description': 'Core academic modules', 'status': 'Active'},
        {'name': 'Finance', 'description': 'Finance & Payroll', 'status': 'Active'},
      ],
    };
  }
  if (path.contains('/platform/modules/requests')) {
    return {
      'success': true,
      'data': [
        {
          'id': 'req-1',
          'institute_id': sid,
          'institute_name': 'EduSHAMIIT Institute',
          'module_id': 'fees',
          'module_name': 'Fee Collection',
          'status': 'Pending',
          'created_at': '2026-12-06T10:00:00Z',
        }
      ],
    };
  }
  if (path.contains('/platform/tickets/assignees')) {
    return {
      'success': true,
      'data': [
        {
          'id': '00000000-0000-0000-0000-000000000001',
          'full_name': 'Aarav Sharma',
          'email': 'owner@edushamiit.com',
        }
      ],
    };
  }
  if (path.contains('/platform/tickets/') &&
      (path.contains('/messages') || path.contains('/attachments'))) {
    return {'success': true, 'data': []};
  }
  if (path.endsWith('/platform/tickets')) {
    return {
      'success': true,
      'data': {
        'tickets': [
          {
            'id': 'tkt-1',
            'ticket_code': 'TKT-101',
            'subject': 'SSO Redirect Check',
            'description': 'Verify SSO metadata',
            'category': 'Login / Access',
            'priority': 'High',
            'status': 'Open',
            'institute_id': sid,
            'institute_name': 'EduSHAMIIT Institute',
            'requested_by': {'id': 'u1', 'full_name': 'Principal User'},
            'assigned_to': {
              'id': '00000000-0000-0000-0000-000000000001',
              'full_name': 'Aarav Sharma',
            },
            'created_at': '2026-12-06T09:00:00Z',
          }
        ],
        'total_records': 1,
        'stats': {
          'total': {'value': 1, 'trend': '0.0%', 'is_up': true},
          'open': {'value': 1, 'trend': '0.0%', 'is_up': true},
          'in_progress': {'value': 0, 'trend': '0.0%', 'is_up': true},
          'pending': {'value': 0, 'trend': '0.0%', 'is_up': true},
          'resolved': {'value': 0, 'trend': '0.0%', 'is_up': true},
          'closed': {'value': 0, 'trend': '0.0%', 'is_up': true},
        },
      },
    };
  }
  if (path.contains('/platform/compliance')) {
    return {
      'success': true,
      'data': {
        'kpis': {
          'compliance_score': 85,
          'institute_acceptance_rate': 63.5,
          'accepted_pairs': 33,
          'total_required_pairs': 52,
          'dpdp_open_count': 2,
          'dpdp_overdue_count': 0,
          'dpdp_minors_pending_consent': 1,
          'open_breaches_count': 0,
          'breaches_72h_urgent_count': 0,
          'active_subprocessors_count': 5,
          'active_ropa_count': 4,
          'active_retention_count': 4,
          'active_agreements_count': 5,
        },
        'agreements': [
          for (int i = 1; i <= 5; i++)
            {
              'id': 'ag-$i',
              'code': 'AGREE_$i',
              'agreement_type': 'dpa',
              'title': 'Children Personal Data Safeguards Notice $i',
              'summary': 'DPDP compliance notice $i',
              'is_mandatory': true,
              'status': 'active',
              'acceptances_count': 9,
              'pending_institutes_count': 4,
              'current_version': {'id': 'ver-$i', 'version_number': '1.0.0'},
              'versions': [
                {
                  'id': 'ver-$i',
                  'version_number': '1.0.0',
                  'is_current': true,
                  'jurisdiction': 'India (DPDP Act 2023)',
                  'effective_from': '2026-12-05T00:00:00Z',
                  'change_summary': 'Initial DPDP version',
                  'content_markdown': List.filled(14, '# Clause $i\nSubscribing institute acts as Data Fiduciary under India DPDP Act 2023.').join('\n\n'),
                }
              ],
            }
        ],
        'institute_compliance_matrix': [
          {
            'institute_id': sid,
            'institute_name': 'EduSHAMIIT International',
            'institute_code': 'SCH-111',
            'owner_email': 'admin@institute.edu.in',
            'compliance_status': 'compliant',
            'accepted_mandatory_count': 5,
            'total_mandatory_count': 5,
            'pending_count': 0,
          }
        ],
        'acceptances': [],
        'data_access_requests': [],
        'data_deletion_requests': [],
        'retention_policies': [],
        'retention_executions': [],
        'breach_incidents': [],
        'subprocessors': [
          for (int i = 1; i <= 5; i++)
            {
              'id': 'sp-$i',
              'vendor_name': 'Cloud Vendor $i',
              'service_purpose': 'Primary Compute & Storage',
              'data_region': 'Mumbai, India (ap-south-1)',
              'certifications': 'ISO 27001, SOC 2 Type II',
              'risk_level': 'low',
              'status': 'active',
              'notice_period_days': 30,
            }
        ],
        'ropa_records': [],
        'grievance_officer': {
          'officer_name': 'Priya Nair, CIPP/E',
          'email': 'dpo@edushamiit.in',
          'phone': '+91-80-4568-9200',
          'breach_sla_hours': 72,
          'dsar_sla_days': 30,
          'minor_age_threshold': 18,
          'office_address': 'Outer Ring Road, Bengaluru 560103, India',
        },
        'institutes': [
          {'id': sid, 'name': 'EduSHAMIIT International', 'institute_code': 'SCH-111'}
        ],
      }
    };
  }
  if (path.contains('/platform/subscriptions')) {
    return {
      'success': true,
      'data': {
        'kpis': {'mrr_inr': 11999, 'arr_inr': 143988, 'collected_inr': 25000, 'overdue_inr': 5000, 'active_count': 12, 'trial_count': 4},
        'plans': [
          {
            'id': 'plan-1',
            'code': 'PREMIUM',
            'name': 'Premium Plan',
            'plan_type': 'erp',
            'price_per_month': 1199,
            'price_per_year': 11999,
            'max_students': 2500,
            'max_teachers': 250,
            'max_storage_mb': 25600,
            'institutes_count': 12,
            'is_active': true,
            'features': [
              {'feature_key': 'feature.ai', 'feature_name': 'Shami AI', 'is_enabled': true, 'limit_value': 5000},
            ],
          }
        ],
        'subscriptions': [
          {'id': 'sub-1', 'institute_id': sid, 'institute_name': 'EduSHAMIIT International', 'plan_code': 'PREMIUM', 'status': 'active', 'billing_cycle': 'yearly', 'unit_price': 11999}
        ],
        'institutes': [
          {'id': sid, 'name': 'EduSHAMIIT International', 'institute_code': 'SCH-111'}
        ],
      }
    };
  }
  if (path.contains('/platform/data-storage')) {
    return {
      'success': true,
      'data': {
        'kpis': {
          'total_institutes': 17,
          'total_used_mb': 331.29,
          'total_quota_mb': 435200,
          'overall_utilization_pct': 0.1,
          'last_backup_age_minutes': 41,
          'rpo_target_minutes': 60,
          'rpo_compliant': true,
          'last_drill_rto_seconds': 45,
          'rto_target_minutes': 45,
          'backups_total': 1,
          'backups_verified': 0,
          'total_backup_mb': 149.44,
          'deletions_pending': 0,
          'deletions_legal_hold': 0,
          'rls_coverage_pct': 27.4,
          'tables_checked': 541,
          'isolation_issues_count': 9,
        },
        'dr_policy': {'auto_backup_enabled': true, 'pitr_wal_enabled': true, 'schedule_frequency': 'daily', 'schedule_time_ist': '02:00 IST', 'rpo_target_minutes': 60, 'rto_target_minutes': 45, 'default_retention_days': 30, 'encryption_algorithm': 'AES-256-GCM', 'last_drill_status': 'passed', 'last_drill_rto_seconds': 45},
        'institutes': [{'id': sid, 'name': 'EduSHAMIIT International', 'institute_code': 'SCH-111'}],
        'institute_storage': [{'institute_id': sid, 'institute_name': 'EduSHAMIIT International', 'institute_code': 'SCH-111', 'plan_name': 'Premium Plan', 'files_count': 25, 'file_storage_mb': 10.5, 'db_rows_estimate': 11595, 'db_size_mb': 181.42, 'used_mb': 191.92, 'quota_mb': 25600, 'utilization_pct': 0.7, 'status': 'healthy'}],
        'backups': [{'id': 'bkp-1', 'backup_code': 'BKP-20261205-CCA555', 'scope': 'full_platform', 'backup_type': 'manual', 'status': 'completed', 'size_mb': 149.44, 'checksum_sha256': 'abc123def4567890', 'retention_days_left': 30, 'retention_until': '2027-01-04T00:00:00Z'}],
        'deletion_requests': [],
        'tenant_integrity': {
          'tables_checked': 541,
          'rls_enabled_count': 148,
          'rls_coverage_pct': 27.4,
          'total_policies_count': 254,
          'issues_count': 0,
          'tables': [
            {'table_name': 'profiles', 'live_rows': 600, 'rls_enabled': true, 'policy_count': 3, 'null_institute_id_count': 0, 'orphaned_institute_id_count': 0, 'status': 'pass'}
          ],
        },
      }
    };
  }
  if (path.contains('/platform/analytics')) {
    return {
      'success': true,
      'data': {
        'kpis': {'mrr_inr': 15165.67, 'arr_inr': 181988.04, 'arpu_inr': 1263.81, 'nrr_pct': 100.0, 'grr_pct': 100.0, 'collection_rate_pct': 47.6, 'trial_conversion_pct': 63.2, 'active_institutes': 12, 'trial_institutes': 7, 'total_institutes': 19, 'total_students': 497, 'total_teachers': 77, 'total_storage_mb': 332.83, 'quota_storage_mb': 972800, 'storage_utilization_pct': 0.1, 'open_tickets_count': 7},
        'subscription_lifecycle': {'active': 12, 'trial': 7, 'grace_period': 0, 'suspended': 0, 'cancelled': 0, 'expired': 0, 'total': 19, 'churn_rate_pct': 0.0},
        'monthly_trends': [
          {'month': 'Jul 2026', 'mrr_run_rate': 0, 'collected_revenue': 0, 'revenue': 0, 'total_institutes': 0, 'new_institutes': 0, 'students': 0, 'teachers': 0},
          {'month': 'Aug 2026', 'mrr_run_rate': 14165.75, 'collected_revenue': 0, 'revenue': 14165.75, 'total_institutes': 11, 'new_institutes': 11, 'students': 5, 'teachers': 11},
          {'month': 'Dec 2026', 'mrr_run_rate': 15165.67, 'collected_revenue': 14158.82, 'revenue': 15165.67, 'total_institutes': 19, 'new_institutes': 7, 'students': 497, 'teachers': 77},
        ],
        'revenue_by_plan': [{'code': 'PREMIUM', 'name': 'Premium Plan', 'subs_count': 18, 'active_count': 11, 'trial_count': 7, 'mrr_inr': 10999.08, 'share_pct': 72.5}],
        'mrr_movement': {'active_mrr': 15165.67, 'yearly_normalized_mrr': 15165.67, 'monthly_billed_mrr': 0, 'trial_pipeline_mrr': 8393.0, 'at_risk_mrr': 0, 'churned_mrr': 0},
        'cohort_conversion': [{'cohort_month': 'Dec 2026', 'signed_up': 7, 'currently_active': 4, 'still_trial': 3, 'churned': 0, 'retention_pct': 100.0}],
        'feature_adoption': [{'module_name': 'Shami AI Assistant & RAG', 'category': 'ai', 'enabled_institutes': 19, 'adoption_pct': 100.0}],
        'storage_top_institutes': [{'institute_id': sid, 'institute_name': 'EduSHAMIIT International', 'file_storage_mb': 180.5, 'db_size_mb': 11.4, 'quota_mb': 25600, 'utilization_pct': 0.7}],
        'top_institutes_by_usage': [{'institute_id': sid, 'institute_name': 'EduSHAMIIT International', 'institute_code': 'SCH-111', 'plan_name': 'Premium', 'status': 'active', 'students_count': 400, 'teachers_count': 40, 'mrr_inr': 1000, 'storage_utilization_pct': 0.7, 'open_tickets': 0}],
        'payment_failures': [],
      }
    };
  }
  if (path.contains('/platform/institutes/$sid')) {
    return {
      'success': true,
      'data': {
        'institute': {'id': sid, 'name': 'EduSHAMIIT International', 'institute_code': 'SCH-111', 'status': 'active', 'subscription_status': 'active', 'email': 'info@institute.edu.in', 'board': 'CBSE'},
        'subscription': {'plan_code': 'PREMIUM', 'plan_name': 'Premium Plan', 'status': 'active'},
        'usage': {'students_count': 400, 'teachers_count': 40, 'storage_used_mb': 191.92, 'quota_mb': 25600},
        'features': [{'feature_key': 'feature.ai', 'feature_name': 'Shami AI', 'effective_enabled': true}],
        'configuration': {'system_name': 'EduSHAMIIT', 'auto_logout_minutes': 30},
        'users': [],
        'invoices': [],
        'tickets': [],
        'support_sessions': [],
        'agreements': [],
      }
    };
  }
  if (path.contains('/platform/dashboard')) {
    return {
      'success': true,
      'data': {
        'kpis': {'total_institutes': 17, 'active_institutes': 12, 'trial_institutes': 4, 'mrr_inr': 11999, 'open_tickets': 1, 'active_support_sessions': 0},
        'growth_chart': [
          {'month': 'Nov 2026', 'institutes': 13},
          {'month': 'Dec 2026', 'institutes': 17},
        ],
        'revenue_chart': [
          {'month': 'Nov 2026', 'revenue': 14200, 'invoiced': 18500},
          {'month': 'Dec 2026', 'revenue': 29700, 'invoiced': 35000},
        ],
        'recent_institutes': [],
        'recent_activity': [],
        'subscription_breakdown': [],
      }
    };
  }
  if (path.contains('/roles/hierarchy')) {
    return {
      'success': true,
      'data': [
        {
          'id': 'r1',
          'name': 'Platform Owner',
          'code': 'PLATFORM_OWNER',
          'level': 0,
          'children': [
            {'id': 'r2', 'name': 'Billing Manager', 'code': 'BILLING_MANAGER', 'level': 1, 'children': []},
            {'id': 'r3', 'name': 'Platform Super Admin', 'code': 'PLATFORM_SUPER_ADMIN', 'level': 1, 'children': []},
          ],
        },
      ],
    };
  }
  if (path.contains('/admin-institutes/roles') || path.contains('/admin/institutes/roles')) {
    return {
      'success': true,
      'data': [
        for (int i = 1; i <= 6; i++)
          {
            'id': 'r$i',
            'name': [
              'Platform Owner',
              'Billing Manager',
              'Platform Super Admin',
              'Technical Admin',
              'Platform Support',
              'Platform Auditor',
            ][i - 1],
            'display_name': [
              'Platform Owner',
              'Billing Manager',
              'Platform Super Admin',
              'Technical Admin',
              'Platform Support',
              'Platform Auditor',
            ][i - 1],
            'code': [
              'PLATFORM_OWNER',
              'BILLING_MANAGER',
              'PLATFORM_SUPER_ADMIN',
              'TECHNICAL_ADMIN',
              'PLATFORM_SUPPORT',
              'AUDITOR',
            ][i - 1],
            'description':
                'Full commercial & technical ownership of the SaaS platform, including root role governance.',
            'type': i <= 3 ? 'System' : 'Custom',
            'is_custom': i > 3,
            'is_active': true,
            'user_count': i,
            'permissions_count': 33 + i,
            'permissions': [
              for (int p = 0; p < 12; p++) 'module_$p:view:allow',
            ],
            'draft_permissions': [],
          },
      ],
    };
  }
  if (path.contains('/roles') && !path.contains('/permissions') && !path.contains('/users')) {
    return {
      'success': true,
      'data': {
        'roles': [
          {
            'id': 'role-owner',
            'name': 'Platform Owner',
            'code': 'PLATFORM_OWNER',
            'description': 'Full SaaS platform administration & governance access.',
            'user_count': 1,
            'permission_count': 42,
            'child_count': 5,
            'is_system': true,
            'parent_role_id': null,
            'created_at': '2026-12-01T00:00:00Z',
            'updated_at': '2026-12-05T00:00:00Z',
          },
          {
            'id': 'role-support',
            'name': 'Platform Support',
            'code': 'PLATFORM_SUPPORT',
            'description': 'Ticket resolution & support sessions.',
            'user_count': 0,
            'permission_count': 7,
            'child_count': 0,
            'is_system': false,
            'parent_role_id': 'role-owner',
            'created_at': '2026-12-01T00:00:00Z',
            'updated_at': '2026-12-05T00:00:00Z',
          },
        ],
      }
    };
  }
  if (path.endsWith('/lookups/k1/values')) {
    return {
      'success': true,
      'is_owner': true,
      'page': 1,
      'page_size': 10,
      'total_records': 2,
      'total_pages': 1,
      'data': [
        {'id': 'v1', 'lookup_key_id': 'k1', 'value_name': 'Academic Year 2026-27', 'value_code': 'AY_2026_27', 'status': 'ACTIVE', 'sort_order': 1, 'description': 'Current academic session', 'usage_count': 4},
        {'id': 'v2', 'lookup_key_id': 'k1', 'value_name': 'Academic Year 2025-26', 'value_code': 'AY_2025_26', 'status': 'ACTIVE', 'sort_order': 2, 'description': 'Previous academic session', 'usage_count': 2},
      ],
    };
  }
  if (path.endsWith('/lookups/k1')) {
    return {
      'success': true,
      'data': {
        'id': 'k1',
        'key_name': 'Academic Years',
        'key_code': 'ACADEMIC_YEARS_CONFIGURATION_LIST',
        'key_type': 'SYSTEM',
        'status': 'ACTIVE',
        'icon': 'calendar_today_rounded',
        'total_values_count': 2,
        'active_values_count': 2,
        'is_owner': true,
        'creator_name': 'Aarav Sharma',
        'description': 'Configured academic year labels across ERP modules',
        'stats': {'total_values': 2, 'active_values': 2, 'inactive_values': 0, 'used_in_module': 'Academics'},
        'usage': {'modules': ['Academics', 'Admissions'], 'tables': ['classes']},
      },
    };
  }
  if (path.endsWith('/lookups')) {
    return {
      'success': true,
      'page': 1,
      'page_size': 10,
      'total_records': 1,
      'total_pages': 1,
      'data': [
        {
          'id': 'k1',
          'key_name': 'Academic Years',
          'key_code': 'ACADEMIC_YEARS_CONFIGURATION_LIST',
          'key_type': 'SYSTEM',
          'status': 'ACTIVE',
          'icon': 'calendar_today_rounded',
          'total_values_count': 2,
          'active_values_count': 2,
          'is_owner': true,
          'creator_name': 'Aarav Sharma',
          'description': 'Configured academic year labels across ERP modules',
        }
      ],
    };
  }
  if (path.contains('/infra/stats') || path.endsWith('/platform/infra')) {
    return {
      'success': true,
      'data': {
        'refreshed_at': '2026-12-06T09:30:00Z',
        'metrics': {
          'total_institutions': 19,
          'active_institutions': 19,
          'total_systems': 27,
          'healthy_systems': 25,
          'healthy_servers': 25,
          'total_servers': 27,
          'warning_systems': 1,
          'critical_systems': 1,
          'uptime_avg': 99.78,
          'uptime_pct': 99.78,
          'incidents': 2,
          'active_alerts': 2,
          'total_requests': '14.0K',
          'requests_24h': 13968,
          'requests_7d': 13980,
          'rpm': 20.0,
          'err_5xx_24h': 31,
          'error_rate_pct': 0.22,
          'avg_response_ms': 108.0,
          'p95_response_ms': 541.0,
          'data_transfer': '245.5 MB',
        },
        'health_summary': {'healthy': 25, 'warning': 1, 'critical': 1},
        'gauges': {
          'cpu': 24.5,
          'cpu_usage': 24.5,
          'memory': 42.1,
          'memory_usage': 42.1,
          'memory_detail': '6.52 / 15.50 GB',
          'disk': 28.0,
          'disk_usage': 28.0,
          'disk_detail': '26.7 GB Docker',
          'network': 18.0,
          'network_io': 18.0,
          'network_detail': '4.20 Mbps',
        },
        'docker_info': {
          'available': true,
          'server_version': '29.7.2',
          'ncpu': 20,
          'mem_total_gb': 15.5,
          'mem_used_gb': 6.52,
          'containers_total': 27,
          'containers_running': 26,
          'containers_healthy': 25,
          'stacks': ['edushamiit', 'super-solar'],
        },
        'containers': [
          {
            'id': 'c1',
            'short_id': 'ded3a44917a1',
            'name': 'edushamiit-api',
            'project': 'edushamiit',
            'service': 'api',
            'image': 'nehanareshupadhyay/erpshamiit:latest',
            'state': 'running',
            'status_text': 'Up 7 hours (healthy)',
            'health': 'healthy',
            'cpu_pct': 4.4,
            'memory_mb': 1213.8,
            'memory_limit_mb': 15877,
            'memory_pct': 7.6,
            'net_rx_mb': 14.2,
            'net_tx_mb': 8.5,
            'pids': 18,
            'ports': ['8000/tcp'],
          },
          {
            'id': 'c2',
            'short_id': 'e55c2e3d655c',
            'name': 'supabase_edge_runtime_super-solar',
            'project': 'super-solar',
            'service': 'edge',
            'image': 'public.ecr.aws/supabase/edge-runtime:v1.79.5',
            'state': 'exited',
            'status_text': 'Exited (255) 3 days ago',
            'health': 'critical',
            'cpu_pct': 0.0,
            'memory_mb': 0.0,
            'memory_limit_mb': 15877,
            'memory_pct': 0.0,
            'net_rx_mb': 0.0,
            'net_tx_mb': 0.0,
            'pids': 0,
            'ports': [],
          },
        ],
        'servers': [
          {'id': 'ded3a44917a1', 'name': 'edushamiit-api', 'project': 'edushamiit', 'status': 'healthy', 'status_text': 'Up 7 hours (healthy)', 'cpu_usage': 4.4, 'memory_usage': 7.6, 'memory_mb': 1213.8},
          {'id': 'a3d73fb6beff', 'name': 'edushamiit-redis', 'project': 'edushamiit', 'status': 'healthy', 'status_text': 'Up 7 hours (healthy)', 'cpu_usage': 0.2, 'memory_usage': 0.1, 'memory_mb': 1.3},
        ],
        'services_status': [
          {'name': 'Web Gateway (Nginx)', 'port': 8082, 'status': 'operational', 'memory_mb': 18.0, 'host_server': 'edushamiit-nginx', 'uptime': 'Up 7 hours'},
          {'name': 'FastAPI Core & Platform Engine', 'port': 8000, 'status': 'operational', 'memory_mb': 1213.8, 'host_server': 'edushamiit-api', 'uptime': 'Up 7 hours (healthy)'},
        ],
        'alerts': [
          {'id': 'a1', 'title': 'Backup failed for hr-module', 'institute': 'EduSHAMIIT International Institute', 'severity': 'warning', 'source': 'database', 'acknowledgable': true},
          {'id': 'docker:e55c', 'title': 'Container exited: supabase_edge_runtime_super-solar', 'institute': 'Docker Stack • super-solar', 'severity': 'critical', 'source': 'docker', 'container_name': 'supabase_edge_runtime_super-solar', 'acknowledgable': false},
        ],
        'institutions_overview': [
          {'institute_id': sid, 'name': 'EduSHAMIIT International Institute', 'status': 'Healthy', 'uptime': '99.98%', 'response_time': '122ms', 'p95_time': '510ms', 'requests': '8.7K', 'active_users_15m': 14, 'storage': '191.9 MB / 25.0 GB', 'alerts': 1},
        ],
        'response_time_chart': [
          {'date': '2026-12-05', 'label': 'Dec 05', 'requests': 4200, 'avg_response_ms': 98.0, 'p95_response_ms': 410.0},
          {'date': '2026-12-06', 'label': 'Dec 06', 'requests': 9768, 'avg_response_ms': 108.0, 'p95_response_ms': 541.0},
        ],
        'hourly_chart': [
          {'hour': '14:00', 'requests': 1200, 'avg_response_ms': 105.0, 'p95_response_ms': 480.0},
          {'hour': '15:00', 'requests': 1450, 'avg_response_ms': 112.0, 'p95_response_ms': 520.0},
        ],
        'pg_health': {
          'db_name': 'postgres',
          'db_size_pretty': '154 MB',
          'numbackends': 19,
          'max_connections': 100,
          'active_connections': 2,
          'idle_connections': 15,
          'cache_hit_ratio_pct': 99.98,
          'xact_commit': 76372,
          'xact_rollback': 422,
          'deadlocks': 0,
        },
        'active_queries': [
          {'pid': 421, 'duration_ms': 12.4, 'query_preview': 'SELECT fn_platform_get_infra_overview(NULL, NULL, NULL)'},
        ],
        'redis_health': {
          'connected': true,
          'version': '7.4.11',
          'ping_ms': 1.8,
          'used_memory_human': '1.34M',
          'hit_rate_pct': 66.8,
          'connected_clients': 20,
          'ops_per_sec': 1,
          'dbsize_keys': 26,
        },
        'backups_health': {'last_status': 'completed', 'last_size_mb': 149.44, 'total_backups': 1},
        'top_endpoints': [
          {'method': 'GET', 'path': '/api/live-chat/admin/active-rings', 'hits': 5988, 'err_5xx': 0, 'avg_ms': 4.6, 'p95_ms': 10.8},
          {'method': 'GET', 'path': '/api/platform/dashboard', 'hits': 166, 'err_5xx': 0, 'avg_ms': 181.6, 'p95_ms': 1049.3},
        ],
        'recent_errors': [
          {'method': 'POST', 'path': '/api/v1/reports/export', 'status_code': 500, 'response_time_ms': 1420.0, 'created_at': '2026-12-06T09:15:00Z'},
        ],
      },
    };
  }
  return {'success': true, 'data': {}};
}

class _MockHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeHttpClient();
}

class _FakeHttpClient implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeHttpClientRequest(url);
  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientRequest implements HttpClientRequest {
  @override
  final Uri uri;
  _FakeHttpClientRequest(this.uri);
  @override
  Encoding get encoding => utf8;
  @override
  String get method => 'GET';
  @override
  final HttpHeaders headers = _FakeHttpHeaders();
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  int contentLength = 0;
  @override
  bool persistentConnection = false;
  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }
  @override
  Future<void> flush() async {}
  @override
  Future<HttpClientResponse> close() async =>
      _FakeHttpClientResponse(jsonEncode(_mockPayloadForPath(uri.path)));
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void forEach(void Function(String name, List<String> values) action) {
    action('content-type', ['application/json; charset=utf-8']);
  }
  @override
  String? value(String name) =>
      name.toLowerCase() == 'content-type' ? 'application/json; charset=utf-8' : null;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientResponse extends Stream<List<int>> implements HttpClientResponse {
  final List<int> _bytes;
  _FakeHttpClientResponse(String body) : _bytes = utf8.encode(body);
  @override
  int get statusCode => 200;
  @override
  String get reasonPhrase => 'OK';
  @override
  int get contentLength => _bytes.length;
  @override
  HttpHeaders get headers => _FakeHttpHeaders();
  @override
  bool get persistentConnection => false;
  @override
  bool get isRedirect => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      Stream<List<int>>.fromIterable([_bytes]).listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<void> _pumpAcrossViewports(
  WidgetTester tester,
  String name,
  Widget Function() builder, {
  String initialLocation = '/',
}) async {
  const viewports = [
    (label: 'Desktop 1440x900', size: Size(1440, 900)),
    (label: 'Desktop 1440x960', size: Size(1440, 960)),
    (label: 'Laptop 1280x660', size: Size(1280, 660)),
    (label: 'Laptop Content 980x660', size: Size(980, 660)),
    (label: 'Mobile 390x844', size: Size(390, 844)),
  ];

  final captured = <String>[];
  final prevOnError = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    final msg = details.toString();
    if (msg.contains('overflowed') || msg.contains('RenderFlex')) {
      captured.add(msg.split('\n').take(18).join('\n'));
    } else {
      prevOnError?.call(details);
    }
  };
  try {
    tester.view.physicalSize = viewports.first.size;
    tester.view.devicePixelRatio = 1.0;

    final router = GoRouter(
      initialLocation: initialLocation,
      routes: [
        GoRoute(
          path: '/',
          builder: (_, __) => Scaffold(body: builder()),
        ),
        GoRoute(
          path: '/platform/:rest(.*)',
          builder: (_, __) => Scaffold(body: builder()),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformAuthProvider.overrideWith(
            (ref) => _TestPlatformAuthNotifier(const PlatformAuthState(
              isAuthenticated: true,
              isPlatformOwner: true,
              user: {
                'full_name': 'Aarav Sharma',
                'email': 'owner@edushamiit.com',
                'roles': [
                  {'code': 'PLATFORM_OWNER', 'display_name': 'Platform Owner'}
                ],
              },
            )),
          ),
          supportSessionProvider.overrideWith(
            (ref) => _TestSupportSessionNotifier(const SupportSessionState()),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    if (captured.isNotEmpty) {
      fail('Layout overflow in $name @ ${viewports.first.label}:\n${captured.join('\n---\n')}');
    }

    for (final vp in viewports.skip(1)) {
      tester.view.physicalSize = vp.size;
      tester.view.devicePixelRatio = 1.0;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      if (captured.isNotEmpty) {
        fail('Layout overflow in $name @ ${vp.label}:\n${captured.join('\n---\n')}');
      }
    }
  } finally {
    FlutterError.onError = prevOnError;
    tester.view.resetPhysicalSize();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _MockHttpOverrides();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await CacheService().init();
    ApiService.isPlatformMode = true;
    ApiService.platformUser = {
      'id': '00000000-0000-0000-0000-000000000001',
      'full_name': 'Aarav Sharma',
      'email': 'owner@edushamiit.com',
      'is_platform_owner': true,
    };
  });

  group('Multi-Viewport Layout Regression (Mobile 390x844, Laptop 1280x660, Desktop 1440x960)', () {
    final cases = <(String, Widget Function())>[
      ('PlatformDashboardScreen', () => const PlatformDashboardScreen()),
      ('PlatformCompliance Tab 0 Documents', () => const PlatformComplianceScreen(initialTab: 0)),
      ('PlatformCompliance Tab 1 Acceptances', () => const PlatformComplianceScreen(initialTab: 1)),
      ('PlatformCompliance Tab 2 DPDP', () => const PlatformComplianceScreen(initialTab: 2)),
      ('PlatformCompliance Tab 3 Retention', () => const PlatformComplianceScreen(initialTab: 3)),
      ('PlatformCompliance Tab 4 Governance', () => const PlatformComplianceScreen(initialTab: 4)),
      ('PlatformSubscriptions Tab 0 Plans', () => const PlatformSubscriptionsScreen(initialTab: 0)),
      ('PlatformSubscriptions Tab 1 Subs', () => const PlatformSubscriptionsScreen(initialTab: 1)),
      ('PlatformSubscriptions Tab 2 Invoices', () => const PlatformSubscriptionsScreen(initialTab: 2)),
      ('PlatformInstitutesScreen', () => const PlatformInstitutesScreen()),
      ('PlatformInstituteDetailScreen', () => const PlatformInstituteDetailScreen(instituteId: '11111111-1111-1111-1111-111111111111')),
      ('PlatformInstituteRegisterScreen', () => const PlatformInstituteRegisterScreen()),
      ('PlatformAnalytics Tab 0 Overview', () => const PlatformAnalyticsScreen(initialTab: 0)),
      ('PlatformAnalytics Tab 1 Usage', () => const PlatformAnalyticsScreen(initialTab: 1)),
      ('PlatformAnalytics Tab 2 Cohorts', () => const PlatformAnalyticsScreen(initialTab: 2)),
      ('PlatformAnalytics Tab 3 InstitutesRisk', () => const PlatformAnalyticsScreen(initialTab: 3)),
      ('PlatformDataBackups Tab 0 Storage', () => const PlatformDataBackupsScreen(initialTab: 0)),
      ('PlatformDataBackups Tab 1 Backups', () => const PlatformDataBackupsScreen(initialTab: 1)),
      ('PlatformDataBackups Tab 2 Deletions', () => const PlatformDataBackupsScreen(initialTab: 2)),
      ('PlatformDataBackups Tab 3 Isolation', () => const PlatformDataBackupsScreen(initialTab: 3)),
      ('PlatformConfig Tab 0 Branding', () => const PlatformConfigScreen(initialTab: 0)),
      ('PlatformConfig Tab 1 Security', () => const PlatformConfigScreen(initialTab: 1)),
      ('PlatformConfig Tab 2 Providers', () => const PlatformConfigScreen(initialTab: 2)),
      ('PlatformConfig Tab 3 Operations', () => const PlatformConfigScreen(initialTab: 3)),
      ('PlatformConfig Tab 4 Versions', () => const PlatformConfigScreen(initialTab: 4)),
      ('PlatformConfig Tab 5 Lookups', () => const PlatformConfigScreen(initialTab: 5)),
      ('PlatformDomainsScreen', () => const PlatformDomainsScreen()),
      ('Shell + PlatformDomainsScreen', () => const PlatformShellScreen(child: PlatformDomainsScreen())),
      ('PlatformUsersScreen', () => const PlatformUsersScreen()),
      ('PlatformRoles Tab 0', () => const PlatformRolesScreen(initialTab: 0)),
      ('PlatformRoles Tab 1', () => const PlatformRolesScreen(initialTab: 1)),
      ('PlatformAuditLogsScreen', () => const PlatformAuditLogsScreen()),
      ('PlatformInfraScreen', () => const PlatformInfraScreen()),
      ('PlatformApisScreen', () => const PlatformApisScreen()),
      ('PlatformVaultScreen', () => const PlatformVaultScreen()),
      ('PlatformAnnouncementsScreen', () => const PlatformAnnouncementsScreen()),
      ('PlatformNotificationsScreen', () => const PlatformNotificationsScreen()),
      ('PlatformLookupsScreen', () => const PlatformLookupsScreen()),
      ('PlatformSupportSessionsScreen', () => const PlatformSupportSessionsScreen()),
      ('PlatformTicketsScreen', () => const PlatformTicketsScreen()),
      ('Shell + PlatformTicketsScreen', () => const PlatformShellScreen(child: PlatformTicketsScreen())),
      ('ModuleToggle Tab 0 All', () => const ModuleToggleScreen(initialTab: 0)),
      ('Shell + ModuleToggle Tab 0', () => const PlatformShellScreen(child: ModuleToggleScreen(initialTab: 0))),
      ('ModuleToggle Tab 1 Categories', () => const ModuleToggleScreen(initialTab: 1)),
      ('ModuleToggle Tab 2 Assign', () => const ModuleToggleScreen(initialTab: 2)),
      ('ModuleToggle Tab 3 Requests', () => const ModuleToggleScreen(initialTab: 3)),
      ('PlatformWorkScreen', () => const PlatformWorkScreen()),
      ('PlatformCalendarScreen', () => const PlatformCalendarScreen()),
      ('PlatformMessagesScreen', () => const PlatformMessagesScreen()),
      ('PlatformAiChatScreen', () => const PlatformAiChatScreen()),
      ('PlatformShellScreen', () => const PlatformShellScreen(child: PlatformDashboardScreen())),
      ('Router AdminInstitutesScreen', () => const AdminInstitutesScreen()),
      ('Router AdminUsersScreen', () => const AdminUsersScreen()),
      ('Router AdminRoles Tab 0', () => const AdminRolesScreen(initialTab: 0)),
      ('Shell + AdminRoles Tab 0', () => const PlatformShellScreen(child: AdminRolesScreen(initialTab: 0))),
      ('Router AdminRoles Tab 1', () => const AdminRolesScreen(initialTab: 1)),
      ('Router AdminRoles Tab 2', () => const AdminRolesScreen(initialTab: 2)),
      ('Router AuditLogScreen', () => const AuditLogScreen()),
      ('Router AlertsNotificationsScreen', () => const AlertsNotificationsScreen()),
      ('Router AdminInfraMonitor Tab 0', () => const AdminInfraMonitorScreen(initialTab: 0)),
      ('Router AdminInfraMonitor Tab 1', () => const AdminInfraMonitorScreen(initialTab: 1)),
      ('Router AdminInfraMonitor Tab 2', () => const AdminInfraMonitorScreen(initialTab: 2)),
      ('Router AdminInfraMonitor Tab 3', () => const AdminInfraMonitorScreen(initialTab: 3)),
      ('Router ApisScreen', () => const ApisScreen()),
      ('Router LookupManagementScreen', () => const LookupManagementScreen()),
      ('Router WorkManagement Tab 0', () => const WorkManagementScreen(initialTabIndex: 0)),
      ('Router WorkManagement Tab 1', () => const WorkManagementScreen(initialTabIndex: 1)),
      ('Router VaultSecretsScreen', () => const VaultSecretsScreen()),
      ('Router UniversalCalendarScreen', () => const UniversalCalendarScreen()),
      ('Router AnnouncementsScreen', () => const AnnouncementsScreen()),
      ('Router MessagingScreen', () => const MessagingScreen(role: 'platform_owner')),
      ('Router AiChatScreen', () => const AiChatScreen(launchedFrom: 'platform')),
      ('Router MyProfileScreen', () => const MyProfileScreen()),
    ];

    for (final c in cases) {
      testWidgets('${c.$1} has ZERO overflow on Mobile, Laptop & Desktop', (tester) async {
        await _pumpAcrossViewports(tester, c.$1, c.$2);
      });
    }

    testWidgets('AdminRoles Tab 0 loads live mock roles cleanly', (tester) async {
      await _pumpAcrossViewports(
        tester,
        'Shell + AdminRoles Tab 0 Data Check',
        () => const PlatformShellScreen(child: AdminRolesScreen(initialTab: 0)),
        initialLocation: '/platform/roles?tab=0',
      );
      expect(find.text('Direct Permissions'), findsWidgets);
    });
  });
}
