import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:localsend_app/provider/device_info_provider.dart';
import 'package:localsend_app/provider/local_ip_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/scan_facade.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:logging/logging.dart';
import 'package:refena_flutter/refena_flutter.dart';

const int groupUdpPort = 53319;
const int maxGroupCapacity = 10;
final _logger = Logger('GroupTransfer');

final _adjectives = [
  'Swift',
  'Nova',
  'Solar',
  'Pulse',
  'Hyper',
  'Cosmic',
  'Echo',
  'Neon',
  'Quantum',
  'Falcon',
  'Crystal',
  'Apex',
  'Zenith',
  'Vortex',
  'Starlight',
  'Aura',
  'Orbit',
  'Cyber',
  'Titan',
  'Shadow',
  'Blaze',
  'Fusion',
  'Vector',
  'Atlas',
  'Comet',
  'Matrix',
  'Spectral',
  'Velocity',
  'Radiant',
  'Stellar',
];

final _nouns = [
  'Orbit',
  'Falcon',
  'Pulse',
  'Wave',
  'Beam',
  'Link',
  'Horizon',
  'Spark',
  'Circle',
  'Squad',
  'Station',
  'Beacon',
  'Stream',
  'Forge',
  'Hub',
  'Nexus',
  'Sphere',
  'Matrix',
  'Portal',
  'Rift',
  'Core',
  'Vanguard',
  'Haven',
  'Realm',
];

String generateGroupName() {
  final rand = Random();
  final adj = _adjectives[rand.nextInt(_adjectives.length)];
  final noun = _nouns[rand.nextInt(_nouns.length)];
  final num = 10 + rand.nextInt(90);
  return '$adj $noun #$num';
}

Map<String, dynamic> deviceToGroupJson(Device d) => {
  'ip': d.ip,
  'port': d.port,
  'https': d.https,
  'fingerprint': d.fingerprint,
  'alias': d.alias,
  'deviceModel': d.deviceModel,
  'deviceType': d.deviceType.name,
  'download': d.download,
  'version': d.version,
};

Device deviceFromGroupJson(Map<String, dynamic> map, {String? fallbackIp}) {
  final rawIp = map['ip'] as String?;
  final resolvedIp = (rawIp != null && rawIp.isNotEmpty && rawIp != '-') ? rawIp : fallbackIp;
  final port = (map['port'] as num?)?.toInt() ?? 53317;
  final https = map['https'] as bool? ?? true;

  return Device(
    signalingId: null,
    ip: resolvedIp,
    port: port,
    https: https,
    fingerprint: map['fingerprint'] as String? ?? '',
    alias: map['alias'] as String? ?? 'Device',
    deviceModel: map['deviceModel'] as String?,
    deviceType: DeviceType.values.firstWhereOrNull((t) => t.name == map['deviceType']) ?? DeviceType.desktop,
    download: map['download'] as bool? ?? false,
    version: map['version'] as String? ?? '2.2',
    channels: [
      if (resolvedIp != null)
        HttpChannel(
          host: resolvedIp,
          port: port,
          https: https,
        ),
    ],
  );
}

/// Shared UDP socket binder supporting Darwin/iOS `reusePort` and graceful
/// fallback if port `groupUdpPort` is held by another local instance.
Future<RawDatagramSocket> _bindGroupSocket({required String multicastGroup}) async {
  final useReusePort = !Platform.isWindows;
  RawDatagramSocket socket;
  try {
    socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      groupUdpPort,
      reuseAddress: true,
      reusePort: useReusePort,
    );
  } catch (_) {
    socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      0,
      reuseAddress: true,
    );
  }

  socket.broadcastEnabled = true;

  // Joining multicast improves discovery across Apple/Android routers,
  // but sideloaded iOS builds without the multicast entitlement may throw
  // SocketException; treat that as non-fatal because unicast/broadcast remain active.
  try {
    socket.joinMulticast(InternetAddress(multicastGroup));
  } catch (e) {
    _logger.fine('Multicast join skipped ($multicastGroup): $e');
  }

  return socket;
}

