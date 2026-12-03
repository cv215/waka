import 'package:flutter/material.dart';
import 'package:google_sign_in_web/web_only.dart' as web;

import 'google_wording.dart';

/// Website: Google's own button, in French; the result arrives through Google's sign-in events.
/// Its width follows the room available (280 at most), so the narrowest phones do not cut its logo. The fixed height
/// sits above the LayoutBuilder: the sign-in page measures its height (IntrinsicHeight), which a LayoutBuilder cannot
/// answer, and a fixed-height box answers it without asking its child.
Widget googleButton(BuildContext context, {required GoogleWording wording}) => Center(
  child: SizedBox(
    height: 48,
    child: LayoutBuilder(
      builder: (context, constraints) => web.renderButton(
        configuration: web.GSIButtonConfiguration(
          type: web.GSIButtonType.standard,
          theme: Theme.of(context).brightness == Brightness.dark ? web.GSIButtonTheme.filledBlack : web.GSIButtonTheme.outline,
          size: web.GSIButtonSize.large,
          text: wording == GoogleWording.signUp ? web.GSIButtonText.signupWith : web.GSIButtonText.signinWith,
          shape: web.GSIButtonShape.pill,
          logoAlignment: web.GSIButtonLogoAlignment.left,
          minimumWidth: constraints.maxWidth.isFinite ? constraints.maxWidth.clamp(180, 280).floorToDouble() : 280,
          locale: 'fr',
        ),
      ),
    ),
  ),
);
