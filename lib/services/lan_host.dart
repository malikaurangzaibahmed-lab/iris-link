import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../models/collected_question.dart';
import '../models/collection_session.dart';
import 'app_settings.dart';
import 'collection_store.dart';
import 'sync_protocol.dart';

class ConnectedPeerInfo {
  const ConnectedPeerInfo({
    required this.id,
    required this.deviceName,
    required this.deviceRole,
    required this.remoteAddress,
    required this.connectedAt,
    required this.lastSeenAt,
  });

  final String id;
  final String deviceName;
  final String deviceRole;
  final String remoteAddress;
  final DateTime connectedAt;
  final DateTime lastSeenAt;

  ConnectedPeerInfo copyWith({
    String? id,
    String? deviceName,
    String? deviceRole,
    String? remoteAddress,
    DateTime? connectedAt,
    DateTime? lastSeenAt,
  }) {
    return ConnectedPeerInfo(
      id: id ?? this.id,
      deviceName: deviceName ?? this.deviceName,
      deviceRole: deviceRole ?? this.deviceRole,
      remoteAddress: remoteAddress ?? this.remoteAddress,
      connectedAt: connectedAt ?? this.connectedAt,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
    );
  }
}

/// Primary Windows LAN WebSocket host with persistent multi-device identity,
/// HTTP + UDP LAN discovery beacon, smart multi-peer catch-up sync,
/// peer-to-peer edit relay, and non-blocking health probing.
class LanHost extends ChangeNotifier {
  static const int discoveryPort = 47622;

  HttpServer? _server;
  RawDatagramSocket? _discoverySocket;
  Timer? _announceTimer;
  Timer? _ipRefreshTimer;

  String? _token;
  String? _address;
  List<String> _availableAddresses = const [];
  final Map<WebSocket, ConnectedPeerInfo> _peers = {};
  DateTime? _lastSyncAt;
  String? _lastError;

  void Function(String title, String subtitle)? onActivity;
  Future<void> Function(String text, String mode, int charDelayMs)?
      onRemoteTypeRequest;

  int get port => _server?.port ?? 0;
  bool get isRunning => _server != null;
  String? get token => _token;
  String? get address => _address;
  List<String> get availableAddresses => List.unmodifiable(_availableAddresses);
  int get connectedClients => _peers.length;
  List<ConnectedPeerInfo> get peers => List.unmodifiable(
        _peers.values.toList(growable: false)
          ..sort((a, b) => a.connectedAt.compareTo(b.connectedAt)),
      );

  String? get connectedCompanionName {
    final named = _peers.values
        .where((p) => p.deviceName.trim().isNotEmpty && p.deviceName != 'Connecting…')
        .toList(growable: false);
    if (named.isEmpty) return null;
    if (named.length == 1) return named.first.deviceName;
    return '${named.last.deviceName} +${named.length - 1}';
  }

  DateTime? get lastSyncAt => _lastSyncAt;
  String? get lastError => _lastError;

  Future<List<String>> _discoverLocalIpv4Addresses() async {
    final candidates = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    );

    final scored = <({String ip, int score})>[];
    for (final iface in candidates) {
      final lowerName = iface.name.toLowerCase();
      final isVirtualOrTunnel = lowerName.contains('wsl') ||
          lowerName.contains('vethernet') ||
          lowerName.contains('virtual') ||
          lowerName.contains('vmware') ||
          lowerName.contains('docker') ||
          lowerName.contains('hyper-v') ||
          lowerName.contains('vbox') ||
          lowerName.contains('loopback') ||
          lowerName.contains('tailscale') ||
          lowerName.contains('zerotier') ||
          lowerName.contains('radmin') ||
          lowerName.contains('hamachi') ||
          lowerName.contains('wireguard') ||
          lowerName.contains('wintun') ||
          lowerName.contains('nordlynx') ||
          lowerName.contains('proton') ||
          lowerName.contains('cloudflare') ||
          lowerName.contains('bluetooth') ||
          lowerName.contains('tun') ||
          lowerName.contains('tap');

      final isWifi = lowerName.contains('wi-fi') ||
          lowerName.contains('wifi') ||
          lowerName.contains('wlan') ||
          lowerName.contains('wireless');
      final isHotspot = lowerName.contains('local area connection*');
      final isEthernet = lowerName.contains('ethernet');

      for (final addr in iface.addresses) {
        if (addr.isLoopback || addr.type != InternetAddressType.IPv4) continue;
        final ip = addr.address;
        if (ip.startsWith('169.254.')) continue;
        var score = 0;
        if (!isVirtualOrTunnel) {
          score += 100;
        } else {
          score -= 60;
        }
        if (isWifi) score += 45;
        if (isHotspot || ip.startsWith('192.168.137.')) score += 35;
        if (isEthernet) score += 25;
        if (ip.startsWith('192.168.')) {
          score += 30;
        } else if (ip.startsWith('10.')) {
          score += 20;
        } else if (ip.startsWith('172.')) {
          score += 10;
        }
        scored.add((ip: ip, score: score));
      }
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    final uniqueIps = <String>[];
    for (final entry in scored) {
      if (!uniqueIps.contains(entry.ip)) {
        uniqueIps.add(entry.ip);
      }
    }
    return uniqueIps;
  }

