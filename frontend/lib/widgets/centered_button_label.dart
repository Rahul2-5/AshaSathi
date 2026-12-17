import 'package:flutter/material.dart';

/// Centers a label and its optional leading icon as one group. The label can
/// take multiple lines without clipping or shrinking the user's text scale.
class CenteredButtonLabel extends StatelessWidget {
  const CenteredButtonLabel({
    super.key,
    required this.label,
    this.leading,
    this.spacing = 8,
    this.style,
  });

  final String label;
  final Widget? leading;
  final double spacing;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final text = Text(label, textAlign: TextAlign.center, style: style);
    return Center(
      heightFactor: 1,
      widthFactor: 1,
      child: leading == null
          ? text
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                leading!,
                SizedBox(width: spacing),
                Flexible(child: text),
              ],
            ),
    );
  }
}
