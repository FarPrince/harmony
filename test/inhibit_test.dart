@Tags(['dbus'])
library;

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/inhibit.dart';

import 'helpers.dart';

/// Stand-in for xdg-desktop-portal's Inhibit interface: every call gets a Request object, closing it ends that
/// inhibition. [active] holds the flags of the inhibitions still open.
class FakeInhibitPortal extends DBusObject {
  FakeInhibitPortal()
    : super(DBusObjectPath('/org/freedesktop/portal/desktop'));
  final active = <String, int>{};
  final reasons = <String>[];
  var _n = 0;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != 'org.freedesktop.portal.Inhibit' ||
        call.name != 'Inhibit')
      return DBusMethodErrorResponse.unknownMethod();
    final flags = (call.values[1] as DBusUint32).value;
    final opts = (call.values[2] as DBusDict).children;
    reasons.add(
      ((opts[DBusString('reason')] as DBusVariant).value as DBusString).value,
    );
    final path = DBusObjectPath(
      '/org/freedesktop/portal/desktop/request/t${_n++}',
    );
    active[path.value] = flags;
    await client!.registerObject(
      _Request(path, () => active.remove(path.value)),
    );
    return DBusMethodSuccessResponse([path]);
  }
}

class _Request extends DBusObject {
  _Request(super.path, this.onClose);
  final void Function() onClose;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface == 'org.freedesktop.portal.Request' &&
        call.name == 'Close') {
      onClose();
      return DBusMethodSuccessResponse();
    }
    return DBusMethodErrorResponse.unknownMethod();
  }
}

/// Needs a session bus: `scripts/with-private-bus.sh flutter test test/inhibit_test.dart`
void main() {
  const s = PowerInhibitor.suspend, i = PowerInhibitor.idle;

  group(
    'over a real D-Bus session',
    skip: hasPrivateBus ? false : 'no private DBUS_SESSION_BUS_ADDRESS',
    () {
      late DBusClient portalClient;
      late FakeInhibitPortal portal;
      late DBusClient client;
      late PowerInhibitor inh;

      setUp(() async {
        portalClient = DBusClient.session();
        portal = FakeInhibitPortal();
        await portalClient.registerObject(portal);
        await portalClient.requestName('org.freedesktop.portal.Desktop');
        client = DBusClient.session();
        inh = PowerInhibitor(client: client);
      });
      tearDown(() async {
        await inh.stop();
        await client.close();
        await portalClient.close();
      });

      test('one inhibition at a time, following playback and focus', () async {
        await inh.update(focused: true);
        expect(portal.active, isEmpty, reason: 'focused but not playing');

        await inh.update(playing: true);
        expect(portal.active.values, [s | i]);
        expect(portal.reasons.last, 'Playing music');

        await inh.update(focused: false);
        expect(portal.active.values, [
          s,
        ], reason: 'the old one is released; the screen may lock now');

        await inh.update(focused: true);
        expect(portal.active.values, [s | i]);

        await inh.update(playing: false);
        expect(portal.active, isEmpty);
        expect(inh.held, 0);
      });

      test('an unchanged state makes no call', () async {
        await inh.update(playing: true);
        await inh.update(playing: true, focused: true);
        expect(portal.reasons, hasLength(1));
      });

      test('stop releases it', () async {
        await inh.update(playing: true);
        await inh.stop();
        expect(portal.active, isEmpty);
      });
    },
  );
}
