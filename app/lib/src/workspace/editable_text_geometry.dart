import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import '../cloud/builder_cloud_models.dart';

typedef TextVec = List<double>;
double _number(Object? v) {
  if(v is! num || !v.isFinite) throw const FormatException('Invalid numeric text template value');
  return v.toDouble();
}
List<double> _numbers(Object? v) {
  if(v is! List) throw const FormatException('Invalid text geometry');
  return v.map(_number).toList();
}
TextVec _vec(Object? v) {
  final n=_numbers(v);
  if(n.length!=3) throw const FormatException('Expected a three-dimensional vector');
  return n;
}
TextVec _sub(TextVec a,TextVec b)=>List.generate(3,(i)=>a[i]-b[i]);
double _length(TextVec a)=>math.sqrt(a.fold<double>(0,(s,v)=>s+v*v));
TextVec _unit(TextVec a) {
  final l=_length(a);
  if(l<1e-10) throw const FormatException('Invalid text path direction');
  return a.map((v)=>v/l).toList();
}
TextVec _cross(TextVec a,TextVec b)=>[a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]];
TextVec _lerp(TextVec a,TextVec b,double t)=>List.generate(3,(i)=>a[i]+(b[i]-a[i])*t);
class EditableTextStyle {
  const EditableTextStyle({required this.value,this.font='original',this.letter=0,this.word=0,this.size=1,this.extrude=1});
  final String value,font;
  final double letter,word,size,extrude;
  JsonMap toJson()=>{'value':value,'curveFont':font,'letterSpacingMm':letter,'wordSpacingMm':word,'sizeScale':size,'extrudeScale':extrude};
  factory EditableTextStyle.fromJson(JsonMap j,String fallback)=>EditableTextStyle(value:j['value']?.toString()??fallback,font:j['curveFont']?.toString()??'original',letter:_number(j['letterSpacingMm']??0),word:_number(j['wordSpacingMm']??0),size:_number(j['sizeScale']??1),extrude:_number(j['extrudeScale']??1));
}
class EditableTextMesh {
  const EditableTextMesh(this.positions,this.indices);
  final List<double> positions;
  final List<int> indices;
  factory EditableTextMesh.parse(JsonMap j,{bool allowEmpty=false}) {
    final p=_numbers(j['vertices']);
    final raw=j['triangles'];
    if(raw is! List || p.length%3!=0 || raw.length%3!=0 || p.length>750000 || raw.length>p.length*12 ||
      (!allowEmpty&&(p.isEmpty||raw.isEmpty))) throw const FormatException('Invalid text triangle mesh');
    final ids=<int>[];
    for(final v in raw) {
      if(v is! num || !v.isFinite || v!=v.toInt() || v<0 || v>=p.length~/3) throw const FormatException('Invalid text triangle index');
      ids.add(v.toInt());
    }
    if(p.any((v)=>v.abs()>20)) throw const FormatException('Text geometry exceeds bounds');
    return EditableTextMesh(p,ids);
  }
}
class _Glyph {
  _Glyph(JsonMap raw):mesh=EditableTextMesh.parse(raw,allowEmpty:true),advance=_number(raw['advance']) {
    if(advance<0||advance>1) throw const FormatException('Invalid glyph advance');
  }
  final EditableTextMesh mesh;
  final double advance;
}

