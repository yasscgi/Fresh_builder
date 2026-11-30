import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:fresh_builder/src/workspace/editable_text_geometry.dart';

Map<String,dynamic> sample({bool curve=false,bool baked=false,bool warp=false})=>{
  'format':'freshstl_curve_text_v1','testerOnly':true,
  'defaultText':'A','maxLength':6,'color':'#ff0000',
  'planeNormal':[0,0,1],
  'points':curve?[[0,0,0],[.1,0,0],[.1,.1,0]]:[[0,0,0],[.1,0,0]],
  'glyphs':{
    'A':{'vertices':[0,0,0,.01,0,0,0,.02,.002],'triangles':[0,1,2],'advance':.012},
    ' ':{'vertices':[],'triangles':[],'advance':.005},
  },
  if(baked||warp)'bakedDefault':{'vertices':[.03,0,0,.04,0,0,.03,.02,.002],'triangles':[0,1,2]},
  if(warp)'modifierWarp':{'axis':'POS_X','samples':[
    {'x':-.1,'origin':[-.1,0,0],'up':[0,1,0],'depth':[0,0,1]},
    {'x':.1,'origin':[.1,0,0],'up':[0,1,0],'depth':[0,0,1]},
  ]},
};

void main(){
  test('unchanged text preserves actual evaluated Blender default',(){
    final t=EditableTextTemplate(sample(baked:true));
    final m=t.build(const EditableTextStyle(value:'A'));
    expect(m.positions.first,.03);
    expect(m.indices,[0,1,2]);
  });
  test('edited straight text remains centered and changes extrusion',(){
    final t=EditableTextTemplate(sample());
    final m=t.build(const EditableTextStyle(value:'AA',extrude:2));
    expect(m.positions.length,18);
    expect(m.positions.first,closeTo(.038,1e-7));
    expect(m.positions[8],closeTo(.004,1e-7));
    expect(m.indices,[0,1,2,3,4,5]);
  });
  test('curve follows sampled path and changes local tangent',(){
    final t=EditableTextTemplate(sample(curve:true));
    final m=t.build(const EditableTextStyle(value:'AA'));
    expect(m.positions[0],closeTo(.088,1e-7));
    expect(m.positions[9],closeTo(.1,1e-7));
    expect(m.positions[12],closeTo(.1,1e-7));
    expect(m.positions[13],greaterThan(0));
  });
  test('modifier warp uses authored frame interpolation',(){
    final t=EditableTextTemplate(sample(warp:true));
    final m=t.build(const EditableTextStyle(value:'AA'));
    expect(m.positions[0],closeTo(-.012,1e-7));
    expect(m.positions[8],closeTo(.002,1e-7));
  });
  test('unsupported letters and invalid templates fail explicitly',(){
    final t=EditableTextTemplate(sample());
    expect(()=>t.build(const EditableTextStyle(value:'B')),throwsFormatException);
    expect(()=>EditableTextTemplate({...sample(),'testerOnly':false}),throwsFormatException);
  });
  test('GLB contains indexed triangles, meter positions and text material',(){
    final t=EditableTextTemplate(sample());
    final bytes=encodeEditableTextGlb(t.build(const EditableTextStyle(value:'A')),t.color);
    final b=ByteData.sublistView(bytes);
    expect(b.getUint32(0,Endian.little),0x46546c67);
    expect(b.getUint32(8,Endian.little),bytes.length);
    final len=b.getUint32(12,Endian.little);
    final doc=jsonDecode(utf8.decode(bytes.sublist(20,20+len)).trim()) as Map;
    expect(doc['accessors'][1]['count'],3);
    expect(doc['materials'][0]['pbrMetallicRoughness']['baseColorFactor'],[1.0,0.0,0.0,1]);
    expect(b.getUint32(20+len+4,Endian.little),0x004e4942);
  });
}
