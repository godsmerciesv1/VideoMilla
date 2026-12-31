import 'package:flutter/widgets.dart';
import 'package:videomilla/screens/about_legal_screen.dart';
import 'package:videomilla/screens/account_screen.dart';
import 'package:videomilla/screens/animate_screen.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/character_screen.dart';
import 'package:videomilla/screens/home_screen.dart';
import 'package:videomilla/screens/login_screen.dart';
import 'package:videomilla/screens/preview_screen.dart';
import 'package:videomilla/screens/render_screen.dart';
import 'package:videomilla/screens/scene_review_screen.dart';
import 'package:videomilla/screens/script_screen.dart';
import 'package:videomilla/screens/series_screen.dart';
import 'package:videomilla/screens/settings_screen.dart';
import 'package:videomilla/screens/shot_board_screen.dart';
import 'package:videomilla/screens/shot_detail_screen.dart';
import 'package:videomilla/screens/storage_screen.dart';
import 'package:videomilla/screens/store_screen.dart';
import 'package:videomilla/screens/style_screen.dart';
import 'package:videomilla/screens/wallet_screen.dart';
import 'package:videomilla/screens/welcome_screen.dart';

/// Screens that show the open project. They are not opened when no project is open (a reload on the web, say).
const Set<AppRoute> projectRoutes = <AppRoute>{
  AppRoute.script,
  AppRoute.scenes,
  AppRoute.style,
  AppRoute.cast,
  AppRoute.shots,
  AppRoute.shotDetail,
  AppRoute.animate,
  AppRoute.render,
  AppRoute.preview,
};

/// One place in the app, and how it is written in the web address (after the `#`).
@immutable
class AppLocation {
  const AppLocation(this.route, {this.id, this.token, this.email, this.checkoutId});

  /// Reads an address. Two links come from outside: the sign-in email (`/auth?token=..&email=..`) and the
  /// return from checkout (`/wallet?checkout=..`). Anything unknown is Home.
  factory AppLocation.parse(Uri uri) {
    final parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final name = parts.isEmpty ? '' : parts.first;
    final query = uri.queryParameters;
    String? value(String key) => (query[key] ?? '').isEmpty ? null : query[key];
    if (name == 'auth') return AppLocation(AppRoute.login, token: value('token'), email: value('email'));
    final route = AppRoute.values.asNameMap()[name] ?? AppRoute.home;
    final id = parts.length > 1 ? parts[1] : null;
    if ((route == AppRoute.series || route == AppRoute.shotDetail) && id == null) return const AppLocation(AppRoute.home);
    return AppLocation(route, id: id, checkoutId: route == AppRoute.wallet ? value('checkout') : null);
  }

  final AppRoute route;
  final String? id;

  /// Secrets from a link. They are used once and never written back to the address.
  final String? token;
  final String? email;
  final String? checkoutId;

  bool get fromLink => token != null || checkoutId != null;

  Uri toUri() {
    if (route == AppRoute.home) return Uri(path: '/');
    return Uri(path: id == null ? '/${route.name}' : '/${route.name}/$id');
  }
}

class _Entry {
  _Entry(this.serial, this.location, this.projectId);

  final int serial;
  final AppLocation location;
  final String? projectId;

  LocalKey get key => ValueKey<int>(serial);
}

Widget screenFor(AppLocation at) => switch (at.route) {
      AppRoute.home => const HomeScreen(),
      AppRoute.welcome => const WelcomeScreen(),
      AppRoute.script => const ScriptScreen(),
      AppRoute.scenes => const SceneReviewScreen(),
      AppRoute.style => const StyleScreen(),
      AppRoute.cast => const CharacterScreen(),
      AppRoute.shots => const ShotBoardScreen(),
      AppRoute.shotDetail => ShotDetailScreen(shotId: at.id!),
      AppRoute.animate => const AnimateScreen(),
      AppRoute.render => const RenderScreen(),
      AppRoute.preview => const PreviewScreen(),
      AppRoute.store => const StoreScreen(),
      AppRoute.wallet => const WalletScreen(),
      AppRoute.settings => const SettingsScreen(),
      AppRoute.about => const AboutLegalScreen(),
      AppRoute.storage => const StorageScreen(),
      AppRoute.series => SeriesScreen(seriesId: at.id!),
      AppRoute.account => const AccountScreen(),
      AppRoute.login => LoginScreen(token: at.token, email: at.email),
    };

/// The app's router (blueprint F223): a stack of screens that the Android back button, the browser's back button
/// and the screens themselves all move through. The first screen for a new person is Welcome.
class AppRouter extends RouterDelegate<AppLocation> with ChangeNotifier, PopNavigatorRouterDelegateMixin<AppLocation> implements AppNav {
  AppRouter({
    required this._openProjectId,
    AppLocation initial = const AppLocation(AppRoute.home),
    bool showWelcome = false,
    List<AppLocation> restore = const <AppLocation>[],
    this.onCheckoutReturn,
    this._screens = screenFor,
  }) {
    if (showWelcome && !initial.fromLink) {
      _stack.add(_entry(const AppLocation(AppRoute.welcome)));
    } else {
      _stack.add(_entry(const AppLocation(AppRoute.home)));
      if (restore.isNotEmpty) {
        _stack.addAll(restore.map(_entry));
      } else if (initial.route != AppRoute.home && initial.route != AppRoute.welcome && !projectRoutes.contains(initial.route)) {
        _stack.add(_entry(initial));
      }
    }
  }

  final String? Function() _openProjectId;
  final Widget Function(AppLocation at) _screens;

