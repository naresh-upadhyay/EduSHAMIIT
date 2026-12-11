import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';


class InstituteActivationScreen extends StatefulWidget {
  final String? initialToken;
  const InstituteActivationScreen({super.key, this.initialToken});

  @override
  State<InstituteActivationScreen> createState() => _InstituteActivationScreenState();
}

class _InstituteActivationScreenState extends State<InstituteActivationScreen> {
  final _formKey = GlobalKey<FormState>();
  final _tokenCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  Map<String, dynamic>? _inviteInfo;
  bool _loadingInfo = false;
  bool _submitting = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialToken != null && widget.initialToken!.isNotEmpty) {
      _tokenCtrl.text = widget.initialToken!;
      _lookupToken();
    }
  }

  @override
  void dispose() {
    _tokenCtrl.dispose();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _passCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _lookupToken() async {
    final tok = _tokenCtrl.text.trim();
    if (tok.isEmpty) return;
    setState(() => _loadingInfo = true);
    try {
      final res = await ApiService().get('/platform/auth/invitation/$tok', useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        final d = Map<String, dynamic>.from(res['data'] as Map);
        setState(() {
          _inviteInfo = d;
          _nameCtrl.text = (d['full_name'] ?? '').toString();
        });
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, 'Invitation lookup failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _loadingInfo = false);
    }
  }

  Future<void> _activate() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _submitting = true);
    try {
      final res = await ApiService().post('/platform/auth/accept-invitation', {
        'token': _tokenCtrl.text.trim(),
        'password': _passCtrl.text,
        'full_name': _nameCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
      });
      if (res['success'] == true) {
        setState(() => _done = true);
        if (mounted) showPlatformToast(context, 'Account activated! Please sign in to your Institute ERP.');
      } else {
        if (mounted) showPlatformToast(context, (res['detail'] ?? 'Activation failed').toString(), isError: true);
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isCompact = MediaQuery.sizeOf(context).width < 420;
    return Scaffold(
      appBar: AppBar(title: const Text('Activate Institute Administrator Account')),
      body: SafeArea(
        top: false,
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(isCompact ? 14 : 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: PlatformSectionCard(
              title: _done ? 'Activation Complete' : 'Complete Institute Admin Onboarding',
              subtitle: _done
                  ? 'Your primary institute administrator credentials are ready.'
                  : 'Enter your invitation token and choose a secure password.',
              child: _done
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 56),
                        const SizedBox(height: 16),
                        PlatformPageHeader.primaryButton(
                          onPressed: () => context.go('/login'),
                          icon: Icons.login,
                          label: 'Proceed to Institute ERP Login',
                        ),
                      ],
                    )
                  : Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: _tokenCtrl,
                                  decoration: const InputDecoration(labelText: 'Activation Token *'),
                                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Token required' : null,
                                ),
                              ),
                              const SizedBox(width: 8),
                              PlatformPageHeader.secondaryButton(
                                context: context,
                                onPressed: _loadingInfo ? null : _lookupToken,
                                icon: Icons.verified_outlined,
                                label: 'Verify',
                              ),
                            ],
                          ),
                          if (_inviteInfo != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                'Institute: ${_inviteInfo!['institute_name']} (${_inviteInfo!['institute_code']})\nEmail: ${_inviteInfo!['email']} • Status: ${_inviteInfo!['status']}',
                                style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                          const SizedBox(height: 14),
                          TextFormField(
                            controller: _nameCtrl,
                            decoration: const InputDecoration(labelText: 'Administrator Full Name *'),
                            validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _phoneCtrl,
                            decoration: const InputDecoration(labelText: 'Phone Number'),
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _passCtrl,
                            obscureText: true,
                            decoration: const InputDecoration(labelText: 'New Password (min 8 chars) *'),
                            validator: (v) => (v == null || v.length < 8) ? 'Minimum 8 characters' : null,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _confirmCtrl,
                            obscureText: true,
                            decoration: const InputDecoration(labelText: 'Confirm Password *'),
                            validator: (v) => v != _passCtrl.text ? 'Passwords do not match' : null,
                          ),
                          const SizedBox(height: 18),
                          PlatformPageHeader.primaryButton(
                            onPressed: _submitting ? null : _activate,
                            icon: Icons.check_circle_outline,
                            label: _submitting ? 'Activating...' : 'Activate Admin Account',
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}
