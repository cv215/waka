import 'package:flutter/material.dart';

/// Shows the tab « Conduire », set by the screen that holds the tabs while it is there; null without one.
///
/// Founder, 22 December 2026 (« que tout ce qui est sur l'application ait de vrais rôles »): a page of the driver opened
/// over the tabs leads back to the driving screen already running underneath. A second one over it read the position and
/// the proposals twice, rang twice, and left the first one behind it.
VoidCallback? showDrivingTab;

/// Closes what is open over the tabs, then shows « Conduire ».
void openDrivingTab(BuildContext context) {
  final show = showDrivingTab;
  if (show == null) return;
  Navigator.of(context).popUntil((route) => route.isFirst);
  show();
}
