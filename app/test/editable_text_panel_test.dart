import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fresh_builder/src/workspace/editable_text_geometry.dart';
import 'package:fresh_builder/src/workspace/editable_text_dialog.dart';
import 'editable_text_geometry_test.dart' show sample;

void main(){
  testWidgets('sidebar edits are applied only on explicit action', (tester) async {
    final template=EditableTextTemplate(sample());
    final applied=<EditableTextStyle>[];
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Align(alignment:Alignment.topRight,
      child:SizedBox(width:310,child:ListView(children:[
        EditableTextPanel(title:'Text 1',template:template,initial:const EditableTextStyle(value:'A'),
          onApply:(style)async{applied.add(style);}),
      ]))))));
    expect(find.text('Text settings'),findsOneWidget);
    expect(find.byType(AlertDialog),findsNothing);
    await tester.enterText(find.byKey(const ValueKey('text-name-input')),'AA');
    await tester.pump();
    expect(applied,isEmpty);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final apply=find.byKey(const ValueKey('apply-text'));
    await tester.ensureVisible(apply);
    await tester.pumpAndSettle();
    expect(apply.hitTestable(),findsOneWidget);
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(applied.map((style)=>style.value),['AA']);
    expect(tester.takeException(),isNull);
  });
  testWidgets('disabled sidebar cannot submit edits', (tester) async {
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:SingleChildScrollView(child:SizedBox(width:310,
      child:EditableTextPanel(title:'Text 1',template:EditableTextTemplate(sample()),
        initial:const EditableTextStyle(value:'A'),enabled:false,onApply:(_)async{fail('Disabled apply');}))))));
    final field=tester.widget<TextField>(find.byKey(const ValueKey('text-name-input')));
    expect(field.enabled,isFalse);
    final button=tester.widget<FilledButton>(find.byKey(const ValueKey('apply-text')));
    expect(button.onPressed,isNull);
    expect(tester.takeException(),isNull);
  });
  testWidgets('narrow sidebar fits and both secondary actions remain reachable', (tester) async {
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Align(alignment:Alignment.topRight,
      child:SizedBox(width:250,child:SingleChildScrollView(child:EditableTextPanel(
        title:'Text 1',template:EditableTextTemplate(sample()),
        initial:const EditableTextStyle(value:'A'),onApply:(_)async{})))))));
    await tester.pumpAndSettle();
    final reset=find.text('Reset');
    final discard=find.text('Discard edits');
    await tester.ensureVisible(discard);
    await tester.pumpAndSettle();
    expect(reset,findsOneWidget);
    expect(discard.hitTestable(),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

}
