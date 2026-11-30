import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';

import 'builder_workspace.dart';
import 'native_viewport_controller.dart';

class AssetViewportGizmo extends StatefulWidget {
  const AssetViewportGizmo({
    required this.workspace,
    required this.viewport,
    required this.sceneKey,
    required this.onChanged,
    required this.onGestureStart,
    required this.onGestureEnd,
    required this.onGestureCancel,
  });

  final BuilderWorkspaceController workspace;
  final NativeViewportController viewport;
  final String? sceneKey;
  final ValueChanged<NativeSceneTransform> onChanged;
  final VoidCallback onGestureStart;
  final VoidCallback onGestureEnd;
  final VoidCallback onGestureCancel;

  @override
  State<AssetViewportGizmo> createState() => AssetViewportGizmoState();
}

class AssetViewportGizmoState extends State<AssetViewportGizmo> {
  NativeSceneTransform? _base;
  _TransformHandle? _dragHandle;
  BuilderTool? _dragTool;
  double _dragPixels = 0, _metersPerPixel = 0;
  bool _scheduled = false;
  int? _pointer;

  @override
  void initState() {
    super.initState();
    widget.viewport.addListener(_scheduleProjection);
    widget.workspace.addListener(_scheduleProjection);
    _scheduleProjection();
  }

  @override
  void didUpdateWidget(covariant AssetViewportGizmo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewport != widget.viewport) {
      oldWidget.viewport.removeListener(_scheduleProjection);
      widget.viewport.addListener(_scheduleProjection);
    }
    if (oldWidget.workspace != widget.workspace) {
      oldWidget.workspace.removeListener(_scheduleProjection);
      widget.workspace.addListener(_scheduleProjection);
    }
    if (oldWidget.sceneKey != widget.sceneKey) {
      _base = null;
      _dragHandle = null;
      _pointer = null;
    }
    _scheduleProjection();
  }

  @override
  void dispose() {
    widget.viewport.removeListener(_scheduleProjection);
    widget.workspace.removeListener(_scheduleProjection);
    super.dispose();
  }

  void _scheduleProjection() {
    if (!mounted || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _start(_TransformHandle handle, Size size) {
    final key = widget.sceneKey;
    if (key == null || widget.workspace.busy || widget.workspace.navigationLocked) return;
    _base = widget.viewport.sceneTransform(key);
    _dragHandle = handle;
    _dragTool = widget.workspace.tool;
    _dragPixels = 0;
    final camera = widget.viewport.camera;
    if (camera != null) {
      final t = _base!;
      final cy = math.cos(camera.yaw), sy = math.sin(camera.yaw);
      final cp = math.cos(camera.pitch), sp = math.sin(camera.pitch);
      final depth = camera.distance -
          ((t.tx-camera.targetX)*sy*cp + (t.ty-camera.targetY)*sp + (t.tz-camera.targetZ)*cy*cp);
      _metersPerPixel = 2 * math.max(.01,depth) * math.tan(math.pi/8) / math.max(1,size.height);
    } else {
      _metersPerPixel = .001;
    }
    widget.onGestureStart();
  }

  void _update(Offset delta) {
    final base = _base, handle = _dragHandle;
    if (base == null || handle == null || widget.sceneKey == null) return;
    _dragPixels += delta.dx*handle.direction.dx + delta.dy*handle.direction.dy;
    final axis = handle.axis;
    switch (_dragTool) {
      case BuilderTool.move:
        final shift = _dragPixels * _metersPerPixel / math.max(.15,handle.foreshortening);
        widget.onChanged(base.copyWith(
          tx: base.tx + (axis == 0 ? shift : 0),
          ty: base.ty + (axis == 1 ? shift : 0),
          tz: base.tz + (axis == 2 ? shift : 0)));
        break;
      case BuilderTool.rotate:
        final angle = _dragPixels * .014;
        widget.onChanged(base.copyWith(
          rx: base.rx + (axis == 0 ? angle : 0),
          ry: base.ry + (axis == 1 ? angle : 0),
          rz: base.rz + (axis == 2 ? angle : 0)));
        break;
      case BuilderTool.scale:
        // The native print transform intentionally uses uniform scale.
        widget.onChanged(base.copyWith(scale:(base.scale*math.exp(_dragPixels*.012)).clamp(.05,8).toDouble()));
        break;
      default: break;
    }
    // Repaint the handle immediately from the requested transform, not the
    // last completed GPU readback.
    if (mounted) setState(() {});
  }

  void _finish({bool cancel = false}) {
    if (_base == null) return;
    _base = null; _dragHandle = null; _dragTool = null; _pointer = null;
    if (cancel) { widget.onGestureCancel(); } else { widget.onGestureEnd(); }
    _scheduleProjection();
  }

  @override
  Widget build(BuildContext context) {
    final camera = widget.viewport.camera;
    final tool = widget.workspace.tool;
    final key = widget.sceneKey;
    final transform = key == null ? null : widget.viewport.sceneTransform(key);
    final p = transform == null ? null : widget.viewport.projectWorldPointLocal(x:transform.tx,y:transform.ty,z:transform.tz);
    if (key == null || p == null || (!p.visible && _pointer == null) || camera == null || widget.workspace.busy ||
        tool == BuilderTool.select || widget.workspace.panActive ||
        widget.viewport.physicalWidth <= 0 || widget.viewport.physicalHeight <= 0) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, constraints) {
      final size = Size(constraints.maxWidth,constraints.maxHeight);
      final origin = Offset(p.x*size.width/widget.viewport.physicalWidth,
        p.y*size.height/widget.viewport.physicalHeight);
      final handles = _transformHandles(tool,camera.yaw,camera.pitch);
      return Stack(fit: StackFit.expand,children:[
        IgnorePointer(child: CustomPaint(painter:_TransformGizmoPainter(origin,handles,tool,camera.yaw,camera.pitch))),
        for (final h in handles)
          Positioned(key: ValueKey('gizmo-${tool.name}-${h.axis}'),
            left:origin.dx+h.tip.dx-20,top:origin.dy+h.tip.dy-20,width:40,height:40,
            child: Tooltip(message: tool == BuilderTool.scale ? 'Uniform scale' :
                '${tool == BuilderTool.move ? "Move" : "Rotate"} ${["X","Y","Z"][h.axis]}',
              child: MouseRegion(cursor: _pointer != null ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) {
                    if (_pointer != null || (event.buttons & kPrimaryButton) == 0) return;
                    _start(h,size);
                    if (_base != null) {
                      _pointer = event.pointer;
                      setState(() {});
                    }
                  },
                  onPointerMove: (event) {
                    if (event.pointer == _pointer) _update(event.delta);
                  },
                  onPointerUp: (event) {
                    if (event.pointer == _pointer) _finish();
                  },
                  onPointerCancel: (event) {
                    if (event.pointer == _pointer) _finish(cancel:true);
                  },
                  child: const SizedBox.expand(),
                )))),
      ]);
    });
  }
}

