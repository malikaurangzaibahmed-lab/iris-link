import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../models/collected_question.dart';
import 'app_settings.dart';
import 'collection_store.dart';
import 'companion_platform.dart';
import 'lan_host.dart';
import 'sync_protocol.dart';

enum LinkConnectionState { disconnected, connecting, connected }

class DiscoveredWindowsHost {
  const DiscoveredWindowsHost({
    required this.hostId,
    required this.deviceName,
    required this.address,
    this.addresses = const [],
    required this.port,
    required this.lastSeen,
  });

  final String hostId;
  final String deviceName;
  final String address;
  final List<String> addresses;
  final int port;
  final DateTime lastSeen;

  List<String> get allAddresses {
    final merged = <String>[
      if (address.trim().isNotEmpty) address.trim(),
      for (final a in addresses)
        if (a.trim().isNotEmpty) a.trim(),
    ];
    return merged.toSet().toList(growable: false);
  }
}

/// Android companion LAN WebSocket client with native MulticastLock UDP discovery,
/// active HTTP/TCP subnet scan fallback, multi-IP parallel racing, persistent pairing,
/// fast 8s heartbeat + RTT measurement, and OS network change wakeups.
class LanClient extends ChangeNotifier {
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  RawDatagramSocket? _discoverySocket;
  Timer? _discoveryProbeTimer;
  Timer? _heartbeatTimer;
  Timer? _pongTimeoutTimer;
  Timer? _reconnectTimer;
  Timer? _networkDebounceTimer;

  LinkConnectionState _state = LinkConnectionState.disconnected;
  String? _connectedEndpoint;
  String? _connectedHostName;
  String? _lastError;
  int? _lastRttMs;
  DateTime? _lastPingSentAt;
  bool _manualDisconnect = false;
  bool _isScanning = false;
  int _reconnectAttempt = 0;
  int _connectEpoch = 0;

  final Map<String, DiscoveredWindowsHost> _discovered = {};

  void Function(String title, String subtitle)? onActivity;
  void Function(String status, String detail)? onRemoteTypeStatus;

  LinkConnectionState get state => _state;
  bool get isConnected =>
      _state == LinkConnectionState.connected && _channel != null;
  String? get connectedEndpoint => _connectedEndpoint;
  String? get connectedHostName => _connectedHostName;
  String? get lastError => _lastError;
  int? get lastRttMs => _lastRttMs;
  bool get isScanning => _isScanning;

  List<DiscoveredWindowsHost> get discoveredHosts {
    final cutoff = DateTime.now().subtract(const Duration(seconds: 30));
    _discovered.removeWhere((_, h) => h.lastSeen.isBefore(cutoff));
    return List.unmodifiable(_discovered.values);
  }

  Future<void> startDiscovery() async {
    if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    CompanionPlatform.setNetworkChangedHandler(_handleOsNetworkChanged);
    unawaited(CompanionPlatform.setMulticastLockEnabled(true));

    if (_discoverySocket != null) {
      unawaited(refreshDiscoveryNow());
      return;
    }

    try {
      final sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        LanHost.discoveryPort,
        reuseAddress: true,
      );
      sock.broadcastEnabled = true;
      _discoverySocket = sock;

      sock.listen((event) {
        if (event != RawSocketEvent.read) return;
        while (true) {
          final dg = sock.receive();
          if (dg == null) break;
          _handleDiscoveryPacket(dg);
        }
      });
    } catch (_) {
      try {
        final sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
        sock.broadcastEnabled = true;
        _discoverySocket = sock;
        sock.listen((event) {
          if (event != RawSocketEvent.read) return;
          while (true) {
            final dg = sock.receive();
            if (dg == null) break;
            _handleDiscoveryPacket(dg);
          }
        });
      } catch (_) {}
    }