/// Sends a group control packet across all local discovery channels:
/// global broadcast, subnet broadcast, multicast group, and direct unicast to
/// already-discovered peers (critical on iOS when multicast entitlement is absent).
void _sendGroupPacket({
  required RawDatagramSocket? socket,
  required Ref ref,
  required Map<String, dynamic> data,
}) {
  if (socket == null) return;
  try {
    final bytes = utf8.encode(jsonEncode(data));
    final localIps = ref.read(localIpProvider).localIps;
    final nearbyDevices = ref.read(nearbyDevicesProvider).allDevices.values;
    final multicastGroup = ref.read(settingsProvider).multicastGroup;

    // 1. Broadcast to 255.255.255.255
    try {
      socket.send(bytes, InternetAddress('255.255.255.255'), groupUdpPort);
    } catch (_) {}

    // 2. Multicast group
    try {
      socket.send(bytes, InternetAddress(multicastGroup), groupUdpPort);
    } catch (_) {}

    // 3. Broadcast to each local IPv4 /24 subnet
    for (final ip in localIps) {
      final parts = ip.split('.');
      if (parts.length == 4) {
        try {
          final subnetBroadcast = '${parts[0]}.${parts[1]}.${parts[2]}.255';
          socket.send(bytes, InternetAddress(subnetBroadcast), groupUdpPort);
        } catch (_) {}
      }
    }

    // 4. Direct unicast to all peers known by HTTP/multicast discovery
    for (final dev in nearbyDevices) {
      if (dev.ip != null && dev.ip != '-') {
        try {
          socket.send(bytes, InternetAddress(dev.ip!), groupUdpPort);
        } catch (_) {}
      }
    }
  } catch (_) {}
}

// -------------------------------------------------------------
// Group Receive State & Service
// -------------------------------------------------------------

class GroupReceiveState {
  final String groupId;
  final String groupName;
  final bool isActive;
  final Map<String, Device> members; // Keyed by fingerprint or IP (max 10)
  final String? error;

  const GroupReceiveState({
    required this.groupId,
    required this.groupName,
    this.isActive = false,
    this.members = const {},
    this.error,
  });

  int get count => members.length;
  bool get isFull => members.length >= maxGroupCapacity;

  GroupReceiveState copyWith({
    String? groupId,
    String? groupName,
    bool? isActive,
    Map<String, Device>? members,
    String? error,
    bool clearError = false,
  }) => GroupReceiveState(
    groupId: groupId ?? this.groupId,
    groupName: groupName ?? this.groupName,
    isActive: isActive ?? this.isActive,
    members: members ?? this.members,
    error: clearError ? null : (error ?? this.error),
  );
}

final groupReceiveProvider = NotifierProvider<GroupReceiveService, GroupReceiveState>((ref) {
  return GroupReceiveService();
});

class GroupReceiveService extends Notifier<GroupReceiveState> {
  RawDatagramSocket? _socket;
  StreamSubscription<RawSocketEvent>? _socketSub;
  Timer? _heartbeatTimer;
  Timer? _cleanupTimer;
  final Map<String, DateTime> _lastSeen = {};

  @override
  GroupReceiveState init() {
    final randId = 'grp_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}';
    return GroupReceiveState(
      groupId: randId,
      groupName: generateGroupName(),
    );
  }

  Future<void> start() async {
    if (state.isActive) return;

    try {
      await _openSocket();
    } catch (e) {
      _logger.warning('Failed to bind group receive socket: $e');
      state = state.copyWith(error: 'Could not open network socket: $e');
      return;
    }

    state = state.copyWith(isActive: true, clearError: true);

    // Add local device as first member
    _refreshSelfMember();

    // Ensure local IPs & LAN peers are scanned (triggers iOS Local Network dialog + HTTP discovery)
    unawaited(triggerDiscoveryRefresh());

    // Heartbeat every 1.2s
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(milliseconds: 1200), (_) {
      _refreshSelfMember();
      _broadcastHeartbeat();
    });

