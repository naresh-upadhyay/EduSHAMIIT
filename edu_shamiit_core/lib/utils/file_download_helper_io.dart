import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

Future<void> _writeBytesToDevice(List<int> bytes, String fileName) async {
  try {
    final safeName = p.basename(fileName).isEmpty ? 'export.bin' : p.basename(fileName);
    Directory? dir;
    try {
      dir = await getDownloadsDirectory();
    } catch (_) {}
    dir ??= await getApplicationDocumentsDirectory();
    final outFile = File(p.join(dir.path, safeName));
    await outFile.writeAsBytes(bytes, flush: true);
    debugPrint('[FileDownload] Saved ${bytes.length} bytes to ${outFile.path}');
  } catch (e) {
    debugPrint('[FileDownload] Native save failed: $e');
  }
}

void downloadFileImpl(String content, String fileName) {
  unawaited(_writeBytesToDevice(utf8.encode(content), fileName));
}

void downloadBytesImpl(
  List<int> bytes,
  String fileName, {
  String mimeType = 'application/pdf',
}) {
  unawaited(_writeBytesToDevice(bytes, fileName));
}
