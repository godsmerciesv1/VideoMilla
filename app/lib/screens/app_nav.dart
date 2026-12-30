import 'package:flutter/widgets.dart';

enum AppRoute { home, script, scenes, style, cast, shots, shotDetail, animate, render, preview, store, wallet, settings, about, storage, series, account, login, welcome }

/// How screens move about. The router (p6a) implements it, so screens do not depend on the router.
abstract class AppNav {
  void go(AppRoute route, {String? id});
  void back();
}

class AppNavScope extends InheritedWidget {
  const AppNavScope({super.key, required this.nav, required super.child});

  final AppNav nav;

  static AppNav of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppNavScope>()!.nav;

  @override
  bool updateShouldNotify(AppNavScope oldWidget) => !identical(nav, oldWidget.nav);
}
