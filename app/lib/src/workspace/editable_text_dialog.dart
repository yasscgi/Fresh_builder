import 'package:flutter/material.dart';
import 'editable_text_geometry.dart';

Future<EditableTextStyle?> showEditableTextDialog(BuildContext context,{required String title,required EditableTextTemplate template,required EditableTextStyle initial}) =>
    showDialog<EditableTextStyle>(context:context,builder:(_)=>_EditableTextDialog(title:title,template:template,initial:initial));

class _EditableTextDialog extends StatefulWidget {
  const _EditableTextDialog({required this.title,required this.template,required this.initial});
  final String title;
  final EditableTextTemplate template;
  final EditableTextStyle initial;
  @override
  State<_EditableTextDialog> createState()=>_EditableTextDialogState();
}
class _EditableTextDialogState extends State<_EditableTextDialog> {
  late EditableTextStyle _style;
  late final TextEditingController _text;
  String? _error;
  EditableTextTemplate get t=>widget.template;
  @override
  void initState(){super.initState();_style=t.resolve(widget.initial);_text=TextEditingController(text:_style.value);}
  @override
  void dispose(){_text.dispose();super.dispose();}
  void _change({String? font,double? letter,double? word,double? size,double? extrude}) {
    setState((){
      _style=EditableTextStyle(value:_text.text,font:font??_style.font,letter:letter??_style.letter,word:word??_style.word,size:size??_style.size,extrude:extrude??_style.extrude);
      _error=null;
    });
  }
  void _apply(){
    try {
      final s=t.resolve(EditableTextStyle(value:_text.text,font:_style.font,letter:_style.letter,word:_style.word,size:_style.size,extrude:_style.extrude));
      t.build(s);
      Navigator.pop(context,s);
    } catch(e){setState(()=>_error=e.toString());}
  }
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> onChanged,String display) {
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Expanded(child:Text(label,style:const TextStyle(fontWeight:FontWeight.w700))),Text(display)]),
      Slider(value:value.clamp(min,max).toDouble(),min:min,max:max==min?min+.001:max,onChanged:max>min?onChanged:null),
    ]);
  }
  @override
  Widget build(BuildContext context)=>AlertDialog(
    alignment:Alignment.centerRight,title:Text(widget.title),
    content:SizedBox(width:330,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Text('Personalize text',style:TextStyle(fontWeight:FontWeight.bold)),
      const SizedBox(height:8),
      TextField(controller:_text,maxLength:t.maxLength,maxLines:1,onChanged:(_)=>_change(),decoration:const InputDecoration(border:OutlineInputBorder(),labelText:'Name')),
      const SizedBox(height:8),
      DropdownButtonFormField<String>(key:ValueKey(_style.font),initialValue:_style.font,decoration:const InputDecoration(labelText:'Font',border:OutlineInputBorder()),items:t.fontNames.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))).toList(),onChanged:(v)=>_change(font:v),isExpanded:true),
      const SizedBox(height:16),
      _slider('Letter spacing',_style.letter,t.letterMin,t.letterMax,(v)=>_change(letter:v),'${_style.letter.toStringAsFixed(2)} mm'),
      _slider('Word spacing',_style.word,0,t.wordMax,(v)=>_change(word:v),'${_style.word.toStringAsFixed(2)} mm'),
      _slider('Text size',_style.size,t.sizeMin,t.sizeMax,(v)=>_change(size:v),'${(_style.size*100).round()}%'),
      _slider('Extrusion depth',_style.extrude,t.extrudeMin,t.extrudeMax,(v)=>_change(extrude:v),'${_style.extrude.toStringAsFixed(2)}×'),
      const Text('The Blender-authored path and placement remain fixed. Apply to update the printable model.'),
      if(_error!=null) Padding(padding:const EdgeInsets.only(top:12),child:Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error))),
    ]))),
    actions:[
      TextButton(onPressed:(){_text.text=t.defaultText;setState((){_style=t.resolve(EditableTextStyle(value:t.defaultText));_error=null;});},child:const Text('Reset')),
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:_apply,child:const Text('Apply text')),
    ],
  );
}
