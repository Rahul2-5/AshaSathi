import 'package:flutter/material.dart';

/// Builds tabs on first visit. An already visited tab keeps its draft and
/// scroll position but stops ticking and cannot take focus while hidden.
class RetainedTabView extends StatefulWidget {
  const RetainedTabView({
    super.key,
    required this.index,
    required this.builders,
  });
  final int index;
  final List<WidgetBuilder> builders;

  @override
  State<RetainedTabView> createState() => _RetainedTabViewState();
}

class _RetainedTabViewState extends State<RetainedTabView> {
  final _visited = <int>{};

  @override
  Widget build(BuildContext context) {
    _visited.add(widget.index);
    return IndexedStack(
      index: widget.index,
      sizing: StackFit.expand,
      children: [
        for (var i = 0; i < widget.builders.length; i++)
          if (_visited.contains(i))
            TickerMode(
              enabled: i == widget.index,
              child: ExcludeFocus(
                excluding: i != widget.index,
                child: Builder(builder: widget.builders[i]),
              ),
            )
          else
            const SizedBox.shrink(),
      ],
    );
  }
}
