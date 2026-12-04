import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Scales the entire application viewport on wide desktop web screens so
/// 100% browser zoom renders with crisp 75%-zoom information density while
/// keeping mobile/tablet viewports (`< minDesktopWidth`) at 1.0x.
class DesktopViewportScale extends StatelessWidget {
  final Widget child;
  final double scale;
  final double minDesktopWidth;

  const DesktopViewportScale({
    super.key,
    required this.child,
    this.scale = 0.75,
    this.minDesktopWidth = 900.0,
  });

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb || scale <= 0 || scale >= 1.0) {
      return child;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final maxH = constraints.maxHeight;
        if (!maxW.isFinite || !maxH.isFinite || maxW < minDesktopWidth) {
          return child;
        }

        final scaledWidth = maxW / scale;
        final scaledHeight = maxH / scale;
        final mq = MediaQuery.of(context);
        final scaledMq = mq.copyWith(
          size: Size(scaledWidth, scaledHeight),
          padding: mq.padding / scale,
          viewPadding: mq.viewPadding / scale,
          viewInsets: mq.viewInsets / scale,
          systemGestureInsets: mq.systemGestureInsets / scale,
        );

        return SizedBox(
          width: maxW,
          height: maxH,
          child: Center(
            child: OverflowBox(
              minWidth: scaledWidth,
              maxWidth: scaledWidth,
              minHeight: scaledHeight,
              maxHeight: scaledHeight,
              child: Transform.scale(
                scale: scale,
                alignment: Alignment.center,
                child: MediaQuery(
                  data: scaledMq,
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
