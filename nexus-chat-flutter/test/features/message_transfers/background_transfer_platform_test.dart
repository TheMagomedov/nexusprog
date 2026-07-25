import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/downloads/domain/nexus_download_models.dart';
import 'package:nexus_chat/features/message_transfers/application/nexus_upload_manager.dart';
import 'package:nexus_chat/features/message_transfers/domain/message_transfer_models.dart';
import 'package:nexus_chat/features/message_transfers/integration/background_transfer_platform.dart';

const _methods = MethodChannel('test.nexus/message_transfers');
const _events = EventChannel('test.nexus/message_transfers/events');

class _Resolver implements BackgroundUploadTargetResolver {
  _Resolver({this.shouldThrow = false});

  final bool shouldThrow;
  int calls = 0;

  @override
  Future<BackgroundUploadTarget> resolve(MessageTransfer transfer) async {
    calls += 1;
    if (shouldThrow) throw StateError('must not resolve a second target');
    return BackgroundUploadTarget(
      uploadUrl: Uri.parse('https://uploads.nexus.test/session'),
      headers: const <String, String>{'X-Upload-Token': 'opaque'},
    );
  }
}

MessageTransfer _transfer() {
  final now = DateTime.utc(2026, 7, 14);
  return MessageTransfer(
    id: 'transfer-1',
    transferKey: 'asset-1',
    accountId: 'account-1',
    chatId: 'chat-1',
    clientMessageId: 'client-1',
    direction: MessageTransferDirection.upload,
    contentKind: MessageTransferContentKind.document,
    localFileId: '/app/Documents/report.pdf',
    displayName: 'report.pdf',
    expectedSize: 42,
    priority: NexusDownloadPriority.high,
    stage: const MessageTransferStage.queued(),
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    messenger.setMockMethodCallHandler(
      const MethodChannel('test.nexus/message_transfers/events'),
      (_) async => null,
    );
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(_methods, null);
    messenger.setMockMethodCallHandler(
      const MethodChannel('test.nexus/message_transfers/events'),
      null,
    );
  });

  test(
    'reattaches a restored native task before requesting a signed target',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(_methods, (call) async {
        calls.add(call.method);
        if (call.method == 'resume') return true;
        return true;
      });
      final resolver = _Resolver(shouldThrow: true);
      final transport = MethodChannelBackgroundUploadTransport(
        channel: _methods,
        events: _events,
        targetResolver: resolver,
      );

      await transport.start(
        _transfer(),
        onStage: (_) {},
        onProgress: (_, _) {},
        onCompleted: (_) {},
        onFailed: (failure) => fail(failure.message),
      );

      expect(calls, <String>['resume', 'restore']);
      expect(resolver.calls, 0);
      await transport.dispose();
    },
  );

  test('creates a new native task only when no restored task exists', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(_methods, (call) async {
      calls.add(call);
      if (call.method == 'resume') return false;
      return true;
    });
    final resolver = _Resolver();
    final transport = MethodChannelBackgroundUploadTransport(
      channel: _methods,
      events: _events,
      targetResolver: resolver,
    );

    await transport.start(
      _transfer(),
      onStage: (_) {},
      onProgress: (_, _) {},
      onCompleted: (_) {},
      onFailed: (failure) => fail(failure.message),
    );

    expect(calls.map((call) => call.method), <String>['resume', 'startUpload']);
    final arguments = calls.last.arguments as Map<Object?, Object?>;
    expect(arguments['transfer_id'], 'transfer-1');
    expect(arguments['upload_url'], 'https://uploads.nexus.test/session');
    expect(resolver.calls, 1);
    await transport.dispose();
  });

  test(
    'pause reports a disappeared native task instead of faking success',
    () async {
      messenger.setMockMethodCallHandler(_methods, (_) async => false);
      final transport = MethodChannelBackgroundUploadTransport(
        channel: _methods,
        events: _events,
        targetResolver: _Resolver(),
      );

      expect(
        () => transport.pause('missing'),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'upload_task_missing',
          ),
        ),
      );
      await transport.dispose();
    },
  );

  test(
    'default resolver fails closed instead of persisting a signed URL',
    () async {
      messenger.setMockMethodCallHandler(_methods, (call) async {
        if (call.method == 'resume') return false;
        fail('startUpload must not run without a server resolver');
      });
      final failures = <MessageTransferFailure>[];
      final transport = MethodChannelBackgroundUploadTransport(
        channel: _methods,
        events: _events,
      );

      await transport.start(
        _transfer(),
        onStage: (_) {},
        onProgress: (_, _) {},
        onCompleted: (_) => fail('upload must not complete'),
        onFailed: failures.add,
      );

      expect(failures.single.code, 'upload_target_resolver_unconfigured');
      await transport.dispose();
    },
  );

  test(
    'completion delivered before journal restore is replayed without a second PUT',
    () async {
      final methodCalls = <String>[];
      messenger.setMockMethodCallHandler(_methods, (call) async {
        methodCalls.add(call.method);
        return false;
      });
      final completed = <NexusUploadResult>[];
      final transport = MethodChannelBackgroundUploadTransport(
        channel: _methods,
        events: _events,
        targetResolver: _Resolver(shouldThrow: true),
      );
      await Future<void>.delayed(Duration.zero);
      await messenger.handlePlatformMessage(
        _events.name,
        const StandardMethodCodec().encodeSuccessEnvelope(<String, Object?>{
          'type': 'completed',
          'transfer_id': 'transfer-1',
          'remote_asset_reference': 'asset-from-background',
        }),
        null,
      );

      await transport.start(
        _transfer(),
        onStage: (_) {},
        onProgress: (_, _) {},
        onCompleted: completed.add,
        onFailed: (failure) => fail(failure.message),
      );

      expect(completed.single.remoteAssetReference, 'asset-from-background');
      expect(methodCalls, isEmpty);
      await transport.dispose();
    },
  );
}
