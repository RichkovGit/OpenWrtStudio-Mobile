import 'dart:convert';

import 'package:luci_mobile/models/client.dart';
import 'package:luci_mobile/models/station_info.dart';
import 'package:luci_mobile/services/secure_storage_service.dart';

class DeviceSighting {
  const DeviceSighting({
    required this.mac,
    required this.name,
    required this.ip,
    required this.first,
    required this.last,
    required this.pending,
  });

  final String mac;
  final String name;
  final String ip;
  final DateTime first;
  final DateTime last;
  final bool pending;

  DeviceSighting reviewed(bool known) => DeviceSighting(
    mac: mac,
    name: name,
    ip: ip,
    first: first,
    last: last,
    pending: !known,
  );

  bool matches(String query) => [
    name,
    ip,
    mac,
  ].any((part) => part.toLowerCase().contains(query.trim().toLowerCase()));

  Map<String, Object> toJson() => {
    'mac': mac,
    'name': name,
    'ip': ip,
    'first': first.millisecondsSinceEpoch,
    'last': last.millisecondsSinceEpoch,
    'pending': pending,
  };

  factory DeviceSighting.fromJson(Map<String, dynamic> value) => DeviceSighting(
    mac: value['mac'] as String,
    name: value['name'] as String,
    ip: value['ip'] as String,
    first: DateTime.fromMillisecondsSinceEpoch(value['first'] as int),
    last: DateTime.fromMillisecondsSinceEpoch(value['last'] as int),
    pending: value['pending'] as bool,
  );
}

class DeviceHistory {
  DeviceHistory(Iterable<DeviceSighting> devices)
    : entries = List.unmodifiable(devices);

  final List<DeviceSighting> entries;
  late final pendingMacs = {
    for (final d in entries)
      if (d.pending) d.mac,
  };
  static final _unicast = RegExp(r'^[0-9A-F][02468ACE](:[0-9A-F]{2}){5}$');

  static Map<String, Client> online(String routerId, List<Client> clients) {
    final active = <String, Client>{};
    for (final c in clients) {
      if (c.routerId != routerId || c.isOnline != true) continue;
      final mac = StationInfo.normalizeMac(c.macAddress);
      if (mac != '00:00:00:00:00:00' && _unicast.hasMatch(mac)) active[mac] = c;
    }
    return active;
  }

  static DeviceHistory? observe(
    String routerId,
    List<Client> clients,
    DateTime now,
    DeviceHistory? previous,
  ) {
    final active = online(routerId, clients);
    if (active.isEmpty) return previous;
    final byMac = {
      for (final d in previous?.entries ?? <DeviceSighting>[]) d.mac: d,
    };
    for (final entry in active.entries) {
      final mac = entry.key;
      final c = entry.value;
      final old = byMac[mac];
      final name = c.hostname.trim();
      final ip = c.ipAddress.trim();
      byMac[mac] = DeviceSighting(
        mac: mac,
        name: name.isEmpty || name == '*' || name == 'Unknown'
            ? old?.name ?? mac
            : name,
        ip: ip.isEmpty || ip == 'N/A' ? old?.ip ?? '—' : ip,
        first: old?.first ?? now,
        last: now,
        pending: old?.pending ?? (previous != null),
      );
    }
    final sorted = byMac.values.toList()
      ..sort((a, b) => b.last.compareTo(a.last));
    return DeviceHistory(sorted.take(1000));
  }
}

class DeviceHistoryStore {
  DeviceHistoryStore(this._storage);

  final SecureStorageService _storage;
  String _key(String id) => 'device_history_v1:$id';

  // Serialize polls, review and profile deletion even across store instances.
  static Future<void>? _tail;

  Future<T> _queue<T>(Future<T> Function() task) {
    final result = (_tail ?? Future<void>.value()).then((_) => task());
    // Release the completed future and its originating zone when idle.
    late final Future<void> tail;
    void finish() {
      if (identical(_tail, tail)) _tail = null;
    }

    tail = result.then<void>((_) => finish(), onError: (Object _) => finish());
    _tail = tail;
    return result;
  }

  Future<DeviceHistory?> _read(String id) async {
    final raw = await _storage.readValueStrict(_key(id));
    if (raw == null) return null;
    final entries = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    return DeviceHistory(entries.map(DeviceSighting.fromJson));
  }

  Future<DeviceHistory?> load(String id) => _queue(() => _read(id));

  Future<bool> observe(
    String id,
    List<Client> clients, {
    required bool Function() current,
    bool enable = false,
  }) => _queue(() async {
    if (!current()) return false;
    final previous = await _read(id);
    if (!current() || (previous == null && !enable)) return false;
    final updated = DeviceHistory.observe(
      id,
      clients,
      DateTime.now(),
      previous,
    );
    if (updated == null || identical(previous, updated)) return false;
    await _storage.writeValue(_key(id), jsonEncode(updated.entries));
    return true;
  });

  Future<void> review(String id, String mac, {required bool known}) => _queue(
    () async {
      final history = await _read(id);
      if (history == null) return;
      await _storage.writeValue(
        _key(id),
        jsonEncode([
          for (final d in history.entries) d.mac == mac ? d.reviewed(known) : d,
        ]),
      );
    },
  );

  Future<void> clear(String id) => _queue(() => _storage.deleteValue(_key(id)));
}
