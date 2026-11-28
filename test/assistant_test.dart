import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orchard_atlas/data/assistant_devices.dart';
import 'package:orchard_atlas/domain/assistant.dart';
import 'package:orchard_atlas/domain/work.dart';

Map<String, Object?> suggestion({String? taxon}) => {
  'title': 'Prune apples',
  'notes': 'Inspect first',
  'startDate': '2026-12-01',
  'endDate': '2026-12-03',
  'repeat': 'yearly',
  'taxonId': taxon,
  'eventType': 'pruning',
};

class RecordingHeaders implements HttpHeaders {
  final values = <String, Object>{};
  @override
  ContentType? contentType;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ResponseBytes extends Stream<List<int>> implements HttpClientResponse {
  ResponseBytes(this.body, this.statusCode);
  final String body;
  @override
  final int statusCode;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(utf8.encode(body)).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class RecordingRequest implements HttpClientRequest {
  RecordingRequest(this.response);
  final HttpClientResponse response;
  final body = StringBuffer();
  @override
  final RecordingHeaders headers = RecordingHeaders();
  @override
  bool followRedirects = true;
  @override
  void write(Object? object) => body.write(object);
  @override
  Future<HttpClientResponse> close() async => response;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class RecordingClient implements HttpClient {
  RecordingClient(this.request);
  final RecordingRequest request;
  Uri? uri;
  bool closed = false;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    uri = url;
    return request;
  }

  @override
  void close({bool force = false}) {
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void assistantTest(String name, FutureOr<void> Function() body) =>
    test(name, body, timeout: const Timeout(Duration(seconds: 30)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  assistantTest(
    'AI tasks validate ranges, enums, classification IDs and write limits',
    () {
      final draft = TaskDraft.fromJson(suggestion(taxon: 'apple'), {'apple'});
      expect(draft.repeat, RepeatSchedule.yearly);
      expect(draft.taxonId, 'apple');
      expect(
        () => TaskDraft.fromJson(suggestion(taxon: 'unknown'), {'apple'}),
        throwsFormatException,
      );
      expect(
        () =>
            TaskDraft.fromJson({...suggestion(), 'endDate': '2026-11-01'}, {}),
        throwsArgumentError,
      );
      expect(
        () => TaskDraft.fromJson({...suggestion(), 'eventType': 'harvest'}, {}),
        throwsFormatException,
      );
      expect(
        () => TaskDraft.fromJson({...suggestion(), 'repeat': 'invented'}, {}),
        throwsArgumentError,
      );
      expect(() => TaskDraft(title: 'x' * 501), throwsArgumentError);
      expect(
        () => AssistantReply.fromJson({
          'message': 'Hi',
          'tasks': List.filled(6, suggestion()),
        }, {}),
        throwsFormatException,
      );
    },
  );
  assistantTest('reel extraction accepts common providers but rejects unsafe links and keeps source', () {
    for (final text in [
      'https://www.facebook.com/reel/123',
      'My tip https://pin.it/abcd.',
      'https://www.instagram.com/reel/123/',
    ]) {
      final link = SharedResource.fromText('shared-id', text)!;
      expect(link.taskDraft.notes, contains(link.url));
      expect(link.taskDraft.sourceId, 'shared-id');
    }
    expect(SharedResource.fromText('x', 'javascript:alert(1)'), isNull);
    expect(
      SharedResource.fromText('x', 'https://user:password@example.com/path'),
      isNull,
    );
    expect(SharedResource.fromText('x', 'No link'), isNull);
    expect(SharedResource.fromText('x', 'a' * 10001), isNull);
  });
  assistantTest('OpenAI uses fixed HTTPS, no redirects, no server storage, and parses only validated task drafts', () async {
    final request = RecordingRequest(
      ResponseBytes(
        jsonEncode({
          'status': 'completed',
          'output': [
            {
              'content': [
                {
                  'type': 'output_text',
                  'text': jsonEncode({
                    'message': 'Check your trees',
                    'tasks': [suggestion(taxon: 'apple')],
                  }),
                },
              ],
            },
          ],
        }),
        200,
      ),
    );
    final client = RecordingClient(request);
    final assistant = OpenAiOrchardAssistant(clientFactory: () => client);
    final result = await assistant.ask(
      const AiSettings(apiKey: 'test-key'),
      'What next?',
      {
        'taxonomy': [
          {'id': 'apple', 'name': 'Apple'},
        ],
      },
    );
    expect(result.tasks.single.taxonId, 'apple');
    expect(client.uri.toString(), 'https://api.openai.com/v1/responses');
    expect(request.followRedirects, isFalse);
    expect(
      request.headers.values[HttpHeaders.authorizationHeader],
      'Bearer test-key',
    );
    final sent = jsonDecode(request.body.toString()) as Map;
    expect(sent['store'], false);
    expect(sent.toString(), isNot(contains('test-key')));
    expect(client.closed, isTrue);
  });
  assistantTest(
    'API failures do not expose response content or API credentials',
    () async {
      final request = RecordingRequest(
        ResponseBytes('secret debug payload', 401),
      );
      final client = RecordingClient(request);
      await expectLater(
        OpenAiOrchardAssistant(clientFactory: () => client)
            .ask(const AiSettings(apiKey: 'do-not-expose'), 'Help', {}),
        throwsA(
          predicate(
            (e) =>
                e.toString().contains('key was rejected') &&
                !e.toString().contains('secret debug') &&
                !e.toString().contains('do-not-expose'),
          ),
        ),
      );
      expect(client.closed, true);
    },
  );
  assistantTest('secure settings are user scoped; inbox is acknowledged separately from reading', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DeviceAssistantSettings.channel, (
          call,
        ) async {
          calls.add(call);
          return switch (call.method) {
            'loadSettings' => {
              'model': 'gpt-4.1-mini',
              'apiKey': 'personal-key',
            },
            'readInbox' => [
              {'id': 'one', 'text': 'https://pin.it/a'},
            ],
            _ => null,
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(DeviceAssistantSettings.channel, null),
    );
    final settings = DeviceAssistantSettings();
    expect((await settings.load('user-one')).configured, true);
    await settings.save('user-two', const AiSettings(apiKey: 'other-key'));
    expect(calls[0].arguments['userId'], 'user-one');
    expect(calls[1].arguments['userId'], 'user-two');
    final inbox = DeviceSharedResourceInbox();
    expect((await inbox.read()).single.id, 'one');
    expect(calls.where((c) => c.method == 'dismissLink'), isEmpty);
    await inbox.dismiss('one');
    expect(calls.last.arguments['id'], 'one');
    await settings.clear('user-two');
    expect(calls.last.method, 'clearSettings');
    await expectLater(inbox.add('not a URL'), throwsFormatException);
  });
}
