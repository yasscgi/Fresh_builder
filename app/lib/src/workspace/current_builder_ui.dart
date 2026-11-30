import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'builder_3d_icon.dart';

class CurrentBuilderCategoryRail extends StatelessWidget {
  const CurrentBuilderCategoryRail({
    super.key,
    required this.categories,
    required this.selected,
    required this.onSelect,
  });

  final List<(IconData, String)> categories;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 92,
      padding: const EdgeInsets.fromLTRB(6, 8, 6, 10),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.985),
        border: Border(
          right: BorderSide(color: Theme.of(context).dividerColor),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 8,
            offset: const Offset(10, 0),
          ),
        ],
      ),
      child: ListView.separated(
        padding: EdgeInsets.zero,
        itemCount: categories.length,
        separatorBuilder: (_, __) => const SizedBox(height: 6),
        itemBuilder: (context, index) {
          final active = index == selected;
          final item = categories[index];
          return Tooltip(
            message: item.$2,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => onSelect(index),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                constraints: const BoxConstraints(minHeight: 64),
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
                decoration: BoxDecoration(
                  gradient: active
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            colors.primary.withValues(alpha: 0.92),
                            colors.primary,
                          ],
                        )
                      : null,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: active
                        ? colors.primary.withValues(alpha: 0.82)
                        : Colors.transparent,
                  ),
                  boxShadow: active
                      ? [
                          BoxShadow(
                            color: colors.primary.withValues(alpha: 0.26),
                            blurRadius: 4,
                          ),
                        ]
                      : null,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Builder3DIcon(Builder3DIcon.categoryName(item.$2), size: 38, fallback: item.$1, color: active ? colors.onPrimary : colors.onSurfaceVariant),
                    const SizedBox(height: 5),
                    Text(
                      item.$2,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: active ? colors.onPrimary : colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class CurrentBuilderMobileCategoryNav extends StatelessWidget {
  const CurrentBuilderMobileCategoryNav({
    super.key,
    required this.categories,
    required this.selected,
    required this.onSelect,
  });

  final List<(IconData, String)> categories;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      height: 68,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.96),
        border: Border(
          top: BorderSide(color: Theme.of(context).dividerColor),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 26,
            offset: const Offset(0, -8),
          ),
        ],
      ),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: categories.length,
        separatorBuilder: (_, __) => const SizedBox(width: 4),
        itemBuilder: (context, index) {
          final active = index == selected;
          final item = categories[index];
          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => onSelect(index),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: 62,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
              decoration: BoxDecoration(
                gradient: active
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          colors.primary.withValues(alpha: 0.94),
                          colors.primary,
                        ],
                      )
                    : null,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: active
                      ? colors.primary.withValues(alpha: 0.75)
                      : Colors.transparent,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Builder3DIcon(Builder3DIcon.categoryName(item.$2), size: 29, fallback: item.$1, color: active ? colors.onPrimary : colors.onSurfaceVariant),
                  const SizedBox(height: 2),
                  Text(
                    item.$2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: active ? colors.onPrimary : colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class CurrentBuilderRigRail extends StatelessWidget {
  const CurrentBuilderRigRail({
    super.key,
    required this.ikActive,
    required this.fkActive,
    required this.handOpen,
    required this.onIk,
    required this.onFk,
    required this.onOpenHand,
    required this.onCloseHand,
    this.tablet = false,
  });

  final bool ikActive;
  final bool fkActive;
  final bool handOpen;
  final VoidCallback onIk;
  final VoidCallback onFk;
  final VoidCallback onOpenHand;
  final VoidCallback onCloseHand;
  final bool tablet;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: tablet ? 62 : 50,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _button(context, 'IK', Icons.accessibility_new_rounded, ikActive, onIk),
          const SizedBox(height: 7),
          _button(context, 'FK', Icons.account_tree_outlined, fkActive, onFk),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Divider(height: 1, color: Theme.of(context).dividerColor),
          ),
          _button(context, 'Open', Icons.pan_tool_alt_rounded, handOpen, onOpenHand),
          const SizedBox(height: 7),
          _button(context, 'Close', Icons.back_hand_outlined, !handOpen, onCloseHand),
        ],
      ),
    );
  }

  Widget _button(
    BuildContext context,
    String label,
    IconData icon,
    bool active,
    VoidCallback onTap,
  ) {
    final colors = Theme.of(context).colorScheme;
    final h = tablet ? 52.0 : 46.0;
    return InkWell(
      borderRadius: BorderRadius.circular(13),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        width: double.infinity,
        height: h,
        decoration: BoxDecoration(
          gradient: active
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [colors.primary.withValues(alpha: 0.92), colors.primary],
                )
              : null,
          color: active ? null : colors.surface.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: active
                ? colors.primary.withValues(alpha: 0.8)
                : Theme.of(context).dividerColor,
          ),
          boxShadow: [
            BoxShadow(
              color: active
                  ? colors.primary.withValues(alpha: 0.2)
                  : Colors.black.withValues(alpha: 0.08),
              blurRadius: active ? 18 : 14,
              offset: const Offset(0, 7),
            ),
          ],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Builder3DIcon(label == 'IK' || label == 'FK' ? label.toLowerCase() : '', size: tablet ? 27 : 24, fallback: icon, color: active ? colors.onPrimary : colors.onSurfaceVariant),
            const SizedBox(height: 1),
            Text(
              label,
              style: TextStyle(
                fontSize: tablet ? 9 : 8,
                fontWeight: FontWeight.w600,
                color: active ? colors.onPrimary : colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum CurrentBuilderViewPreset { front, back, left, right, top, bottom }

class CurrentBuilderViewControls extends StatelessWidget {
  const CurrentBuilderViewControls({
    super.key, required this.onView, this.onOrbit, this.disabled = false,
    this.yaw = 0, this.pitch = 0, this.onZoom, this.onFit, this.onPan,
    this.panActive = false, this.onTogglePan,
  });
  final ValueChanged<CurrentBuilderViewPreset> onView;
  final void Function(double dx, double dy)? onOrbit;
  final bool disabled, panActive;
  final double yaw, pitch;
  final ValueChanged<double>? onZoom;
  final VoidCallback? onFit, onTogglePan;
  final void Function(double dx, double dy)? onPan;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final faces = _cubeFaces(yaw, pitch);
    return IgnorePointer(ignoring: disabled, child: Opacity(
      opacity: disabled ? .45 : 1,
      child: Container(
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(color: colors.surface.withValues(alpha: .96),
          borderRadius: BorderRadius.circular(20), border: Border.all(color: colors.primary.withValues(alpha:.14)),
          boxShadow:[BoxShadow(color:const Color(0xff4c1d95).withValues(alpha:.10),blurRadius:16,offset:const Offset(0,5))]),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Semantics(label: 'Camera cube. Drag to orbit; tap a face to snap.',
            child: Tooltip(message: 'Drag to orbit · click a face',
              child: GestureDetector(
                key: const ValueKey('orientation-cube'),
                behavior: HitTestBehavior.opaque,
                onPanUpdate: onOrbit == null ? null : (details) => onOrbit!(details.delta.dx, details.delta.dy),
                onTapUp: (details) {
                  for (final face in faces.reversed) {
                    if (face.path.contains(details.localPosition)) { onView(face.preset); return; }
                  }
                },
                child: DecoratedBox(decoration:BoxDecoration(
                  borderRadius:BorderRadius.circular(13),
                  gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:Theme.of(context).brightness==Brightness.light?const [Color(0xffffffff),Color(0xfff5f3ff)]:[colors.surfaceContainerHigh,colors.surface]),
                  border:Border.all(color:colors.primary.withValues(alpha:.12))),
                  child:CustomPaint(size: const Size(76,76), painter: _OrientationCubePainter(faces, colors))),
              ),
            )),
          const SizedBox(height: 4),
          Row(mainAxisSize: MainAxisSize.min, children: [
            _action(context,'zoom-in','Zoom in', onZoom == null ? null : () => onZoom!(1)),
            _action(context,'zoom-out','Zoom out', onZoom == null ? null : () => onZoom!(-1)),
          ]),
          const SizedBox(height: 3),
          Row(mainAxisSize: MainAxisSize.min, children: [
            GestureDetector(
              onPanUpdate: onPan == null ? null : (d) => onPan!(d.delta.dx, d.delta.dy),
              child: _action(context,'pan','Pan · drag or toggle',onTogglePan, active: panActive),
            ),
            _action(context,'fit-view','Frame all models',onFit),
          ]),
        ]),
      ),
    ));
  }
  Widget _action(BuildContext context, String name, String label, VoidCallback? onTap, {bool active = false}) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(message: label, child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(8),
      child: Container(width: 36, height: 36, decoration: BoxDecoration(
        color: active ? colors.primaryContainer : colors.surface,
        border:Border.all(color:colors.primary.withValues(alpha:active ? .65 : .12)),
        borderRadius: BorderRadius.circular(12),
        boxShadow:[BoxShadow(color:colors.primary.withValues(alpha:.07),blurRadius:7,offset:const Offset(0,2))]),
        child: Center(child:Builder3DIcon(name, size: 28)))));
  }
}