    // Cleanup stale members every 2.5s
    _cleanupTimer?.cancel();
    _cleanupTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) {
      _cleanupStaleMembers();
    });
  }

  Future<void> _openSocket() async {
    await _socketSub?.cancel();
    _socket?.close();
    _socket = null;

    final multicastGroup = ref.read(settingsProvider).multicastGroup;
    final socket = await _bindGroupSocket(multicastGroup: multicastGroup);
    _socket = socket;

    _socketSub = socket.listen(
      (event) {
        if (event == RawSocketEvent.read) {
          Datagram? dg;
          while ((dg = _socket?.receive()) != null) {
            _handleDatagram(dg!);
          }
        }
      },
      onError: (Object error) {
        _logger.warning('Group receive socket error: $error');
      },
    );
  }

  /// Rebinds the UDP socket when returning from iOS background/lock screen.
  Future<void> rebindIfActive() async {
    if (!state.isActive) return;
    try {
      await _openSocket();
      state = state.copyWith(clearError: true);
      await triggerDiscoveryRefresh();
    } catch (e) {
      _logger.warning('Failed to rebind group receive socket: $e');
    }
  }

  Future<void> triggerDiscoveryRefresh() async {
    try {
      ref.redux(localIpProvider).dispatch(InitLocalIpAction());
      unawaited(ref.global.dispatchAsync(StartSmartScan()));
    } catch (_) {}
    _broadcastQuery();
    _broadcastHeartbeat();
  }

  void _refreshSelfMember() {
    final myDevice = ref.read(deviceFullInfoProvider);
    final myKey = myDevice.fingerprint.isNotEmpty ? myDevice.fingerprint : (myDevice.ip ?? 'local');
    _lastSeen[myKey] = DateTime.now();
    if (state.members[myKey] != myDevice) {
      final updated = Map<String, Device>.from(state.members)..[myKey] = myDevice;
      state = state.copyWith(members: updated);
    }
  }

  void _handleDatagram(Datagram dg) {
    try {
      final jsonStr = utf8.decode(dg.data);
      final map = jsonDecode(jsonStr) as Map<String, dynamic>;
      final type = map['type'] as String?;

      if (type == 'group_heartbeat') {
        final incomingGroupId = map['groupId'] as String?;
        final incomingGroupName = map['groupName'] as String?;
        final devMap = map['device'] as Map<String, dynamic>?;

        if (devMap == null || incomingGroupId == null || incomingGroupName == null) return;

        final device = deviceFromGroupJson(devMap, fallbackIp: dg.address.address);
        final key = device.fingerprint.isNotEmpty ? device.fingerprint : (device.ip ?? '');
        if (key.isEmpty) return;

        final myDevice = ref.read(deviceFullInfoProvider);
        final myKey = myDevice.fingerprint.isNotEmpty ? myDevice.fingerprint : (myDevice.ip ?? 'local');
        if (key == myKey) return;

        // If we don't have other members yet and an active group is broadcasting, adopt it
        if (state.members.length <= 1 && incomingGroupId != state.groupId) {
          state = state.copyWith(
            groupId: incomingGroupId,
            groupName: incomingGroupName,
          );
        }

        // If part of our group
        if (incomingGroupId == state.groupId) {
          _lastSeen[key] = DateTime.now();
          if (state.members.containsKey(key) || state.members.length < maxGroupCapacity) {
            final newMembers = Map<String, Device>.from(state.members)..[key] = device;
            state = state.copyWith(members: newMembers);
          }
        }
      } else if (type == 'group_query') {
        _broadcastHeartbeat();
      } else if (type == 'group_leave') {
        final leaveKey = map['fingerprint'] as String? ?? (map['ip'] as String? ?? '');
        if (leaveKey.isNotEmpty && state.members.containsKey(leaveKey)) {
          final newMembers = Map<String, Device>.from(state.members)..remove(leaveKey);
          _lastSeen.remove(leaveKey);
          state = state.copyWith(members: newMembers);
        }
      }
    } catch (_) {
      // Ignore malformed packets
    }
  }

  void _broadcastHeartbeat() {
    if (_socket == null || !state.isActive) return;

    final myDevice = ref.read(deviceFullInfoProvider);
    final packet = {
      'type': 'group_heartbeat',
      'groupId': state.groupId,
      'groupName': state.groupName,
      'device': deviceToGroupJson(myDevice),
      'memberCount': state.members.length,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    };

    _sendGroupPacket(socket: _socket, ref: ref, data: packet);
  }

  void _broadcastQuery() {
    if (_socket == null || !state.isActive) return;
    _sendGroupPacket(socket: _socket, ref: ref, data: {'type': 'group_query'});
  }

  void _cleanupStaleMembers() {
    final now = DateTime.now();
    final myDevice = ref.read(deviceFullInfoProvider);
    final myKey = myDevice.fingerprint.isNotEmpty ? myDevice.fingerprint : (myDevice.ip ?? 'local');

    final updated = Map<String, Device>.from(state.members);
    var changed = false;

    for (final entry in state.members.entries) {
      if (entry.key == myKey) continue;
      final last = _lastSeen[entry.key];
      if (last == null || now.difference(last).inSeconds > 6) {
        updated.remove(entry.key);
        _lastSeen.remove(entry.key);
        changed = true;
      }
    }

    if (changed) {
      state = state.copyWith(members: updated);
    }
  }

  void stop() {
    if (!state.isActive) return;

    try {
      final myDevice = ref.read(deviceFullInfoProvider);
      final myKey = myDevice.fingerprint.isNotEmpty ? myDevice.fingerprint : (myDevice.ip ?? 'local');
      final leavePacket = {
        'type': 'group_leave',
        'groupId': state.groupId,
        'fingerprint': myKey,
        'ip': myDevice.ip,
      };
      _sendGroupPacket(socket: _socket, ref: ref, data: leavePacket);
    } catch (_) {}

    _heartbeatTimer?.cancel();
    _cleanupTimer?.cancel();
    unawaited(_socketSub?.cancel());
    _socketSub = null;
    _socket?.close();
    _socket = null;
    _lastSeen.clear();

    state = state.copyWith(isActive: false, members: {}, clearError: true);
  }
}

