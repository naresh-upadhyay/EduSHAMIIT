void initShamiitWebLinkTracker({
  required bool Function() wasNewTabJustTriggered,
  required void Function() markNewTabTriggered,
  required void Function(String url) openNewTabUrl,
}) {}

bool shamiitWebHasRecentNewTabModifier() => false;

bool shamiitWebLastPointerTargetedAnchor() => false;