const _gizmoColors = [Color(0xfff44336),Color(0xff4caf50),Color(0xff42a5f5)];

class _TransformHandle {
  const _TransformHandle(this.axis,this.tip,this.direction,this.foreshortening);
  final int axis;
  final Offset tip,direction;
  final double foreshortening;
}

List<Offset> _projectedAxes(double yaw,double pitch) {
  final cy=math.cos(yaw),sy=math.sin(yaw),cp=math.cos(pitch),sp=math.sin(pitch);
  return [Offset(cy,sy*sp),Offset(0,-cp),Offset(-sy,cy*sp)];
}

List<_TransformHandle> _transformHandles(BuilderTool tool,double yaw,double pitch) {
  final axes=_projectedAxes(yaw,pitch);
  if (tool == BuilderTool.scale) {
    return const [_TransformHandle(-1,Offset(32,-32),Offset(.7071,-.7071),1)];
  }
  final result=<_TransformHandle>[];
  for(var axis=0;axis<3;axis++) {
    if (tool == BuilderTool.move) {
      final v=axes[axis];
      if(v.distance<.15) continue;
      final unit=v/v.distance;
      result.add(_TransformHandle(axis,unit*52,unit,v.distance));
    } else {
      final a=axes[(axis+1)%3],b=axes[(axis+2)%3];
      final angle=.35+axis*1.6;
      final tip=(a*math.cos(angle)+b*math.sin(angle))*48;
      final tangent=a*(-math.sin(angle))+b*math.cos(angle);
      if(tangent.distance<.08) continue;
      result.add(_TransformHandle(axis,tip,tangent/tangent.distance,1));
    }
  }
  return result;
}

