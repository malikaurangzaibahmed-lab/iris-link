import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../services/app_settings.dart';
import '../../services/collection_store.dart';
import '../../services/device_link.dart';
import '../../services/lan_client.dart';
import '../../services/lan_host.dart';
import '../../ui/components/iris_ui.dart';
import '../../ui/fluid/luminous_backdrop.dart';
import '../../ui/fluid/metaball_link_orb.dart';
import '../../ui/theme/living_flow_theme.dart';

class PairingScreen extends StatefulWidget {
  const PairingScreen({super.key, this.embedded = false});
  final bool embedded;

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen> {
  final _hostController = TextEditingController();
  final _portController = TextEditingController();
  final _tokenController = TextEditingController();
  MobileScannerController? _scannerController;

  bool _busy = false;
  bool _showManualEntry = false;
  bool _cameraScannerOpen = false;
  String? _error;

  bool get _isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);

  @override
  void initState() {
    super.initState();
    if (!_isDesktop && !kIsWeb) {
      DeviceLink.instance.client.startDiscovery();
    }
  }

  void _toggleQrScanner([bool? force]) {
    final next = force ?? !_cameraScannerOpen;
    if (next == _cameraScannerOpen) return;
    setState(() {
      _cameraScannerOpen = next;
      if (_cameraScannerOpen) {
        _scannerController ??= MobileScannerController();
      } else {
        _scannerController?.dispose();
        _scannerController = null;
      }
    });
  }

  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    _tokenController.dispose();
    _scannerController?.dispose();
    super.dispose();
  }

  Future<void> _startHost() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await DeviceLink.instance.host.start();
    } catch (e) {
      _error = e.toString().replaceFirst('Bad state: ', '');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _connectPayload(String raw) async {
    final client = DeviceLink.instance.client;
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final ver = data['version'];
      if (data['app'] != 'iris-link' || (ver != 1 && ver != 2)) {
        throw const FormatException(
          'This QR code is not an IRIS Link invitation.',
        );
      }
      final hostAddress = (data['host'] as String?)?.trim() ?? '';
      final rawHosts = data['hosts'];
      final alternates = rawHosts is List
          ? rawHosts
              .whereType<String>()
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList(growable: false)
          : const <String>[];
      final primary = hostAddress.isNotEmpty
          ? hostAddress
          : (alternates.isNotEmpty ? alternates.first : '');
      if (primary.isEmpty) {
        throw const FormatException('Pairing payload is missing a host IP.');
      }
      final port = (data['port'] as num).toInt();
      final token = data['token'] as String;
      final deviceName = data['deviceName'] as String?;
      final hostId = data['hostId'] as String?;

      if (_cameraScannerOpen) {
        _scannerController?.dispose();
        _scannerController = null;
        _cameraScannerOpen = false;
      }

      await client.connect(
        host: primary,
        alternateHosts: alternates,
        port: port,
        token: token,
        hostDeviceName: deviceName,
        hostId: hostId,
      );
    } catch (e) {
      _error = client.lastError ?? 'Could not connect: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _connectManual() async {
    final hostText = _hostController.text.trim();
    final portVal = int.tryParse(_portController.text.trim());
    final tokenText = _tokenController.text.trim();
    if (hostText.isEmpty || portVal == null || tokenText.isEmpty) {
      setState(() => _error = 'Enter a valid IP address, port, and token.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await DeviceLink.instance.client.connect(
        host: hostText,
        port: portVal,
        token: tokenText,
      );
    } catch (e) {
      _error =
          DeviceLink.instance.client.lastError ?? 'Could not connect: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _reconnectSaved() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await DeviceLink.instance.client.tryAutoReconnectFromSettings();
      if (!DeviceLink.instance.client.isConnected) {
        _error = DeviceLink.instance.client.lastError ??
            'Could not reach saved Windows PC on current Wi-Fi.';
      }
    } catch (e) {
      _error = DeviceLink.instance.client.lastError ?? e.toString();
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _runWifiSweep(BuildContext context) async {
    setState(() => _error = null);
    final found = await DeviceLink.instance.client.scanLocalSubnet();
    if (!mounted) return;
    if (found == 0 && DeviceLink.instance.client.discoveredHosts.isEmpty) {
      setState(() {
        _error =
            'No Windows IRIS Link hosts responded on this Wi-Fi. Check Windows Firewall (port ${AppSettings.instance.pairedHostPort ?? 47621}) or ensure both devices are on the same network.';
      });
    }
  }

  Future<void> _pastePairingJson() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (clip?.text == null || clip!.text!.trim().isEmpty) {
      setState(() => _error = 'Clipboard is empty.');
      return;
    }
    await _connectPayload(clip.text!.trim());
  }

  Widget _buildBody(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);

    return AnimatedBuilder(
      animation: Listenable.merge([
        DeviceLink.instance,
        CollectionStore.instance,
        AppSettings.instance,
      ]),
      builder: (context, _) {
        final host = DeviceLink.instance.host;
        final client = DeviceLink.instance.client;
        final link = DeviceLink.instance;
        final pending = CollectionStore.instance.pendingTransferCount;

        final orbMode = link.isLinked
            ? LinkOrbMode.linked
            : host.isRunning
                ? LinkOrbMode.hosting
                : LinkOrbMode.idle;

        if (_isDesktop) {
          return LayoutBuilder(
            builder: (context, constraints) {
              final twoCol = constraints.maxWidth >= 880;
              final qrCard = IrisSurface(
                padding: const EdgeInsets.all(20),
                child: !host.isRunning
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Windows Sync Host',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Start the persistent LAN WebSocket server to pair with your Android companion.',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 16),
                          IrisButton(
                            label: _busy
                                ? 'Starting host…'
                                : 'Start Windows pairing host',
                            icon: Icons.wifi_tethering_rounded,
                            loading: _busy,
                            expanded: true,
                            onPressed: _busy ? null : _startHost,
                          ),
                        ],
                      )
                    : Column(
                        children: [
                          Row(
                            children: [
                              Text(
                                'Pairing QR Code',
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              const Spacer(),
                              IrisPill(
                                label: 'Refresh NICs',
                                icon: Icons.refresh_rounded,
                                size: IrisPillSize.compact,
                                onTap: () => host.refreshAddresses(),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: tokens.acrylicBorder,
                                width: 1.5,
                              ),
                            ),
                            child: QrImageView(
                              data: jsonEncode(host.pairingPayload),
                              size: 200,
                            ),
                          ),
                          const SizedBox(height: 14),
                          IrisPill(
                            label: '${host.address}:${host.port}',
                            tone: IrisTone.accent,
                            dot: true,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Auto-reconnects on same Wi-Fi',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (host.availableAddresses.length > 1) ...[
                            const SizedBox(height: 12),
                            IrisSegmentControl<String>(
                              selected: host.address ?? host.availableAddresses.first,
                              compact: true,
                              items: host.availableAddresses
                                  .map((ip) => IrisSegmentItem(
                                        value: ip,
                                        label: ip,
                                      ))
                                  .toList(growable: false),
                              onChanged: host.selectAddress,
                            ),
                          ],
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              IrisButton(
                                label: 'Copy code',
                                icon: Icons.copy_rounded,
                                variant: IrisButtonVariant.secondary,
                                size: IrisButtonSize.sm,
                                onPressed: () {
                                  Clipboard.setData(
                                    ClipboardData(
                                      text: jsonEncode(host.pairingPayload),
                                    ),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Pairing JSON copied.'),
                                    ),
                                  );
                                },
                              ),
                              IrisButton(
                                label: 'Rotate key',
                                icon: Icons.key_rounded,
                                variant: IrisButtonVariant.secondary,
                                size: IrisButtonSize.sm,
                                onPressed: () => host.rotateToken(),
                              ),
                              IrisButton(
                                label: 'Stop host',
                                icon: Icons.stop_circle_outlined,
                                variant: IrisButtonVariant.danger,
                                size: IrisButtonSize.sm,
                                onPressed: () => host.stop(),
                              ),
                            ],
                          ),
                        ],
                      ),
              );

              final diagnosticsCard = IrisSurface(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MetaballLinkOrb(mode: orbMode, height: 112),
                    const SizedBox(height: 6),
                    Center(
                      child: IrisPill(
                        label: link.isLinked
                            ? 'Linked: ${link.connectedDeviceSummary}'
                            : host.isRunning
                                ? 'Ready for Android companion'
                                : 'LAN Host Stopped',
                        tone: link.isLinked
                            ? IrisTone.success
                            : host.isRunning
                                ? IrisTone.accent
                                : IrisTone.neutral,
                        dot: true,
                        size: IrisPillSize.badge,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Center(
                      child: Text(
                        link.isLinked
                            ? 'Real-time WebSocket stream & auto-ACK active'
                            : 'Scan the QR from IRIS Link on Android on the same Wi-Fi',
                        style: Theme.of(context).textTheme.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 16),
                    IrisSurface(
                      variant: IrisSurfaceVariant.sunken,
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          _DiagRow(
                            label: 'WebSocket Server',
                            value: host.isRunning
                                ? 'Active on port ${host.port}'
                                : 'Stopped',
                            accent: host.isRunning
                                ? tokens.success
                                : tokens.inkMuted,
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: IrisDivider(),
                          ),
                          _DiagRow(
                            label: 'UDP Auto-Discovery',
                            value: host.isRunning
                                ? 'Broadcasting (:${host.port} / UDP 47622)'
                                : 'Standby',
                            accent: host.isRunning
                                ? tokens.secondaryAqua
                                : tokens.inkMuted,
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: IrisDivider(),
                          ),
                          _DiagRow(
                            label: 'Connected Companion',
                            value: link.connectedDeviceSummary,
                            accent: link.isLinked
                                ? tokens.success
                                : tokens.inkSecondary,
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: IrisDivider(),
                          ),
                          _DiagRow(
                            label: 'Pending Transfer Queue',
                            value: pending == 0
                                ? 'All captures synced'
                                : '$pending waiting for ACK',
                            accent:
                                pending == 0 ? tokens.success : tokens.warning,
                          ),
                          if (host.lastSyncAt != null) ...[
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: IrisDivider(),
                            ),
                            _DiagRow(
                              label: 'Last Activity',
                              value: host.lastSyncAt!
                                  .toLocal()
                                  .toString()
                                  .substring(11, 19),
                              accent: tokens.inkSecondary,
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (host.peers.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: IrisSectionHeader(
                              title: 'Connected Devices (${host.peers.length})',
                            ),
                          ),
                          IrisButton(
                            label: 'Ping All',
                            icon: Icons.radar_rounded,
                            variant: IrisButtonVariant.ghost,
                            size: IrisButtonSize.sm,
                            onPressed: () => host.pingPeers(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      IrisSurface(
                        variant: IrisSurfaceVariant.sunken,
                        padding: EdgeInsets.zero,
                        child: Column(
                          children: [
                            for (var i = 0; i < host.peers.length; i++) ...[
                              if (i > 0) const IrisDivider(indent: 48),
                              _PeerRow(
                                peer: host.peers[i],
                                onDisconnect: () =>
                                    host.disconnectPeer(host.peers[i].id),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                    if (pending > 0 && link.isLinked) ...[
                      const SizedBox(height: 16),
                      IrisButton(
                        label: 'Flush $pending Queued Captures',
                        icon: Icons.sync_rounded,
                        expanded: true,
                        onPressed: () => DeviceLink.instance.flushPending(),
                      ),
                    ],
                    if (host.lastError != null) ...[
                      const SizedBox(height: 12),
                      IrisSurface(
                        variant: IrisSurfaceVariant.sunken,
                        borderColor: tokens.warning.withValues(alpha: 0.4),
                        padding: const EdgeInsets.all(11),
                        child: Text(
                          host.lastError!,
                          style: TextStyle(fontSize: 12, color: tokens.warning),
                        ),
                      ),
                    ],
                  ],
                ),
              );

              if (twoCol) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 5, child: qrCard),
                      const SizedBox(width: 20),
                      Expanded(flex: 6, child: diagnosticsCard),
                    ],
                  ),
                );
              }

              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                children: [
                  qrCard,
                  const SizedBox(height: 16),
                  diagnosticsCard,
                ],
              );
            },
          );
        }

        // Android Companion View
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                widget.embedded ? 104 : 32,
              ),
              children: [
                IrisSurface(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      MetaballLinkOrb(mode: orbMode, height: 112),
                      Text(
                        link.isLinked
                            ? 'Paired: ${link.connectedDeviceSummary}'
                            : AppSettings.instance.hasSavedPairing
                                ? 'Reconnecting to ${AppSettings.instance.pairedHostName ?? 'Windows PC'}…'
                                : 'Pair with Windows Collector',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Scan the QR shown on Windows to link once. Auto-reconnect & LAN discovery keep the session alive.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                if (client.isConnected)
                  IrisSurface(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: tokens.success.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Icon(
                                Icons.check_circle_rounded,
                                color: tokens.success,
                                size: 22,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    client.connectedHostName ?? 'Windows PC',
                                    style:
                                        Theme.of(context).textTheme.titleMedium,
                                  ),
                                  Text(
                                    '${client.connectedEndpoint ?? ''} · Live sync active',
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            if (client.lastRttMs != null)
                              IrisPill(
                                label: '${client.lastRttMs}ms',
                                tone: IrisTone.success,
                                dot: true,
                                size: IrisPillSize.compact,
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: IrisButton(
                                label: pending > 0
                                    ? 'Sync $pending'
                                    : 'Catch Up',
                                icon: Icons.sync_rounded,
                                variant: IrisButtonVariant.secondary,
                                expanded: true,
                                onPressed: () {
                                  client.requestCatchupSync();
                                  DeviceLink.instance.flushPending();
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: IrisButton(
                                label: 'Unpair',
                                icon: Icons.link_off_rounded,
                                variant: IrisButtonVariant.danger,
                                expanded: true,
                                onPressed: () =>
                                    client.disconnect(forgetPairing: true),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  )
                else ...[
                  if (AppSettings.instance.hasSavedPairing) ...[
                    IrisSurface(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      AppSettings.instance.pairedHostName ??
                                          'Saved Windows PC',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${AppSettings.instance.pairedHostAddress}:${AppSettings.instance.pairedHostPort}',
                                      style: tokens.monoStyle(
                                        fontSize: 12,
                                        color: tokens.inkMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IrisButton(
                                label: 'Forget',
                                variant: IrisButtonVariant.ghost,
                                size: IrisButtonSize.sm,
                                onPressed: () =>
                                    client.disconnect(forgetPairing: true),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          IrisButton(
                            label: client.state ==
                                    LinkConnectionState.connecting
                                ? 'Connecting…'
                                : 'Reconnect Now',
                            icon: Icons.bolt_rounded,
                            loading: _busy ||
                                client.state == LinkConnectionState.connecting,
                            expanded: true,
                            onPressed: (_busy ||
                                    client.state ==
                                        LinkConnectionState.connecting)
                                ? null
                                : _reconnectSaved,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  IrisSurface(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: IrisSectionHeader(
                                title:
                                    'Nearby PCs (${client.discoveredHosts.length})',
                              ),
                            ),
                            IrisButton(
                              label: client.isScanning
                                  ? 'Scanning…'
                                  : 'Scan Wi-Fi',
                              icon: Icons.radar_rounded,
                              variant: IrisButtonVariant.secondary,
                              size: IrisButtonSize.sm,
                              loading: client.isScanning,
                              onPressed: client.isScanning
                                  ? null
                                  : () => _runWifiSweep(context),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (client.discoveredHosts.isEmpty)
                          Text(
                            client.isScanning
                                ? 'Probing local Wi-Fi and Hotspot interfaces…'
                                : 'No PC detected via broadcast yet. Tap Scan Wi-Fi or Scan QR below.',
                            style: Theme.of(context).textTheme.bodySmall,
                          )
                        else
                          ...client.discoveredHosts.map(
                            (DiscoveredWindowsHost h) {
                              final savedMatch =
                                  AppSettings.instance.pairedHostId ==
                                          h.hostId &&
                                      AppSettings.instance.pairedHostToken !=
                                          null;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.laptop_windows_rounded,
                                      color: tokens.primaryAccent,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            h.deviceName,
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                              color: tokens.inkPrimary,
                                            ),
                                          ),
                                          Text(
                                            '${h.allAddresses.take(2).join(' · ')}:${h.port}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: tokens.monoStyle(
                                              fontSize: 12,
                                              color: tokens.inkMuted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    IrisButton(
                                      label: savedMatch ? 'Connect' : 'Select',
                                      variant: savedMatch
                                          ? IrisButtonVariant.primary
                                          : IrisButtonVariant.secondary,
                                      size: IrisButtonSize.sm,
                                      onPressed: () async {
                                        final s = AppSettings.instance;
                                        if (savedMatch) {
                                          setState(() {
                                            _busy = true;
                                            _error = null;
                                          });
                                          try {
                                            await client.connect(
                                              host: h.address,
                                              alternateHosts: h.allAddresses,
                                              port: h.port,
                                              token: s.pairedHostToken!,
                                              hostDeviceName: h.deviceName,
                                              hostId: h.hostId,
                                            );
                                          } catch (e) {
                                            _error = client.lastError ??
                                                e.toString();
                                          }
                                          if (mounted) {
                                            setState(() => _busy = false);
                                          }
                                        } else {
                                          setState(() {
                                            _hostController.text = h.address;
                                            _portController.text = '${h.port}';
                                            _showManualEntry = true;
                                            _error =
                                                'Selected ${h.deviceName}. Scan its QR or paste Session Token below.';
                                          });
                                        }
                                      },
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: IrisButton(
                          label: _cameraScannerOpen
                              ? 'Hide Camera'
                              : 'Scan QR',
                          icon: Icons.qr_code_scanner_rounded,
                          variant: _cameraScannerOpen
                              ? IrisButtonVariant.secondary
                              : IrisButtonVariant.primary,
                          expanded: true,
                          onPressed: () => _toggleQrScanner(),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: IrisButton(
                          label: 'Paste code',
                          icon: Icons.content_paste_rounded,
                          variant: IrisButtonVariant.secondary,
                          expanded: true,
                          onPressed: _busy ? null : _pastePairingJson,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  IrisButton(
                    label:
                        _showManualEntry ? 'Hide manual IP' : 'Enter manual IP & key',
                    icon: Icons.keyboard_rounded,
                    variant: IrisButtonVariant.ghost,
                    size: IrisButtonSize.sm,
                    expanded: true,
                    onPressed: () => setState(
                      () => _showManualEntry = !_showManualEntry,
                    ),
                  ),
                  if (_cameraScannerOpen && _scannerController != null) ...[
                    const SizedBox(height: 12),
                    IrisSurface(
                      padding: const EdgeInsets.all(8),
                      child: SizedBox(
                        height: 240,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: MobileScanner(
                            controller: _scannerController,
                            onDetect: (capture) {
                              final barcode = capture.barcodes.isEmpty
                                  ? null
                                  : capture.barcodes.first;
                              final value = barcode?.rawValue;
                              if (value != null) _connectPayload(value);
                            },
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (_showManualEntry) ...[
                    const SizedBox(height: 12),
                    IrisSurface(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          TextField(
                            controller: _hostController,
                            decoration: const InputDecoration(
                              hintText: 'Windows IP (e.g. 192.168.1.24)',
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _portController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              hintText: 'Port',
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _tokenController,
                            decoration: const InputDecoration(
                              hintText: 'Session token',
                            ),
                          ),
                          const SizedBox(height: 16),
                          IrisButton(
                            label: 'Connect to Windows',
                            expanded: true,
                            onPressed: _busy ? null : _connectManual,
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
                if (_busy) ...[
                  const SizedBox(height: 14),
                  const Center(child: CircularProgressIndicator()),
                ],
                if (_error != null || client.lastError != null) ...[
                  const SizedBox(height: 14),
                  IrisSurface(
                    variant: IrisSurfaceVariant.sunken,
                    borderColor: tokens.warning.withValues(alpha: 0.45),
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      _error ?? client.lastError!,
                      style: TextStyle(
                        color: tokens.warning,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      return _buildBody(context);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Mobile Link')),
      body: LuminousBackdrop(child: _buildBody(context)),
    );
  }
}

class _PeerRow extends StatelessWidget {
  const _PeerRow({
    required this.peer,
    required this.onDisconnect,
  });

  final ConnectedPeerInfo peer;
  final VoidCallback onDisconnect;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final seenTime = peer.lastSeenAt.toLocal().toString().substring(11, 19);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: tokens.success.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              peer.deviceRole.contains('windows')
                  ? Icons.laptop_windows_rounded
                  : Icons.smartphone_rounded,
              size: 16,
              color: tokens.success,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  peer.deviceName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.inkPrimary,
                  ),
                ),
                Text(
                  '${peer.remoteAddress} · seen $seenTime',
                  style: tokens.monoStyle(
                    fontSize: 11.5,
                    color: tokens.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Disconnect device',
            visualDensity: VisualDensity.compact,
            onPressed: onDisconnect,
            icon: Icon(
              Icons.link_off_rounded,
              size: 17,
              color: tokens.inkMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _DiagRow extends StatelessWidget {
  const _DiagRow({
    required this.label,
    required this.value,
    required this.accent,
  });

  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return Row(
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 12.5, color: tokens.inkMuted),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tokens.monoStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: accent,
            ),
          ),
        ),
      ],
    );
  }
}
