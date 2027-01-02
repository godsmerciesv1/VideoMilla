import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/clip.dart';
import 'package:videomilla/core/models/motion_plan.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/referral_state.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/providers/sound_provider.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/app_slider.dart';
import 'package:videomilla/widgets/app_snackbar.dart';
import 'package:videomilla/widgets/app_switch.dart';
import 'package:videomilla/widgets/balance_chip.dart';
import 'package:videomilla/widgets/character_sheet_grid.dart';
import 'package:videomilla/widgets/loading_indicator.dart';
import 'package:videomilla/widgets/pack_card.dart';
import 'package:videomilla/widgets/preview_player.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/progress_panel.dart';
import 'package:videomilla/widgets/referral_card.dart';
import 'package:videomilla/widgets/segmented_control.dart';
import 'package:videomilla/widgets/shot_card.dart';
import 'package:videomilla/widgets/sound_picker.dart';
import 'package:videomilla/widgets/status_chip.dart';
import 'package:videomilla/widgets/video_preview.dart';

import 'support/p3b_fakes.dart';
import 'support/provider_support.dart';
import 'support/widget_harness.dart';

const String _png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

class FakePlayer implements PreviewPlayer {
  FakePlayer(this.uri);

  final Uri uri;
  final ValueNotifier<PreviewState> value = ValueNotifier<PreviewState>(const PreviewState());
  final List<String> log = <String>[];
  bool disposed = false;

  @override
  ValueListenable<PreviewState> get state => value;

  @override
  Future<void> initialize() async {
    value.value = const PreviewState(initialized: true, duration: Duration(seconds: 20), position: Duration(seconds: 5), aspectRatio: 9 / 16);
  }

  @override
  Widget buildView(BuildContext context) => const SizedBox.expand();

  @override
  Future<void> play() async {
    log.add('play');
    final v = value.value;
    value.value = PreviewState(initialized: true, playing: true, position: v.position, duration: v.duration, aspectRatio: v.aspectRatio);
  }

  @override
  Future<void> pause() async {
    log.add('pause');
    final v = value.value;
    value.value = PreviewState(initialized: true, position: v.position, duration: v.duration, aspectRatio: v.aspectRatio);
  }

  @override
  Future<void> seekTo(Duration position) async => log.add('seek ${position.inMilliseconds}');

  @override
  Future<void> dispose() async => disposed = true;
}

