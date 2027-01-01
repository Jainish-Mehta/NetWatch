import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(const NetWatchApp());

/// Unified packet schema shared by Windows (WebSocket) and Android (EventChannel).
class PacketEvent {
  final int id;
  final int epoch;
  final String dateTimeStr;
  final String timestamp;
  final String direction; // "IN" or "OUT"
  final String source;
  final String destination;
  final String channel; // e.g. "Edge/Gemini"
  final String flowLabel; // e.g. "User -> Edge/Gemini" or "Edge/Gemini -> User"
  final String protocol;
  final int bytes;
  final String method;
  final String path;
  final String ip;
  final String location;
  final String category;
  final String summary;
  final String readable;
  final String body;

  const PacketEvent({
    required this.id,
    required this.epoch,
    required this.dateTimeStr,
    required this.timestamp,
    required this.direction,
    required this.source,
    required this.destination,
    required this.channel,
    required this.flowLabel,
    required this.protocol,
    required this.bytes,
    this.method = '',
    this.path = '',
    this.ip = '',
    this.location = '',
    this.category = 'Web',
    this.summary = '',
    this.readable = '',
    this.body = '',
  });

  String get remoteHost => direction == 'OUT' ? destination : source;

  factory PacketEvent.fromJson(Map<String, dynamic> json, int id) {
    final dir = json['direction'] ?? 'OUT';
    final src = json['source'] ?? 'unknown';
    final dst = json['destination'] ?? '';
    final ch = (json['channel'] as String?)?.isNotEmpty == true
        ? json['channel'] as String
        : (dir == 'OUT' ? dst : src);
    final flow = (json['flow_label'] as String?)?.isNotEmpty == true
        ? json['flow_label'] as String
        : (dir == 'OUT' ? 'User -> $ch' : '$ch -> User');
    return PacketEvent(
      id: id,
      epoch: (json['epoch'] as num?)?.toInt() ??
          (DateTime.now().millisecondsSinceEpoch ~/ 1000),
      dateTimeStr: json['datetime'] ?? json['timestamp'] ?? '',
      timestamp: json['timestamp'] ?? '',
      direction: dir,
      source: src,
      destination: dst,
      channel: ch,
      flowLabel: flow,
      protocol: json['protocol'] ?? 'TCP',
      bytes: (json['bytes'] as num?)?.toInt() ?? 0,
      method: json['method'] ?? '',
      path: json['path'] ?? '',
      ip: json['ip'] ?? '',
      location: json['location'] ?? '',
      category: json['category'] ?? 'Web',
      summary: json['summary'] ?? '',
      readable: json['readable'] ?? json['body'] ?? '',
      body: json['body'] ?? '',
    );
  }

  Map<String, dynamic> toExportJson() => {
        'datetime': dateTimeStr,
        'flow': flowLabel,
        'direction': direction,
        'channel': channel,
        'category': category,
        'summary': summary,
        'host': remoteHost,
        'protocol': protocol,
        'method': method,
        'path': path,
        'ip': ip,
        'location': location,
        'bytes': bytes,
        'readable': readable,
      };
}

class ChannelRow {
  final String key;
  final String lastTime;
  final String channel; // e.g. "Edge/Gemini"
  final String primaryHost;
  String category;
  String lastSummary;
  String ip;
  String location;
  int reqCount;
  int outBytes;
  int inBytes;
  final List<PacketEvent> recent = [];

  ChannelRow({
    required this.key,
    required this.lastTime,
    required this.channel,
    required this.primaryHost,
    this.category = 'Web',
    this.lastSummary = '',
    this.ip = '',
    this.location = '',
    this.reqCount = 0,
    this.outBytes = 0,
    this.inBytes = 0,
  });
}

class _DevColors {
  static const bg = Color(0xFF141416);
  static const panel = Color(0xFF1C1C1F);
  static const expandBg = Color(0xFF101012);
  static const rowAlt = Color(0xFF18181B);
  static const border = Color(0xFF2B2B30);
  static const text = Color(0xFFD4D4D8);
  static const muted = Color(0xFF8A8A93);
  static const inCol = Color(0xFF4EC9B0);
  static const outCol = Color(0xFF569CD6);
  static const locCol = Color(0xFFDCDCAA);
  static const ok = Color(0xFF3FB950);
  static const err = Color(0xFFF85149);
  static const warn = Color(0xFFD19A66);
  static const aiCol = Color(0xFFC586C0);
}

