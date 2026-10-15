import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

import 'package:harmony/core/file_chooser.dart';

/// Stand-in for xdg-desktop-portal's FileChooser + Request objects.
class FakeChooserPortal extends DBusObject {
  FakeChooserPortal(this.bus)
    : super(DBusObjectPath('/org/freedesktop/portal/desktop'));
  final DBusClient bus;
  Map<String, DBusValue>? lastOptions;
  String? lastTitle;
  int responseCode = 0;
  List<String> uris = const [];
  bool breakCall = false;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != 'org.freedesktop.portal.FileChooser' ||
        call.name != 'OpenFile')
      return DBusMethodErrorResponse.unknownMethod();
    if (breakCall) return DBusMethodErrorResponse.failed('portal is broken');
    lastTitle = (call.values[1] as DBusString).value;
    lastOptions = (call.values[2] as DBusDict).children.map(
      (k, v) => MapEntry((k as DBusString).value, (v as DBusVariant).value),
    );
    final token = (lastOptions!['handle_token'] as DBusString).value;
    final sender = call.sender!.replaceFirst(':', '').replaceAll('.', '_');
    final path = DBusObjectPath(
      '/org/freedesktop/portal/desktop/request/$sender/$token',
    );
    final req = DBusObject(path);
    await bus.registerObject(req);
    // respond shortly after the method reply, like the real portal
    Future<void>.delayed(
      const Duration(milliseconds: 80),
      () => req.emitSignal('org.freedesktop.portal.Request', 'Response', [
        DBusUint32(responseCode),
        DBusDict.stringVariant({
          if (responseCode == 0) 'uris': DBusArray.string(uris),
        }),
      ]),
    );
    return DBusMethodSuccessResponse([path]);
  }
}

void main() {
  final hasBus = hasPrivateBus;
  group(
    'system file chooser via the portal',
    skip: hasBus ? false : 'no session bus',
    () {
      late DBusClient portalClient;
      late FakeChooserPortal portal;
      setUp(() async {
        portalClient = DBusClient.session();
        portal = FakeChooserPortal(portalClient);
        await portalClient.registerObject(portal);
        await portalClient.requestName('org.freedesktop.portal.Desktop');
      });
      tearDown(() => portalClient.close());

      test('folder: asks for a directory, returns the chosen path (file:// URI decoded)', () async {
        portal.uris = ['file:///home/me/My%20Music'];
        final r = await FileChooser(
          client: DBusClient.session(),
          useTools: false,
        ).chooseFolder(title: 'Pick music');
        expect(r.status, ChooserStatus.picked);
        expect(r.first, '/home/me/My Music');
        expect(portal.lastTitle, 'Pick music');
        expect((portal.lastOptions!['directory'] as DBusBoolean).value, isTrue);
        expect((portal.lastOptions!['modal'] as DBusBoolean).value, isTrue);
      });

      test('file: passes an image filter and returns the file', () async {
        portal.uris = ['file:///tmp/cover.png'];
        final r = await FileChooser(
          client: DBusClient.session(),
          useTools: false,
        ).chooseFile(extensions: ['.png', '.jpg']);
        expect(r.first, '/tmp/cover.png');
        expect(portal.lastOptions!.containsKey('directory'), isFalse);
        expect(portal.lastOptions!['filters'], isNotNull);
      });

      test(
        'cancelling is reported as cancelled (not a reason to fall back)',
        () async {
          portal.responseCode = 1;
          final r = await FileChooser(
            client: DBusClient.session(),
            useTools: false,
          ).chooseFolder();
          expect(r.status, ChooserStatus.cancelled);
          expect(r.paths, isEmpty);
        },
      );

      test('a broken portal falls through to unavailable so the caller can use the in-app browser', () async {
        portal.breakCall = true;
        final r = await FileChooser(
          client: DBusClient.session(),
          useTools: false,
        ).chooseFolder();
        expect(r.status, ChooserStatus.unavailable);
      });
    },
  );

  test('no session bus at all → unavailable', () async {
    final r = await FileChooser(
      client: DBusClient(DBusAddress.unix(path: '/nonexistent-bus')),
      useTools: false,
    ).chooseFolder();
    expect(r.status, ChooserStatus.unavailable);
  });
}
