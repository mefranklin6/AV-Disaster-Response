// ScreenBody: one level 1 heading, a lazy list by default, and an eager
// scroll view for pages whose sections keep themselves alive.

import 'package:av_disaster_response/ui/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/ui_helpers.dart';

/// A section that keeps itself alive, with one button.
class _KeptSection extends StatefulWidget {
  const _KeptSection(this.n);

  final int n;

  @override
  State<_KeptSection> createState() => _KeptSectionState();
}

class _KeptSectionState extends State<_KeptSection>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return SizedBox(
      height: 300,
      child: Align(
        alignment: AlignmentDirectional.topStart,
        child: OutlinedButton(
          onPressed: () {},
          child: Text('Action ${widget.n}'),
        ),
      ),
    );
  }
}

Widget _body({required bool lazy}) => themed(
  ScreenBody(
    title: 'Incident',
    lazy: lazy,
    actions: [OutlinedButton(onPressed: () {}, child: const Text('Declare'))],
    children: [for (var n = 1; n <= 8; n++) _KeptSection(n)],
  ),
  scroll: false,
);

void main() {
  testWidgets('the default is a lazy list', (tester) async {
    setSize(tester, const Size(800, 600));
    await tester.pumpWidget(_body(lazy: true));
    expect(find.byType(ListView), findsOneWidget);
    // The last section is far below the window and was never built.
    expect(find.text('Action 8', skipOffstage: false), findsNothing);
    expect(find.widgetWithText(Heading, 'Incident'), findsOneWidget);
  });

  testWidgets('lazy: false builds every section and Tab reaches them all', (
    tester,
  ) async {
    setSize(tester, const Size(800, 600));
    await tester.pumpWidget(_body(lazy: false));
    expect(find.byType(ListView), findsNothing);
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(find.text('Action 8', skipOffstage: false), findsOneWidget);
    expect(tester.widget<Heading>(find.byType(Heading)).level, 1);

    // Declare, then every section's button, in order, with no exception.
    final reached = <String>[];
    for (var i = 0; i < 9; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final focused = FocusManager.instance.primaryFocus!.context!;
      final text = find
          .descendant(
            of: find.byWidget(focused.widget),
            matching: find.byType(Text),
          )
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .first;
      reached.add(text!);
    }
    expect(reached, ['Declare', for (var n = 1; n <= 8; n++) 'Action $n']);
    expect(tester.takeException(), isNull);
    // The last one was scrolled into view.
    expect(find.text('Action 8').hitTestable(), findsOneWidget);
  });
}