// -------------------------------------------------------------
// Group Send State & Service
// -------------------------------------------------------------

class DiscoveredGroup {
  final String groupId;
  final String groupName;
  final Map<String, Device> members;
  final DateTime lastHeartbeat;

  DiscoveredGroup({
    required this.groupId,
    required this.groupName,
    required this.members,
    required this.lastHeartbeat,
  });

  DiscoveredGroup copyWith({
    String? groupId,
    String? groupName,
    Map<String, Device>? members,
    DateTime? lastHeartbeat,
  }) => DiscoveredGroup(
    groupId: groupId ?? this.groupId,
    groupName: groupName ?? this.groupName,
    members: members ?? this.members,
    lastHeartbeat: lastHeartbeat ?? this.lastHeartbeat,
  );
}

class GroupSendState {
  final Map<String, DiscoveredGroup> groups; // groupId -> DiscoveredGroup
  final String? selectedGroupId;
  final bool isScanning;
  final String? error;

  const GroupSendState({
    this.groups = const {},
    this.selectedGroupId,
    this.isScanning = false,
    this.error,
  });

  DiscoveredGroup? get activeGroup {
    if (selectedGroupId != null && groups.containsKey(selectedGroupId)) {
      return groups[selectedGroupId];
    }
    return groups.values.firstOrNull;
  }

