import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/nexus_system/nexus_system.dart';

void main() {
  test('iOS source maps initial state and notification updates', () async {
    final events = StreamController<Object?>();
    addTearDown(events.close);
    final source = NexusPlatformRenderingEnvironmentSource(
      events: events.stream,
      platform: TargetPlatform.iOS,
      isWeb: false,
    );

    final values = <NexusRenderingEnvironment>[];
    final subscription = source.changes.listen(values.add);
    addTearDown(subscription.cancel);
    events
      ..add(const <String, Object>{
        'lowPowerMode': false,
        'reduceTransparency': false,
        'thermalState': 'nominal',
      })
      ..add(const <String, Object>{
        'lowPowerMode': true,
        'reduceTransparency': true,
        'thermalState': 'critical',
      });
    await Future<void>.delayed(Duration.zero);

    expect(values, hasLength(2));
    expect(values.first, NexusRenderingEnvironment.neutral);
    expect(values.last.lowPowerMode, isTrue);
    expect(values.last.reduceTransparency, isTrue);
    expect(values.last.thermalState, NexusThermalState.critical);
  });

  test(
    'malformed events are ignored and future thermal values are safe',
    () async {
      final events = StreamController<Object?>();
      addTearDown(events.close);
      final source = NexusPlatformRenderingEnvironmentSource(
        events: events.stream,
        platform: TargetPlatform.iOS,
        isWeb: false,
      );

      final values = <NexusRenderingEnvironment>[];
      final subscription = source.changes.listen(values.add);
      addTearDown(subscription.cancel);
      events
        ..add(const <String, Object>{'lowPowerMode': true})
        ..add(const <String, Object>{
          'lowPowerMode': false,
          'reduceTransparency': false,
          'thermalState': 1.5,
        })
        ..add(const <String, Object>{
          'lowPowerMode': false,
          'reduceTransparency': false,
          'thermalState': 'unknown',
        });
      await Future<void>.delayed(Duration.zero);

      expect(values, hasLength(1));
      expect(values.single.thermalState, NexusThermalState.serious);
    },
  );

  test(
    'non-iOS source emits a neutral fallback without native events',
    () async {
      const source = NexusPlatformRenderingEnvironmentSource(
        platform: TargetPlatform.android,
        isWeb: false,
      );

      expect(await source.changes.single, NexusRenderingEnvironment.neutral);
    },
  );

  testWidgets('host applies updates and cancels its source subscription', (
    tester,
  ) async {
    var listens = 0;
    var cancels = 0;
    final events = StreamController<Object?>.broadcast(
      onListen: () => listens++,
      onCancel: () => cancels++,
    );
    addTearDown(events.close);
    final controller = NexusSystemController();
    addTearDown(controller.dispose);
    final source = NexusPlatformRenderingEnvironmentSource(
      events: events.stream,
      platform: TargetPlatform.iOS,
      isWeb: false,
    );
    NexusGlassEnvironmentData? glass;

    await tester.pumpWidget(
      MaterialApp(
        home: NexusSystemHost(
          controller: controller,
          renderingEnvironmentSource: source,
          child: Builder(
            builder: (context) {
              glass = NexusGlassEnvironment.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(listens, 1);

    events.add(const <String, Object>{
      'lowPowerMode': true,
      'reduceTransparency': false,
      'thermalState': 'fair',
    });
    await tester.pump();
    await tester.pump();
    expect(controller.glassBudget.quality, NexusGlassQuality.simplified);
    expect(glass?.lowPowerMode, isTrue);

    events.add(const <String, Object>{
      'lowPowerMode': false,
      'reduceTransparency': true,
      'thermalState': 'nominal',
    });
    await tester.pump();
    await tester.pump();
    expect(controller.glassBudget.quality, NexusGlassQuality.solid);
    expect(glass?.reduceTransparency, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(cancels, 1);
  });
}