  /// Called when the person comes back from checkout while the app is running.
  void Function(String checkoutId)? onCheckoutReturn;

  @override
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  final List<_Entry> _stack = <_Entry>[];
  int _serial = 0;

  bool _replaceAddress = false;

  /// True once after an address from outside was answered with a different screen, or carried a secret. The
  /// address is then replaced in the browser's history, not added to; otherwise Back would return to it, be
  /// redirected again, and never get past it.
  bool takeAddressReplacement() {
    final replace = _replaceAddress;
    _replaceAddress = false;
    return replace;
  }

  List<AppLocation> get stack => <AppLocation>[for (final e in _stack) e.location];

  _Entry _entry(AppLocation at) => _Entry(_serial++, at, projectRoutes.contains(at.route) ? _openProjectId() : null);

  @override
  void go(AppRoute route, {String? id}) {
    _open(AppLocation(route, id: id));
    notifyListeners();
  }

  @override
  void back() {
    if (_stack.length > 1) {
      _stack.removeLast();
    } else if (_stack.single.location.route != AppRoute.home) {
      _open(const AppLocation(AppRoute.home));
    } else {
      return;
    }
    notifyListeners();
  }

  void _open(AppLocation at) {
    final project = _openProjectId();
    if (at.route == AppRoute.home || (projectRoutes.contains(at.route) && project == null)) {
      final home = _stack.where((e) => e.location.route == AppRoute.home);
      final keep = home.isEmpty ? _entry(const AppLocation(AppRoute.home)) : home.first;
      _stack
        ..clear()
        ..add(keep);
      return;
    }
    // Screens of a project that is no longer open would show the new one's data with the old one's text.
    _stack.removeWhere((e) => e.location.route == AppRoute.welcome || (e.projectId != null && e.projectId != project));
    if (_stack.isEmpty || _stack.first.location.route != AppRoute.home) {
      _stack.insert(0, _entry(const AppLocation(AppRoute.home)));
    }
    final there = _stack.indexWhere((e) => e.location.route == at.route && e.location.id == at.id && !at.fromLink);
    if (there >= 0) {
      _stack.removeRange(there + 1, _stack.length);
    } else {
      _stack.add(_entry(at));
    }
  }

  @override
  AppLocation get currentConfiguration => _stack.last.location;

  @override
  Future<void> setInitialRoutePath(AppLocation configuration) => Future<void>.value();

  @override
  Future<void> setNewRoutePath(AppLocation configuration) {
    // The address the router itself reported for the screen on show: nothing to do.
    final top = _stack.last.location;
    if (!configuration.fromLink && top.route == configuration.route && top.id == configuration.id) return Future<void>.value();
    // Welcome is shown once. The browser's Back past Home must not bring it up again.
    final again = configuration.route == AppRoute.welcome && _stack.first.location.route != AppRoute.welcome;
    _open(again ? const AppLocation(AppRoute.home) : configuration);
    _replaceAddress = configuration.fromLink || currentConfiguration.toUri() != configuration.toUri();
    notifyListeners();
    final checkout = configuration.checkoutId;
    if (checkout != null) onCheckoutReturn?.call(checkout);
    return Future<void>.value();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return Navigator(
      key: navigatorKey,
      pages: <Page<void>>[for (final e in _stack) AppPage(key: e.key, still: still, child: _screens(e.location))],
      onDidRemovePage: (page) {
        final before = _stack.length;
        _stack.removeWhere((e) => e.key == page.key);
        if (_stack.length != before) notifyListeners();
      },
    );
  }
}

/// A screen change: a fade with a 20 px slide, 350 ms in and 280 ms out (blueprint Section 20.4). Instant under
/// Reduce Motion.
class AppPage extends Page<void> {
  const AppPage({required this.child, required this.still, super.key});

  final Widget child;
  final bool still;

  static const double _slide = 20;

  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
        settings: this,
        transitionDuration: still ? Duration.zero : const Duration(milliseconds: 350),
        reverseTransitionDuration: still ? Duration.zero : const Duration(milliseconds: 280),
        pageBuilder: (context, _, _) {
          final page = (ModalRoute.of(context)!.settings as AppPage).child;
          return Semantics(scopesRoute: true, explicitChildNodes: true, child: page);
        },
        transitionsBuilder: (context, animation, _, child) {
          final curved = animation.drive(CurveTween(curve: Curves.easeInOut));
          final from = Directionality.of(context) == TextDirection.rtl ? -_slide : _slide;
          return AnimatedBuilder(
            animation: curved,
            child: child,
            builder: (context, child) => Opacity(opacity: curved.value, child: Transform.translate(offset: Offset(from * (1 - curved.value), 0), child: child)),
          );
        },
      );
}

class AppRouteParser extends RouteInformationParser<AppLocation> {
  const AppRouteParser();

  @override
  Future<AppLocation> parseRouteInformation(RouteInformation routeInformation) => Future<AppLocation>.value(AppLocation.parse(routeInformation.uri));

  @override
  RouteInformation restoreRouteInformation(AppLocation configuration) => RouteInformation(uri: configuration.toUri());
}

/// The browser's address as the router sees it.
class AppAddresses extends PlatformRouteInformationProvider {
  AppAddresses(this._router) : super(initialRouteInformation: RouteInformation(uri: _router.currentConfiguration.toUri()));

  final AppRouter _router;

  @override
  void routerReportsNewRouteInformation(RouteInformation routeInformation, {RouteInformationReportingType type = RouteInformationReportingType.none}) {
    super.routerReportsNewRouteInformation(routeInformation, type: _router.takeAddressReplacement() ? RouteInformationReportingType.neglect : type);
  }
}