  GroupSendState copyWith({
    Map<String, DiscoveredGroup>? groups,
    String? selectedGroupId,
    bool clearSelectedGroupId = false,
    bool? isScanning,
    String? error,
    bool clearError = false,
  }) => GroupSendState(
    groups: groups ?? this.groups,
    selectedGroupId: clearSelectedGroupId ? null : (selectedGroupId ?? this.selectedGroupId),
    isScanning: isScanning ?? this.isScanning,
    error: clearError ? null : (error ?? this.error),
  );
}

final groupSendProvider = NotifierProvider<GroupSendService, GroupSendState>((ref) {
  return GroupSendService();
});

class GroupSendService extends Notifier<GroupSendState> {
  RawDatagramSocket? _socket;
  StreamSubscription<RawSocketEvent>? _socketSub;
  Timer? _queryTimer;
  Timer? _cleanupTimer;

  @override
  GroupSendState init() {
    return const GroupSendState();
  }

  Future<void> start() async {
    if (state.isScanning) return;

    try {
      await _openSocket();
    } catch (e) {
      _logger.warning('Failed to bind group send socket: $e');
      state = state.copyWith(error: 'Could not open network socket: $e');
      return;
    }

    state = state.copyWith(isScanning: true, clearError: true);

    // Discover peers via HTTP/multicast as well (essential for iOS sideloaded builds)
    unawaited(triggerDiscoveryRefresh());

    // Query every 1.5s
    _queryTimer?.cancel();
    _queryTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      _broadcastQuery();
    });

    // Cleanup stale groups every 3s
    _cleanupTimer?.cancel();
    _cleanupTimer = Timer.periodic(const Duration(milliseconds: 3000), (_) {
      _cleanupStaleGroups();
    });
  }

  Future<void> _openSocket() async {
    await _socketSub?.cancel();
    _socket?.close();
    _socket = null;

    final multicastGroup = ref.read(settingsProvider).multicastGroup;
    final socket = await _bindGroupSocket(multicastGroup: multicastGroup);
    _socket = socket;

    _socketSub = socket.listen(
      (event) {
        if (event == RawSocketEvent.read) {
          Datagram? dg;
          while ((dg = _socket?.receive()) != null) {
            _handleDatagram(dg!);
          }
        }
      },
      onError: (Object error) {
        _logger.warning('Group send socket error: $error');
      },
    );
  }

  /// Rebinds the UDP socket when returning from iOS background/lock screen.
  Future<void> rebindIfActive() async {
    if (!state.isScanning) return;
    try {
      await _openSocket();
      state = state.copyWith(clearError: true);
      await triggerDiscoveryRefresh();
    } catch (e) {
      _logger.warning('Failed to rebind group send socket: $e');
    }
  }

  Future<void> triggerDiscoveryRefresh() async {
    try {
      ref.redux(localIpProvider).dispatch(InitLocalIpAction());
      unawaited(ref.global.dispatchAsync(StartSmartScan()));
    } catch (_) {}
    _broadcastQuery();
  }

  void _handleDatagram(Datagram dg) {
    try {
      final jsonStr = utf8.decode(dg.data);
      final map = jsonDecode(jsonStr) as Map<String, dynamic>;
      final type = map['type'] as String?;

      if (type == 'group_heartbeat') {
        final groupId = map['groupId'] as String?;
        final groupName = map['groupName'] as String?;
        final devMap = map['device'] as Map<String, dynamic>?;

        if (devMap == null || groupId == null || groupName == null) return;

        final device = deviceFromGroupJson(devMap, fallbackIp: dg.address.address);
        final key = device.fingerprint.isNotEmpty ? device.fingerprint : (device.ip ?? '');
        if (key.isEmpty) return;

        // Skip self
        final myDevice = ref.read(deviceFullInfoProvider);
        final myKey = myDevice.fingerprint.isNotEmpty ? myDevice.fingerprint : (myDevice.ip ?? 'local');
        if (key == myKey) return;

        final currentGroup = state.groups[groupId];
        final members = Map<String, Device>.from(currentGroup?.members ?? {});

        if (members.length < maxGroupCapacity || members.containsKey(key)) {
          members[key] = device;
        }

        final updatedGroup = DiscoveredGroup(
          groupId: groupId,
          groupName: groupName,
          members: members,
          lastHeartbeat: DateTime.now(),
        );

        final updatedGroups = Map<String, DiscoveredGroup>.from(state.groups)..[groupId] = updatedGroup;
        final newSelectedId = state.selectedGroupId ?? groupId;

        state = state.copyWith(
          groups: updatedGroups,
          selectedGroupId: newSelectedId,
        );
      } else if (type == 'group_leave') {
        final groupId = map['groupId'] as String?;
        final leaveKey = map['fingerprint'] as String? ?? (map['ip'] as String? ?? '');

        if (groupId != null && state.groups.containsKey(groupId)) {
          final currentGroup = state.groups[groupId]!;
          final updatedMembers = Map<String, Device>.from(currentGroup.members)..remove(leaveKey);
          final updatedGroups = Map<String, DiscoveredGroup>.from(state.groups);
          if (updatedMembers.isEmpty) {
            updatedGroups.remove(groupId);
          } else {
            updatedGroups[groupId] = currentGroup.copyWith(members: updatedMembers);
          }

          final nextSelected = updatedGroups.containsKey(state.selectedGroupId) ? state.selectedGroupId : updatedGroups.keys.firstOrNull;
          state = state.copyWith(
            groups: updatedGroups,
            selectedGroupId: nextSelected,
            clearSelectedGroupId: nextSelected == null,
          );
        }
      }
    } catch (_) {}
  }

  void _broadcastQuery() {
    if (_socket == null || !state.isScanning) return;
    try {
      final bytes = utf8.encode(jsonEncode({'type': 'group_query'}));
      final localIps = ref.read(localIpProvider).localIps;
      final nearbyDevices = ref.read(nearbyDevicesProvider).allDevices.values;

      try {
        _socket?.send(bytes, InternetAddress('255.255.255.255'), groupUdpPort);
      } catch (_) {}

      for (final ip in localIps) {
        final parts = ip.split('.');
        if (parts.length == 4) {
          try {
            final subnetBroadcast = '${parts[0]}.${parts[1]}.${parts[2]}.255';
            _socket?.send(bytes, InternetAddress(subnetBroadcast), groupUdpPort);
          } catch (_) {}
        }
      }

      for (final dev in nearbyDevices) {
        if (dev.ip != null) {
          try {
            _socket?.send(bytes, InternetAddress(dev.ip!), groupUdpPort);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  void _cleanupStaleGroups() {
    final now = DateTime.now();
    final updatedGroups = <String, DiscoveredGroup>{};
    var changed = false;

    for (final entry in state.groups.entries) {
      if (now.difference(entry.value.lastHeartbeat).inSeconds <= 7) {
        updatedGroups[entry.key] = entry.value;
      } else {
        changed = true;
      }
    }

    if (changed) {
      final newSelectedId = updatedGroups.containsKey(state.selectedGroupId) ? state.selectedGroupId : updatedGroups.keys.firstOrNull;
      state = state.copyWith(groups: updatedGroups, selectedGroupId: newSelectedId);
    }
  }

  void selectGroup(String groupId) {
    if (state.groups.containsKey(groupId)) {
      state = state.copyWith(selectedGroupId: groupId);
    }
  }

  void stop() {
    if (!state.isScanning) return;

    _queryTimer?.cancel();
    _cleanupTimer?.cancel();
    _socket?.close();
    _socket = null;

    state = const GroupSendState();
  }
}