class NetWatchApp extends StatelessWidget {
  const NetWatchApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NetWatch',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: _DevColors.bg,
        canvasColor: _DevColors.panel,
        dividerColor: _DevColors.border,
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
  static const String _wsUrl = 'ws://127.0.0.1:8765'; // Loopback only
  static const Set<String> _noiseCategories = {'Telemetry', 'Media', 'Asset', 'Sync'};
  static final RegExp _rpcCodeOnlyRe = RegExp(r'^[A-Za-z0-9_]{4,10}$');

  final List<PacketEvent> _packets = [];
  final TextEditingController _filterCtrl = TextEditingController();
  final Set<int> _rawBodyIds = {};
  WebSocket? _ws;
  Timer? _uiTimer;
  int _nextId = 1;
  String? _expandedChannelKey;
  int? _expandedPacketId;
  String? _statusNotice;
  bool _dirty = false;
  bool _connected = false;
  bool _disposed = false;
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
    _connectLoop();
  }

  Future<void> _connectLoop() async {
    while (!_disposed) {
      try {
        final ws = await WebSocket.connect(_wsUrl);
        if (_disposed) {
          await ws.close();
          return;
        }
        _ws = ws;
        if (mounted) setState(() => _connected = true);

        await for (final raw in ws) {
          if (raw is String) {
            final decoded = jsonDecode(raw) as Map<String, dynamic>;
            _onPacket(PacketEvent.fromJson(decoded, _nextId++));
          }
        }
      } catch (_) {
        // Retry automatically if capture engine is restarting.
      } finally {
        _ws = null;
        if (mounted) setState(() => _connected = false);
      }

      if (!_disposed) {
        await Future.delayed(const Duration(seconds: 2));
      }
    }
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

  void _clear() {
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

  /// True if packet is background chatter (keep-alive, empty poll, or short RPC ID like VxUbXb).
  bool _isChatter(PacketEvent p) {
    if (_noiseCategories.contains(p.category)) return true;
    final r = p.readable.trim();
    if (r.isEmpty || r.startsWith('[')) {
      if (p.category == 'AI / Chat' || p.method == 'OPTIONS') return true;
    }
    if (r.length <= 10 && !r.contains(' ') && _rpcCodeOnlyRe.hasMatch(r)) {
      return true;
    }
    return false;
  }

  /// Collapses progressive AI streaming snapshots into 1 final message per reply.
  /// Expects chronological order (oldest -> newest).
  List<PacketEvent> _dedupeStreamSnapshots(List<PacketEvent> chronological) {
    final List<PacketEvent> result = [];
    for (final ev in chronological) {
      if (result.isNotEmpty) {
        final prev = result.last;
        final sameStream = prev.channel == ev.channel &&
            prev.direction == ev.direction &&
            prev.path == ev.path &&
            (ev.epoch - prev.epoch).abs() <= 20;
        if (sameStream) {
          final a = prev.readable.trim();
          final b = ev.readable.trim();
          if (a.isNotEmpty && b.isNotEmpty) {
            final prefixLen = a.length < 40 ? a.length : 40;
            final samePrefix = prefixLen >= 16 &&
                b.length >= prefixLen &&
                b.substring(0, prefixLen) == a.substring(0, prefixLen);
            if (samePrefix || b.contains(a)) {
              // Replace earlier partial chunk with the newer, fuller chunk
              result[result.length - 1] = ev;
              continue;
            }
          }
        }
      }
      result.add(ev);
    }
    return result;
  }

  bool _matchesFilter(PacketEvent p) {
    if (_hideNoise && _isChatter(p)) {
      return false;
    }
    final trimmed = _filter.trim().toLowerCase();
    if (trimmed.isEmpty) return true;
    final haystack =
        '${p.flowLabel} ${p.channel} ${p.remoteHost} ${p.direction} ${p.location} ${p.path} ${p.category} ${p.summary} ${p.readable}'
            .toLowerCase();
    for (final token in trimmed.split(RegExp(r'\s+'))) {
      if (token.startsWith('-') && token.length > 1) {
        if (haystack.contains(token.substring(1))) return false;
      } else if (token.isNotEmpty) {
        if (!haystack.contains(token)) return false;
      }
    }
    return true;
  }

  /// Groups by human-friendly channel (e.g. "Edge/Gemini") and deduplicates streaming chunks.
  List<ChannelRow> _buildChannelRows(List<PacketEvent> list) {
    // Dedupe streaming snapshots when Noise Hidden is on
    final cleanList = _hideNoise
        ? _dedupeStreamSnapshots(list.reversed.toList()).reversed.toList()
        : list;

    final Map<String, ChannelRow> map = {};
    for (final p in cleanList) {
      final key = p.channel;
      final row = map.putIfAbsent(
        key,
        () => ChannelRow(
          key: key,
          lastTime: p.timestamp,
          channel: p.channel,
          primaryHost: p.remoteHost,
          category: p.category,
          lastSummary: p.summary,
          ip: p.ip,
          location: p.location,
        ),
      );
      if (row.ip.isEmpty && p.ip.isNotEmpty) row.ip = p.ip;
      if ((row.location.isEmpty || row.location == 'Resolving...') &&
          p.location.isNotEmpty &&
          p.location != 'Resolving...') {
        row.location = p.location;
      }
      if (p.category == 'AI / Chat') {
        row.category = 'AI / Chat';
      }
      if (p.direction == 'OUT') {
        row.reqCount += 1;
        row.outBytes += p.bytes;
      } else {
        row.inBytes += p.bytes;
      }
      if (row.recent.length < 10) {
        row.recent.add(p);
      }
    }
    return map.values.toList();
  }

  // ---------------------------------------------------------------------------
  // 24-Hour Log Reader, Direct Copy & Clean Exporter (JSON, CSV, TXT)
  // ---------------------------------------------------------------------------
  String get _baseDir =>
      Directory(r'C:\dev\net_watch').existsSync() ? r'C:\dev\net_watch' : Directory.current.path;

  String get _logFilePath => '$_baseDir\\logs\\events_24h.jsonl';
  String get _exportsDirPath => '$_baseDir\\exports';

  Future<List<PacketEvent>> _loadLast24hEvents({String? channelFilter}) async {
    final cutoff = (DateTime.now().millisecondsSinceEpoch ~/ 1000) - (24 * 60 * 60);
    final List<PacketEvent> events = [];
    final file = File(_logFilePath);

    if (await file.exists()) {
      final lines = await file.readAsLines();
      int idx = 1;
      for (final line in lines) {
        final s = line.trim();
        if (s.isEmpty) continue;
        try {
          final map = jsonDecode(s) as Map<String, dynamic>;
          final ev = PacketEvent.fromJson(map, idx++);
          if (ev.epoch >= cutoff) {
            if (channelFilter == null || ev.channel == channelFilter) {
              events.add(ev);
            }
          }
        } catch (_) {
          continue;
        }
      }
    } else {
      for (final ev in _packets.reversed) {
        if (ev.epoch >= cutoff && (channelFilter == null || ev.channel == channelFilter)) {
          events.add(ev);
        }
      }
    }

    if (_hideNoise) {
      final filtered = events.where((e) => !_isChatter(e)).toList();
      return _dedupeStreamSnapshots(filtered);
    }
    return events;
  }

  String _csvEscape(String val) {
    final clean = val.replaceAll('\r\n', ' ').replaceAll('\n', ' ');
    return '"${clean.replaceAll('"', '""')}"';
  }

  String _safeFilePart(String s) =>
      s.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');

  String _formatTxtReport(List<PacketEvent> events, {String? channelFilter}) {
    final now = DateTime.now();
    int totalIn = 0;
    int totalOut = 0;
    for (final e in events) {
      if (e.direction == 'IN') {
        totalIn += e.bytes;
      } else {
        totalOut += e.bytes;
      }
    }
    final buf = StringBuffer();
    buf.writeln('========================================================================');
    buf.writeln('NETWATCH TRAFFIC LOG REPORT (${_hideNoise ? "Clean / Deduplicated" : "Full Raw"})');
    buf.writeln('========================================================================');
    buf.writeln('Exported At : $now');
    buf.writeln('Time Window : Last 24 Hours');
    buf.writeln('Scope       : ${channelFilter ?? "All Apps"}');
    buf.writeln('Events      : ${events.length}');
    buf.writeln('Total OUT   : ${_fmtBytes(totalOut)}');
    buf.writeln('Total IN    : ${_fmtBytes(totalIn)}');
    buf.writeln('========================================================================\n');
    if (events.isEmpty) {
      buf.writeln('(No matching events recorded in the last 24 hours.)');
    } else {
      for (final e in events) {
        buf.writeln('[${e.dateTimeStr}] ${e.flowLabel} | ${e.category} | ${_fmtBytes(e.bytes)}');
        buf.writeln('  Host  : ${e.remoteHost}${e.path}');
        if (e.location.isNotEmpty || e.ip.isNotEmpty) {
          buf.writeln('  Where : ${e.location.isEmpty ? "Unknown" : e.location} [${e.ip}]');
        }
        if (e.readable.isNotEmpty) {
          final indented = e.readable.split('\n').map((l) => '    $l').join('\n');
          buf.writeln('  Message:\n$indented');
        }
        buf.writeln('------------------------------------------------------------------------');
      }
    }
    return buf.toString();
  }

  Future<void> _copyLogs({String? channelFilter}) async {
    final events = await _loadLast24hEvents(channelFilter: channelFilter);
    final text = _formatTxtReport(events, channelFilter: channelFilter);
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      setState(() {
        final label = channelFilter ?? '24h all';
        _statusNotice = 'Copied $label (${events.length} clean events) to clipboard';
      });
    }
  }

  Future<void> _exportLogs({required String format, String? channelFilter}) async {
    final events = await _loadLast24hEvents(channelFilter: channelFilter);
    final dir = Directory(_exportsDirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
    final scopeTag = channelFilter == null ? 'last24h_all' : _safeFilePart(channelFilter);
    final fileName = 'netwatch_${scopeTag}_$stamp.$format';
    final outPath = '$_exportsDirPath\\$fileName';

    int totalIn = 0;
    int totalOut = 0;
    for (final e in events) {
      if (e.direction == 'IN') {
        totalIn += e.bytes;
      } else {
        totalOut += e.bytes;
      }
    }

    String content = '';
    if (format == 'json') {
      final doc = {
        'exported_at': now.toIso8601String(),
        'window': 'last_24_hours',
        'mode': _hideNoise ? 'clean_deduplicated' : 'full_raw',
        'scope': channelFilter ?? 'ALL_APPS',
        'total_events': events.length,
        'total_out_bytes': totalOut,
        'total_in_bytes': totalIn,
        'events': events.map((e) => e.toExportJson()).toList(),
      };
      content = const JsonEncoder.withIndent('  ').convert(doc);
    } else if (format == 'csv') {
      final buf = StringBuffer();
      buf.writeln(
          'datetime,flow,direction,category,summary,host,protocol,method,path,ip,location,bytes,readable');
      for (final e in events) {
        buf.writeln([
          _csvEscape(e.dateTimeStr),
          _csvEscape(e.flowLabel),
          _csvEscape(e.direction),
          _csvEscape(e.category),
          _csvEscape(e.summary),
          _csvEscape(e.remoteHost),
          _csvEscape(e.protocol),
          _csvEscape(e.method),
          _csvEscape(e.path),
          _csvEscape(e.ip),
          _csvEscape(e.location),
          e.bytes.toString(),
          _csvEscape(e.readable),
        ].join(','));
      }
      content = buf.toString();
    } else {
      content = _formatTxtReport(events, channelFilter: channelFilter);
    }

    await File(outPath).writeAsString(content, encoding: utf8);
    if (mounted) {
      setState(() {
        _statusNotice = 'Saved $fileName (${events.length} events)';
      });
    }
  }

  Future<void> _openExportsFolder() async {
    final dir = Directory(_exportsDirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    if (Platform.isWindows) {
      await Process.run('explorer', [_exportsDirPath]);
    }
  }

  String _fmtBytes(int b) {
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    return '${(b / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String _shortLoc(String loc) {
    if (loc.isEmpty) return '-';
    final idx = loc.indexOf(' (');
    return idx > 0 ? loc.substring(0, idx) : loc;
  }

  Color _categoryColor(String cat) {
    switch (cat) {
      case 'AI / Chat':
        return _DevColors.aiCol;
      case 'Telemetry':
        return _DevColors.warn;
      case 'API':
      case 'Search':
        return _DevColors.outCol;
      case 'Web Page':
        return _DevColors.inCol;
      default:
        return _DevColors.muted;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _uiTimer?.cancel();
    _ws?.close();
    _filterCtrl.dispose();
    super.dispose();
  }

  Widget _toolbarButton({
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF2D2D34) : Colors.transparent,
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: active ? _DevColors.text : _DevColors.muted,
            fontWeight: active ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _headerCell(String label, {double? width, bool right = false}) {
    final child = Text(
      label,
      textAlign: right ? TextAlign.right : TextAlign.left,
      style: const TextStyle(
        fontSize: 11,
        letterSpacing: 0.6,
        fontWeight: FontWeight.w600,
        color: _DevColors.muted,
      ),
    );
    return width != null ? SizedBox(width: width, child: child) : Expanded(child: child);
  }

  Widget _actionPill(String label, VoidCallback onTap, {Color color = _DevColors.outCol}) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: _DevColors.panel,
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: _DevColors.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: 'Consolas',
            fontSize: 11,
            color: color,
          ),
        ),
      ),
    );
  }

  Widget _packetDetailCard(PacketEvent p) {
    const mono = TextStyle(fontFamily: 'Consolas', fontSize: 12, color: _DevColors.text);
    final isOut = p.direction == 'OUT';
    final dirColor = isOut ? _DevColors.outCol : _DevColors.inCol;
    final showRaw = _rawBodyIds.contains(p.id);
    final displayText = showRaw ? p.body : p.readable;

    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _DevColors.panel,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: _DevColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '${p.timestamp}  ${p.flowLabel}',
                style: mono.copyWith(color: dirColor, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${p.method} ${p.remoteHost}${p.path}',
                  overflow: TextOverflow.ellipsis,
                  style: mono.copyWith(color: _DevColors.muted, fontSize: 11.5),
                ),
              ),
              Text(_fmtBytes(p.bytes), style: mono.copyWith(color: _DevColors.muted)),
              if (p.body.isNotEmpty) ...[
                const SizedBox(width: 10),
                InkWell(
                  onTap: () => setState(() {
                    if (showRaw) {
                      _rawBodyIds.remove(p.id);
                    } else {
                      _rawBodyIds.add(p.id);
                    }
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(
                      showRaw ? 'Clean' : 'Raw',
                      style: const TextStyle(fontSize: 11, color: _DevColors.locCol),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: displayText));
                    setState(() => _statusNotice = 'Copied message to clipboard');
                  },
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(
                      'Copy',
                      style: TextStyle(fontSize: 11, color: _DevColors.inCol),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          if (displayText.isEmpty)
            Text('(no message body)', style: mono.copyWith(color: _DevColors.muted, fontSize: 11.5))
          else
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 200),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: _DevColors.bg,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: const Color(0xFF232329)),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  displayText,
                  style: mono.copyWith(fontSize: 12, height: 1.4),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildChannelExpandedPanel(ChannelRow r) {
    const mono = TextStyle(fontFamily: 'Consolas', fontSize: 12, color: _DevColors.text);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(28, 10, 14, 12),
      decoration: const BoxDecoration(
        color: _DevColors.expandBg,
        border: Border(bottom: BorderSide(color: _DevColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 18,
                  runSpacing: 6,
                  children: [
                    Text(
                      'WHERE: ${r.location.isEmpty ? "Unknown" : r.location}',
                      style: mono.copyWith(color: _DevColors.locCol),
                    ),
                    Text(
                      'IP: ${r.ip.isEmpty ? "-" : r.ip}',
                      style: mono.copyWith(color: _DevColors.muted),
                    ),
                    Text(
                      'HOST: ${r.primaryHost}',
                      style: mono.copyWith(color: _DevColors.muted),
                    ),
                  ],
                ),
              ),
              Row(
                children: [
                  Text(
                    '${r.channel} (24h): ',
                    style: const TextStyle(fontSize: 11.5, color: _DevColors.muted),
                  ),
                  _actionPill('Copy', () => _copyLogs(channelFilter: r.channel), color: _DevColors.inCol),
                  const SizedBox(width: 4),
                  _actionPill('JSON', () => _exportLogs(format: 'json', channelFilter: r.channel)),
                  const SizedBox(width: 4),
                  _actionPill('CSV', () => _exportLogs(format: 'csv', channelFilter: r.channel)),
                  const SizedBox(width: 4),
                  _actionPill('TXT', () => _exportLogs(format: 'txt', channelFilter: r.channel)),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'RECENT MESSAGES (latest ${r.recent.length}):',
            style: const TextStyle(
              fontSize: 11,
              letterSpacing: 0.5,
              color: _DevColors.muted,
              fontWeight: FontWeight.w600,
            ),
          ),
          for (final pkt in r.recent) _packetDetailCard(pkt),
        ],
      ),
    );
  }

  Widget _buildRawExpandedPanel(PacketEvent p) {
    const mono = TextStyle(fontFamily: 'Consolas', fontSize: 12, color: _DevColors.text);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(28, 8, 14, 12),
      decoration: const BoxDecoration(
        color: _DevColors.expandBg,
        border: Border(bottom: BorderSide(color: _DevColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 18,
                  runSpacing: 6,
                  children: [
                    Text(
                      'WHERE: ${p.location.isEmpty ? "Unknown" : p.location}',
                      style: mono.copyWith(color: _DevColors.locCol),
                    ),
                    Text(
                      'IP: ${p.ip.isEmpty ? "-" : p.ip}',
                      style: mono.copyWith(color: _DevColors.muted),
                    ),
                  ],
                ),
              ),
              Row(
                children: [
                  Text(
                    '${p.channel} (24h): ',
                    style: const TextStyle(fontSize: 11.5, color: _DevColors.muted),
                  ),
                  _actionPill('Copy', () => _copyLogs(channelFilter: p.channel), color: _DevColors.inCol),
                  const SizedBox(width: 4),
                  _actionPill('JSON', () => _exportLogs(format: 'json', channelFilter: p.channel)),
                  const SizedBox(width: 4),
                  _actionPill('CSV', () => _exportLogs(format: 'csv', channelFilter: p.channel)),
                  const SizedBox(width: 4),
                  _actionPill('TXT', () => _exportLogs(format: 'txt', channelFilter: p.channel)),
                ],
              ),
            ],
          ),
          _packetDetailCard(p),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rawFiltered = _packets.where(_matchesFilter).toList();
    final filtered = _hideNoise
        ? _dedupeStreamSnapshots(rawFiltered.reversed.toList()).reversed.toList()
        : rawFiltered;
    final channelRows = _grouped ? _buildChannelRows(rawFiltered) : const <ChannelRow>[];
    final rowCount = _grouped ? channelRows.length : filtered.length;
    const mono = TextStyle(fontFamily: 'Consolas', fontSize: 12.5, color: _DevColors.text);

    return Scaffold(
      body: Column(
        children: [
          // Compact DevTools-style top toolbar
          Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: const BoxDecoration(
              color: _DevColors.panel,
              border: Border(bottom: BorderSide(color: _DevColors.border)),
            ),
            child: Row(
              children: [
                const Text(
                  'NETWATCH',
                  style: TextStyle(
                    fontFamily: 'Consolas',
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.0,
                    color: _DevColors.text,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: _DevColors.bg,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: _DevColors.border),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.search, size: 15, color: _DevColors.muted),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TextField(
                            controller: _filterCtrl,
                            style: const TextStyle(fontFamily: 'Consolas', fontSize: 12.5),
                            decoration: const InputDecoration(
                              hintText: 'Search app, service, message, country (e.g. Gemini -msn)',
                              hintStyle: TextStyle(color: _DevColors.muted, fontSize: 12),
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: EdgeInsets.zero,
                            ),
                            onChanged: (v) => setState(() => _filter = v),
                          ),
                        ),
                        if (_filter.isNotEmpty)
                          InkWell(
                            onTap: () {
                              _filterCtrl.clear();
                              setState(() => _filter = '');
                            },
                            child: const Icon(Icons.close, size: 14, color: _DevColors.muted),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                InkWell(
                  onTap: () => setState(() => _hideNoise = !_hideNoise),
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _hideNoise ? const Color(0xFF23352A) : _DevColors.bg,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: _hideNoise ? _DevColors.ok : _DevColors.border,
                      ),
                    ),
                    child: Text(
                      _hideNoise ? 'Noise Hidden' : 'Hide Noise',
                      style: TextStyle(
                        fontSize: 12,
                        color: _hideNoise ? _DevColors.ok : _DevColors.muted,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: _DevColors.bg,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: _DevColors.border),
                  ),
                  child: Row(
                    children: [
                      _toolbarButton(
                        label: 'Apps',
                        active: _grouped,
                        onTap: () => setState(() => _grouped = true),
                      ),
                      _toolbarButton(
                        label: 'Live Feed',
                        active: !_grouped,
                        onTap: () => setState(() => _grouped = false),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                // Direct 1-click Copy 24h button
                InkWell(
                  onTap: () => _copyLogs(),
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(
                      color: _DevColors.bg,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: _DevColors.border),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.copy, size: 13, color: _DevColors.inCol),
                        SizedBox(width: 5),
                        Text('Copy 24h', style: TextStyle(fontSize: 12, color: _DevColors.inCol)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                PopupMenuButton<String>(
                  tooltip: 'Download last 24h logs',
                  color: _DevColors.panel,
                  onSelected: (choice) {
                    if (choice == 'open') {
                      _openExportsFolder();
                    } else {
                      _exportLogs(format: choice);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'json', child: Text('Download 24h as JSON (.json)')),
                    PopupMenuItem(value: 'csv', child: Text('Download 24h as CSV (.csv)')),
                    PopupMenuItem(value: 'txt', child: Text('Download 24h as Text (.txt)')),
                    PopupMenuDivider(),
                    PopupMenuItem(value: 'open', child: Text('Open Exports Folder')),
                  ],
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(
                      color: _DevColors.bg,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: _DevColors.border),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.download, size: 14, color: _DevColors.text),
                        SizedBox(width: 5),
                        Text('Export 24h', style: TextStyle(fontSize: 12, color: _DevColors.text)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: _paused ? 'Resume capture' : 'Pause capture',
                  iconSize: 18,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                  icon: Icon(
                    _paused ? Icons.play_arrow : Icons.pause,
                    color: _paused ? _DevColors.ok : _DevColors.text,
                  ),
                  onPressed: () => setState(() => _paused = !_paused),
                ),
                IconButton(
                  tooltip: 'Clear table',
                  iconSize: 18,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                  icon: const Icon(Icons.delete_outline, color: _DevColors.muted),
                  onPressed: _clear,
                ),
              ],
            ),
          ),

          // Table column headers
          Container(
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: const BoxDecoration(
              color: Color(0xFF19191C),
              border: Border(bottom: BorderSide(color: _DevColors.border)),
            ),
            child: _grouped
                ? Row(
                    children: [
                      const SizedBox(width: 20),
                      _headerCell('LAST', width: 68),
                      _headerCell('APP / SERVICE'),
                      _headerCell('TYPE', width: 88),
                      _headerCell('LOCATION', width: 175),
                      _headerCell('REQS', width: 42, right: true),
                      _headerCell('OUT', width: 74, right: true),
                      _headerCell('IN', width: 74, right: true),
                    ],
                  )
                : Row(
                    children: [
                      const SizedBox(width: 20),
                      _headerCell('TIME', width: 68),
                      _headerCell('FLOW', width: 195),
                      _headerCell('MESSAGE / ACTIVITY'),
                      _headerCell('LOCATION', width: 155),
                      _headerCell('SIZE', width: 74, right: true),
                    ],
                  ),
          ),

          // Click-to-expand zebra table
          Expanded(
            child: ListView.builder(
              itemCount: rowCount,
              itemBuilder: (context, i) {
                final rowBg = i.isEven ? _DevColors.bg : _DevColors.rowAlt;

                if (_grouped) {
                  final r = channelRows[i];
                  final isOpen = _expandedChannelKey == r.key;
                  return Column(
                    children: [
                      InkWell(
                        onTap: () => setState(() {
                          _expandedChannelKey = isOpen ? null : r.key;
                        }),
                        child: Container(
                          height: 29,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: isOpen ? const Color(0xFF222228) : rowBg,
                            border: const Border(
                              bottom: BorderSide(color: Color(0xFF1F1F24)),
                            ),
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 20,
                                child: Icon(
                                  isOpen ? Icons.expand_more : Icons.chevron_right,
                                  size: 16,
                                  color: _DevColors.muted,
                                ),
                              ),
                              SizedBox(
                                width: 68,
                                child: Text(r.lastTime,
                                    style: mono.copyWith(color: _DevColors.muted)),
                              ),
                              Expanded(
                                child: Row(
                                  children: [
                                    Text(
                                      r.channel,
                                      style: mono.copyWith(fontWeight: FontWeight.w600),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        r.primaryHost,
                                        overflow: TextOverflow.ellipsis,
                                        style: mono.copyWith(
                                            color: _DevColors.muted, fontSize: 11.5),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(
                                width: 88,
                                child: Text(
                                  r.category,
                                  overflow: TextOverflow.ellipsis,
                                  style: mono.copyWith(
                                    fontSize: 11.5,
                                    color: _categoryColor(r.category),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 175,
                                child: Text(
                                  _shortLoc(r.location),
                                  overflow: TextOverflow.ellipsis,
                                  style: mono.copyWith(
                                      color: _DevColors.locCol, fontSize: 11.5),
                                ),
                              ),
                              SizedBox(
                                width: 42,
                                child: Text(
                                  '${r.reqCount}',
                                  textAlign: TextAlign.right,
                                  style: mono.copyWith(color: _DevColors.muted),
                                ),
                              ),
                              SizedBox(
                                width: 74,
                                child: Text(
                                  _fmtBytes(r.outBytes),
                                  textAlign: TextAlign.right,
                                  style: mono.copyWith(color: _DevColors.outCol),
                                ),
                              ),
                              SizedBox(
                                width: 74,
                                child: Text(
                                  _fmtBytes(r.inBytes),
                                  textAlign: TextAlign.right,
                                  style: mono.copyWith(color: _DevColors.inCol),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (isOpen) _buildChannelExpandedPanel(r),
                    ],
                  );
                }

                final p = filtered[i];
                final isIn = p.direction == 'IN';
                final isOpen = _expandedPacketId == p.id;
                final previewLine = (p.readable.isNotEmpty && !p.readable.startsWith('['))
                    ? p.readable.split('\n').first
                    : (p.summary.isNotEmpty ? p.summary : '${p.method} ${p.remoteHost}${p.path}');
                return Column(
                  children: [
                    InkWell(
                      onTap: () => setState(() {
                        _expandedPacketId = isOpen ? null : p.id;
                      }),
                      child: Container(
                        height: 29,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: isOpen ? const Color(0xFF222228) : rowBg,
                          border: const Border(
                            bottom: BorderSide(color: Color(0xFF1F1F24)),
                          ),
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 20,
                              child: Icon(
                                isOpen ? Icons.expand_more : Icons.chevron_right,
                                size: 16,
                                color: _DevColors.muted,
                              ),
                            ),
                            SizedBox(
                              width: 68,
                              child: Text(p.timestamp,
                                  style: mono.copyWith(color: _DevColors.muted)),
                            ),
                            SizedBox(
                              width: 195,
                              child: Text(
                                p.flowLabel,
                                overflow: TextOverflow.ellipsis,
                                style: mono.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: isIn ? _DevColors.inCol : _DevColors.outCol,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                previewLine,
                                overflow: TextOverflow.ellipsis,
                                style: mono,
                              ),
                            ),
                            SizedBox(
                              width: 155,
                              child: Text(
                                _shortLoc(p.location),
                                overflow: TextOverflow.ellipsis,
                                style: mono.copyWith(
                                    color: _DevColors.locCol, fontSize: 11.5),
                              ),
                            ),
                            SizedBox(
                              width: 74,
                              child: Text(
                                _fmtBytes(p.bytes),
                                textAlign: TextAlign.right,
                                style: mono,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (isOpen) _buildRawExpandedPanel(p),
                  ],
                );
              },
            ),
          ),

          // Compact bottom status bar
          Container(
            height: 26,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: const BoxDecoration(
              color: _DevColors.panel,
              border: Border(top: BorderSide(color: _DevColors.border)),
            ),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _connected ? _DevColors.ok : _DevColors.err,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  _connected ? 'ws://127.0.0.1:8765' : 'disconnected',
                  style: const TextStyle(
                    fontFamily: 'Consolas',
                    fontSize: 11.5,
                    color: _DevColors.muted,
                  ),
                ),
                const SizedBox(width: 14),
                Text(
                  _grouped
                      ? '$rowCount apps (${filtered.length} events)'
                      : '$rowCount events',
                  style: const TextStyle(
                    fontFamily: 'Consolas',
                    fontSize: 11.5,
                    color: _DevColors.muted,
                  ),
                ),
                if (_paused) ...[
                  const SizedBox(width: 12),
                  const Text(
                    '[PAUSED]',
                    style: TextStyle(
                      fontFamily: 'Consolas',
                      fontSize: 11.5,
                      color: _DevColors.warn,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
                if (_statusNotice != null) ...[
                  const SizedBox(width: 14),
                  Text(
                    _statusNotice!,
                    style: const TextStyle(
                      fontFamily: 'Consolas',
                      fontSize: 11.5,
                      color: _DevColors.ok,
                    ),
                  ),
                  if (_statusNotice!.startsWith('Saved ')) ...[
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: _openExportsFolder,
                      child: const Text(
                        '[Open Folder]',
                        style: TextStyle(
                          fontFamily: 'Consolas',
                          fontSize: 11.5,
                          color: _DevColors.outCol,
                        ),
                      ),
                    ),
                  ],
                ],
                const Spacer(),
                Text(
                  'OUT ${_fmtBytes(_outBytes)}',
                  style: const TextStyle(
                    fontFamily: 'Consolas',
                    fontSize: 11.5,
                    color: _DevColors.outCol,
                  ),
                ),
                const SizedBox(width: 14),
                Text(
                  'IN ${_fmtBytes(_inBytes)}',
                  style: const TextStyle(
                    fontFamily: 'Consolas',
                    fontSize: 11.5,
                    color: _DevColors.inCol,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
