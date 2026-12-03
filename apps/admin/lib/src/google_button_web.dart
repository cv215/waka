import 'package:flutter/widgets.dart';
import 'package:google_sign_in_web/web_only.dart' as web;

/// Google's own button, in French. Its width follows the room available (280 at most), so a narrow window does not
/// cut its logo. The fixed height sits above the LayoutBuilder, so a page measuring its height still gets 48.
Widget googleButton() => Center(
  child: SizedBox(
    height: 48,
    child: LayoutBuilder(
      builder: (context, constraints) => web.renderButton(
        configuration: web.GSIButtonConfiguration(
          type: web.GSIButtonType.standard,
          theme: web.GSIButtonTheme.outline,
          size: web.GSIButtonSize.large,
          text: web.GSIButtonText.signinWith,
          shape: web.GSIButtonShape.rectangular,
          logoAlignment: web.GSIButtonLogoAlignment.left,
          minimumWidth: constraints.maxWidth.isFinite ? constraints.maxWidth.clamp(180, 280).floorToDouble() : 280,
          locale: 'fr',
        ),
      ),
    ),
  ),
);
