import 'package:flutter_test/flutter_test.dart';
import 'package:net_watch/models/packet_models.dart';
import 'package:net_watch/services/packet_processor.dart';

void main() {
  test('PacketEvent.fromJson parses defaults and flow labels', () {
    final ev = PacketEvent.fromJson({
      'timestamp': '14:52:03',
      'direction': 'OUT',
      'source': 'User',
      'destination': 'gemini.google.com:443',
      'channel': 'Edge/Gemini',
      'flow_label': 'User -> Edge/Gemini',
      'protocol': 'HTTPS',
      'bytes': 1024,
      'category': 'AI / Chat',
      'readable': 'hello netwatch',
    }, 1);

    expect(ev.channel, 'Edge/Gemini');
    expect(ev.flowLabel, 'User -> Edge/Gemini');
    expect(ev.remoteHost, 'gemini.google.com:443');
    expect(PacketProcessor.isChatter(ev), isFalse);
    expect(
      PacketProcessor.matchesFilter(ev, filter: 'gemini -msn', hideNoise: true),
      isTrue,
    );
  });
}