/// Native port of the web fixed-path geometry. No source font files or
/// arbitrary curve refitting are needed for uploaded Blender glyphs.
class EditableTextTemplate {
  EditableTextTemplate(Object? raw):data=jsonMap(raw) {
    if(data['format']!='freshstl_curve_text_v1'||data['testerOnly']!=true) throw const FormatException('Unsupported editable text template');
    final max=_number(data['maxLength']);
    if(max<1||max>64||max!=max.toInt()) throw const FormatException('Invalid text length limit');
    if(data['defaultText'] is! String) throw const FormatException('Missing default text');
    final points=data['points'];
    if(points is! List||points.length<2||points.length>4096) throw const FormatException('Invalid text path');
    for(final rawPoint in points) {
      final p=_vec(rawPoint);
      if(p.any((v)=>v.abs()>20)) throw const FormatException('Path outside safe bounds');
      if(_points.isEmpty){_points.add(p);_distances.add(0);}
      else {
        final d=_length(_sub(p,_points.last));
        if(d>1e-10){_points.add(p);_distances.add(_distances.last+d);}
      }
    }
    if(_points.length<2||_distances.last<1e-5) throw const FormatException('Text path is too short');
    final rawNormal=_vec(data['planeNormal']);
    final magnitude=_length(rawNormal);
    if(magnitude*magnitude<.5||magnitude*magnitude>2) throw const FormatException('Invalid text plane normal');
    _normal=_unit(rawNormal);
    _fonts['original']=_parseFont(data['glyphs']);
    final options=data['fontOptions']??[];
    if(options is! List||options.length>5) throw const FormatException('Invalid authored fonts');
    for(final option in options) {
      final f=jsonMap(option);final key=f['key'];
      if(key is! String||key.isEmpty||_fonts.containsKey(key)) throw const FormatException('Invalid font key');
      _fonts[key]=_parseFont(f['glyphs']);fontNames[key]=f['name']?.toString()??key;
    }
    if(data['bakedDefault']!=null) {_baked=EditableTextMesh.parse(jsonMap(data['bakedDefault']));_vertexBudget+=_baked!.positions.length~/3;if(_vertexBudget>250000)throw const FormatException('Text exceeds geometry budget');}
    final warp=jsonMap(data['modifierWarp']);
    if(warp.isNotEmpty) {
      final samples=warp['samples'];
      if(!['POS_X','NEG_X'].contains(warp['axis'])||samples is! List||samples.length<2||samples.length>4096||_baked==null) throw const FormatException('Invalid curve modifier');
      for(final raw in samples) {
        final s=jsonMap(raw);final x=_number(s['x']);
        if(_warp.isNotEmpty && x<=_warp.last.x) throw const FormatException('Unordered curve modifier samples');
        _warp.add((x:x,origin:_vec(s['origin']),up:_vec(s['up']),depth:_vec(s['depth'])));
      }
    } else {
      for(var i=1;i<_points.length;i++) {
        final d=_unit(_sub(_points[i],_points[i-1]));
        if((d[0]*_normal[0]+d[1]*_normal[1]+d[2]*_normal[2]).abs()>.025) throw const FormatException('Path leaves authored text plane');
      }
    }
    if(!_fonts['original']!.keys.toSet().containsAll(defaultText.runes.map(String.fromCharCode))) throw const FormatException('Default text has missing glyphs');
  }
  final JsonMap data;
  final _points=<TextVec>[],_distances=<double>[];
  late final TextVec _normal;
  final _fonts=<String,Map<String,_Glyph>>{};
  final fontNames=<String,String>{'original':'Original (Blender)'};
  final _warp=<({double x,TextVec origin,TextVec up,TextVec depth})>[];
  EditableTextMesh? _baked;
  int _vertexBudget=0;
  String get defaultText=>data['defaultText'] as String;
  int get maxLength=>(data['maxLength'] as num).toInt();
  JsonMap get controls=>jsonMap(data['controls']);
  Map<String,_Glyph> _parseFont(Object? raw) {
    final result=<String,_Glyph>{};
    final entries=jsonMap(raw);
    if(entries.isEmpty||entries.length>128) throw const FormatException('Invalid glyph count');
    for(final entry in entries.entries) {
      final g=_Glyph(jsonMap(entry.value));
      _vertexBudget+=g.mesh.positions.length~/3;
      if(_vertexBudget>250000||entry.key.runes.length!=1||(g.mesh.positions.isEmpty&&entry.key!=' ')) throw const FormatException('Invalid or overly detailed glyph font');
      result[entry.key]=g;
    }
    return result;
  }
  double bound(String key,double fallback,double lo,double hi) {
    final v=controls[key];return v is num && v.isFinite?v.toDouble().clamp(lo,hi).toDouble():fallback;
  }
  double get letterMin=>bound('letterSpacingMinMm',-.6,-.6,1.5);
  double get letterMax=>bound('letterSpacingMaxMm',.6,letterMin,1.5).clamp(letterMin,1.5).toDouble();
  double get wordMax=>bound('wordSpacingMaxMm',1.5,0,3);
  double get sizeMin=>bound('sizeMinScale',.85,.8,1.25);
  double get sizeMax=>bound('sizeMaxScale',1.15,sizeMin,1.25).clamp(sizeMin,1.25).toDouble();
  double get extrudeMin=>bound('extrudeMinScale',.25,.25,3);
  double get extrudeMax=>bound('extrudeMaxScale',3,extrudeMin,3).clamp(extrudeMin,3).toDouble();
  EditableTextStyle resolve(EditableTextStyle s)=>EditableTextStyle(value:s.value,font:_fonts.containsKey(s.font)?s.font:'original',letter:s.letter.clamp(letterMin,letterMax).toDouble(),word:s.word.clamp(0,wordMax).toDouble(),size:s.size.clamp(sizeMin,sizeMax).toDouble(),extrude:s.extrude.clamp(extrudeMin,extrudeMax).toDouble());
  EditableTextMesh build(EditableTextStyle input) {
    final s=resolve(input);
    final chars=s.value.runes.map(String.fromCharCode).toList();
    if(s.value.trim().isEmpty||chars.length>maxLength) throw FormatException('Enter a name of 1–$maxLength characters.');
    final font=_fonts[s.font]!;
    double advance=0,min=double.infinity,max=-double.infinity;
    for(var i=0;i<chars.length;i++) {
      final g=font[chars[i]];
      if(g==null) throw FormatException('This font does not support: ${chars[i]}');
      for(var j=0;j<g.mesh.positions.length;j+=3) {
        final x=advance+g.mesh.positions[j]*s.size;min=math.min(min,x);max=math.max(max,x);
      }
      advance+=g.advance*s.size+(chars[i]==' '?s.word/1000:0)+(i+1<chars.length?s.letter/1000:0);
    }
    if(_baked!=null&&s.value==defaultText&&s.font=='original'&&s.letter==0&&s.word==0&&s.size==1&&s.extrude==1) return _baked!;
    final length=_warp.isEmpty?_distances.last:0.0;
    final alignment=jsonMap(data['textAlignment']);
    final start=switch(alignment['horizontal']){'LEFT'=>0.0,'RIGHT'=>length-advance,_=>(length-advance)/2};
    if(_warp.isEmpty?(advance>length*.98||start+min< -1e-9||start+max>length+1e-9):(start+min<_warp.first.x||start+max>_warp.last.x)) throw const FormatException('Name cannot fit on the fixed Blender text path.');
    final offset=_number(alignment['offsetY']??0);
    final positions=<double>[],indices=<int>[];
    var cursor=start;
    for(var i=0;i<chars.length;i++) {
      final g=font[chars[i]]!;final base=positions.length~/3;
      for(var j=0;j<g.mesh.positions.length;j+=3) {
        final p=g.mesh.positions;final x=cursor+p[j]*s.size,y=p[j+1]*s.size+offset,z=p[j+2]*s.size*s.extrude;
        if(_warp.isNotEmpty) {
          final n=_segment(_warp.length,(i)=>_warp[i].x,x);
          final a=_warp[n-1],b=_warp[n];
          final t=((x-a.x)/(b.x-a.x)).clamp(0,1).toDouble();
          final o=_lerp(a.origin,b.origin,t),u=_lerp(a.up,b.up,t),d=_lerp(a.depth,b.depth,t);
          positions.addAll(List.generate(3,(k)=>o[k]+u[k]*y+d[k]*z));
        } else {
          final n=_segment(_points.length,(i)=>_distances[i],x);
          final t=((x-_distances[n-1])/(_distances[n]-_distances[n-1])).clamp(0,1).toDouble();
          final o=_lerp(_points[n-1],_points[n],t),tangent=_unit(_sub(_points[n],_points[n-1])),up=_unit(_cross(_normal,tangent));
          positions.addAll(List.generate(3,(k)=>o[k]+up[k]*y+_normal[k]*z));
        }
      }
      if(positions.length>750000) throw const FormatException('Text exceeds geometry budget');
      indices.addAll(g.mesh.indices.map((v)=>base+v));
      cursor+=g.advance*s.size+(chars[i]==' '?s.word/1000:0)+(i+1<chars.length?s.letter/1000:0);
    }
    if(indices.isEmpty||positions.any((v)=>!v.isFinite||v.abs()>20)) throw const FormatException('No valid printable text geometry');
    return EditableTextMesh(positions,indices);
  }
  int _segment(int count,double Function(int) at,double x) {
    int low=1,high=count-1;
    while(low<high){final mid=(low+high)~/2;if(at(mid)<x){low=mid+1;}else{high=mid;}}
    return low;
  }
  int get color {
    final hex=(data['color']??'#cccccc').toString().replaceFirst('#','');
    return hex.length==6?int.tryParse(hex,radix:16)??0xcccccc:0xcccccc;
  }
}

