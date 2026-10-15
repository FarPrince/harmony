import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:dbus/dbus.dart';
import 'package:flutter/material.dart' hide Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/desktop_accent.dart';
import 'package:harmony/main.dart';
import 'package:harmony/ui/app_state.dart';
import 'package:harmony/ui/settings.dart';

import 'helpers.dart';

DBusStruct rgb(double r, double g, double b) =>
    DBusStruct([DBusDouble(r), DBusDouble(g), DBusDouble(b)]);

/// Stand-in for xdg-desktop-portal's Settings interface.
class FakePortal extends DBusObject {
  FakePortal() : super(DBusObjectPath('/org/freedesktop/portal/desktop'));
  DBusValue accent = rgb(0.368627, 0.301961, 0.513726);
  bool readOneSupported = true;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != 'org.freedesktop.portal.Settings')
      return DBusMethodErrorResponse.unknownInterface();
    final key = (call.values[1] as DBusString).value;
    if (key != 'accent-color')
      return DBusMethodErrorResponse.failed('unknown key');
    if (call.name == 'ReadOne' && readOneSupported)
      return DBusMethodSuccessResponse([DBusVariant(accent)]);
    if (call.name == 'Read')
      return DBusMethodSuccessResponse([
        DBusVariant(DBusVariant(accent)),
      ]); // legacy: double variant
    return DBusMethodErrorResponse.unknownMethod();
  }

  Future<void> change(DBusValue v) {
    accent = v;
    return emitSignal('org.freedesktop.portal.Settings', 'SettingChanged', [
      DBusString('org.freedesktop.appearance'),
      DBusString('accent-color'),
      DBusVariant(v),
    ]);
  }
}

Future<void> reveal(WidgetTester tester, Finder f) async {
  final scrollable = find
      .descendant(
        of: find.byType(SettingsView),
        matching: find.byType(Scrollable),
      )
      .first;
  await tester.scrollUntilVisible(f, 300, scrollable: scrollable);
  await tester.pump();
}

