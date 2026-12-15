import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luci_mobile/services/device_history.dart';
import 'package:luci_mobile/services/secure_storage_service.dart';

final deviceHistoryStoreProvider = Provider<DeviceHistoryStore>(
  (ref) => DeviceHistoryStore(SecureStorageService()),
);

final deviceHistoryProvider = FutureProvider.autoDispose
    .family<DeviceHistory?, String>(
      (ref, id) => ref.watch(deviceHistoryStoreProvider).load(id),
      retry: (_, _) => null,
    );
