import 'dart:async';
import 'dart:convert';
import 'dart:io';

void check(bool condition, String label) {
  if (!condition) throw StateError('FAIL: $label');
  stdout.writeln('PASS: $label');
}

class Client {
  Client(this.socket) {
    messages = StreamIterator(_incoming.stream);
    _subscription = socket.listen(
      _incoming.add,
      onError: _incoming.addError,
      onDone: _incoming.close,
    );
  }

  final WebSocket socket;
  final _incoming = StreamController<dynamic>();
  late final StreamIterator<dynamic> messages;
  late final StreamSubscription<dynamic> _subscription;

  void send(Map<String, Object?> data) => socket.add(jsonEncode(data));

  Future<Map<String, dynamic>> next() async {
    if (!await messages.moveNext().timeout(const Duration(seconds: 8))) {
      throw StateError('Unexpected WebSocket close');
    }
    return jsonDecode(messages.current as String) as Map<String, dynamic>;
  }

  Future<void> close() async {
    try {
      await socket
          .close(WebSocketStatus.normalClosure)
          .timeout(const Duration(seconds: 3));
    } finally {
      await messages.cancel();
      await _subscription.cancel();
    }
  }
}

Future<void> main(List<String> args) async {
  if (args.length != 1 || Platform.environment['CMP177_QA_FIXTURE'] != 'YES') {
    stderr.writeln('Use only against an isolated local CMP177 seed database.');
    exitCode = 2;
    return;
  }
  final credentials =
      jsonDecode(await File(args.first).readAsString()) as Map<String, dynamic>;
  final users = credentials['users'] as Map<String, dynamic>;
  String token(String role) => users[role]['bearer_token'] as String;
  final group = credentials['group_ids']['da_lat'] as int;
  const wsUrl = 'ws://127.0.0.1:8081';
  const announcements = '/announcements/index.php';
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  final clients = <Client>[];

  Future<({int status, Map<String, dynamic> payload})> request(
    String role,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final uri = Uri.parse('http://127.0.0.1:8080$path');
    final request = await http.openUrl(body == null ? 'GET' : 'POST', uri);
    request.headers.set(
      HttpHeaders.authorizationHeader,
      'Bearer ${role == 'invalid' ? 'invalid' : token(role)}',
    );
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close().timeout(const Duration(seconds: 5));
    final payload = jsonDecode(await utf8.decoder.bind(response).join());
    return (
      status: response.statusCode,
      payload: payload as Map<String, dynamic>,
    );
  }

  Future<Client> connect([String? role]) async {
    final connection = Client(await WebSocket.connect(wsUrl));
    clients.add(connection);
    if (role != null) {
      connection.send({'type': 'auth', 'token': token(role)});
      check((await connection.next())['type'] == 'auth_ok', '$role auth');
    }
    return connection;
  }

  Future<void> join(Client client, int group, {required bool allowed}) async {
    client.send({'type': 'join_group', 'group_id': group});
    final reply = await client.next();
    check(
      reply['group_id'] == group &&
          (allowed
              ? reply['type'] == 'joined_group'
              : reply['code'] == 'FORBIDDEN_GROUP'),
      'group $group membership gate (allowed=$allowed)',
    );
  }

  try {
    const itineraryPath = '/itineraries/index.php';
    final itineraryIds = (credentials['itinerary_item_ids'] as List)
        .cast<int>();
    for (final role in ['leader', 'member']) {
      final page = await request(role, '$itineraryPath?group_id=$group');
      final items = (page.payload['data']['items'] as List);
      check(
        page.status == 200 &&
            items.isNotEmpty &&
            items.every(
              (item) =>
                  item['group_id'] == group &&
                  (item['starts_at_utc'] as String).endsWith('Z'),
            ) &&
            (page.payload['data']['server_time_utc'] as String).endsWith('Z'),
        '$role itinerary group and UTC contract',
      );
    }
    for (final role in ['outsider', 'bookedonly']) {
      check(
        (await request(role, '$itineraryPath?group_id=$group')).status == 403,
        '$role itinerary group restriction',
      );
    }
    final listGroups = await request('bookedonly', itineraryPath);
    check(
      listGroups.status == 200 &&
          (listGroups.payload['data']['groups'] as List).isEmpty,
      'booking-only itinerary discovery contains no groups',
    );
    check(
      (await request('invalid', itineraryPath)).status == 401,
      'invalid itinerary token rejected',
    );
    const detailPath = '/itineraries/detail.php';
    final detail = await request(
      'member',
      '$detailPath?group_id=$group&itinerary_item_id=${itineraryIds.first}',
    );
    check(
      detail.status == 200 &&
          detail.payload['data']['item']['itinerary_item_id'] ==
              itineraryIds.first,
      'scoped itinerary detail',
    );
    check(
      (await request(
            'member',
            '$detailPath?group_id=$group&itinerary_item_id=${itineraryIds.last}',
          )).status ==
          404,
      'other-group item is absent in an authorized group',
    );

    final boundedRequest = await http.getUrl(
      Uri.parse('http://127.0.0.1:8081/'),
    );
    boundedRequest.headers.set('X-CMP177-QA', 'a' * 8192);
    final boundedReply = await boundedRequest.close().timeout(
      const Duration(seconds: 5),
    );
    check(boundedReply.statusCode == 431, 'HTTP header byte limit');
    await boundedReply.drain<void>();

    final idleHttp = await Socket.connect('127.0.0.1', 8081);
    try {
      final reply = await utf8.decoder
          .bind(idleHttp)
          .join()
          .timeout(const Duration(seconds: 8));
      check(reply.startsWith('HTTP/1.1 408 '), 'HTTP handshake deadline');
    } finally {
      idleHttp.destroy();
    }
    final unauthenticated = await connect();
    check(
      (await unauthenticated.next())['code'] == 'AUTH_TIMEOUT',
      'socket authentication deadline',
    );
    final invalid = await connect();
    invalid.send({'type': 'auth', 'token': 'invalid'});
    check(
      (await invalid.next())['code'] == 'SESSION_EXPIRED',
      'invalid socket token rejected',
    );
    check(
      (await request('invalid', announcements)).status == 401,
      'invalid REST token rejected',
    );

    final leader = await connect('leader');
    final member = await connect('member');
    final outsider = await connect('outsider');
    final bookedOnly = await connect('bookedonly');
    await join(leader, group, allowed: true);
    await join(member, group, allowed: true);
    await join(outsider, group, allowed: false);
    await join(bookedOnly, group, allowed: false);
    for (final role in ['outsider', 'bookedonly']) {
      check(
        (await request(role, '$announcements?group_id=$group')).status == 403,
        '$role REST group gate',
      );
    }

    final chat = {
      'type': 'send_message',
      'group_id': group,
      'client_msg_id': 'qa-${DateTime.now().microsecondsSinceEpoch}',
      'content': 'CMP177 QA chat',
    };
    leader.send(chat);
    final ack = await leader.next();
    final received = await member.next();
    check(
      ack['type'] == 'message_ack' &&
          ack['deduplicated'] == false &&
          (await leader.next())['type'] == 'chat_message' &&
          received['type'] == 'chat_message' &&
          received['message']['id'] == ack['message']['id'] &&
          received['message']['content'] == chat['content'],
      'sender acknowledgement and same-group chat',
    );
    leader.send(chat);
    final duplicate = await leader.next();
    check(
      duplicate['type'] == 'message_ack' &&
          duplicate['deduplicated'] == true &&
          duplicate['message']['id'] == ack['message']['id'],
      'chat retry keeps same persisted ID',
    );
    member.send({'type': 'ping'});
    check(
      (await member.next())['type'] == 'pong',
      'application ping/pong and no duplicate chat',
    );
    final pinger = await WebSocket.connect(wsUrl);
    final pingSubscription = pinger.listen((_) {});
    try {
      pinger.pingInterval = const Duration(milliseconds: 250);
      await Future<void>.delayed(const Duration(milliseconds: 900));
      check(
        pinger.readyState == WebSocket.open,
        'RFC control ping receives pong',
      );
    } finally {
      pinger.pingInterval = null;
      await pinger.close(WebSocketStatus.normalClosure);
      await pingSubscription.cancel();
    }
    member.socket.add('{');
    check(
      (await member.next())['code'] == 'INVALID_PAYLOAD',
      'invalid JSON rejected without ending the connection',
    );

    final announcement = {
      'group_id': group,
      'title': 'CMP177 QA announcement',
      'body': 'Content loaded from REST',
    };
    check(
      (await request('member', announcements, body: announcement)).status ==
          403,
      'member cannot post announcements',
    );
    final post = await request('leader', announcements, body: announcement);
    final id = post.payload['data']['announcement']['id'] as int;
    final event = await member.next();
    check(
      post.status == 201 &&
          event['type'] == 'announcement_new' &&
          event['group_id'] == group &&
          event['announcement']['id'] == id &&
          (event['announcement'] as Map).length == 1,
      'REST 201 to same-group socket invalidation',
    );
    check(
      (await leader.next())['type'] == 'announcement_new',
      'leader receives announcement event',
    );
    for (final connection in [outsider, bookedOnly]) {
      connection.send({'type': 'ping'});
      check(
        (await connection.next())['type'] == 'pong',
        'no out-of-group event',
      );
    }

    // Assert the old event name has been removed from the client command set.
    final guide = await connect('guide');
    await join(guide, group, allowed: true);
    for (final connection in [leader, guide]) {
      connection.send({'type': 'announcement_created'});
    }
    for (final connection in [leader, guide]) {
      check(
        (await connection.next())['code'] == 'UNSUPPORTED_EVENT',
        'server-only announcement event contract',
      );
    }

    final list = await request('member', '$announcements?group_id=$group');
    check(
      list.status == 200 &&
          (list.payload['data']['items'] as List).any(
            (item) => item['id'] == id && item['body'] == announcement['body'],
          ),
      'authorized REST client loads persisted announcement content',
    );
    final read = await request(
      'member',
      '/announcements/read.php',
      body: {'announcement_id': id},
    );
    check(
      read.status == 200 && read.payload['data']['is_read'] == true,
      'per-user read endpoint',
    );

    final itineraries = (credentials['itinerary_item_ids'] as List).cast<int>();
    for (final (field, value) in <(String, Object)>[
      ('related_itinerary_item_id', itineraries.last),
      ('related_itinerary_id', 9223372036854775807),
      ('related_itinerary_id', '9223372036854775808'),
      ('related_itinerary_id', -1),
      ('related_itinerary_id', 1.5),
      ('related_itinerary_id', ''),
    ]) {
      final rejected = await request(
        'leader',
        announcements,
        body: {...announcement, field: value},
      );
      check(
        rejected.status == 422 &&
            rejected.payload['error']['code'] == 'INVALID_ITINERARY',
        'invalid or out-of-group itinerary rejected ($value)',
      );
    }

    final categories = <int, String>{};
    for (final category in [
      'general',
      'schedule_change',
      'departure',
      'urgent',
    ]) {
      final created = await request(
        category == 'urgent' ? 'guide' : 'leader',
        announcements,
        body: {
          ...announcement,
          'title': 'CMP177 QA category $category',
          'category': category,
          if (category == 'departure')
            'related_itinerary_item_id': itineraries.first,
          if (category == 'schedule_change')
            'related_itinerary_id': itineraries[1].toString(),
        },
      );
      final item = created.payload['data']?['announcement'];
      final related = switch (category) {
        'departure' => itineraries.first.toString(),
        'schedule_change' => itineraries[1].toString(),
        _ => null,
      };
      check(
        created.status == 201 &&
            item['category'] == category &&
            item['related_itinerary_id'] == related &&
            (item['created_at'] as String).endsWith('Z'),
        'REST creates $category with the expected itinerary and UTC',
      );
      final createdId = item['id'] as int;
      categories[createdId] = category;
      final update = await member.next();
      check(
        update['type'] == 'announcement_new' &&
            update['group_id'] == group &&
            update['announcement']['id'] == createdId,
        'member receives $category invalidation',
      );
    }
    final updated = await request('member', '$announcements?group_id=$group');
    final actual = {
      for (final item in updated.payload['data']['items'])
        item['id']: item['category'],
    };
    check(
      updated.status == 200 &&
          categories.entries.every((entry) => actual[entry.key] == entry.value),
      'member reads all four persisted categories after realtime events',
    );

    final messageId = ack['message']['id'] as int;
    for (final cursor in ['before_id', 'after_id']) {
      final offset = cursor == 'before_id' ? messageId : messageId - 1;
      final page = await request(
        'member',
        '/chat/messages.php?group_id=$group&$cursor=$offset',
      );
      final items = page.payload['data']['items'] as List;
      check(
        page.status == 200 &&
            items.isNotEmpty &&
            (cursor == 'before_id'
                ? items.every((item) => (item['id'] as int) < messageId)
                : items.any((item) => item['id'] == messageId)),
        'chat pagination with $cursor',
      );
    }
  } finally {
    await Future.wait(clients.map((connection) => connection.close()));
    http.close(force: true);
  }
}
