import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/nexus_system/glass_rendering_budget.dart';

void main() {
  test('allows one large glass sheet and groups nearby controls', () {
    final budget = GlassRenderingBudget(maxControls: 2);
    final sheet = budget.acquire(id: 'sheet-a', largeSheet: true);
    final secondSheet = budget.acquire(id: 'sheet-b', largeSheet: true);
    final firstControl = budget.acquire(id: 'like', containerId: 'viewer-bar');
    final secondControl = budget.acquire(
      id: 'share',
      containerId: 'viewer-bar',
    );
    final independent = budget.acquire(id: 'close');
    final overflow = budget.acquire(id: 'more');

    expect(sheet.granted, isTrue);
    expect(secondSheet.granted, isFalse);
    expect(firstControl.granted, isTrue);
    expect(secondControl.granted, isTrue);
    expect(independent.granted, isTrue);
    expect(overflow.granted, isFalse);
    expect(budget.snapshot.controls, 2);
  });

  test('environment deterministically reduces glass quality', () {
    final budget = GlassRenderingBudget();
    expect(budget.quality, NexusGlassQuality.dynamic);

    budget.updateEnvironment(lowPowerMode: true);
    expect(budget.quality, NexusGlassQuality.simplified);

    budget.updateEnvironment(reduceTransparency: true);
    expect(budget.quality, NexusGlassQuality.solid);
  });
}
