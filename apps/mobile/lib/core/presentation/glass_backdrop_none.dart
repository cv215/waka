import 'package:flutter/widgets.dart';

/// Outside a browser there is no page element to blur: nothing is drawn under the glass.
Widget glassBackdrop({required double radius}) => const SizedBox.shrink();

bool get glassBackdropBlurs => false;
