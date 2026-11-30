import 'package:flutter/material.dart';
import 'editable_text_geometry.dart';
import 'builder_3d_icon.dart';

/// A non-modal inspector. The draft remains local until Apply, so an invalid
/// name never removes the existing printable mesh or changes the rig.
class EditableTextPanel extends StatefulWidget {
  const EditableTextPanel({super.key,required this.title,required this.template,
    required this.initial,required this.onApply,this.enabled=true,this.equipped=true});
  final String title;
  final EditableTextTemplate template;
  final EditableTextStyle initial;
  final Future<void> Function(EditableTextStyle) onApply;
  final bool enabled,equipped;
  @override
  State<EditableTextPanel> createState()=>_EditableTextPanelState();
}
class _EditableTextPanelState extends State<EditableTextPanel> {
  late EditableTextStyle _style;
  late final TextEditingController _text;
  bool _applying=false;
  String? _error;
  EditableTextTemplate get t=>widget.template;
  bool get _enabled=>widget.enabled&&!_applying;
  bool get _dirty=>_style.value!=widget.initial.value||_style.font!=widget.initial.font||
    _style.letter!=widget.initial.letter||_style.word!=widget.initial.word||
    _style.size!=widget.initial.size||_style.extrude!=widget.initial.extrude;
  @override
  void initState(){super.initState();_style=t.resolve(widget.initial);_text=TextEditingController(text:_style.value);}
  @override
  void didUpdateWidget(covariant EditableTextPanel oldWidget){
    super.didUpdateWidget(oldWidget);
    if(oldWidget.initial.toJson().toString()!=widget.initial.toJson().toString() && !_applying){
      _style=t.resolve(widget.initial);_text.text=_style.value;_error=null;
    }
  }
  @override
  void dispose(){_text.dispose();super.dispose();}
  void _change({String? font,double? letter,double? word,double? size,double? extrude}) {
    setState((){
      _style=EditableTextStyle(value:_text.text,font:font??_style.font,letter:letter??_style.letter,word:word??_style.word,size:size??_style.size,extrude:extrude??_style.extrude);
      _error=null;
    });
  }
  void _resetDraft(EditableTextStyle value){
    _text.text=value.value;
    setState((){_style=t.resolve(value);_error=null;});
  }
  Future<void> _apply() async {
    if(!_enabled)return;
    final s=t.resolve(_style);
    setState((){_applying=true;_error=null;});
    try {
      // The owning workspace validates and builds the actual mesh once.
      await widget.onApply(s);
      if(mounted)setState(()=>_style=s);
    }catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_applying=false);}
  }
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> onChanged,String display) {
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Expanded(child:Text(label,style:const TextStyle(fontSize:12,fontWeight:FontWeight.w700))),Text(display,style:const TextStyle(fontSize:11))]),
      Slider(value:value.clamp(min,max).toDouble(),min:min,max:max==min?min+.001:max,onChanged:_enabled&&max>min?onChanged:null),
    ]);
  }
  @override
  Widget build(BuildContext context){
    final colors=Theme.of(context).colorScheme;
    return Container(
      padding:const EdgeInsets.all(14),
      decoration:BoxDecoration(
        gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,
          colors:Theme.of(context).brightness==Brightness.light?const[Color(0xffffffff),Color(0xfff7f6ff)]:[colors.surface,colors.surfaceContainerLowest]),
        borderRadius:BorderRadius.circular(21),border:Border.all(color:colors.primary.withValues(alpha:.18)),
        boxShadow:[BoxShadow(color:colors.primary.withValues(alpha:.07),blurRadius:22)]),
      child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Row(children:[
          const Builder3DIcon('text',size:34,fallback:Icons.text_fields_rounded),
          const SizedBox(width:9),
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            const Text('Text settings',style:TextStyle(fontSize:19,fontWeight:FontWeight.w900)),
            Text(widget.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:11,color:colors.onSurfaceVariant)),
          ])),
        ]),
        const SizedBox(height:14),
        TextField(key:const ValueKey('text-name-input'),controller:_text,enabled:_enabled,maxLength:t.maxLength,maxLines:1,onChanged:(_)=>_change(),
          onSubmitted:(_)=>_apply(),decoration:const InputDecoration(isDense:true,border:OutlineInputBorder(),labelText:'Personalize name')),
        const SizedBox(height:8),
        DropdownButtonFormField<String>(key:ValueKey(_style.font),initialValue:_style.font,decoration:const InputDecoration(isDense:true,labelText:'Font',border:OutlineInputBorder()),
          items:t.fontNames.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))).toList(),onChanged:_enabled?(v)=>_change(font:v):null,isExpanded:true),
        const SizedBox(height:10),
        if(_error!=null) Padding(padding:const EdgeInsets.only(bottom:10),child:Text(_error!,style:TextStyle(color:colors.error,fontSize:12))),
        if(!widget.equipped||_dirty) Padding(padding:const EdgeInsets.only(bottom:8),child:Text(!widget.equipped?'Apply to equip this text variation.':'Unapplied text changes',style:TextStyle(fontSize:11,color:colors.primary))),
        FilledButton.icon(key:const ValueKey('apply-text'),onPressed:_enabled?()=>_apply():null,
          icon:_applying?const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.check_rounded,size:18),
          label:Text(_applying?'Applying…':'Apply text')),
        const SizedBox(height:16),
        _slider('Letter spacing',_style.letter,t.letterMin,t.letterMax,(v)=>_change(letter:v),'${_style.letter.toStringAsFixed(2)} mm'),
        _slider('Word spacing',_style.word,0,t.wordMax,(v)=>_change(word:v),'${_style.word.toStringAsFixed(2)} mm'),
        _slider('Text size',_style.size,t.sizeMin,t.sizeMax,(v)=>_change(size:v),'${(_style.size*100).round()}%'),
        _slider('Extrusion depth',_style.extrude,t.extrudeMin,t.extrudeMax,(v)=>_change(extrude:v),'${_style.extrude.toStringAsFixed(2)}×'),
        Row(children:[Icon(Icons.lock_outline_rounded,size:15,color:colors.onSurfaceVariant),const SizedBox(width:6),
          Expanded(child:Text('Designer-authored path & placement',style:TextStyle(fontSize:10,color:colors.onSurfaceVariant)))]),
        const SizedBox(height:10),
        // Wrap instead of forcing two Material buttons into a narrow row.
        Wrap(alignment:WrapAlignment.spaceBetween,spacing:4,runSpacing:0,children:[
          TextButton(onPressed:_enabled?()=>_resetDraft(EditableTextStyle(value:t.defaultText)):null,child:const Text('Reset')),
          TextButton(onPressed:_enabled?()=>_resetDraft(widget.initial):null,child:const Text('Discard edits')),
        ]),
      ]),
    );
  }
}
