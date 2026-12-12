import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:android_project1/features/thien/services/chat_websocket_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'WebSocket is ready only after auth and the group acknowledgement',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final remote = Completer<WebSocket>();
      final requests = StreamController<Map<String, dynamic>>();
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((raw) {
          requests.add(jsonDecode(raw as String) as Map<String, dynamic>);
        });
        remote.complete(socket);
      });
      final client = ChatWebSocketClient(
        wsUrl: 'ws://127.0.0.1:${server.port}',
      );
      final messages = StreamIterator(requests.stream);
      addTearDown(() async {
        await client.dispose();
        await messages.cancel();
        await requests.close();
        await server.close(force: true);
      });

      await client.connect(accessToken: 'fixture', groupId: 7);
      final socket = await remote.future;
      expect(await messages.moveNext(), isTrue);
      expect(messages.current['type'], 'auth');
      expect(client.currentState, WsConnectionState.connecting);
      socket.add('{"type":"auth_ok"}');
      expect(await messages.moveNext(), isTrue);
      expect(messages.current, {'type': 'join_group', 'group_id': 7});
      expect(client.currentState, WsConnectionState.connecting);
      final ready = client.connectionStates.firstWhere(
        (state) => state == WsConnectionState.connected,
      );
      socket.add('{"type":"joined_group","group_id":7}');
      await ready.timeout(const Duration(seconds: 3));
    },
  );
}