class _TransformGizmoPainter extends CustomPainter {
  _TransformGizmoPainter(this.origin,this.handles,this.tool,this.yaw,this.pitch);
  final Offset origin;
  final List<_TransformHandle> handles;
  final BuilderTool tool;
  final double yaw,pitch;
  @override
  void paint(Canvas canvas,Size size) {
    final axes=_projectedAxes(yaw,pitch);
    if(tool==BuilderTool.rotate) {
      for(var axis=0;axis<3;axis++) {
        final path=Path();
        final a=axes[(axis+1)%3], b=axes[(axis+2)%3];
        for(var i=0;i<=64;i++) {
          final angle=i*2*math.pi/64;
          final p=origin+(a*math.cos(angle)+b*math.sin(angle))*48;
          if(i==0) { path.moveTo(p.dx,p.dy); } else { path.lineTo(p.dx,p.dy); }
        }
        canvas.drawPath(path,Paint()..color=_gizmoColors[axis]..strokeWidth=2..style=PaintingStyle.stroke);
      }
    }
    for(final h in handles) {
      final color=h.axis<0?const Color(0xffe0d6ff):_gizmoColors[h.axis];
      final p=origin+h.tip;
      final paint=Paint()..color=color..strokeWidth=3..strokeCap=StrokeCap.round;
      if(tool!=BuilderTool.rotate) canvas.drawLine(origin,p,paint);
      if(tool==BuilderTool.move) {
        final perp=Offset(-h.direction.dy,h.direction.dx);
        canvas.drawPath(Path()..moveTo(p.dx,p.dy)..lineTo((p-h.direction*12+perp*6).dx,(p-h.direction*12+perp*6).dy)
          ..lineTo((p-h.direction*12-perp*6).dx,(p-h.direction*12-perp*6).dy)..close(),Paint()..color=color);
      } else if(tool==BuilderTool.scale) {
        canvas.drawRect(Rect.fromCenter(center:p,width:11,height:11),Paint()..color=color);
      } else {
        canvas.drawCircle(p,6,Paint()..color=color);
      }
      final label=TextPainter(text:TextSpan(text:h.axis<0?'S':["X","Y","Z"][h.axis],
        style:TextStyle(color:color,fontSize:11,fontWeight:FontWeight.w900,
          shadows:const [Shadow(color:Colors.black,blurRadius:4)])),textDirection:TextDirection.ltr)..layout();
      final labelPos=p+(h.tip.distance>0?h.tip/h.tip.distance*13:const Offset(12,0));
      label.paint(canvas,labelPos-Offset(label.width/2,label.height/2));
    }
    canvas.drawCircle(origin,4,Paint()..color=Colors.white);
    canvas.drawCircle(origin,4,Paint()..color=Colors.black54..style=PaintingStyle.stroke..strokeWidth=1);
  }
  @override
  bool shouldRepaint(covariant _TransformGizmoPainter oldDelegate)=>true;
}

class AssetTransformPanel extends StatelessWidget {
  const AssetTransformPanel({
    required this.workspace,
    required this.viewport,
    required this.sceneKey,
    required this.onChanged,
    required this.onGestureStart,
    required this.onGestureEnd,
    required this.onGestureCancel,
    required this.onUndo,
    required this.onRedo,
    required this.compact,
  });

