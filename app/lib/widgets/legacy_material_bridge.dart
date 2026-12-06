import 'package:material_ui/material_ui.dart';

/// Lets flutter_markdown_plus, still built on Flutter's deprecated
/// `package:flutter/material.dart`, read the app's `material_ui` theme.
///
/// The package's own widgets (selectable text, selection handles, table
/// scrollbars) look up the old library's `Theme`, a different class from
/// `material_ui`'s. `MaterialUiCompatibilityBridge` provides one built from
/// ours. It also inserts its own [IconTheme], which would override ours for
/// everything below, so the current [Theme] is applied again underneath.
///
/// This is the app's only use of the deprecated library. Delete this widget
/// once flutter_markdown_plus moves to `material_ui`.
class LegacyMaterialBridge extends StatelessWidget {
  const LegacyMaterialBridge({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // ignore: deprecated_member_use
    return MaterialUiCompatibilityBridge(
      child: Theme(data: theme, child: child),
    );
  }
}
