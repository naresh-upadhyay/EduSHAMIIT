import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_core/screens/documents/widgets/document_dialogs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
      'Bug #1 & #17: DocumentRequestDialog targets Role/Department/Users and BulkActionBar renders Share button',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());
    String? submittedTargetType;
    List<String> submittedRoles = const [];
    bool bulkShareTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                BulkActionBar(
                  selectedCount: 2,
                  onBulkShare: () => bulkShareTapped = true,
                  onBulkMove: () {},
                  onBulkStar: () {},
                  onBulkDownload: () {},
                  onBulkTrash: () {},
                  onClear: () {},
                ),
                DocumentRequestDialog(
                  availableRoles: const [
                    {'code': 'Teacher', 'label': 'Teacher'},
                    {'code': 'Accountant', 'label': 'Accountant'},
                  ],
                  availableDepartments: const ['Academics', 'Finance'],
                  onSubmit: ({
                    required String title,
                    String? description,
                    String category = 'General',
                    String priority = 'Medium',
                    String? requiredByDate,
                    String targetType = 'general',
                    List<String> targetRoles = const [],
                    List<String> targetDepartments = const [],
                    List<String> targetUserIds = const [],
                  }) async {
                    submittedTargetType = targetType;
                    submittedRoles = targetRoles;
                    return true;
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify Bulk Share button exists and fires (Bug #17)
    expect(find.text('Share'), findsOneWidget);
    await tester.tap(find.text('Share'));
    expect(bulkShareTapped, isTrue);

    // Verify Request Target Audience chips (Bug #1)
    expect(find.text('By Role'), findsOneWidget);
    expect(find.text('By Department'), findsOneWidget);
    expect(find.text('Specific User(s)'), findsOneWidget);

    await tester.ensureVisible(find.text('By Role'));
    await tester.tap(find.text('By Role'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Accountant'));
    await tester.tap(find.text('Accountant'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Request Title *'),
      'Fee Structure PDF',
    );
    await tester.ensureVisible(find.text('Submit Request'));
    await tester.tap(find.text('Submit Request'));
    await tester.pumpAndSettle();

    expect(submittedTargetType, 'role');
    expect(submittedRoles, ['Accountant']);
  });

  testWidgets(
      'Bug #1 & #18: DocumentRequestsManagerDialog matches New under Pending, shows View/Download, and isDeleted blocks canShare',
      (tester) async {
    final activeDoc = DocumentModel.fromJson({
      'id': 'doc-1',
      'institute_id': 'inst-1',
      'title': 'Fee Receipt.pdf',
      'file_name': 'fee_receipt.pdf',
      'file_type': 'PDF',
      'file_size': 1024,
      'category': 'Finance',
      'department': 'Finance',
      'created_at': DateTime.now().toIso8601String(),
      'is_deleted': false,
      'can_share': true,
    });
    final trashedDoc = DocumentModel.fromJson({
      'id': 'doc-2',
      'title': 'Old Notice.pdf',
      'file_name': 'old_notice.pdf',
      'file_type': 'PDF',
      'file_size': 512,
      'category': 'General',
      'is_deleted': true,
      'can_share': true,
      'created_at': DateTime.now().toIso8601String(),
    });
    expect(trashedDoc.isDeleted, isTrue);
    expect(trashedDoc.canShare, isFalse);

    final reqs = [
      DocumentRequestModel(
        id: 'req-new',
        requesterName: 'Parent A',
        title: 'Bonafide Letter',
        category: 'Academic',
        priority: 'High',
        status: 'New',
        targetType: 'role',
        targetRoles: const ['Admin'],
        createdAt: DateTime.now(),
      ),
      DocumentRequestModel(
        id: 'req-done',
        requesterName: 'Parent B',
        title: 'Receipt Copy',
        category: 'Finance',
        priority: 'Medium',
        status: 'Fulfilled',
        fulfilledDocumentId: 'doc-1',
        fulfilledDocumentTitle: 'Fee Receipt.pdf',
        createdAt: DateTime.now(),
      ),
    ];

    String? previewedDocId;
    String? downloadedDocId;

    await tester.pumpWidget(
      MaterialApp(
        home: DocumentRequestsManagerDialog(
          requests: reqs,
          availableDocuments: [activeDoc],
          onRefresh: ({status}) async {},
          onUpdateStatus: (id, {required status, responseNotes}) async => true,
          onFulfill: (id, {required documentId, responseNotes}) async => true,
          onPreviewDocument: (docId) => previewedDocId = docId,
          onDownloadDocument: (docId) => downloadedDocId = docId,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Fulfilled: Fee Receipt.pdf'), findsOneWidget);
    await tester.tap(find.text('Download'));
    expect(downloadedDocId, 'doc-1');

    // Selecting 'Pending' chip should include status == 'New'
    await tester.tap(find.text('Pending').first);
    await tester.pumpAndSettle();
    expect(find.text('Bonafide Letter'), findsOneWidget);
    expect(previewedDocId, isNull);
  });

  testWidgets(
      'Bug #13 & #14: CMSSearchField invokes setState for clear button and InstituteSectionRenderer image_block renders Primary CTA',
      (tester) async {
    String latestQuery = '';
    final ctrl = TextEditingController();
    addTearDown(ctrl.dispose);

    final bundle = InstituteWebsiteBundle(
      institute: const InstituteInfo(id: 'inst-1', name: 'Test Academy', code: 'TA'),
      theme: const InstituteThemeConfig(brandName: 'Test Academy'),
    );
    final imageSection = WebsitePageSection(
      id: 'sec-img-1',
      sectionKey: 'image_block',
      sectionType: 'image_block',
      title: 'Campus Event Banner',
      subtitle: 'Join Annual Day',
      sortOrder: 1,
      isVisible: true,
      config: const {
        'image_url': '/api/v1/public/media-asset/subpage_hero_campus.png',
        'primary_label': 'Explore Academics',
        'primary_route': '/academics',
        'secondary_label': 'Contact Us',
        'secondary_route': '/contact',
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                CMSSearchField(
                  controller: ctrl,
                  hint: 'Search media...',
                  onChanged: (v) => latestQuery = v,
                ),
                InstituteSectionRenderer(
                  bundle: bundle,
                  sections: [imageSection],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Explore Academics'), findsOneWidget);
    expect(find.text('Contact Us'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'annual');
    await tester.pump(const Duration(milliseconds: 350));
    expect(latestQuery, 'annual');
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
  });
}
