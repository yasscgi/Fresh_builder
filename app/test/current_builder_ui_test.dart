import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fresh_builder/src/workspace/builder_3d_icon.dart';
import 'package:fresh_builder/src/workspace/current_builder_ui.dart';

void main() {
  test('web atlas category mappings', () {
    expect(Builder3DIcon.names.length, 24);
    expect(Builder3DIcon.categoryName('BaseCharacter'), 'base-character');
    expect(Builder3DIcon.categoryName('Hats'), 'hats');
    expect(Builder3DIcon.categoryName('Ears'), 'ears');
    expect(Builder3DIcon.categoryName('Shoes'), '');
  });
  testWidgets('desktop category rail stays readable and switches categories', (tester) async {
    var selected = 0;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(body: StatefulBuilder(builder: (context, setState) =>
        CurrentBuilderCategoryRail(
          categories: const [(Icons.layers_rounded, 'Base'), (Icons.checkroom_rounded, 'Accessories')],
          selected: selected,
          onSelect: (index) => setState(() => selected = index),
        ),
      )),
    ));
    await tester.tap(find.text('Accessories'));
    await tester.pumpAndSettle();
    expect(selected, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile category navigator switches active category', (tester) async {
    var selected = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return Scaffold(
              body: CurrentBuilderMobileCategoryNav(
                categories: const [
                  (Icons.layers_rounded, 'Base'),
                  (Icons.checkroom_rounded, 'Hat'),
                  (Icons.accessibility_new_rounded, 'Pose'),
                ],
                selected: selected,
                onSelect: (index) => setState(() => selected = index),
              ),
            );
          },
        ),
      ),
    );

    await tester.tap(find.text('Hat'));
    await tester.pumpAndSettle();
    expect(selected, 1);
  });

  testWidgets('compact rig rail exposes IK FK and hand actions', (tester) async {
    var ik = false;
    var fk = false;
    var handOpen = true;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return CurrentBuilderRigRail(
                ikActive: ik,
                fkActive: fk,
                handOpen: handOpen,
                onIk: () => setState(() => ik = !ik),
                onFk: () => setState(() => fk = !fk),
                onOpenHand: () => setState(() => handOpen = true),
                onCloseHand: () => setState(() => handOpen = false),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('IK'));
    await tester.pump();
    expect(ik, isTrue);

    await tester.tap(find.text('Close'));
    await tester.pump();
    expect(handOpen, isFalse);
  });

  testWidgets('view controls emit semantic presets', (tester) async {
    CurrentBuilderViewPreset? preset;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CurrentBuilderViewControls(
            onView: (value) => preset = value,
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('orientation-cube')));
    await tester.pump();
    expect(preset, CurrentBuilderViewPreset.front);
  });
  testWidgets('cube uses the live camera orientation and drag never snaps', (tester) async {
    CurrentBuilderViewPreset? preset;
    var orbitX = 0.0;
    var orbitY = 0.0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child:
      CurrentBuilderViewControls(
        yaw: math.pi / 2, pitch: 0,
        onView: (value) => preset = value,
        onOrbit: (dx,dy) { orbitX += dx; orbitY += dy; },
      ),
    ))));
    final cube = find.byKey(const ValueKey('orientation-cube'));
    await tester.tap(cube);
    expect(preset, CurrentBuilderViewPreset.right);
    preset = null;
    await tester.drag(cube, const Offset(32,18));
    await tester.pump();
    expect(orbitX, greaterThan(0));
    expect(orbitY, greaterThan(0));
    expect(preset, isNull);
  });

  testWidgets('camera actions form a single vertical list under the cube', (tester) async {
    var zoom=0.0;
    var pan=false;
    var fit=false;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Center(child:
      CurrentBuilderViewControls(onView:(_){},onZoom:(v)=>zoom+=v,
        onTogglePan:()=>pan=true,onFit:()=>fit=true)))));
    final cube=tester.getCenter(find.byKey(const ValueKey('orientation-cube')));
    var previous=cube;
    for(final name in ['zoom-in','zoom-out','pan','fit-view']) {
      final current=tester.getCenter(find.byKey(ValueKey('camera-action-$name')));
      expect(current.dx,closeTo(cube.dx,0.1));
      expect(current.dy,greaterThan(previous.dy));
      previous=current;
    }
    await tester.tap(find.byKey(const ValueKey('camera-action-zoom-in')));
    expect(zoom,1);
    await tester.tap(find.byKey(const ValueKey('camera-action-zoom-out')));
    expect(zoom,0);
    await tester.tap(find.byKey(const ValueKey('camera-action-pan')));
    expect(pan,isTrue);
    await tester.tap(find.byKey(const ValueKey('camera-action-fit-view')));
    expect(fit,isTrue);
    expect(tester.takeException(),isNull);
  });

}
