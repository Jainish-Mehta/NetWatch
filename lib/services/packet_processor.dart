import 'package:net_watch/models/packet_models.dart';

/// Pure filtering, chatter removal, stream deduplication, and channel grouping.
class PacketProcessor {
  static const Set<String> noiseCategories = {
    'Telemetry',
    'Media',
    'Asset',
    'Sync',
  };
  static final RegExp _rpcCodeOnlyRe = RegExp(r'^[A-Za-z0-9_]{4,10}$');

  /// True if packet is background chatter (keep-alive, empty poll, or short RPC ID).
  static bool isChatter(PacketEvent p) {
    if (noiseCategories.contains(p.category)) return true;
    final r = p.readable.trim();
    if (r.isEmpty || r.startsWith('[')) {
      if (p.category == 'AI / Chat' || p.method == 'OPTIONS') return true;
    }
    if (r.length <= 10 && !r.contains(' ') && _rpcCodeOnlyRe.hasMatch(r)) {
      return true;
    }
    return false;
  }

  /// Supports space-separated include tokens and -exclude tokens (e.g. "Gemini -msn").
  static bool matchesFilter(
    PacketEvent p, {
    required String filter,
    required bool hideNoise,
  }) {
    if (hideNoise && isChatter(p)) return false;
    final trimmed = filter.trim().toLowerCase();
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

  /// Collapses progressive AI streaming snapshots into 1 final message per reply.
  /// Expects chronological order (oldest -> newest).
  static List<PacketEvent> dedupeStreamSnapshots(List<PacketEvent> chronological) {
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

  /// Groups packets by human-friendly channel (e.g. "Edge/Gemini").
  /// Expects newest-first list (already filtered/deduped if hideNoise is enabled).
  static List<ChannelRow> buildChannelRows(List<PacketEvent> newestFirst) {
    final Map<String, ChannelRow> map = {};
    for (final p in newestFirst) {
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
}