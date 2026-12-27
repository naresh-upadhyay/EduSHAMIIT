import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'institute_section_renderer.dart';
import 'institute_website_models.dart';
import 'institute_website_provider.dart';

/// Multi-tenant Public Homepage driven dynamically by `fn_public_render_institute_website`.
class InstituteHomeScreen extends ConsumerWidget {
  const InstituteHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncBundle = ref.watch(instituteWebsiteProvider);

    return asyncBundle.when(
      loading: () => const SizedBox(
        height: 460,
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (_, __) => InstituteSectionRenderer(
        bundle: InstituteWebsiteBundle(
          institute: const InstituteInfo(id: '', name: '', code: ''),
          theme: const InstituteThemeConfig(),
          navigation: InstituteWebsiteBundle.fallbackStructuralNav,
        ),
        sections: const [],
      ),
      data: (bundle) => InstituteSectionRenderer(
        bundle: bundle,
        sections: bundle.homepageSections,
      ),
    );
  }
}
