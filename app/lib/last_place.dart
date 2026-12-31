import 'dart:convert';

import 'package:videomilla/router.dart';
import 'package:videomilla/screens/app_nav.dart';

/// Where the person was, so that a reload on the web, or Android closing the app in the background, brings them
/// back there (test T-INS-10).
class LastPlace {
  const LastPlace({this.projectId, this.stack = const <AppLocation>[]});

  static const String metaKey = 'last_place';

  /// Sign-in and first-run screens are never restored.
  static const Set<AppRoute> _never = <AppRoute>{AppRoute.home, AppRoute.welcome, AppRoute.login};

  final String? projectId;

  /// The screens above Home, lowest first.
  final List<AppLocation> stack;

  static String encode(List<AppLocation> stack, String? projectId) => jsonEncode(<String, Object?>{
        'project': projectId,
        'stack': <String>[for (final at in stack) if (!_never.contains(at.route)) at.toUri().toString()],
      });

  static LastPlace decode(String? raw) {
    if (raw == null) return const LastPlace();
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final stack = <AppLocation>[];
      for (final path in json['stack'] as List<dynamic>) {
        var at = AppLocation.parse(Uri.parse(path as String));
        // A finished video is not held once the app closes, so its screen becomes the one that makes it.
        if (at.route == AppRoute.preview) at = const AppLocation(AppRoute.render);
        if (!_never.contains(at.route) && (stack.isEmpty || stack.last.route != at.route || stack.last.id != at.id)) stack.add(at);
      }
      return LastPlace(projectId: json['project'] as String?, stack: stack);
    } on Object {
      return const LastPlace();
    }
  }

  /// The screens to put back for an app opened at [initial]. A link, or an address naming another screen, wins.
  List<AppLocation> restoreFor(AppLocation initial, {required bool projectOpen}) {
    if (stack.isEmpty || initial.fromLink) return const <AppLocation>[];
    final top = stack.last;
    if (initial.route != AppRoute.home && (initial.route != top.route || initial.id != top.id)) return const <AppLocation>[];
    return <AppLocation>[for (final at in stack) if (projectOpen || !projectRoutes.contains(at.route)) at];
  }
}