class _CubeFace {
  _CubeFace(this.preset,this.path,this.center,this.depth);
  final CurrentBuilderViewPreset preset;
  final Path path;
  final Offset center;
  final double depth;
}

// Same Y-up convention as ViewportCamera. The cube uses the actual
// camera yaw and pitch, so faces rotate even during canvas navigation.
List<_CubeFace> _cubeFaces(double yaw,double pitch) {
  final sy = math.sin(yaw), cy = math.cos(yaw);
  final sp = math.sin(pitch), cp = math.cos(pitch);
  Offset project(List<double> v) => Offset(
    38 + 22 * (cy*v[0]-sy*v[2]),
    38 - 22 * (-sy*sp*v[0]+cp*v[1]-cy*sp*v[2]));
  double depth(List<double> v) => sy*cp*v[0]+sp*v[1]+cy*cp*v[2];
  final result = <_CubeFace>[];
  void add(CurrentBuilderViewPreset preset, int axis, double sign) {
    final normal = <double>[0,0,0];
    normal[axis] = sign;
    final z = depth(normal);
    if (z <= .001) return;
    final axes = [0,1,2]..remove(axis);
    final corners = <Offset>[];
    for (final pair in const [[-1.0,-1.0],[1.0,-1.0],[1.0,1.0],[-1.0,1.0]]) {
      final p = <double>[0,0,0];
      p[axis] = sign; p[axes[0]] = pair[0]; p[axes[1]] = pair[1];
      corners.add(project(p));
    }
    final path = Path()..addPolygon(corners,true);
    result.add(_CubeFace(preset,path,project(normal),z));
  }
  add(CurrentBuilderViewPreset.front,2,1);
  add(CurrentBuilderViewPreset.back,2,-1);
  add(CurrentBuilderViewPreset.right,0,1);
  add(CurrentBuilderViewPreset.left,0,-1);
  add(CurrentBuilderViewPreset.top,1,1);
  add(CurrentBuilderViewPreset.bottom,1,-1);
  result.sort((a,b)=>a.depth.compareTo(b.depth));
  return result;
}

