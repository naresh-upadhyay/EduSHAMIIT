import 'dart:async';

import 'package:edu_shamiit_core/utils/tab_url_sync.dart';

import 'admin_web_helper_stub.dart'
    if (dart.library.html) 'admin_web_helper_web.dart';

StreamSubscription? listenAdminTabChanged(void Function() onChanged) =>
    listenAdminTabChangedImpl(onChanged);

String getAdminWindowHref(String fallback) => getAdminWindowHrefImpl(fallback);

void syncAdminTabUrl(String path, int tabIndex) {
  updateTabUrl(path, tabIndex);
  syncAdminTabUrlImpl(path, tabIndex);
}

void dispatchAdminTabChanged() {
  dispatchTabChanged();
  dispatchAdminTabChangedImpl();
}

StreamSubscription? interceptAdminCtrlK() => interceptAdminCtrlKImpl();

void openHtmlPreviewTab(String htmlContent) =>
    openHtmlPreviewTabImpl(htmlContent);
