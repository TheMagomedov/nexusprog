import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/browser_workspace/browser_workspace.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('nexus/browser_workspace/runtime');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'native runtime remains account scoped and returns semantic blocks',
    () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'captureSnapshot') {
              return Uint8List.fromList(const <int>[1, 2, 3]);
            }
            if (call.method != 'extractArticle') return null;
            return <String, Object?>{
              'sourceURL': 'https://example.com/story',
              'canonicalURL': 'https://example.com/story',
              'title': 'Safe article',
              'author': 'Nexus',
              'parserVersion': 'webkit-native-test',
              'blocks': <Object?>[
                <String, Object?>{
                  'kind': 'heading',
                  'level': 2,
                  'text': 'Section',
                },
                <String, Object?>{
                  'kind': 'paragraph',
                  'text': 'Only semantic text crosses the bridge.',
                },
                <String, Object?>{'kind': 'script', 'text': 'alert(1)'},
              ],
            };
          });
      final runtime = IosBrowserWorkspaceRuntimeDelegate(
        workspaceScope: 'opaque-account-scope',
      );

      await runtime.suspendTab('tab-1');
      final snapshot = await runtime.captureSnapshot('tab-1');
      final article = await runtime.extractLoadedPage(
        tabId: 'tab-1',
        committedUrl: Uri.parse('https://example.com/story'),
      );

      expect(article?.title, 'Safe article');
      expect(snapshot, <int>[1, 2, 3]);
      expect(article?.blocks, hasLength(2));
      expect(article?.blocks.last.kind, QuickViewBlockKind.paragraph);
      for (final call in calls) {
        final arguments = call.arguments! as Map<Object?, Object?>;
        expect(arguments['scope'], 'opaque-account-scope');
        expect(arguments['tabId'], 'tab-1');
      }
    },
  );
}
