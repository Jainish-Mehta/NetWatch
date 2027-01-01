import 'dart:async';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_watch/models/packet_models.dart';
import 'package:net_watch/services/log_exporter.dart';
import 'package:net_watch/services/packet_processor.dart';
import 'package:net_watch/services/ws_client.dart';
import 'package:net_watch/theme/dev_theme.dart';
import 'package:net_watch/widgets/packet_table.dart';
import 'package:net_watch/widgets/status_bar.dart';
import 'package:net_watch/widgets/top_toolbar.dart';

void main() => runApp(const NetWatchApp());

class NetWatchApp extends StatelessWidget {
  const NetWatchApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NetWatch',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: DevColors.bg,
        canvasColor: DevColors.panel,
        dividerColor: DevColors.border,
      ),
      home: const PacketMonitorPage(),
    );
  }
}

class PacketMonitorPage extends StatefulWidget {
  const PacketMonitorPage({super.key});

  @override
  State<PacketMonitorPage> createState() => _PacketMonitorPageState();
}

class _PacketMonitorPageState extends State<PacketMonitorPage> {
  final List<PacketEvent> _packets = [];
  final TextEditingController _filterCtrl = TextEditingController();
  final Set<int> _rawBodyIds = {};
  final LogExporter _exporter = LogExporter();

  late final NetWatchWsClient _wsClient;
  Timer? _uiTimer;

  String? _expandedChannelKey;
  int? _expandedPacketId;
  String? _statusNotice;
  bool _dirty = false;
  bool _connected = false;
  bool _paused = false;
  bool _grouped = true;
  bool _hideNoise = true;
  String _filter = '';
  int _inBytes = 0;
  int _outBytes = 0;

  @override
  void initState() {
    super.initState();
    _uiTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (_dirty && mounted) {
        _dirty = false;
        setState(() {});
      }
    });

    _wsClient = NetWatchWsClient(
      onPacket: _onPacket,
      onConnectionChanged: (isUp) {
        if (mounted) setState(() => _connected = isUp);
      },
    )..start();
  }

  void _onPacket(PacketEvent packet) {
    if (_paused) return;
    _packets.insert(0, packet);
    if (_packets.length > 500) _packets.removeLast();
    if (packet.direction == 'IN') {
      _inBytes += packet.bytes;
    } else {
      _outBytes += packet.bytes;
    }
    _dirty = true;
  }

  void _clearTable() {
    setState(() {
      _packets.clear();
      _rawBodyIds.clear();
      _inBytes = 0;
      _outBytes = 0;
      _expandedChannelKey = null;
      _expandedPacketId = null;
      _statusNotice = null;
      _dirty = false;
    });
  }

  void _toggleRawBody(int packetId) {
    setState(() {
      if (_rawBodyIds.contains(packetId)) {
        _rawBodyIds.remove(packetId);
      } else {
        _rawBodyIds.add(packetId);
      }
    });
  }

  Future<void> _copySingleMessage(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      setState(() => _statusNotice = 'Copied message to clipboard');
    }
  }

  Future<void> _copyLogs({String? channelFilter}) async {
    final msg = await _exporter.copyLogs(
      fallbackMemory: _packets,
      hideNoise: _hideNoise,
      channelFilter: channelFilter,
    );
    if (mounted) setState(() => _statusNotice = msg);
  }

  Future<void> _exportLogs({required String format, String? channelFilter}) async {
    final msg = await _exporter.exportLogs(
      format: format,
      fallbackMemory: _packets,
      hideNoise: _hideNoise,
      channelFilter: channelFilter,
    );
    if (mounted) setState(() => _statusNotice = msg);
  }

  @override
  void dispose() {
    _uiTimer?.cancel();
    _wsClient.dispose();
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rawFiltered = _packets
        .where((p) => PacketProcessor.matchesFilter(
              p,
              filter: _filter,
              hideNoise: _hideNoise,
            ))
        .toList();

    final filtered = _hideNoise
        ? PacketProcessor.dedupeStreamSnapshots(rawFiltered.reversed.toList())
            .reversed
            .toList()
        : rawFiltered;

    final channelRows =
        _grouped ? PacketProcessor.buildChannelRows(filtered) : const <ChannelRow>[];
    final rowCount = _grouped ? channelRows.length : filtered.length;

    return Scaffold(
      body: Column(
        children: [
          TopToolbar(
            filterCtrl: _filterCtrl,
            filter: _filter,
            onFilterChanged: (v) => setState(() => _filter = v),
            onFilterClear: () {
              _filterCtrl.clear();
              setState(() => _filter = '');
            },
            hideNoise: _hideNoise,
            onToggleHideNoise: () => setState(() => _hideNoise = !_hideNoise),
            grouped: _grouped,
            onGroupedChanged: (val) => setState(() => _grouped = val),
            paused: _paused,
            onTogglePause: () => setState(() => _paused = !_paused),
            onClearTable: _clearTable,
            onCopy24h: () => _copyLogs(),
            onExport24h: (fmt) => _exportLogs(format: fmt),
            onOpenExportsFolder: _exporter.openExportsFolder,
          ),
          Expanded(
            child: PacketTable(
              grouped: _grouped,
              channelRows: channelRows,
              packets: filtered,
              expandedChannelKey: _expandedChannelKey,
              expandedPacketId: _expandedPacketId,
              rawBodyIds: _rawBodyIds,
              onToggleChannelExpand: (key) => setState(() {
                _expandedChannelKey = _expandedChannelKey == key ? null : key;
              }),
              onTogglePacketExpand: (id) => setState(() {
                _expandedPacketId = _expandedPacketId == id ? null : id;
              }),
              onToggleRawBody: _toggleRawBody,
              onCopyMessage: _copySingleMessage,
              onCopyChannel: (ch) => _copyLogs(channelFilter: ch),
              onExportChannel: (fmt, ch) => _exportLogs(format: fmt, channelFilter: ch),
            ),
          ),
          StatusBar(
            connected: _connected,
            grouped: _grouped,
            rowCount: rowCount,
            eventCount: filtered.length,
            paused: _paused,
            statusNotice: _statusNotice,
            outBytes: _outBytes,
            inBytes: _inBytes,
            onOpenExportsFolder: _exporter.openExportsFolder,
          ),
        ],
      ),
    );
  }
}