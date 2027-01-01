import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:net_watch/models/packet_models.dart';

/// Loopback WebSocket client with automatic 2-second reconnect.
class NetWatchWsClient {
  final String url;
  final void Function(PacketEvent packet) onPacket;
  final void Function(bool connected) onConnectionChanged;

  WebSocket? _ws;
  bool _disposed = false;
  int _nextId = 1;

  NetWatchWsClient({
    this.url = 'ws://127.0.0.1:8765',
    required this.onPacket,
    required this.onConnectionChanged,
  });

  void start() {
    _connectLoop();
  }

  Future<void> _connectLoop() async {
    while (!_disposed) {
      try {
        final ws = await WebSocket.connect(url);
        if (_disposed) {
          await ws.close();
          return;
        }
        _ws = ws;
        onConnectionChanged(true);

        await for (final raw in ws) {
          if (raw is String) {
            final decoded = jsonDecode(raw) as Map<String, dynamic>;
            onPacket(PacketEvent.fromJson(decoded, _nextId++));
          }
        }
      } catch (_) {
        // Retry automatically if capture engine is not running or restarting.
      } finally {
        _ws = null;
        if (!_disposed) {
          onConnectionChanged(false);
        }
      }

      if (!_disposed) {
        await Future.delayed(const Duration(seconds: 2));
      }
    }
  }

  void dispose() {
    _disposed = true;
    _ws?.close();
  }
}