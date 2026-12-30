import 'package:edu_shamiit_core/models/document_model.dart';
import 'package:edu_shamiit_core/screens/documents/widgets/document_preview_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
      'DocumentPreviewPanel attaches token to internal /preview image thumbnails',
      (tester) async {
    final doc = DocumentModel(
      id: 'doc-img-01',
      instituteId: 'inst-01',
      ownerId: 'u1',
      ownerName: 'Admin User',
      title: 'School Campus Photo',
      fileName: 'campus.png',
      fileUrl: '/api/documents/doc-img-01/download',
      fileType: 'png',
      mimeType: 'image/png',
      fileSize: 1024,
      category: DocumentCategory.myUploads,
      department: 'Administration',
      createdAt: DateTime(2026, 12, 30),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 600,
            child: DocumentPreviewPanel(
              document: doc,
              authToken: 'tok_test_123',
              onDownload: () {},
              onShare: () {},
              onFullscreen: () {},
              onExternalOpen: () {},
            ),
          ),
        ),
      ),
    );

    final image = tester.widget<Image>(find.byType(Image));
    final netImage = image.image as NetworkImage;
    expect(netImage.url, contains('/api/documents/doc-img-01/preview'));
    expect(netImage.url, contains('token=tok_test_123'));
    expect(netImage.url, isNot(contains('/download')));
  });
}
