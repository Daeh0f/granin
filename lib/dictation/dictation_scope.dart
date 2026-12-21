import 'package:flutter/widgets.dart';

import 'dictation.dart';

class DictationScope extends InheritedWidget {
  const DictationScope({
    required this.dictation,
    required super.child,
    super.key,
  });

  final Dictation dictation;

  static Dictation of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DictationScope>()!.dictation;

  @override
  bool updateShouldNotify(DictationScope oldWidget) =>
      oldWidget.dictation != dictation;
}
