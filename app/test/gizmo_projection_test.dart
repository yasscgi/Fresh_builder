import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:fresh_builder/src/workspace/native_viewport_controller.dart';

NativeScreenPoint project(double x,double y,double z,{double yaw=0,double pitch=0}) =>
    projectGizmoPoint(x:x,y:y,z:z,yaw:yaw,pitch:pitch,distance:3,
      targetX:0,targetY:0,targetZ:0,width:800,height:600);

void main() {
  test('target is centered for every orbit orientation', () {
    for(final yaw in [0.0,math.pi/2,math.pi]) {
      final p=project(0,0,0,yaw:yaw,pitch:0.6);
      expect(p.x,closeTo(400,0.001));
      expect(p.y,closeTo(300,0.001));
      expect(p.visible,isTrue);
    }
  });
  test('move X and Y follow the visible camera axes', () {
    expect(project(0.5,0,0).x,greaterThan(400));
    expect(project(0,0.5,0).y,lessThan(300));
    expect(project(0,0,0.5,yaw:math.pi/2).x,lessThan(400));
  });
  test('projection rejects points behind the camera', () {
    expect(project(0,0,4).visible,isFalse);
  });
}