class _OrientationCubePainter extends CustomPainter {
  _OrientationCubePainter(this.faces,this.colors);
  final List<_CubeFace> faces;
  final ColorScheme colors;
  @override
  void paint(Canvas canvas, Size size) {
    for (final face in faces) {
      final active = face.depth > .97;
      final light = colors.brightness == Brightness.light;
      final faceColor = active ? const Color(0xff7c3aed) : light ? Color.lerp(const Color(0xffede9fe),Colors.white,face.depth)! : colors.primaryContainer;
      canvas.drawPath(face.path, Paint()..color=faceColor);
      canvas.drawPath(face.path, Paint()..style=PaintingStyle.stroke..strokeWidth=1.2..color=active?const Color(0xff6d28d9):colors.primary.withValues(alpha:.38));
      if (face.depth < .26) continue;
      canvas.save();
      canvas.clipPath(face.path);
      final text = TextPainter(text: TextSpan(text: face.preset.name.toUpperCase(),
        style: TextStyle(color: active ? colors.onPrimary : colors.onPrimaryContainer,
          fontSize: 9, fontWeight: FontWeight.w800)),textDirection: TextDirection.ltr)..layout();
      text.paint(canvas, face.center-Offset(text.width/2,text.height/2));
      canvas.restore();
    }
  }
  @override
  bool shouldRepaint(covariant _OrientationCubePainter oldDelegate) => true;
}