/// GLB is only an internal transport to the existing native mesh importer.
/// It preserves indexed geometry, meter units and a solid text material.
Uint8List encodeEditableTextGlb(EditableTextMesh mesh,int rgb) {
  final p=mesh.positions,indices=mesh.indices;
  final binary=ByteData(p.length*4+indices.length*4);
  final min=[double.infinity,double.infinity,double.infinity],max=[-double.infinity,-double.infinity,-double.infinity];
  for(var i=0;i<p.length;i++){binary.setFloat32(i*4,p[i],Endian.little);min[i%3]=math.min(min[i%3],p[i]);max[i%3]=math.max(max[i%3],p[i]);}
  for(var i=0;i<indices.length;i++){binary.setUint32((p.length+i)*4,indices[i],Endian.little);}
  double channel(int shift){final s=((rgb>>shift)&255)/255;return s<=.04045?s/12.92:math.pow((s+.055)/1.055,2.4).toDouble();}
  final doc={'asset':{'version':'2.0'},'scene':0,'scenes':[{'nodes':[0]}],'nodes':[{'mesh':0}],
    'meshes':[{'name':'Editable Text','primitives':[{'attributes':{'POSITION':0},'indices':1,'material':0}]}],
    'materials':[{'name':'Text','pbrMetallicRoughness':{'baseColorFactor':[channel(16),channel(8),channel(0),1],'metallicFactor':0,'roughnessFactor':.8}}],
    'buffers':[{'byteLength':binary.lengthInBytes}],
    'bufferViews':[{'buffer':0,'byteOffset':0,'byteLength':p.length*4,'target':34962},{'buffer':0,'byteOffset':p.length*4,'byteLength':indices.length*4,'target':34963}],
    'accessors':[{'bufferView':0,'componentType':5126,'count':p.length~/3,'type':'VEC3','min':min,'max':max},{'bufferView':1,'componentType':5125,'count':indices.length,'type':'SCALAR'}]};
  final json=utf8.encode(jsonEncode(doc)),padded=(json.length+3)&~3;
  final out=ByteData(12+8+padded+8+binary.lengthInBytes);
  out.setUint32(0,0x46546c67,Endian.little);out.setUint32(4,2,Endian.little);out.setUint32(8,out.lengthInBytes,Endian.little);
  out.setUint32(12,padded,Endian.little);out.setUint32(16,0x4e4f534a,Endian.little);
  final bytes=out.buffer.asUint8List();bytes.fillRange(20,20+padded,32);bytes.setRange(20,20+json.length,json);
  final offset=20+padded;out.setUint32(offset,binary.lengthInBytes,Endian.little);out.setUint32(offset+4,0x004e4942,Endian.little);
  bytes.setRange(offset+8,bytes.length,binary.buffer.asUint8List());return bytes;
}
