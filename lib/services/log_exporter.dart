import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:net_watch/models/packet_models.dart';
import 'package:net_watch/services/packet_processor.dart';
import 'package:net_watch/theme/dev_theme.dart';

/// Reads the rolling 24h JSONL log and handles Clipboard Copy + JSON/CSV/TXT exports.
class LogExporter {
  String get baseDir => Directory(r'C:\dev\net_watch').existsSync()
      ? r'C:\dev\net_watch'
      : Directory.current.path;

  String get logFilePath => '$baseDir\\logs\\events_24h.jsonl';
  String get exportsDirPath => '$baseDir\\exports';

  Future<List<PacketEvent>> loadLast24hEvents({
    required List<PacketEvent> fallbackMemory,
    required bool hideNoise,
    String? channelFilter,
  }) async {
    final cutoff = (DateTime.now().millisecondsSinceEpoch ~/ 1000) - (24 * 60 * 60);
    final List<PacketEvent> events = [];
    final file = File(logFilePath);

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
      for (final ev in fallbackMemory.reversed) {
        if (ev.epoch >= cutoff &&
            (channelFilter == null || ev.channel == channelFilter)) {
          events.add(ev);
        }
      }
    }

    if (hideNoise) {
      final filtered = events.where((e) => !PacketProcessor.isChatter(e)).toList();
      return PacketProcessor.dedupeStreamSnapshots(filtered);
    }
    return events;
  }

  String _csvEscape(String val) {
    final clean = val.replaceAll('\r\n', ' ').replaceAll('\n', ' ');
    return '"${clean.replaceAll('"', '""')}"';
  }

  String _safeFilePart(String s) =>
      s.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');

  String formatTxtReport(
    List<PacketEvent> events, {
    required bool hideNoise,
    String? channelFilter,
  }) {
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
    buf.writeln('NETWATCH TRAFFIC LOG REPORT (${hideNoise ? "Clean / Deduplicated" : "Full Raw"})');
    buf.writeln('========================================================================');
    buf.writeln('Exported At : $now');
    buf.writeln('Time Window : Last 24 Hours');
    buf.writeln('Scope       : ${channelFilter ?? "All Apps"}');
    buf.writeln('Events      : ${events.length}');
    buf.writeln('Total OUT   : ${DevFormat.bytes(totalOut)}');
    buf.writeln('Total IN    : ${DevFormat.bytes(totalIn)}');
    buf.writeln('========================================================================\n');
    if (events.isEmpty) {
      buf.writeln('(No matching events recorded in the last 24 hours.)');
    } else {
      for (final e in events) {
        buf.writeln('[${e.dateTimeStr}] ${e.flowLabel} | ${e.category} | ${DevFormat.bytes(e.bytes)}');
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

  /// Copies formatted 24h logs to clipboard and returns a status banner string.
  Future<String> copyLogs({
    required List<PacketEvent> fallbackMemory,
    required bool hideNoise,
    String? channelFilter,
  }) async {
    final events = await loadLast24hEvents(
      fallbackMemory: fallbackMemory,
      hideNoise: hideNoise,
      channelFilter: channelFilter,
    );
    final text = formatTxtReport(
      events,
      hideNoise: hideNoise,
      channelFilter: channelFilter,
    );
    await Clipboard.setData(ClipboardData(text: text));
    final label = channelFilter ?? '24h all';
    final kind = hideNoise ? 'clean events' : 'events';
    return 'Copied $label (${events.length} $kind) to clipboard';
  }

  /// Exports 24h logs in json/csv/txt to exports\ and returns a status banner string.
  Future<String> exportLogs({
    required String format,
    required List<PacketEvent> fallbackMemory,
    required bool hideNoise,
    String? channelFilter,
  }) async {
    final events = await loadLast24hEvents(
      fallbackMemory: fallbackMemory,
      hideNoise: hideNoise,
      channelFilter: channelFilter,
    );
    final dir = Directory(exportsDirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
    final scopeTag =
        channelFilter == null ? 'last24h_all' : _safeFilePart(channelFilter);
    final fileName = 'netwatch_${scopeTag}_$stamp.$format';
    final outPath = '$exportsDirPath\\$fileName';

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
        'mode': hideNoise ? 'clean_deduplicated' : 'full_raw',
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
      content = formatTxtReport(
        events,
        hideNoise: hideNoise,
        channelFilter: channelFilter,
      );
    }

    await File(outPath).writeAsString(content, encoding: utf8);
    return 'Saved $fileName (${events.length} events)';
  }

  Future<void> openExportsFolder() async {
    final dir = Directory(exportsDirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    if (Platform.isWindows) {
      await Process.run('explorer', [exportsDirPath]);
    }
  }
}