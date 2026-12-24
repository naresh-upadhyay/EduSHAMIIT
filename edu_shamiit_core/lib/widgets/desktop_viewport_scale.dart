import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Scales the entire application viewport on wide desktop web screens according
/// to the user's configured zoom preference (default `1.0` = 100% browser
/// zoom) while keeping mobile/tablet viewports (`< minDesktopWidth`) at 1.0x.
class DesktopViewportScale extends StatefulWidget {
  final Widget child;
  final double scale;
  final double minDesktopWidth;

  const DesktopViewportScale({
    super.key,
    required this.child,
    this.scale = 1.0,
    this.minDesktopWidth = 900.0,
  });

  @override
  State<DesktopViewportScale> createState() => _DesktopViewportScaleState();
}

class _DesktopViewportScaleState extends State<DesktopViewportScale> {
  final GlobalKey _childKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final keyedChild = KeyedSubtree(key: _childKey, child: widget.child);
    final scale = widget.scale;
    if (!kIsWeb || scale <= 0 || (scale - 1.0).abs() < 0.001) {
      return keyedChild;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final maxH = constraints.maxHeight;
        if (!maxW.isFinite || !maxH.isFinite || maxW < widget.minDesktopWidth) {
          return keyedChild;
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
                  child: keyedChild,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