    await refreshDiscoveryNow();
    _discoveryProbeTimer?.cancel();
    _discoveryProbeTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) {
        // Probe more frequently while disconnected, lightweight otherwise.
        if (!isConnected) {
          unawaited(_sendDiscoverProbe());
        }
      },
    );
  }

  void _handleOsNetworkChanged() {
    _networkDebounceTimer?.cancel();
    _networkDebounceTimer = Timer(const Duration(milliseconds: 350), () {
      unawaited(refreshDiscoveryNow());
      if (isConnected) {
        _sendPingWithDeadline();
      } else if (!_manualDisconnect && AppSettings.instance.hasSavedPairing) {
        _reconnectAttempt = 0;
        _scheduleReconnect(immediate: true);
      }
    });
  }

  Future<void> refreshDiscoveryNow() async {
    if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) return;
    unawaited(CompanionPlatform.setMulticastLockEnabled(true));
    await _sendDiscoverProbe();
    Future<void>.delayed(const Duration(milliseconds: 220), () {
      unawaited(_sendDiscoverProbe());
    });
    Future<void>.delayed(const Duration(milliseconds: 650), () {
      unawaited(_sendDiscoverProbe());
    });
  }

  Future<List<String>> _resolveBroadcastTargets() async {
    final targets = <String>{'255.255.255.255'};
    final nativeInfo = await CompanionPlatform.getLocalNetworkInfo();
    for (final b in nativeInfo.broadcasts) {
      if (b.trim().isNotEmpty) targets.add(b.trim());
    }
    for (final ip in nativeInfo.localIps) {
      final parts = ip.split('.');
      if (parts.length == 4) {
        targets.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
      }
    }
    try {
      final ifaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      for (final iface in ifaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (addr.isLoopback || ip.startsWith('169.254.')) continue;
          final parts = ip.split('.');
          if (parts.length == 4) {
            targets.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
          }
        }
      }
    } catch (_) {}
    return targets.toList(growable: false);
  }

  Future<void> _sendDiscoverProbe() async {
    final sock = _discoverySocket;
    if (sock == null) return;
    try {
      final bytes = utf8.encode(
        jsonEncode({'app': 'iris-link', 'type': 'discover'}),
      );
      final targets = await _resolveBroadcastTargets();
      for (final target in targets) {
        try {
          sock.send(bytes, InternetAddress(target), LanHost.discoveryPort);
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Active HTTP /iris-info sweep across local /24 Wi-Fi/hotspot subnets.
  /// Finds Windows collectors even on strict routers that drop all UDP broadcasts.
  Future<int> scanLocalSubnet({int? portOverride}) async {
    if (_isScanning ||
        kIsWeb ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return 0;
    }
    _isScanning = true;
    notifyListeners();
    var foundCount = 0;

    try {
      await refreshDiscoveryNow();
      final nativeInfo = await CompanionPlatform.getLocalNetworkInfo();
      final localIps = <String>{...nativeInfo.localIps};
      if (localIps.isEmpty) {
        try {
          final ifaces = await NetworkInterface.list(
            includeLoopback: false,
            type: InternetAddressType.IPv4,
          );
          for (final iface in ifaces) {
            for (final addr in iface.addresses) {
              if (!addr.isLoopback && !addr.address.startsWith('169.254.')) {
                localIps.add(addr.address);
              }
            }
          }
        } catch (_) {}
      }

      final port = portOverride ??
          AppSettings.instance.pairedHostPort ??
          47621;
      final candidateIps = <String>[];
      for (final local in localIps) {
        final parts = local.split('.');
        if (parts.length != 4) continue;
        final prefix = '${parts[0]}.${parts[1]}.${parts[2]}';
        final selfOctet = int.tryParse(parts[3]);
        // Prioritize .1 (Windows Mobile Hotspot / gateway) and common leases first.
        for (var i = 1; i <= 254; i++) {
          if (i == selfOctet) continue;
          final ip = '$prefix.$i';
          if (!candidateIps.contains(ip)) {
            candidateIps.add(ip);
          }
        }
      }

      final httpClient = HttpClient()
        ..connectionTimeout = const Duration(milliseconds: 280);
      try {
        const batchSize = 32;
        for (var i = 0; i < candidateIps.length; i += batchSize) {
          final end = (i + batchSize) > candidateIps.length
              ? candidateIps.length
              : (i + batchSize);
          final batch = candidateIps.sublist(i, end);
          await Future.wait(
            batch.map((ip) async {
              try {
                final req = await httpClient
                    .getUrl(Uri.parse('http://$ip:$port/iris-info'))
                    .timeout(const Duration(milliseconds: 300));
                final resp = await req.close().timeout(
                      const Duration(milliseconds: 300),
                    );
                if (resp.statusCode == HttpStatus.ok) {
                  final rawBody = await utf8
                      .decoder
                      .bind(resp)
                      .join()
                      .timeout(const Duration(milliseconds: 300));
                  final decoded = jsonDecode(rawBody);
                  if (decoded is Map && _ingestAnnounceMap(decoded, ip)) {
                    foundCount++;
                  }
                }
              } catch (_) {}
            }),
          );
        }
      } finally {
        httpClient.close(force: true);
      }
    } finally {
      _isScanning = false;
      notifyListeners();
    }
    return foundCount;
  }

  bool _ingestAnnounceMap(Map<dynamic, dynamic> json, String senderIp) {
    if (json['app'] != 'iris-link' || json['type'] != 'announce') return false;

    final hostId = (json['hostId'] as String?) ?? senderIp;
    final port = (json['port'] as num?)?.toInt();
    if (port == null || port <= 0) return false;

    final deviceName = (json['deviceName'] as String?) ?? 'Windows PC';
    final advertisedAddr = (json['address'] as String?)?.trim() ?? '';
    final rawAddrs = json['addresses'];
    final all = <String>{
      if (senderIp.trim().isNotEmpty && senderIp != '127.0.0.1')
        senderIp.trim(),
      if (advertisedAddr.isNotEmpty && advertisedAddr != '127.0.0.1')
        advertisedAddr,
      if (rawAddrs is List)
        for (final item in rawAddrs)
          if (item is String &&
              item.trim().isNotEmpty &&
              item.trim() != '127.0.0.1')
            item.trim(),
    }.toList(growable: false);

    final primary = all.isNotEmpty
        ? all.first
        : (senderIp.trim().isNotEmpty ? senderIp.trim() : advertisedAddr);
    if (primary.isEmpty) return false;

    _discovered[hostId] = DiscoveredWindowsHost(
      hostId: hostId,
      deviceName: deviceName,
      address: primary,
      addresses: all,
      port: port,
      lastSeen: DateTime.now(),
    );
    notifyListeners();

    final settings = AppSettings.instance;
    if (!isConnected &&
        !_manualDisconnect &&
        settings.hasSavedPairing &&
        settings.pairedHostId == hostId) {
      _scheduleReconnect(immediate: true);
    }
    return true;
  }

  void _handleDiscoveryPacket(Datagram dg) {
    try {
      final json = jsonDecode(utf8.decode(dg.data));
      if (json is! Map) return;
      _ingestAnnounceMap(json, dg.address.address);
    } catch (_) {}
  }

  Future<void> tryAutoReconnectFromSettings() async {
    final settings = AppSettings.instance;
    if (!settings.hasSavedPairing || _manualDisconnect || isConnected) return;
    unawaited(_sendDiscoverProbe());

    final candidates = <String>[
      if (settings.pairedHostAddress != null) settings.pairedHostAddress!,
      ...settings.pairedHostAddresses,
    ];
    final targetPort = settings.pairedHostPort!;
    final hostId = settings.pairedHostId;
    var resolvedPort = targetPort;
    if (hostId != null && _discovered.containsKey(hostId)) {
      final found = _discovered[hostId]!;
      candidates.insertAll(0, found.allAddresses);
      resolvedPort = found.port;
    }
    final unique = candidates
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (unique.isEmpty) return;

    try {
      await connect(
        host: unique.first,
        alternateHosts: unique.skip(1).toList(growable: false),
        port: resolvedPort,
        token: settings.pairedHostToken!,
        hostDeviceName: settings.pairedHostName,
        hostId: hostId,
      );
    } catch (_) {
      _scheduleReconnect();
    }
  }

  /// Called on app resume or manual wake to verify live connection and reconnect immediately.
  Future<void> ensureConnected() async {
    if (_manualDisconnect || !AppSettings.instance.hasSavedPairing) return;
    if (isConnected) {
      _sendPingWithDeadline();
      return;
    }
    if (_state != LinkConnectionState.connecting) {
      await tryAutoReconnectFromSettings();
    }
  }

  Future<void> connect({
    required String host,
    List<String> alternateHosts = const [],
    required int port,
    required String token,
    String? hostDeviceName,
    String? hostId,
  }) async {
    final myEpoch = ++_connectEpoch;
    _manualDisconnect = false;
    _lastError = null;
    _reconnectTimer?.cancel();
    _closeSocketNonBlocking();

    _state = LinkConnectionState.connecting;
    notifyListeners();

    final rawCandidates = <String>[
      host.trim(),
      ...alternateHosts.map((e) => e.trim()),
      if (hostId != null && _discovered.containsKey(hostId))
        ..._discovered[hostId]!.allAddresses,
      if (hostId == AppSettings.instance.pairedHostId)
        ...AppSettings.instance.pairedHostAddresses,
    ];
    final candidates =
        rawCandidates.where((e) => e.isNotEmpty).toSet().toList(growable: false);

    try {
      final ({
        WebSocketChannel channel,
        String matchedHost,
      }) connected = await _raceConnectCandidates(
        candidates: candidates,
        port: port,
        token: token.trim(),
        myEpoch: myEpoch,
      );

      if (myEpoch != _connectEpoch || _manualDisconnect) {
        unawaited(connected.channel.sink.close().catchError((_) {}));
        return;
      }

      _channel = connected.channel;
      _connectedEndpoint = '${connected.matchedHost}:$port';
      _connectedHostName = hostDeviceName ?? 'Windows PC';
      _state = LinkConnectionState.connected;
      _lastError = null;
      _reconnectAttempt = 0;
      notifyListeners();

      final prioritizedAddrs = [
        connected.matchedHost,
        ...candidates.where((c) => c != connected.matchedHost),
      ];
      await AppSettings.instance.savePairedHost(
        hostId: hostId,
        host: connected.matchedHost,
        addresses: prioritizedAddrs,
        port: port,
        token: token.trim(),
        deviceName: _connectedHostName,
      );

      final knownIds = CollectionStore.instance.questions
          .take(120)
          .map((q) => q.id)
          .toList(growable: false);

      connected.channel.sink.add(jsonEncode(SyncEnvelope(
        type: SyncMessageType.hello,
        sentAt: DateTime.now().toUtc(),
        deviceId: AppSettings.instance.deviceId,
        deviceName: AppSettings.instance.deviceName,
        deviceRole: (!kIsWeb && Platform.isAndroid)
            ? 'android-companion'
            : (!kIsWeb && Platform.isWindows)
                ? 'windows-peer'
                : (!kIsWeb && Platform.isLinux)
                    ? 'linux-peer'
                    : (!kIsWeb && Platform.isMacOS)
                        ? 'macos-peer'
                        : 'companion',
        knownQuestionIds: knownIds,
      ).toJson()));

      _subscription = connected.channel.stream.listen(
        _handleMessage,
        onDone: () {
          if (myEpoch == _connectEpoch) _handleDrop();
        },
        onError: (_) {
          if (myEpoch == _connectEpoch) _handleDrop();
        },
      );

      _startHeartbeat();

      for (final pending in CollectionStore.instance.pendingTransferQuestions) {
        try {
          sendQuestionUpdate(pending);
        } catch (_) {}
      }

      onActivity?.call('Connected to $_connectedHostName', _connectedEndpoint!);
    } catch (e) {
      if (myEpoch == _connectEpoch) {
        _state = LinkConnectionState.disconnected;
        _connectedEndpoint = null;
        _connectedHostName = null;
        _lastError = _humanizeConnectError(e);
        notifyListeners();
      }
      rethrow;
    }
  }

  String _humanizeConnectError(Object e) {
    final msg = e.toString();
    if (msg.contains('403') || msg.contains('Pairing rejected')) {
      return 'Pairing key rejected or rotated. Scan the latest QR code on Windows.';
    }
    if (msg.contains('TimeoutException') || msg.contains('timed out')) {
      return 'Timed out reaching Windows PC. Ensure both devices share the same Wi-Fi and Windows Firewall allows IRIS Link.';
    }
    if (msg.contains('Connection refused')) {
      return 'Connection refused by host. Make sure IRIS Link Studio is running on Windows.';
    }
    return msg.replaceFirst('Bad state: ', '').replaceFirst('Exception: ', '');
  }

  Future<({WebSocketChannel channel, String matchedHost})>
      _raceConnectCandidates({
    required List<String> candidates,
    required int port,
    required String token,
    required int myEpoch,
  }) async {
    if (candidates.isEmpty) {
      throw const SocketException('No host IP address supplied.');
    }

    if (kIsWeb) {
      final host = candidates.first;
      final uri = Uri(
        scheme: 'ws',
        host: host,
        port: port,
        path: '/sync',
        queryParameters: {'token': token},
      );
      final ch = WebSocketChannel.connect(uri);
      await ch.ready.timeout(const Duration(seconds: 5));
      return (channel: ch, matchedHost: host);
    }

    final completer =
        Completer<({WebSocketChannel channel, String matchedHost})>();
    var remaining = candidates.length;
    Object? lastErr;

    for (var i = 0; i < candidates.length; i++) {
      final targetHost = candidates[i];
      Future<void>(() async {
        // Stagger fallbacks by 140ms so the primary IP gets head-start cleanly
        // without slowing multi-NIC fallback when IP #1 is unreachable.
        if (i > 0) {
          await Future<void>.delayed(Duration(milliseconds: i * 140));
        }
        if (completer.isCompleted || myEpoch != _connectEpoch || _manualDisconnect) {
          remaining--;
          return;
        }
        final uri = Uri(
          scheme: 'ws',
          host: targetHost,
          port: port,
          path: '/sync',
          queryParameters: {'token': token},
        );
        try {
          final rawWs = await WebSocket.connect(uri.toString())
              .timeout(const Duration(milliseconds: 2400));
          if (completer.isCompleted ||
              myEpoch != _connectEpoch ||
              _manualDisconnect) {
            unawaited(rawWs.close().catchError((_) {}));
            return;
          }
          rawWs.pingInterval = const Duration(seconds: 10);
          completer.complete(
            (channel: IOWebSocketChannel(rawWs), matchedHost: targetHost),
          );
        } catch (err) {
          lastErr = err;
          remaining--;
          if (remaining <= 0 && !completer.isCompleted) {
            completer.completeError(
              lastErr ?? const SocketException('All candidate IPs unreachable'),
            );
          }
        }
      });
    }

    return completer.future;
  }

  void requestCatchupSync() {
    if (!isConnected) return;
    try {
      final knownIds = CollectionStore.instance.questions
          .take(120)
          .map((q) => q.id)
          .toList(growable: false);
      _channel?.sink.add(jsonEncode(SyncEnvelope(
        type: SyncMessageType.syncRequest,
        sentAt: DateTime.now().toUtc(),
        deviceId: AppSettings.instance.deviceId,
        knownQuestionIds: knownIds,
      ).toJson()));
    } catch (_) {}
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _pongTimeoutTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!isConnected) return;
      _sendPingWithDeadline();
    });
  }

  void _sendPingWithDeadline() {
    if (!isConnected) return;
    try {
      _lastPingSentAt = DateTime.now();
      _channel?.sink.add(jsonEncode(SyncEnvelope(
        type: SyncMessageType.ping,
        sentAt: DateTime.now().toUtc(),
        deviceId: AppSettings.instance.deviceId,
      ).toJson()));

      _pongTimeoutTimer?.cancel();
      _pongTimeoutTimer = Timer(const Duration(milliseconds: 4500), () {
        if (isConnected) {
          _handleDrop();
        }
      });
    } catch (_) {
      _handleDrop();
    }
  }

  Future<void> _handleMessage(dynamic message) async {
    // Any incoming traffic proves the tunnel is alive.
    _pongTimeoutTimer?.cancel();
    _pongTimeoutTimer = null;

    try {
      final data = jsonDecode(message as String) as Map<String, dynamic>;
      final envelope = SyncEnvelope.fromJson(data);

      if (envelope.type == SyncMessageType.pong) {
        if (_lastPingSentAt != null) {
          _lastRttMs = DateTime.now()
              .difference(_lastPingSentAt!)
              .inMilliseconds
              .clamp(1, 9999);
          notifyListeners();
        }
      } else if (envelope.type == SyncMessageType.hello &&
          envelope.deviceName != null) {
        _connectedHostName = envelope.deviceName;
        notifyListeners();
      } else if (envelope.type == SyncMessageType.sessionSync &&
          envelope.session != null) {
        await CollectionStore.instance.upsertSession(envelope.session!);
        onActivity?.call('Session synced', envelope.session!.title);
      } else if ((envelope.type == SyncMessageType.questionCreated ||
              envelope.type == SyncMessageType.questionUpdated) &&
          envelope.question != null) {
        final received = envelope.question!.copyWith(
          transferStatus: TransferStatus.transferred,
        );
        await CollectionStore.instance.upsertQuestion(received);
        _channel?.sink.add(jsonEncode(SyncEnvelope(
          type: SyncMessageType.questionAck,
          sentAt: DateTime.now().toUtc(),
          questionId: received.id,
        ).toJson()));
        onActivity?.call('Capture received', received.displayHeadline);
        if (AppSettings.instance.syncNotificationsEnabled) {
          unawaited(CompanionPlatform.showSyncNotification(
            title: 'Capture from ${_connectedHostName ?? 'Windows PC'}',
            body: received.displayHeadline,
          ));
        }
      } else if (envelope.type == SyncMessageType.questionAck &&
          envelope.questionId != null) {
        await CollectionStore.instance.markTransferred(envelope.questionId!);
      } else if (envelope.type == SyncMessageType.remoteTypeStatus) {
        final status = envelope.typingMode ?? 'idle';
        final detail = envelope.message ?? '';
        onRemoteTypeStatus?.call(status, detail);
      }
    } catch (_) {
      // Ignore malformed frames safely.
    }
  }

  void _handleDrop() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _pongTimeoutTimer?.cancel();
    _pongTimeoutTimer = null;
    if (_state == LinkConnectionState.disconnected && _channel == null) return;
    _subscription?.cancel();
    _subscription = null;
    final old = _channel;
    _channel = null;
    if (old != null) {
      unawaited(
        old.sink
            .close()
            .timeout(const Duration(milliseconds: 250))
            .catchError((_) {}),
      );
    }
    _connectedEndpoint = null;
    _connectedHostName = null;
    _lastRttMs = null;
    _state = LinkConnectionState.disconnected;
    notifyListeners();
    onActivity?.call('Connection paused', 'Reconnecting automatically…');
    unawaited(_sendDiscoverProbe());
    _scheduleReconnect();
  }

  void _scheduleReconnect({bool immediate = false}) {
    if (_manualDisconnect || !AppSettings.instance.hasSavedPairing) return;
    if (_state == LinkConnectionState.connecting || isConnected) return;

    _reconnectTimer?.cancel();
    final delaySeconds =
        immediate ? 0 : const [0, 1, 1, 2, 4, 6][_reconnectAttempt.clamp(0, 5)];
    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () async {
      if (_manualDisconnect || isConnected) return;
      _reconnectAttempt++;

      final settings = AppSettings.instance;
      if (!settings.hasSavedPairing) return;

      final candidates = <String>[
        if (settings.pairedHostAddress != null) settings.pairedHostAddress!,
        ...settings.pairedHostAddresses,
      ];
      var targetPort = settings.pairedHostPort!;
      final hostId = settings.pairedHostId;
      if (hostId != null && _discovered.containsKey(hostId)) {
        final found = _discovered[hostId]!;
        candidates.insertAll(0, found.allAddresses);
        targetPort = found.port;
      }
      final unique = candidates
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList(growable: false);
      if (unique.isEmpty) {
        _scheduleReconnect();
        return;
      }

      try {
        await connect(
          host: unique.first,
          alternateHosts: unique.skip(1).toList(growable: false),
          port: targetPort,
          token: settings.pairedHostToken!,
          hostDeviceName: settings.pairedHostName,
          hostId: hostId,
        );
      } catch (_) {
        _scheduleReconnect();
      }
    });
  }

  void sendQuestionUpdate(CollectedQuestion question) {
    final channel = _channel;
    if (channel == null || !isConnected) {
      throw StateError('Not connected to Windows collector.');
    }
    channel.sink.add(jsonEncode(SyncEnvelope(
      type: SyncMessageType.questionUpdated,
      sentAt: DateTime.now().toUtc(),
      question: question,
    ).toJson()));
  }

  void sendRemoteTypeRequest({
    required String text,
    required String typingMode, // 'wiggle' | 'instant' | 'cancel'
    int charDelayMs = 46,
  }) {
    final channel = _channel;
    if (channel == null || !isConnected) {
      throw StateError('Not connected to Windows PC.');
    }
    channel.sink.add(jsonEncode(SyncEnvelope(
      type: SyncMessageType.remoteTypeRequest,
      sentAt: DateTime.now().toUtc(),
      text: text,
      typingMode: typingMode,
      charDelayMs: charDelayMs,
    ).toJson()));
  }

  void _closeSocketNonBlocking() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _pongTimeoutTimer?.cancel();
    _pongTimeoutTimer = null;
    unawaited(_subscription?.cancel().catchError((_) {}));
    _subscription = null;
    final channel = _channel;
    _channel = null;
    _connectedEndpoint = null;
    _connectedHostName = null;
    _state = LinkConnectionState.disconnected;
    if (channel != null) {
      unawaited(
        channel.sink
            .close()
            .timeout(const Duration(milliseconds: 250))
            .catchError((_) {}),
      );
    }
  }

  Future<void> disconnect({bool forgetPairing = false}) async {
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _closeSocketNonBlocking();
    if (forgetPairing) {
      await AppSettings.instance.clearPairedHost();
    }
    notifyListeners();
  }

  void stopDiscovery() {
    CompanionPlatform.setNetworkChangedHandler(null);
    unawaited(CompanionPlatform.setMulticastLockEnabled(false));
    _networkDebounceTimer?.cancel();
    _networkDebounceTimer = null;
    _discoveryProbeTimer?.cancel();
    _discoveryProbeTimer = null;
    _discoverySocket?.close();
    _discoverySocket = null;
  }
}