void main() {
  group('parsing', () {
    test(
      'portal value: struct of doubles, nested variants, out-of-range = unset',
      () {
        expect(
          DesktopAccent.parsePortalValue(DBusVariant(rgb(1, 0, 0))),
          const Color(0xFFFF0000),
        );
        expect(
          DesktopAccent.parsePortalValue(
            DBusVariant(DBusVariant(rgb(0.368627, 0.301961, 0.513726))),
          ),
          const Color(0xFF5E4D83),
        );
        expect(
          DesktopAccent.parsePortalValue(rgb(-1, -1, -1)),
          isNull,
          reason: 'portal reports "no accent" as out-of-range',
        );
        expect(DesktopAccent.parsePortalValue(DBusString('nope')), isNull);
        expect(
          DesktopAccent.parsePortalValue(
            DBusStruct([DBusDouble(1), DBusDouble(1)]),
          ),
          isNull,
        );
      },
    );

    test('kdeglobals: AccentColor only from [General]', () {
      const text =
          '[Colors:Button]\nAccentColor=1,2,3\n\n[General]\nColorScheme=BreezeDark\nAccentColor=127,101,178\nLastUsedCustomAccentColor=233,61,88\n\n[KDE]\nAccentColor=9,9,9\n';
      expect(DesktopAccent.parseKdeGlobals(text), const Color(0xFF7F65B2));
      expect(
        DesktopAccent.parseKdeGlobals('[General]\nAccentColor=300,1,1'),
        isNull,
      );
      expect(
        DesktopAccent.parseKdeGlobals('[General]\nColorScheme=Foo'),
        isNull,
      );
      expect(DesktopAccent.parseKdeGlobals(''), isNull);
    });
  });

  test(
    'falls back to kdeglobals when no portal answers, and tracks file changes',
    () async {
      final tmp = Directory.systemTemp.createTempSync('kdeg-');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final file = File('${tmp.path}/kdeglobals')
        ..writeAsStringSync('[General]\nAccentColor=10,20,30\n');
      final acc = DesktopAccent(client: _DeadBus(), kdeglobals: file.path);
      addTearDown(acc.dispose);
      await acc.start();
      expect(acc.color, const Color(0xFF0A141E));
      final changed = acc.addListenerFuture();
      file.writeAsStringSync('[General]\nAccentColor=200,100,50\n');
      await changed.timeout(const Duration(seconds: 3));
      expect(acc.color, const Color(0xFFC86432));
    },
  );

  group(
    'freedesktop portal over a real D-Bus session',
    skip: !hasPrivateBus ? 'no session bus' : false,
    () {
      late DBusClient portalClient;
      late FakePortal portal;
      setUp(() async {
        portalClient = DBusClient.session();
        portal = FakePortal();
        await portalClient.registerObject(portal);
        await portalClient.requestName('org.freedesktop.portal.Desktop');
      });
      tearDown(() => portalClient.close());

      test('reads the accent and follows live changes', () async {
        final acc = DesktopAccent(
          client: DBusClient.session(),
          kdeglobals: '/nonexistent',
        );
        addTearDown(acc.dispose);
        await acc.start();
        expect(acc.color, const Color(0xFF5E4D83));
        // The signal match rule registers asynchronously, so keep announcing the change until it is seen.
        for (var i = 0; i < 40 && acc.color != const Color(0xFFE6331A); i++) {
          await portal.change(rgb(0.9, 0.2, 0.1));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(acc.color, const Color(0xFFE6331A));
      });

      test('works with portals that only implement the legacy Read (double variant)', () async {
        portal.readOneSupported = false;
        final acc = DesktopAccent(
          client: DBusClient.session(),
          kdeglobals: '/nonexistent',
        );
        addTearDown(acc.dispose);
        await acc.start();
        expect(acc.color, const Color(0xFF5E4D83));
      });
    },
  );

  testWidgets(
    'app follows the desktop accent by default; a chosen swatch overrides it; "Desktop" restores it',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final h = Harness();
      await tester.runAsync(() => h.init(tracks: [fakeTrack('A')]));
      addTearDown(h.dispose);
      final acc = DesktopAccent(client: _DeadBus(), kdeglobals: '/nonexistent');
      app.desktopAccent = acc;
      expect(app.followDesktopAccent, isTrue);
      expect(
        app.accent,
        app.customAccent,
        reason: 'no desktop colour known yet → default',
      );

      await tester.pumpWidget(const HarmonyApp());
      acc.color = const Color(0xFF7F65B2);
      acc.notifyListeners();
      await tester.pump();
      expect(app.accent, const Color(0xFF7F65B2));
      expect(
        Theme.of(tester.element(find.byType(Scaffold).first))
            .colorScheme
            .primary
            .toARGB32(),
        isNot(app.customAccent.toARGB32()),
      );

      app.go(Kind.settings);
      await tester.pump();
      final red = accents[1];
      await reveal(tester, find.byKey(ValueKey('accent-${red.toARGB32()}')));
      await tester.tap(find.byKey(ValueKey('accent-${red.toARGB32()}')));
      await tester.pump();
      expect(app.followDesktopAccent, isFalse);
      expect(app.accent, red);

      acc.color = const Color(
        0xFF00AA00,
      ); // desktop changes while a custom colour is selected: ignored
      acc.notifyListeners();
      await tester.pump();
      expect(app.accent, red);

      await reveal(tester, find.byKey(const ValueKey('accent-desktop')));
      await tester.tap(find.byKey(const ValueKey('accent-desktop')));
      await tester.pump();
      expect(app.accent, const Color(0xFF00AA00));
      await tester.pump(const Duration(seconds: 2));
    },
  );
}

/// A client whose bus is unreachable, to exercise the fallback path.
class _DeadBus extends DBusClient {
  _DeadBus() : super(DBusAddress.unix(path: '/nonexistent-bus-socket'));
}

extension on ChangeNotifier {
  Future<void> addListenerFuture() {
    final c = Completer<void>();
    void l() {
      if (!c.isCompleted) c.complete();
    }

    addListener(l);
    return c.future.whenComplete(() => removeListener(l));
  }
}