void main() {
  group('switch and segmented control', () {
    testWidgets('a switch reports the opposite value, is a 48 point target, and can be disabled', (tester) async {
      final seen = <bool>[];
      await pumpApp(tester, Center(child: AppSwitch(value: false, onChanged: seen.add, label: 'Captions')));
      expect(tester.getSize(find.byType(AppSwitch)).height, greaterThanOrEqualTo(48));
      expect(find.bySemanticsLabel('Captions'), findsOneWidget);
      await tester.tap(find.byType(AppSwitch));
      expect(seen, <bool>[true]);
      await pumpApp(tester, const Center(child: AppSwitch(value: true, onChanged: null, label: 'Captions')));
      await tester.tap(find.byType(AppSwitch));
      expect(seen, <bool>[true]);
    });

    testWidgets('a segmented control answers with the tapped value, also the chosen one', (tester) async {
      final seen = <String>[];
      await pumpApp(tester, Center(child: SegmentedControl<String>(selected: 'b', onChanged: seen.add, segments: const <Segment<String>>[Segment<String>(value: 'a', label: 'Portrait'), Segment<String>(value: 'b', label: 'Landscape')])));
      await tester.tap(find.text('Portrait'));
      await tester.tap(find.text('Landscape'));
      expect(seen, <String>['a', 'b']);
      expect(tester.getSize(find.text('Portrait')).height, lessThan(48));
    });

    test('a segmented control has two to four segments', () {
      expect(() => SegmentedControl<int>(selected: 1, onChanged: (_) {}, segments: const <Segment<int>>[Segment<int>(value: 1, label: 'x')]), throwsAssertionError);
    });
  });

  group('snackbar', () {
    Widget opener(void Function(BuildContext) show) => Builder(builder: (c) => Center(child: PrimaryButton(label: 'Go', onPressed: () => show(c))));

    testWidgets('shows a message and closes itself after its time', (tester) async {
      await pumpApp(tester, opener((c) => showAppSnackbar(c, 'Saved', tone: SnackbarTone.success, duration: const Duration(seconds: 2))));
      await tester.tap(find.text('Go'));
      await tester.pump();
      expect(find.text('Saved'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Saved'), findsNothing);
    });

    testWidgets('a new message replaces the old one, and a tap closes it', (tester) async {
      var n = 0;
      await pumpApp(tester, opener((c) => showAppSnackbar(c, 'Message ${++n}')));
      await tester.tap(find.text('Go'));
      await tester.pump();
      await tester.tap(find.text('Go'));
      await tester.pump();
      expect(find.text('Message 1'), findsNothing);
      expect(find.text('Message 2'), findsOneWidget);
      await tester.tap(find.text('Message 2'));
      await tester.pump();
      expect(find.text('Message 2'), findsNothing);
      dismissAppSnackbar();
    });

    testWidgets('an action runs and closes the message', (tester) async {
      var undone = 0;
      await pumpApp(tester, opener((c) => showAppSnackbar(c, 'Deleted', actionLabel: 'Undo', onAction: () => undone++)));
      await tester.tap(find.text('Go'));
      await tester.pump();
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(undone, 1);
      expect(find.text('Deleted'), findsNothing);
    });

    testWidgets('it sits above the safe area and any bottom bar', (tester) async {
      await pumpApp(tester, opener((c) => showAppSnackbar(c, 'Up', bottomOffset: 80)), padding: const EdgeInsets.only(bottom: 34));
      await tester.tap(find.text('Go'));
      await tester.pump();
      final bottom = tester.getRect(find.text('Up')).bottom;
      expect(844 - bottom, greaterThan(80 + 34));
      dismissAppSnackbar();
      await tester.pump();
    });
  });

  group('loading', () {
    testWidgets('a determinate bar fills to its value and says so', (tester) async {
      await pumpApp(tester, const Padding(padding: EdgeInsets.all(16), child: AppProgressBar(value: 0.5)));
      final box = tester.widget<FractionallySizedBox>(find.byType(FractionallySizedBox));
      expect(box.widthFactor, 0.5);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
    });

    testWidgets('an unknown value moves, and stands still under Reduce Motion', (tester) async {
      await pumpApp(tester, const Padding(padding: EdgeInsets.all(16), child: AppProgressBar()));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.hasRunningAnimations, isTrue);
      await pumpApp(tester, const Padding(padding: EdgeInsets.all(16), child: AppProgressBar()), disableAnimations: true);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('the spinner has a spoken label', (tester) async {
      await pumpApp(tester, const Center(child: AppSpinner()));
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await pumpApp(tester, const Center(child: AppSpinner(semanticLabel: 'Making your picture')));
      expect(find.bySemanticsLabel('Making your picture'), findsOneWidget);
    });
  });

  group('slider', () {
    Widget host(void Function(int) log, {int max = 10, int start = 0, int? recommended, AnimationZone? zone, int? pageStep}) => StatefulBuilder(
          builder: (context, set) {
            var value = start;
            return StatefulBuilder(
              builder: (context, set2) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: AppSlider(
                  max: max,
                  value: value,
                  recommended: recommended,
                  zone: zone,
                  pageStep: pageStep,
                  semanticLabel: 'Animated shots',
                  onChanged: (v) {
                    log(v);
                    set2(() => value = v);
                  },
                ),
              ),
            );
          },
        );

    Offset at(WidgetTester tester, int k, int max) {
      final r = tester.getRect(find.byType(AppSlider));
      final usable = r.width - 36;
      return Offset(r.left + 18 + usable * k / max, r.top + 24);
    }

    testWidgets('a tap on the track sets the nearest step', (tester) async {
      final seen = <int>[];
      await pumpApp(tester, Center(child: host(seen.add)));
      await tester.tapAt(at(tester, 7, 10));
      await tester.pump();
      expect(seen, <int>[7]);
    });

    testWidgets('dragging follows the finger and stops at the ends', (tester) async {
      final seen = <int>[];
      await pumpApp(tester, Center(child: host(seen.add)));
      await tester.dragFrom(at(tester, 0, 10), const Offset(400, 0));
      await tester.pump();
      expect(seen.last, 10);
      await tester.dragFrom(at(tester, 10, 10), const Offset(-600, 0));
      await tester.pump();
      expect(seen.last, 0);
    });

    testWidgets('in a right-to-left layout the start is on the right', (tester) async {
      final seen = <int>[];
      await pumpApp(tester, Center(child: host(seen.add, start: 5)), direction: TextDirection.rtl);
      final r = tester.getRect(find.byType(AppSlider));
      await tester.tapAt(Offset(r.left + 20, r.top + 24));
      await tester.pump();
      expect(seen.last, 10);
    });

    testWidgets('the keyboard moves it: arrows, Page, Home and End', (tester) async {
      final seen = <int>[];
      await pumpApp(tester, Center(child: host(seen.add, start: 5, pageStep: 3)));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      for (final key in <LogicalKeyboardKey>[LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.pageUp, LogicalKeyboardKey.home, LogicalKeyboardKey.end]) {
        await tester.sendKeyEvent(key);
        await tester.pump();
      }
      expect(seen, <int>[6, 5, 8, 0, 10]);
    });

    testWidgets('right to left swaps the arrows', (tester) async {
      final seen = <int>[];
      await pumpApp(tester, Center(child: host(seen.add, start: 5)), direction: TextDirection.rtl);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(seen, <int>[6]);
    });

    testWidgets('screen readers hear the value with the zone and can increase and decrease', (tester) async {
      final handle = tester.ensureSemantics();
      final seen = <int>[];
      await pumpApp(tester, Center(child: host(seen.add, start: 7, zone: AnimationZone.red)));
      final data = tester.getSemantics(find.bySemanticsLabel('Animated shots'));
      expect(data.value, contains('7 of 10'));
      expect(data.value, contains('Far more than recommended'));
      tester.semantics.increase(find.semantics.byLabel('Animated shots'));
      await tester.pump();
      tester.semantics.decrease(find.semantics.byLabel('Animated shots'));
      await tester.pump();
      expect(seen, <int>[8, 7]);
      handle.dispose();
    });

    testWidgets('a zone slider shows the zone icon and the Recommended mark; a plain one shows neither', (tester) async {
      await pumpApp(tester, Center(child: host((_) {}, recommended: 3, zone: AnimationZone.amber)));
      expect(find.text('Recommended'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is AppIcon && w.alias == AppIconAlias.warning), findsOneWidget);
      await pumpApp(tester, Center(child: host((_) {})));
      expect(find.text('Recommended'), findsNothing);
      expect(find.byWidgetPredicate((w) => w is AppIcon), findsNothing);
    });

    testWidgets('each zone has its own icon and colour', (tester) async {
      await pumpApp(tester, const SizedBox());
      final c = themeOf(tester, find.byType(SizedBox)).colors;
      expect(AppSlider.zoneColor(c, AnimationZone.green), c.success);
      expect(AppSlider.zoneColor(c, AnimationZone.amber), c.warning);
      expect(AppSlider.zoneColor(c, AnimationZone.red), c.error);
      expect(<AppIconAlias>{AppSlider.zoneIcon(AnimationZone.green), AppSlider.zoneIcon(AnimationZone.amber), AppSlider.zoneIcon(AnimationZone.red)}, hasLength(3));
    });

    testWidgets('a slider with nothing to choose, or switched off, does not move or crash', (tester) async {
      final seen = <int>[];
      await pumpApp(tester, Center(child: host(seen.add, max: 0)));
      await tester.tapAt(tester.getCenter(find.byType(AppSlider)));
      await pumpApp(tester, const Center(child: AppSlider(max: 5, value: 2, onChanged: null, semanticLabel: 'Off')));
      await tester.tapAt(tester.getCenter(find.byType(AppSlider)));
      expect(seen, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('status chip', () {
    testWidgets('every shot and clip state has its own words and an icon', (tester) async {
      late AppLocalizations l;
      await pumpApp(tester, Builder(builder: (c) {
        l = AppLocalizations.of(c);
        return const SizedBox();
      }));
      final shotWords = <String>{for (final s in ShotState.values) StatusChip.shotLabel(l, s)};
      final clipWords = <String>{for (final s in ClipState.values) StatusChip.clipLabel(l, s)};
      expect(shotWords.every((w) => w.isNotEmpty), isTrue);
      expect(clipWords.every((w) => w.isNotEmpty), isTrue);
      expect(shotWords.length, greaterThanOrEqualTo(6));
      for (final s in ShotState.values) {
        await pumpApp(tester, Center(child: StatusChip.shot(s)));
        expect(find.text(StatusChip.shotLabel(l, s)), findsOneWidget);
        expect(find.byType(AppIcon), findsOneWidget, reason: '$s');
      }
      for (final s in ClipState.values) {
        await pumpApp(tester, Center(child: StatusChip.clip(s)));
        expect(find.text(StatusChip.clipLabel(l, s)), findsOneWidget);
        expect(find.byType(AppIcon), findsOneWidget, reason: '$s');
      }
    });
  });

  group('shot card', () {
    final image = MemoryImage(base64Decode(_png));

    testWidgets('shows the number, status, motion and cost, and reads them as one label', (tester) async {
      var taps = 0;
      await pumpApp(tester, Center(child: SizedBox(width: 180, child: ShotCard(shot: mkShot('s3', order: 2, approved: true), aspect: AspectOption.portrait, thumbnail: image, credits: 1, onTap: () => taps++))));
      expect(find.text('3'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('Pan / zoom'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Shot 3, .*Pan / zoom')), findsOneWidget);
      await tester.tap(find.byType(ShotCard));
      expect(taps, 1);
    });

    testWidgets('an animated shot says Animated; a working one shows a spinner', (tester) async {
      await pumpApp(tester, Center(child: SizedBox(width: 180, child: ShotCard(shot: mkShot('s1', motion: MotionKind.animate, state: ShotState.generating), aspect: AspectOption.portrait))));
      expect(find.text('Animated'), findsOneWidget);
      expect(find.byType(AppSpinner), findsOneWidget);
    });

    testWidgets('the picture area follows the video shape', (tester) async {
      Future<Size> area(AspectOption a) async {
        await pumpApp(tester, Center(child: SizedBox(width: 180, child: ShotCard(shot: mkShot('s1'), aspect: a))));
        return tester.getSize(find.byType(AspectRatio));
      }

      final p = await area(AspectOption.portrait);
      final w = await area(AspectOption.landscape);
      expect(p.height, greaterThan(p.width));
      expect(w.width, greaterThan(w.height));
    });

    testWidgets('a broken picture shows a mark, not a crash', (tester) async {
      await pumpApp(tester, Center(child: SizedBox(width: 180, child: ShotCard(shot: mkShot('s1'), aspect: AspectOption.portrait, thumbnail: MemoryImage(Uint8List.fromList(<int>[1, 2, 3]))))));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('character sheet', () {
    List<PortraitSlot> four({bool busy = false, bool images = true}) => <PortraitSlot>[for (var i = 0; i < 4; i++) PortraitSlot(image: images ? MemoryImage(base64Decode(_png)) : null, busy: busy && i == 1)];

    testWidgets('four labelled portraits, a redo on each, and a voice row', (tester) async {
      final redo = <int>[];
      var voice = 0;
      await pumpApp(tester, SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: CharacterSheetGrid(profile: mkChar('m', name: 'Mara'), portraits: four(), onRegenerate: redo.add, onPickVoice: () => voice++, onApprove: () {}))));
      for (var i = 1; i <= 4; i++) {
        expect(find.bySemanticsLabel('Portrait $i'), findsOneWidget);
      }
      await tester.tap(find.bySemanticsLabel('Redo portrait 3'));
      expect(redo, <int>[2]);
      expect(find.text('Choose a voice'), findsOneWidget);
      await tester.tap(find.text('Voice'));
      expect(voice, 1);
    });

    testWidgets('Approve waits until all four portraits are ready', (tester) async {
      var approved = 0;
      Widget grid(List<PortraitSlot> p) => SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: CharacterSheetGrid(profile: mkChar('m', name: 'Mara'), portraits: p, onApprove: () => approved++, voiceName: 'Warm')));
      await pumpApp(tester, grid(four(busy: true)));
      await tester.tap(find.text('Approve character'));
      expect(approved, 0);
      await pumpApp(tester, grid(four(images: false)));
      await tester.tap(find.text('Approve character'));
      expect(approved, 0);
      await pumpApp(tester, grid(four()));
      await tester.tap(find.text('Approve character'));
      expect(approved, 1);
      expect(find.text('Warm'), findsOneWidget);
    });

    testWidgets('a failed portrait says so, and that nothing was charged', (tester) async {
      final portraits = four()..[1] = const PortraitSlot(failed: true);
      await pumpApp(tester, SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: CharacterSheetGrid(profile: mkChar('m', name: 'Mara'), portraits: portraits, onRegenerate: (_) {}))));
      expect(find.textContaining("weren't charged"), findsOneWidget);
    });

    testWidgets('an approved character shows Approved and cannot be redone', (tester) async {
      await pumpApp(tester, SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: CharacterSheetGrid(profile: mkChar('m', name: 'Mara', approved: true), portraits: four(), onRegenerate: (_) {}))));
      expect(find.text('Approved'), findsOneWidget);
      expect(find.text('Approve character'), findsNothing);
      expect(find.bySemanticsLabel('Redo portrait 1'), findsNothing);
    });
  });

  group('progress panel', () {
    testWidgets('shows done of total, the step, and Cancel', (tester) async {
      var cancels = 0;
      await pumpApp(tester, Padding(padding: const EdgeInsets.all(16), child: ProgressPanel(done: 3, total: 9, step: 'Making pictures', onCancel: () => cancels++)));
      expect(find.text('3 of 9 shots'), findsOneWidget);
      expect(find.text('Making pictures'), findsOneWidget);
      expect(tester.widget<FractionallySizedBox>(find.byType(FractionallySizedBox)).widthFactor, closeTo(1 / 3, 0.001));
      await tester.tap(find.text('Cancel'));
      expect(cancels, 1);
    });

    testWidgets('nothing to count yet shows a moving bar and no Cancel when none is given', (tester) async {
      await pumpApp(tester, const Padding(padding: EdgeInsets.all(16), child: ProgressPanel(done: 0, total: 0)));
      expect(find.text('Cancel'), findsNothing);
      expect(find.byType(FractionallySizedBox), findsOneWidget);
    });
  });

  group('video preview', () {
    late FakePlayer player;
    final List<FakePlayer> made = <FakePlayer>[];

    Widget preview({Uri? uri, String? caption, bool autoplay = false}) => Padding(
          padding: const EdgeInsets.all(16),
          child: VideoPreview(
            uri: uri ?? Uri.parse('file:///a.mp4'),
            caption: caption,
            autoplay: autoplay,
            createPlayer: (u) {
              player = FakePlayer(u);
              made.add(player);
              return player;
            },
          ),
        );

    setUp(made.clear);

    testWidgets('shows the time, plays and pauses', (tester) async {
      await pumpApp(tester, preview());
      await tester.pump();
      expect(find.text('0:05'), findsOneWidget);
      expect(find.text('0:20'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Play'));
      await tester.pump();
      expect(player.log, <String>['play']);
      await tester.tap(find.bySemanticsLabel('Pause'));
      await tester.pump();
      expect(player.log, <String>['play', 'pause']);
    });

    testWidgets('autoplay starts at once; a caption is drawn over the picture', (tester) async {
      await pumpApp(tester, preview(autoplay: true, caption: 'Wait for me!'));
      await tester.pump();
      expect(player.log, contains('play'));
      expect(find.text('Wait for me!'), findsOneWidget);
    });

    testWidgets('tapping the scrub bar seeks, and the screen reader can skip', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, preview());
      await tester.pump();
      final bar = find.byType(AppProgressBar);
      final r = tester.getRect(bar);
      await tester.tapAt(Offset(r.left + r.width * 0.75, r.center.dy));
      await tester.pump();
      expect(player.log.last, 'seek 15000');
      // The fake stays at 5 s, so a skip of 5 s forward lands on 10 s and back on 0 s.
      tester.semantics.increase(find.semantics.byLabel('Video position'));
      await tester.pump();
      expect(player.log.last, 'seek 10000');
      tester.semantics.decrease(find.semantics.byLabel('Video position'));
      await tester.pump();
      expect(player.log.last, 'seek 0');
      handle.dispose();
    });

    testWidgets('a video that cannot play shows the message, not a black box', (tester) async {
      await pumpApp(tester, preview());
      await tester.pump();
      player.value.value = const PreviewState(failed: true);
      await tester.pump();
      expect(find.text('This video could not be played.'), findsOneWidget);
    });

    testWidgets('the player is let go when the preview goes, and replaced when the address changes', (tester) async {
      await pumpApp(tester, preview());
      await tester.pump();
      final first = player;
      await pumpApp(tester, preview(uri: Uri.parse('file:///b.mp4')));
      await tester.pump();
      expect(first.disposed, isTrue);
      expect(made, hasLength(2));
      final second = player;
      await pumpApp(tester, const SizedBox());
      expect(second.disposed, isTrue);
    });
  });

  group('balance chip, pack card, referral card', () {
    testWidgets('the balance is formatted, says what it is, and taps', (tester) async {
      var taps = 0;
      await pumpApp(tester, Center(child: BalanceChip(balance: 1250, onTap: () => taps++)));
      expect(find.text('1,250'), findsOneWidget);
      expect(find.bySemanticsLabel('Credits balance: 1250'), findsOneWidget);
      await tester.tap(find.byType(BalanceChip));
      expect(taps, 1);
    });

    testWidgets('owing credits shows a warning mark and says so; unread shows a dash', (tester) async {
      await pumpApp(tester, const Center(child: BalanceChip(balance: 0, owed: 12)));
      expect(find.byWidgetPredicate((w) => w is AppIcon && w.alias == AppIconAlias.warning), findsOneWidget);
      expect(find.bySemanticsLabel('Credits balance: 0. You owe 12.'), findsOneWidget);
      await pumpApp(tester, const Center(child: BalanceChip(balance: 0, loaded: false)));
      expect(find.text('–'), findsOneWidget);
    });

    testWidgets('a pack shows credits, price and the final-sale line', (tester) async {
      var taps = 0;
      await pumpApp(tester, Padding(padding: const EdgeInsets.all(16), child: PackCard(credits: 160, priceLabel: r'$4.99', onTap: () => taps++)));
      expect(find.text('160 credits'), findsOneWidget);
      expect(find.text(r'$4.99'), findsOneWidget);
      expect(find.text('All purchases are final'), findsOneWidget);
      expect(find.text('Best fit'), findsNothing);
      await tester.tap(find.byType(PackCard));
      expect(taps, 1);
    });

    testWidgets('the best-fit pack is marked; a busy pack ignores taps; no price shows credits alone', (tester) async {
      var taps = 0;
      await pumpApp(tester, Padding(padding: const EdgeInsets.all(16), child: Column(children: <Widget>[PackCard(credits: 90, priceLabel: r'$2.99', highlighted: true, busy: true, onTap: () => taps++), const PackCard(credits: 350)])));
      expect(find.text('Best fit'), findsOneWidget);
      expect(find.byType(AppSpinner), findsOneWidget);
      await tester.tap(find.text('90 credits'));
      expect(taps, 0);
      expect(find.text('350 credits'), findsOneWidget);
    });

    testWidgets('the referral card shows the code left to right with its counts, and Copy and Share work', (tester) async {
      var copies = 0;
      var shares = 0;
      await pumpApp(
        tester,
        SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: ReferralCard(state: const ReferralState(code: 'ABCD2345', referredCount: 2, pendingCredits: 16, settledCredits: 35), onCopy: () => copies++, onShare: () => shares++))),
        direction: TextDirection.rtl,
      );
      expect(find.text('ABCD2345'), findsOneWidget);
      expect(Directionality.of(tester.element(find.text('ABCD2345'))), TextDirection.ltr);
      expect(find.text('2 friends joined'), findsOneWidget);
      expect(find.text('Pending: 16 credits'), findsOneWidget);
      expect(find.text('Earned: 35 credits'), findsOneWidget);
      await tester.tap(find.text('Copy code'));
      await tester.tap(find.text('Share'));
      expect((copies, shares), (1, 1));
    });

    testWidgets('before the code is known the card waits and the buttons are off', (tester) async {
      var shares = 0;
      await pumpApp(tester, SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: ReferralCard(state: const ReferralState(), onShare: () => shares++))));
      expect(find.byType(AppSpinner), findsOneWidget);
      expect(find.textContaining('Pending'), findsNothing);
      await tester.tap(find.text('Share'));
      expect(shares, 0);
    });
  });

  group('sound picker', () {
    late FakeSound svc;
    late SoundProvider provider;

    Future<void> show(WidgetTester tester, {PreviewPlayback? play}) async {
      svc = FakeSound();
      provider = SoundProvider(svc);
      await pumpApp(tester, SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: SoundPicker(provider: provider, playPreview: play))), size: const Size(390, 1200));
    }

    testWidgets('starts on None with the rights notice, and no volume', (tester) async {
      await show(tester);
      expect(find.text('Background sound'), findsOneWidget);
      expect(find.text('Only use audio you have the right to use.'), findsOneWidget);
      expect(find.text('Volume'), findsNothing);
    });

    testWidgets('Library opens the tracks; choosing one downloads it, closes the sheet and shows the volume', (tester) async {
      await show(tester);
      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();
      expect(find.text('Rain'), findsOneWidget);
      expect(find.text('Loop'), findsOneWidget);
      expect(find.textContaining('On this device'), findsOneWidget);
      await tester.tap(find.text('Rain'));
      await tester.pumpAndSettle();
      expect(provider.choice.trackId, 'rain');
      expect(find.text('Loop'), findsNothing);
      expect(find.text('Volume'), findsOneWidget);
      expect(find.text('20%'), findsOneWidget);
    });

    testWidgets('a preview fetches the track and hands it to the player', (tester) async {
      final played = <String>[];
      await show(tester, play: (ref) async => played.add(ref));
      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Preview: Rain'));
      await tester.pumpAndSettle();
      expect(played, <String>['sounds/rain.mp3']);
      expect(provider.choice.isNone, isTrue);
    });

    testWidgets('My audio file picks the person\'s file; None clears it', (tester) async {
      await show(tester);
      await tester.tap(find.text('My audio file'));
      await tester.pumpAndSettle();
      expect(provider.choice.source, SoundSource.user);
      expect(find.text('song.mp3'), findsOneWidget);
      expect(find.text('Volume'), findsOneWidget);
      await tester.tap(find.text('None'));
      await tester.pumpAndSettle();
      expect(provider.choice.isNone, isTrue);
      expect(find.text('Volume'), findsNothing);
    });

    testWidgets('a failed download shows the error in the sheet and keeps it open', (tester) async {
      await show(tester);
      svc.failWith = const AppError.offline();
      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rain'));
      await tester.pumpAndSettle();
      expect(find.text('Loop'), findsOneWidget);
      expect(provider.choice.isNone, isTrue);
      // The error shows in the sheet and in the picker behind it, both reading the same provider.
      expect(find.textContaining("You're offline"), findsWidgets);
    });
  });

  group('every p4b component together', () {
    Widget everything() => SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(children: <Widget>[const Expanded(child: Text('A fairly long switch label that wraps')), AppSwitch(value: true, onChanged: (_) {}, label: 'x')]),
                SegmentedControl<int>(selected: 1, onChanged: (_) {}, segments: const <Segment<int>>[Segment<int>(value: 0, label: 'Bold'), Segment<int>(value: 1, label: 'Clean'), Segment<int>(value: 2, label: 'Outline')]),
                AppSlider(max: 15, value: 9, recommended: 5, zone: AnimationZone.red, onChanged: (_) {}, semanticLabel: 'x'),
                const ProgressPanel(done: 4, total: 9, step: 'Making pictures for the second scene', onCancel: _noop),
                SizedBox(width: 180, child: ShotCard(shot: mkShot('s1', motion: MotionKind.animate, state: ShotState.failedRetriable), aspect: AspectOption.portrait, credits: 10)),
                const PackCard(credits: 750, priceLabel: r'$19.99', highlighted: true),
                const ReferralCard(state: ReferralState(code: 'ABCD2345', referredCount: 12, pendingCredits: 16, settledCredits: 350)),
                const Wrap(children: <Widget>[StatusChip.shot(ShotState.failedRetriable), StatusChip.clip(ClipState.failedTerminal), BalanceChip(balance: 1250000, owed: 5)]),
              ],
            ),
          ),
        );

    for (final dark in <bool>[false, true]) {
      for (final rtl in <bool>[false, true]) {
        testWidgets('${dark ? "dark" : "light"}, ${rtl ? "right to left" : "left to right"}, 200% text, a 320 point screen: no overflow', (tester) async {
          await pumpApp(tester, everything(), brightness: dark ? Brightness.dark : Brightness.light, direction: rtl ? TextDirection.rtl : TextDirection.ltr, textScale: 2, size: const Size(320, 700));
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}

void _noop() {}
