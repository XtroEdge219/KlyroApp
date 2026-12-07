import 'package:flutter/widgets.dart';
import 'package:google_sign_in_web/web_only.dart' as web;

/// Google's rendered icon-only button (a 40 px circle). The white outline theme
/// reads well on both light and dark surfaces.
Widget googleWebButton({required bool signUp}) => web.renderButton(
  configuration: web.GSIButtonConfiguration(
    type: web.GSIButtonType.icon,
    theme: web.GSIButtonTheme.outline,
    size: web.GSIButtonSize.large,
    shape: web.GSIButtonShape.pill,
  ),
);