  Future<String> start({bool silent = false}) async {
    if (_server != null && _address != null) return _address!;

    _lastError = null;
    final uniqueIps = await _discoverLocalIpv4Addresses();

    if (uniqueIps.isEmpty) {
      _availableAddresses = const ['127.0.0.1'];
      _address = '127.0.0.1';
      if (!silent) {
        _lastError =
            'No active Wi-Fi/LAN adapter detected. Listening on local loopback until network connects.';
      }
    } else {
      _availableAddresses = uniqueIps;
      _address = uniqueIps.first;
    }

    _token = AppSettings.instance.hostToken;
    final preferredPort = AppSettings.instance.preferredHostPort;

    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, preferredPort);
    } catch (_) {
      // Brief pause in case a closing previous host socket is still in TIME_WAIT.
      await Future<void>.delayed(const Duration(milliseconds: 220));
      try {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, preferredPort);
      } catch (_) {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
        await AppSettings.instance.savePreferredHostPort(_server!.port);
      }
    }

    _server!.listen(_handle);
    await _startDiscoveryBeacon();
    _startIpMonitor();
    notifyListeners();
    return _address!;
  }

  void _startIpMonitor() {
    _ipRefreshTimer?.cancel();
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    _ipRefreshTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => refreshAddresses(),
    );
  }

  Future<void> refreshAddresses() async {
    if (!isRunning) return;
    final ips = await _discoverLocalIpv4Addresses();
    if (ips.isEmpty) return;

    final changed = ips.length != _availableAddresses.length ||
        !_availableAddresses.asMap().entries.every((e) => ips[e.key] == e.value);
    if (!changed && _address != null && ips.contains(_address)) return;

    _availableAddresses = ips;
    if (_address == null ||
        _address == '127.0.0.1' ||
        !ips.contains(_address)) {
      _address = ips.first;
    }
    _lastError = null;
    notifyListeners();
    _broadcastDiscoveryAnnouncement();
  }

  Future<void> _startDiscoveryBeacon() async {
    _announceTimer?.cancel();
    _discoverySocket?.close();
    _discoverySocket = null;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;

    try {
      final sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        discoveryPort,
        reuseAddress: true,
      );
      sock.broadcastEnabled = true;
      _discoverySocket = sock;

      sock.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = sock.receive();
        if (dg == null) return;
        try {
          final msg = jsonDecode(utf8.decode(dg.data));
          if (msg is Map &&
              msg['app'] == 'iris-link' &&
              msg['type'] == 'discover') {
            final bytes = utf8.encode(jsonEncode(_discoveryPayload));
            sock.send(bytes, dg.address, dg.port);
          }
        } catch (_) {}
      });

      _broadcastDiscoveryAnnouncement();
      _announceTimer = Timer.periodic(
        const Duration(seconds: 3),
        (_) => _broadcastDiscoveryAnnouncement(),
      );
    } catch (_) {
      // Non-fatal if UDP discovery port is blocked; WebSocket QR/manual sync still works.
    }
  }

  Map<String, Object?> get _discoveryPayload => {
        'app': 'iris-link',
        'type': 'announce',
        'version': 2,
        'hostId': AppSettings.instance.hostId,
        'deviceName': AppSettings.instance.deviceName,
        'port': port,
        'address': _address,
        'addresses': _availableAddresses,
      };

  void _broadcastDiscoveryAnnouncement() {
    final sock = _discoverySocket;
    if (sock == null || !isRunning) return;
    try {
      final bytes = utf8.encode(jsonEncode(_discoveryPayload));
      sock.send(bytes, InternetAddress('255.255.255.255'), discoveryPort);
      for (final ip in _availableAddresses) {
        final parts = ip.split('.');
        if (parts.length == 4) {
          final subnetBroadcast = '${parts[0]}.${parts[1]}.${parts[2]}.255';
          sock.send(bytes, InternetAddress(subnetBroadcast), discoveryPort);
        }
      }
    } catch (_) {}
  }

  void selectAddress(String ip) {
    if (_availableAddresses.contains(ip) && _address != ip) {
      _address = ip;
      notifyListeners();
      _broadcastDiscoveryAnnouncement();
    }
  }

  Future<void> rotateToken() async {
    final nextToken = await AppSettings.instance.rotateHostToken();
    _token = nextToken;
    for (final socket in List<WebSocket>.from(_peers.keys)) {
      try {
        await socket.close(WebSocketStatus.policyViolation, 'Token rotated');
      } catch (_) {}
    }
    _peers.clear();
    notifyListeners();
  }

  Future<void> disconnectPeer(String peerId) async {
    final matches = _peers.entries
        .where((e) => e.value.id == peerId)
        .map((e) => e.key)
        .toList(growable: false);
    for (final socket in matches) {
      _peers.remove(socket);
      unawaited(socket.close(WebSocketStatus.normalClosure, 'Disconnected by host')
          .catchError((_) {}));
    }
    if (matches.isNotEmpty) notifyListeners();
  }

  Future<void> pingPeers() async {
    if (_peers.isEmpty) return;
    final dead = <WebSocket>[];
    for (final entry in _peers.entries.toList(growable: false)) {
      final sock = entry.key;
      if (sock.readyState != WebSocket.open) {
        dead.add(sock);
        continue;
      }
      try {
        _sendEnvelope(
          sock,
          SyncEnvelope(
            type: SyncMessageType.ping,
            sentAt: DateTime.now().toUtc(),
          ),
        );
      } catch (_) {
        dead.add(sock);
      }
    }
    if (dead.isNotEmpty) {
      for (final d in dead) {
        _peers.remove(d);
      }
      notifyListeners();
    }
  }

  Future<void> _catchUpPeer(
    WebSocket socket, {
    Set<String> knownIds = const {},
  }) async {
    if (socket.readyState != WebSocket.open) return;

    // Sync active + recent sessions so new phones/tablets have context immediately.
    for (final session in CollectionStore.instance.sessions.take(5).toList().reversed) {
      if (socket.readyState != WebSocket.open) return;
      _sendEnvelope(
        socket,
        SyncEnvelope(
          type: SyncMessageType.sessionSync,
          sentAt: DateTime.now().toUtc(),
          session: session,
        ),
      );
    }

    // Stream queued items + active session items not yet known to THIS peer.
    final activeSession = CollectionStore.instance.activeSession;
    final candidates = <CollectedQuestion>[
      ...CollectionStore.instance.pendingTransferQuestions,
      if (activeSession != null)
        ...CollectionStore.instance
            .questionsForSession(activeSession.id)
            .take(25),
    ];

    final seen = <String>{};
    for (final item in candidates) {
      if (!seen.add(item.id)) continue;
      if (knownIds.contains(item.id)) continue;
      if (socket.readyState != WebSocket.open) break;
      final hydrated = await _hydrateImageBytes(item);
      if (socket.readyState != WebSocket.open) break;
      _sendEnvelope(
        socket,
        SyncEnvelope(
          type: SyncMessageType.questionCreated,
          sentAt: DateTime.now().toUtc(),
          question: hydrated,
        ),
      );
    }
  }

  void _handle(HttpRequest request) async {
    if (request.uri.path == '/iris-info' && request.method == 'GET') {
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(_discoveryPayload));
      await request.response.close();
      return;
    }

    if (request.uri.path != '/sync' ||
        request.uri.queryParameters['token'] != _token) {
      request.response
        ..statusCode = HttpStatus.forbidden
        ..write('Pairing rejected');
      await request.response.close();
      return;
    }
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      request.response
        ..statusCode = HttpStatus.badRequest
        ..write('WebSocket required');
      await request.response.close();
      return;
    }

    final remoteIp = request.connectionInfo?.remoteAddress.address ?? 'LAN';
    final socket = await WebSocketTransformer.upgrade(request);
    socket.pingInterval = const Duration(seconds: 10);
    final now = DateTime.now();
    _peers[socket] = ConnectedPeerInfo(
      id: 'pending-${socket.hashCode}',
      deviceName: 'Connecting…',
      deviceRole: 'companion',
      remoteAddress: remoteIp,
      connectedAt: now,
      lastSeenAt: now,
    );
    _lastSyncAt = now;
    notifyListeners();

    _sendEnvelope(
      socket,
      SyncEnvelope(
        type: SyncMessageType.hello,
        sentAt: DateTime.now().toUtc(),
        deviceId: AppSettings.instance.deviceId,
        deviceName: AppSettings.instance.deviceName,
        deviceRole: 'windows-host',
      ),
    );

    socket.listen(
      (message) async {
        try {
          final data = jsonDecode(message as String) as Map<String, dynamic>;
          final envelope = SyncEnvelope.fromJson(data);

          if (envelope.type == SyncMessageType.hello) {
            final deviceName =
                (envelope.deviceName?.trim().isNotEmpty == true)
                    ? envelope.deviceName!.trim()
                    : 'Companion ($remoteIp)';
            final rawId = envelope.deviceId?.trim();
            final peerId = (rawId != null && rawId.isNotEmpty)
                ? rawId
                : '$remoteIp:${socket.hashCode}';

            // Only replace half-open older socket matching the exact unique deviceId.
            if (rawId != null && rawId.isNotEmpty) {
              final stale = _peers.entries
                  .where((e) => e.key != socket && e.value.id == rawId)
                  .map((e) => e.key)
                  .toList();
              for (final oldSock in stale) {
                _peers.remove(oldSock);
                unawaited(oldSock.close().catchError((_) {}));
              }
            }

            final existing = _peers[socket];
            _peers[socket] = ConnectedPeerInfo(
              id: peerId,
              deviceName: deviceName,
              deviceRole: envelope.deviceRole ?? 'android-companion',
              remoteAddress: remoteIp,
              connectedAt: existing?.connectedAt ?? DateTime.now(),
              lastSeenAt: DateTime.now(),
            );
            _lastSyncAt = DateTime.now();
            notifyListeners();
            onActivity?.call(
              '$deviceName connected',
              '$remoteIp · ${_peers.length} linked',
            );

            unawaited(_catchUpPeer(
              socket,
              knownIds: (envelope.knownQuestionIds ?? const []).toSet(),
            ));
          } else if (envelope.type == SyncMessageType.syncRequest) {
            _touchPeer(socket);
            unawaited(_catchUpPeer(
              socket,
              knownIds: (envelope.knownQuestionIds ?? const []).toSet(),
            ));
          } else if (envelope.type == SyncMessageType.questionAck &&
              envelope.questionId != null) {
            _touchPeer(socket);
            _lastSyncAt = DateTime.now();
            await CollectionStore.instance
                .markTransferred(envelope.questionId!);
            notifyListeners();
          } else if (envelope.type == SyncMessageType.questionUpdated &&
              envelope.question != null) {
            _touchPeer(socket);
            _lastSyncAt = DateTime.now();
            final updated = envelope.question!.copyWith(
              transferStatus: TransferStatus.transferred,
            );
            await CollectionStore.instance.upsertQuestion(updated);
            // Mirror peer edits/answers across ALL other connected devices.
            _broadcast(
              SyncEnvelope(
                type: SyncMessageType.questionUpdated,
                sentAt: DateTime.now().toUtc(),
                question: updated,
              ),
              exclude: socket,
            );
            onActivity?.call(
              'Correction synced',
              updated.displayHeadline,
            );
          } else if (envelope.type == SyncMessageType.remoteTypeRequest) {
            _touchPeer(socket);
            final text = envelope.text ?? '';
            final mode = envelope.typingMode ?? 'wiggle';
            final delayMs = envelope.charDelayMs ?? 46;
            _lastSyncAt = DateTime.now();
            await onRemoteTypeRequest?.call(text, mode, delayMs);
          } else if (envelope.type == SyncMessageType.ping) {
            _touchPeer(socket);
            _sendEnvelope(
              socket,
              SyncEnvelope(
                type: SyncMessageType.pong,
                sentAt: DateTime.now().toUtc(),
              ),
            );
          } else if (envelope.type == SyncMessageType.pong) {
            _touchPeer(socket);
          }
        } catch (_) {
          _sendEnvelope(
            socket,
            SyncEnvelope(
              type: SyncMessageType.error,
              sentAt: DateTime.now().toUtc(),
              message: 'Invalid sync payload',
            ),
          );
        }
      },
      onDone: () {
        if (_peers.remove(socket) != null) {
          notifyListeners();
        }
      },
      onError: (_) {
        if (_peers.remove(socket) != null) {
          notifyListeners();
        }
      },
    );
  }

  void _touchPeer(WebSocket socket) {
    final p = _peers[socket];
    if (p != null) {
      _peers[socket] = p.copyWith(lastSeenAt: DateTime.now());
    }
  }

  Future<CollectedQuestion> _hydrateImageBytes(CollectedQuestion q) async {
    if (q.originalImageBase64 != null && q.originalImageBase64!.isNotEmpty) {
      return q;
    }
    if (q.originalImagePath == null) return q;
    try {
      final file = File(q.originalImagePath!);
      if (!file.existsSync()) return q;
      final bytes = await file.readAsBytes();
      if (bytes.length <= 4 * 1024 * 1024) {
        return q.copyWith(originalImageBase64: base64Encode(bytes));
      }
    } catch (_) {}
    return q;
  }

  void _sendEnvelope(WebSocket socket, SyncEnvelope envelope) {
    if (socket.readyState != WebSocket.open) return;
    socket.add(jsonEncode(envelope.toJson()));
  }

  bool broadcastSession(CollectionSession session) {
    return _broadcast(SyncEnvelope(
      type: SyncMessageType.sessionSync,
      sentAt: DateTime.now().toUtc(),
      session: session,
    ));
  }

  bool broadcastRemoteTypeStatus({
    required String status,
    required String detail,
  }) {
    return _broadcast(SyncEnvelope(
      type: SyncMessageType.remoteTypeStatus,
      sentAt: DateTime.now().toUtc(),
      typingMode: status,
      message: detail,
    ));
  }

  Future<bool> broadcastQuestion(
    CollectedQuestion question, {
    bool isUpdate = false,
  }) async {
    if (_peers.isEmpty) return false;
    final hydrated = await _hydrateImageBytes(question);
    return _broadcast(SyncEnvelope(
      type: isUpdate
          ? SyncMessageType.questionUpdated
          : SyncMessageType.questionCreated,
      sentAt: DateTime.now().toUtc(),
      question: hydrated,
    ));
  }

  bool _broadcast(SyncEnvelope envelope, {WebSocket? exclude}) {
    if (_peers.isEmpty) return false;
    final dead = <WebSocket>[];
    var delivered = 0;
    for (final socket in _peers.keys.toList(growable: false)) {
      if (socket == exclude) continue;
      try {
        if (socket.readyState != WebSocket.open) {
          dead.add(socket);
        } else {
          _sendEnvelope(socket, envelope);
          delivered++;
        }
      } catch (_) {
        dead.add(socket);
      }
    }
    if (dead.isNotEmpty) {
      for (final s in dead) {
        _peers.remove(s);
      }
      notifyListeners();
    }
    if (delivered > 0) {
      _lastSyncAt = DateTime.now();
    }
    return delivered > 0;
  }

  Future<void> stop() async {
    _ipRefreshTimer?.cancel();
    _ipRefreshTimer = null;
    _announceTimer?.cancel();
    _announceTimer = null;
    _discoverySocket?.close();
    _discoverySocket = null;
    _token = null;
    _address = null;
    _availableAddresses = const [];
    for (final socket in List<WebSocket>.from(_peers.keys)) {
      try {
        await socket.close();
      } catch (_) {}
    }
    _peers.clear();
    final server = _server;
    _server = null;
    await server?.close(force: true);
    notifyListeners();
  }

  Map<String, Object?> get pairingPayload => {
        'app': 'iris-link',
        'version': 2,
        'role': 'windows-host',
        'hostId': AppSettings.instance.hostId,
        'deviceName': AppSettings.instance.deviceName,
        'host': _address,
        'hosts': _availableAddresses,
        'port': port,
        'token': _token,
      };
}
