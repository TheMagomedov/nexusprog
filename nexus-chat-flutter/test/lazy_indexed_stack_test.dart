import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/widgets/lazy_indexed_stack.dart';

void main() {
  testWidgets('builds only selected tab and retains visited tabs', (
    tester,
  ) async {
    var index = 1;
    final buildCounts = <int>[0, 0, 0];
    late StateSetter setHostState;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return LazyIndexedStack(
              index: index,
              builders: List<WidgetBuilder>.generate(
                3,
                (tab) => (_) {
                  buildCounts[tab] += 1;
                  return Text('tab-$tab');
                },
              ),
            );
          },
        ),
      ),
    );

    expect(buildCounts, <int>[0, 1, 0]);
    expect(find.text('tab-1'), findsOneWidget);

    setHostState(() => index = 2);
    await tester.pump();
    expect(buildCounts, <int>[0, 1, 1]);

    setHostState(() => index = 1);
    await tester.pump();
    expect(buildCounts, <int>[0, 1, 1]);
  });
}
