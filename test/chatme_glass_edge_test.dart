import 'package:chatme/core/theme/chatme_colors.dart';
import 'package:chatme/widgets/chatme_glass_edge.dart';
import 'package:flutter/material.dart';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const radius = BorderRadius.all(Radius.circular(20));

  Widget host({VoidCallback? onTap}) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: ChatmeGlassEdge(
              borderRadius: radius,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: const SizedBox(
                  key: ValueKey('content'),
                  width: 200,
                  height: 60,
                ),
              ),
            ),
          ),
        ),
      );

  testWidgets('it keeps the size of its child', (tester) async {
    await tester.pumpWidget(host());

    expect(tester.getSize(find.byType(ChatmeGlassEdge)), const Size(200, 60));
    expect(tester.getSize(find.byKey(ChatmeGlassEdge.rimKey)), const Size(200, 60));
  });

  testWidgets('the rim never blocks taps on the content', (tester) async {
    var taps = 0;
    await tester.pumpWidget(host(onTap: () => taps++));

    await tester.tap(find.byKey(const ValueKey('content')));

    expect(taps, 1);
    expect(
      find.ancestor(
        of: find.byKey(ChatmeGlassEdge.rimKey),
        matching: find.byType(IgnorePointer),
      ),
      findsWidgets,
    );
  });

  testWidgets('it paints a thin border and a faint top highlight',
      (tester) async {
    await tester.pumpWidget(host());

    final rim = tester.renderObject(find.byKey(ChatmeGlassEdge.rimKey));
    expect(
      rim,
      paints
        ..rrect(
          style: PaintingStyle.stroke,
          strokeWidth:
          Float32List.fromList([ChatmeGlassEdge.hairlineWidth]).first,
        )
        ..path(color: ChatmeColors.glassHighlight),
    );
  });

  test('the edge colors stay subtle and the border stays thin', () {
    expect(ChatmeColors.glassEdgeTop.a, greaterThan(ChatmeColors.glassEdgeBottom.a));
    expect(ChatmeColors.glassEdgeTop.a, lessThan(0.25));
    expect(ChatmeColors.glassHighlight.a, lessThan(0.15));
    expect(ChatmeGlassEdge.hairlineWidth, 0.4);
    expect(ChatmeGlassEdge.highlightHeight, 0.6);
  });
}
