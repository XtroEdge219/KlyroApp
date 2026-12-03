import 'package:flutter/widgets.dart';
import 'package:google_sign_in_web/web_only.dart' as web;

/// Google's rendered button, [width] wide (Google allows 200–400 px, 40 px tall).
/// The white outline theme reads well on both light and dark surfaces.
Widget googleWebButton({required double width, required bool signUp}) =>
    web.renderButton(
      configuration: web.GSIButtonConfiguration(
        type: web.GSIButtonType.standard,
        theme: web.GSIButtonTheme.outline,
        size: web.GSIButtonSize.large,
        text: signUp
            ? web.GSIButtonText.signupWith
            : web.GSIButtonText.signinWith,
        shape: web.GSIButtonShape.rectangular,
        logoAlignment: web.GSIButtonLogoAlignment.left,
        minimumWidth: width.clamp(200, 400).floorToDouble(),
      ),
    );
