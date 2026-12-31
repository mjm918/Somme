import 'package:flutter/widgets.dart';

/// Stays at the newest output while the view is at the end, like a
/// terminal does, with no jump: the place is fixed in the same frame the
/// new rows are laid out.
class FollowPhysics extends ScrollPhysics {
  const FollowPhysics({super.parent});

  @override
  FollowPhysics applyTo(ScrollPhysics? ancestor) => FollowPhysics(parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final atEnd = !oldPosition.hasContentDimensions || oldPosition.pixels >= oldPosition.maxScrollExtent - 2;
    if (atEnd && !isScrolling) return newPosition.maxScrollExtent;
    return super.adjustPositionForNewDimensions(oldPosition: oldPosition, newPosition: newPosition, isScrolling: isScrolling, velocity: velocity);
  }
}
