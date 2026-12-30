import 'package:flutter/widgets.dart';

import 'google_wording.dart';

/// Android has no Google-drawn button: GoogleContinueButton shows its own and opens Google's account choice.
Widget googleButton(BuildContext context, {required GoogleWording wording}) => const SizedBox.shrink();
