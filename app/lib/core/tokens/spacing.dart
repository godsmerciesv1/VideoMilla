import 'package:flutter/foundation.dart';

/// The 4 px grid. The only gaps widgets may use; unrelated elements never
/// share one uniform gap.
@immutable
class AppSpace {
  const AppSpace();

  double get s2 => 2;
  double get s4 => 4;
  double get s8 => 8;
  double get s16 => 16;
  double get s24 => 24;
  double get s32 => 32;
  double get s48 => 48;
  double get s64 => 64;

  /// Minimum touch target on both axes.
  double get minTarget => 48;

  /// Height of a button or a field row.
  double get control => 52;

  /// The widest a bottom sheet gets on a wide screen.
  double get sheetMaxWidth => 560;

  /// The widest the content column gets on a wide screen.
  double get contentMaxWidth => 960;
}
