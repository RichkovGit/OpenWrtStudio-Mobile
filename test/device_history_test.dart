import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luci_mobile/models/client.dart';
import 'package:luci_mobile/screens/device_history_screen.dart';
import 'package:luci_mobile/services/device_history.dart';
import 'package:luci_mobile/services/secure_storage_service.dart';
import 'package:luci_mobile/state/app_state_provider.dart';
import 'package:luci_mobile/state/device_history_provider.dart';
import 'package:luci_mobile/state/router_session.dart';

class _Memory implements SecureStorageService {
  final values = <String, String>{};
  bool fail = false;

  @override
  Future<String?> readValueStrict(String key) async {
    if (fail) throw StateError('unavailable');
    return values[key];
  }

  @override
  Future<void> writeValue(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> deleteValue(String key) async {
    values.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _session = RouterSession(
  routerId: 'a',
  ipAddress: '192.168.1.1',
  sysauth: '',
  useHttps: false,
  token: 1,
);
const _mac = 'AA:BB:CC:DD:EE:FF';
const _other = '02:00:00:00:00:33';
Client _client(
  String mac, {
  String? router = 'a',
  bool? online = true,
  String name = 'Phone',
}) => Client(
  ipAddress: '192.168.1.42',
  macAddress: mac,
  hostname: name,
  routerId: router,
  isOnline: online,
);

void main() {
  test('only live unicast addresses from the selected profile count', () {
    final active = DeviceHistory.online('a', [
      _client(_mac),
      _client('aa-bb-cc-dd-ee-ff'),
      _client(_other, router: 'b'),
      _client(_other, router: null),
      _client(_other, online: false),
      _client(_other, online: null),
      _client('00:00:00:00:00:00'),
      _client('ff:ff:ff:ff:ff:ff'),
      _client('01:00:5e:00:00:00'),
      _client('bad'),
    ]);
    expect(active.keys, [_mac]);
  });

  test(
    'a baseline is known, later devices stay new across polls and absence',
    () {
      final first = DateTime(2026, 1, 1);
      final last = DateTime(2026, 1, 2);
      final base = DeviceHistory.observe('a', [_client(_mac)], first, null)!;
      expect(base.pendingMacs, isEmpty);
      final next = DeviceHistory.observe(
        'a',
        [_client(_other), _client(_mac, name: '*')],
        last,
        base,
      )!;
      final result = DeviceHistory.observe('a', [_client(_other)], last, next)!;
      expect(result.pendingMacs, {_other});
      final seen = result.entries.firstWhere((d) => d.mac == _mac);
      expect(seen.first, first);
      expect(seen.last, last);
      expect(seen.matches('PHON'), isTrue);
      expect(seen.matches('1.42'), isTrue);
      expect(seen.matches('aa:bb'), isTrue);
      expect(seen.matches('absent'), isFalse);
    },
  );

  test('keeps the most recent 1000 devices', () {
    final base = DeviceHistory.observe(
      'a',
      [_client(_mac)],
      DateTime(2025),
      null,
    );
    final newer = [
      for (var i = 0; i < 1000; i++)
        _client(
          '02:11:22:33:${(i ~/ 256).toRadixString(16).padLeft(2, '0')}:${(i % 256).toRadixString(16).padLeft(2, '0')}',
        ),
    ];
    final result = DeviceHistory.observe('a', newer, DateTime(2026), base)!;
    expect(result.entries, hasLength(1000));
    expect(result.entries.any((d) => d.mac == _mac), isFalse);
  });

  late _Memory memory;
  late DeviceHistoryStore store;
  setUp(() {
    memory = _Memory();
    store = DeviceHistoryStore(memory);
  });
  Future<bool> poll(String mac, {bool enable = false}) =>
      store.observe('a', [_client(mac)], current: () => true, enable: enable);

  test(
    'requires explicit consent and an active device, ignores stale replies',
    () async {
      expect(await poll(_mac), isFalse);
      expect(
        await store.observe('a', [], current: () => true, enable: true),
        isFalse,
      );
      expect(memory.values, isEmpty);
      await poll(_mac, enable: true);
      var calls = 0;
      expect(
        await store.observe('a', [
          _client(_other),
        ], current: () => ++calls == 1),
        isFalse,
      );
      expect((await store.load('a'))!.entries, hasLength(1));
      expect(await store.load('b'), isNull);
    },
  );

  test(
    'queued review, reload and removal cannot lose changes or restore a deleted profile',
    () async {
      await poll(_mac, enable: true);
      final another = DeviceHistoryStore(memory);
      final update = poll(_other);
      await another.review('a', _other, known: true);
      expect(await update, isTrue);
      await poll(_other);
      expect((await another.load('a'))!.pendingMacs, isEmpty);
      await another.review('a', _other, known: false);
      expect((await store.load('a'))!.pendingMacs, {_other});
      final clearing = another.clear('a');
      expect(await poll(_other), isFalse);
      await clearing;
      expect(memory.values, isEmpty);
    },
  );

  test(
    'storage failure or corrupt JSON never overwrites existing history',
    () async {
      await poll(_mac, enable: true);
      final original = memory.values.values.single;
      memory.fail = true;
      await expectLater(poll(_other, enable: true), throwsStateError);
      expect(memory.values.values.single, original);
      memory.fail = false;
      memory.values[memory.values.keys.single] = '{';
      await expectLater(poll(_other), throwsFormatException);
      expect(memory.values.values.single, '{');
      await store.clear('a');
      expect(await store.load('a'), isNull);
    },
  );

  testWidgets('small phone can enable, search, review and confirm deletion', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceHistoryStoreProvider.overrideWithValue(store),
          sessionProvider.overrideWithValue(_session),
        ],
        child: MaterialApp(
          home: DeviceHistoryScreen(
            session: _session,
            clients: [_client(_mac)],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tap('Запомнить устройства');
    await tap('Вернуть в новые');
    await tap('Только новые (1)');
    await tester.enterText(find.byType(TextField), 'other');
    await tester.pumpAndSettle();
    expect(find.text('Нет подходящих устройств'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'phone');
    await tester.pumpAndSettle();
    await tap('Знакомое');
    expect(find.text('Только новые (0)'), findsOneWidget);
    await tester.tap(find.byTooltip('Удалить историю'));
    await tester.pumpAndSettle();
    await tap('Отмена');
    expect(memory.values, isNotEmpty);
    await tester.tap(find.byTooltip('Удалить историю'));
    await tester.pumpAndSettle();
    await tap('Удалить');
    expect(memory.values, isEmpty);
    expect(find.text('Запомнить устройства'), findsOneWidget);
  });
}
