import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luci_mobile/main.dart';
import 'package:luci_mobile/screens/simple_dashboard_screen.dart';
import 'package:luci_mobile/services/api_service.dart';
import 'package:luci_mobile/services/mock_api_service.dart';
import 'package:luci_mobile/services/mock_auth_service.dart';
import 'package:luci_mobile/services/service_factory.dart';
import 'package:luci_mobile/state/app_state.dart';
import 'package:luci_mobile/state/router_session.dart';

const _first = RouterSession(
  routerId: 'first',
  ipAddress: '192.0.2.1',
  sysauth: 'first-session',
  useHttps: false,
  token: 1,
);
const _second = RouterSession(
  routerId: 'second',
  ipAddress: '192.0.2.2',
  sysauth: 'second-session',
  useHttps: true,
  token: 2,
);

void main() {
  Future<void> mount(WidgetTester tester, _WifiState state) async {
    ServiceContainer.configure(reviewerMode: true);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appStateProvider.overrideWith((ref) => state)],
        child: MaterialApp(
          home: SimpleDashboardScreen(onSwitchToExpert: () {}),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  testWidgets('cold startup reads SSIDs without dashboard cache or shell', (
    tester,
  ) async {
    final api = _WifiApi();
    await mount(tester, _WifiState(api, _first));
    expect(api.requests, hasLength(1));
    expect(find.text('Загрузка параметров Wi-Fi...'), findsOneWidget);
    api.requests.single.complete(_config('Startup SSID'));
    await tester.pumpAndSettle();
    expect(find.text('Startup SSID'), findsOneWidget);
    expect(find.text('5 GHz'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('session becoming ready triggers Wi-Fi without a swipe', (
    tester,
  ) async {
    final api = _WifiApi();
    final state = _WifiState(api, null);
    await mount(tester, state);
    expect(api.requests, isEmpty);
    state.connect(_first);
    await tester.pump();
    expect(api.requests, hasLength(1));
    api.requests.single.complete(_config('Connected SSID'));
    await tester.pumpAndSettle();
    expect(find.text('Connected SSID'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('late response from old router cannot replace current SSIDs', (
    tester,
  ) async {
    final api = _WifiApi();
    final state = _WifiState(api, _first);
    await mount(tester, state);
    state.connect(_second);
    await tester.pump();
    expect(api.requests, hasLength(2));
    expect(api.sessions, ['first-session', 'second-session']);
    api.requests.last.complete(_config('Current SSID'));
    await tester.pumpAndSettle();
    api.requests.first.complete(_config('Old SSID'));
    await tester.pumpAndSettle();
    expect(find.text('Current SSID'), findsOneWidget);
    expect(find.text('Old SSID'), findsNothing);
    await unmount(tester);
  });

  testWidgets('denied UCI is an error with retry, not an empty network list', (
    tester,
  ) async {
    final api = _WifiApi();
    await mount(tester, _WifiState(api, _first));
    api.requests.single.completeError(
      const RpcException(object: 'uci', method: 'get', status: 6),
    );
    await tester.pumpAndSettle();
    expect(find.text('Не удалось загрузить параметры Wi-Fi'), findsOneWidget);
    expect(
      find.text('Точки доступа Wi-Fi не настроены или модуль отключен'),
      findsNothing,
    );
    await tester.tap(find.text('Повторить'));
    await tester.pump();
    expect(api.requests, hasLength(2));
    api.requests.last.complete(_config('Retried SSID'));
    await tester.pumpAndSettle();
    expect(find.text('Retried SSID'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });
}

List<dynamic> _config(String ssid) => [
  0,
  {
    'values': {
      'radio0': {'.type': 'wifi-device', 'band': '5g'},
      'default_radio0': {
        '.type': 'wifi-iface',
        'device': 'radio0',
        'mode': 'ap',
        'ssid': ssid,
        'encryption': 'psk2',
        'key': 'test-passphrase',
      },
    },
  },
];

class _WifiApi extends MockApiService {
  final requests = <Completer<dynamic>>[];
  final sessions = <String>[];

  @override
  Future<dynamic> uciGetAll(
    String ipAddress,
    String sysauth,
    bool useHttps, {
    required String config,
    BuildContext? context,
  }) {
    if (config != 'wireless') throw StateError('Unexpected config');
    sessions.add(sysauth);
    final request = Completer<dynamic>();
    requests.add(request);
    return request.future;
  }
}

class _WifiState extends AppState {
  _WifiState(_WifiApi api, this.session)
    : super.forTesting(apiService: api, authService: MockAuthService());

  RouterSession? session;

  void connect(RouterSession value) {
    session = value;
    notifyListeners();
  }

  @override
  RouterSession? get currentSession => session;
  @override
  Map<String, dynamic>? get dashboardData => null;
  @override
  String? get activeIp => null;
  @override
  String? get sysauth => null;
  @override
  bool get isConnected => false;
}
