import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/last_place.dart';
import 'package:videomilla/router.dart';
import 'package:videomilla/screens/app_nav.dart';

List<AppRoute> routes(AppRouter r) => <AppRoute>[for (final at in r.stack) at.route];

void main() {
  group('addresses', () {
    test('the email link carries its secrets in, and they are never written back', () {
      final at = AppLocation.parse(Uri.parse('/auth?token=abc&email=a%40b.co'));
      expect(at.route, AppRoute.login);
      expect(at.token, 'abc');
      expect(at.email, 'a@b.co');
      expect(at.toUri().toString(), '/login');
    });

    test('the return from checkout carries the checkout id', () {
      final at = AppLocation.parse(Uri.parse('/wallet?checkout=ch_1'));
      expect(at.route, AppRoute.wallet);
      expect(at.checkoutId, 'ch_1');
      expect(at.toUri().toString(), '/wallet');
    });

    test('ids travel in the path, and anything unknown is Home', () {
      expect(AppLocation.parse(Uri.parse('/series/s1')).id, 's1');
      expect(const AppLocation(AppRoute.shotDetail, id: 'x').toUri().toString(), '/shotDetail/x');
      expect(AppLocation.parse(Uri.parse('/series')).route, AppRoute.home);
      expect(AppLocation.parse(Uri.parse('/nothing/here')).route, AppRoute.home);
      expect(AppLocation.parse(Uri.parse('/')).route, AppRoute.home);
    });
  });

  group('the last place', () {
    const shots = <AppLocation>[AppLocation(AppRoute.home), AppLocation(AppRoute.scenes), AppLocation(AppRoute.shots)];
    List<AppRoute> back(AppLocation initial, {bool projectOpen = true, List<AppLocation> stack = shots}) =>
        <AppRoute>[for (final at in LastPlace.decode(LastPlace.encode(stack, 'p1')).restoreFor(initial, projectOpen: projectOpen)) at.route];

    test('comes back on a fresh start and on a reload of the same address', () {
      expect(LastPlace.decode(LastPlace.encode(shots, 'p1')).projectId, 'p1');
      expect(back(const AppLocation(AppRoute.home)), <AppRoute>[AppRoute.scenes, AppRoute.shots]);
      expect(back(const AppLocation(AppRoute.shots)), <AppRoute>[AppRoute.scenes, AppRoute.shots]);
    });

    test('gives way to a link or another address, and drops screens of a deleted project', () {
      expect(back(AppLocation.parse(Uri.parse('/auth?token=t'))), isEmpty);
      expect(back(const AppLocation(AppRoute.settings)), isEmpty);
      expect(back(const AppLocation(AppRoute.home), projectOpen: false), isEmpty);
    });

    test('never restores sign-in, and turns a preview into the screen that makes the video', () {
      expect(back(const AppLocation(AppRoute.home), stack: const <AppLocation>[AppLocation(AppRoute.login)]), isEmpty);
      expect(
        back(const AppLocation(AppRoute.home), stack: const <AppLocation>[AppLocation(AppRoute.render), AppLocation(AppRoute.preview)]),
        <AppRoute>[AppRoute.render],
      );
      expect(LastPlace.decode('not json').stack, isEmpty);
    });

    test('restored screens sit above Home', () {
      final r = AppRouter(openProjectId: () => 'p1', restore: const <AppLocation>[AppLocation(AppRoute.scenes), AppLocation(AppRoute.shots)]);
      expect(routes(r), <AppRoute>[AppRoute.home, AppRoute.scenes, AppRoute.shots]);
    });
  });

  group('the stack', () {
    String? project;
    AppRouter router({AppLocation initial = const AppLocation(AppRoute.home), bool welcome = false}) =>
        AppRouter(openProjectId: () => project, initial: initial, showWelcome: welcome);
    setUp(() => project = null);

    test('a new person sees Welcome, then Home with nothing behind it', () {
      final r = router(welcome: true);
      expect(routes(r), <AppRoute>[AppRoute.welcome]);
      r.go(AppRoute.home);
      expect(routes(r), <AppRoute>[AppRoute.home]);
    });

    test('a link wins over Welcome and sits on top of Home', () {
      final r = router(welcome: true, initial: AppLocation.parse(Uri.parse('/auth?token=t')));
      expect(routes(r), <AppRoute>[AppRoute.home, AppRoute.login]);
    });

    test('project screens are not opened without a project', () {
      expect(routes(router(initial: const AppLocation(AppRoute.shots))), <AppRoute>[AppRoute.home]);
      final r = router()..go(AppRoute.settings);
      r.go(AppRoute.render);
      expect(routes(r), <AppRoute>[AppRoute.home]);
    });

    test('going to a screen already behind returns to it; Back steps one at a time', () {
      project = 'p1';
      final r = router()
        ..go(AppRoute.script)
        ..go(AppRoute.scenes)
        ..go(AppRoute.style);
      r.go(AppRoute.scenes);
      expect(routes(r), <AppRoute>[AppRoute.home, AppRoute.script, AppRoute.scenes]);
      r.back();
      r.back();
      r.back();
      expect(routes(r), <AppRoute>[AppRoute.home]);
    });

    test('opening another project drops the screens of the one before', () {
      project = 'p1';
      final r = router()
        ..go(AppRoute.series, id: 's')
        ..go(AppRoute.render)
        ..go(AppRoute.preview);
      project = 'p2';
      r.go(AppRoute.script);
      expect(routes(r), <AppRoute>[AppRoute.home, AppRoute.series, AppRoute.script]);
    });

    test('a redirected or secret address is replaced in the history, an ordinary one is not', () async {
      final r = router();
      await r.setNewRoutePath(AppLocation.parse(Uri.parse('/auth?token=t')));
      expect(r.takeAddressReplacement(), isTrue);
      expect(r.takeAddressReplacement(), isFalse);
      await r.setNewRoutePath(AppLocation.parse(Uri.parse('/scenes')));
      expect(routes(r), <AppRoute>[AppRoute.home]);
      expect(r.takeAddressReplacement(), isTrue);
      await r.setNewRoutePath(AppLocation.parse(Uri.parse('/settings')));
      expect(r.takeAddressReplacement(), isFalse);
      r.back();
      expect(r.takeAddressReplacement(), isFalse);
    });

    test('a checkout return while running is passed on once', () async {
      final seen = <String>[];
      final r = router()..onCheckoutReturn = seen.add;
      await r.setNewRoutePath(AppLocation.parse(Uri.parse('/wallet?checkout=c9')));
      expect(routes(r), <AppRoute>[AppRoute.home, AppRoute.wallet]);
      // The address is then tidied; reporting it again does nothing.
      await r.setNewRoutePath(AppLocation.parse(Uri.parse('/wallet')));
      expect(seen, <String>['c9']);
    });
  });
}
