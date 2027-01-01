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

/// Aggregated row for the grouped "Apps" view.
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