  final BuilderWorkspaceController workspace;
  final NativeViewportController viewport;
  final String? sceneKey;
  final ValueChanged<NativeSceneTransform> onChanged;
  final VoidCallback onGestureStart;
  final VoidCallback onGestureEnd;
  final VoidCallback onGestureCancel;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([workspace, viewport]),
      builder: (context, _) {
        final key = sceneKey;
        final tool = workspace.tool;
        if (key == null || tool == BuilderTool.select) {
          return const SizedBox.shrink();
        }

        final transform = viewport.sceneTransform(key);
        final colors = Theme.of(context).colorScheme;
        final width = compact ? 210.0 : 250.0;

        return Container(
          width: width,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colors.surface.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Theme.of(context).dividerColor),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.08),
                blurRadius: 18,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              switch (tool) {
            BuilderTool.move => _TransformAxes(
                title: 'Move asset',
                values: [transform.tx, transform.ty, transform.tz],
                min: -0.25,
                max: 0.25,
                onStart: onGestureStart,
                onEnd: onGestureEnd,
                formatter: (value) => '${(value * 1000).round()} mm',
                onChanged: (axis, value) {
                  onChanged(
                    transform.copyWith(
                      tx: axis == 0 ? value : transform.tx,
                      ty: axis == 1 ? value : transform.ty,
                      tz: axis == 2 ? value : transform.tz,
                    ),
                  );
                },
              ),
            BuilderTool.rotate => _TransformAxes(
                title: 'Rotate asset',
                values: [transform.rx, transform.ry, transform.rz],
                min: -math.pi,
                max: math.pi,
                onStart: onGestureStart,
                onEnd: onGestureEnd,
                formatter: (value) =>
                    '${(value * 180 / math.pi).round()}°',
                onChanged: (axis, value) {
                  onChanged(
                    transform.copyWith(
                      rx: axis == 0 ? value : transform.rx,
                      ry: axis == 1 ? value : transform.ry,
                      rz: axis == 2 ? value : transform.rz,
                    ),
                  );
                },
              ),
            BuilderTool.scale => _TransformScale(
                value: transform.scale,
                onStart: onGestureStart,
                onEnd: onGestureEnd,
                onChanged: (value) =>
                    onChanged(transform.copyWith(scale: value)),
              ),
            _ => const SizedBox.shrink(),
              },
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: 'Undo transform',
                    onPressed: viewport.canUndoSceneTransform(key) ? onUndo : null,
                    icon: const Icon(Icons.undo_rounded, size: 16),
                  ),
                  IconButton(
                    tooltip: 'Redo transform',
                    onPressed: viewport.canRedoSceneTransform(key) ? onRedo : null,
                    icon: const Icon(Icons.redo_rounded, size: 16),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      onGestureStart();
                      onChanged(const NativeSceneTransform());
                      onGestureEnd();
                    },
                    icon: const Icon(Icons.restart_alt_rounded, size: 14),
                    label: const Text('Reset'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TransformAxes extends StatelessWidget {
  const _TransformAxes({
    required this.title,
    required this.values,
    required this.min,
    required this.max,
    required this.formatter,
    required this.onStart,
    required this.onEnd,
    required this.onChanged,
  });

  final String title;
  final List<double> values;
  final double min;
  final double max;
  final String Function(double value) formatter;
  final VoidCallback onStart;
  final VoidCallback onEnd;
  final void Function(int axis, double value) onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 6),
        for (var axis = 0; axis < 3; axis++)
          Row(
            children: [
              SizedBox(
                width: 14,
                child: Text(
                  const ['X', 'Y', 'Z'][axis],
                  style: const TextStyle(
                    fontSize: 8,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              Expanded(
                child: Slider(
                  min: min,
                  max: max,
                  value: values[axis].clamp(min, max).toDouble(),
                  onChangeStart: (_) => onStart(),
                  onChanged: (value) => onChanged(axis, value),
                  onChangeEnd: (_) => onEnd(),
                ),
              ),
              SizedBox(
                width: 54,
                child: Text(
                  formatter(values[axis]),
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 7,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _TransformScale extends StatelessWidget {
  const _TransformScale({
    required this.value,
    required this.onStart,
    required this.onEnd,
    required this.onChanged,
  });

  final double value;
  final VoidCallback onStart;
  final VoidCallback onEnd;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Scale asset',
          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900),
        ),
        Row(
          children: [
            Expanded(
              child: Slider(
                min: 0.25,
                max: 3.0,
                value: value.clamp(0.25, 3.0).toDouble(),
                onChangeStart: (_) => onStart(),
                onChanged: onChanged,
                onChangeEnd: (_) => onEnd(),
              ),
            ),
            SizedBox(
              width: 46,
              child: Text(
                '${value.toStringAsFixed(2)}×',
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontSize: 8,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

