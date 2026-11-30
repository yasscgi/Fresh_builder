import 'package:flutter_test/flutter_test.dart';
import 'package:fresh_builder/src/cloud/builder_cloud_models.dart';
import 'package:fresh_builder/src/workspace/rig_profile_resolver.dart';

void main() {
  test('prefers authored Rig V3 chains from builder config', () {
    final data = BuilderCloudData(
      config: BuilderCloudConfig(
        productId: 'p1',
        mode: 'character',
        config: {
          'rigProfile': {
            'format': 'freshstl_mixamo_rig_v3',
            'chains': [
              {
                'effector': 'LeftFoot',
                'upper': 'CustomThigh.L',
                'lower': 'CustomShin.L',
                'end': 'CustomFoot.L',
                'poleDirection': [0, 0, 1],
              },
            ],
          },
        },
      ),
      categories: const [],
      assets: const [],
      articulatedChains: const [],
      jointStandards: const [],
      surfaceZones: const [],
    );

    final chains = resolveIkChains(
      data: data,
      jointNames: const ['mixamorig:LeftUpLeg', 'mixamorig:LeftLeg', 'mixamorig:LeftFoot'],
    );

    expect(chains, hasLength(1));
    expect(chains.single.source, 'rig_v3');
    expect(chains.single.upper, 'CustomThigh.L');
    expect(chains.single.lower, 'CustomShin.L');
    expect(chains.single.end, 'CustomFoot.L');
  });

  test('maps Rig V3 semantic chain bones to authored source names', () {
    final data = BuilderCloudData(
      config: BuilderCloudConfig(
        productId: 'p2',
        mode: 'character',
        config: {
          'rig': {
            'format': 'freshstl_mixamo_rig_v3',
            'bones': [
              {'semantic': 'LeftUpperLeg', 'source_name': 'mixamorig:LeftUpLeg'},
              {'semantic': 'LeftLowerLeg', 'source_name': 'mixamorig:LeftLeg'},
              {'semantic': 'LeftFoot', 'source_name': 'mixamorig:LeftFoot'},
            ],
            'chains': [
              {
                'effector': 'LeftFoot',
                'upper': 'LeftUpperLeg',
                'lower': 'LeftLowerLeg',
                'end': 'LeftFoot',
                'pole_direction': [0, 0, 1],
              },
            ],
          },
        },
      ),
      categories: const [],
      assets: const [],
      articulatedChains: const [],
      jointStandards: const [],
      surfaceZones: const [],
    );

    final chains = resolveIkChains(data: data, jointNames: const []);
    expect(chains, hasLength(1));
    expect(chains.single.upper, 'mixamorig:LeftUpLeg');
    expect(chains.single.lower, 'mixamorig:LeftLeg');
    expect(chains.single.end, 'mixamorig:LeftFoot');
  });

  test('resolves hinge bones to a single dominant FK axis', () {
    final data = BuilderCloudData(
      config: BuilderCloudConfig(
        productId: 'p3',
        mode: 'character',
        config: {
          'rigProfile': {
            'format': 'freshstl_mixamo_rig_v3',
            'bones': [
              {
                'semantic': 'LeftLowerLeg',
                'source_name': 'mixamorig:LeftLeg',
                'primary_axis': [0, 1, 0],
                'hinge_axis': [1, 0.1, 0],
              },
              {
                'semantic': 'Spine',
                'source_name': 'mixamorig:Spine',
                'primary_axis': [0, 1, 0],
              },
            ],
          },
        },
      ),
      categories: const [],
      assets: const [],
      articulatedChains: const [],
      jointStandards: const [],
      surfaceZones: const [],
    );

    final constraints = resolveRigBoneConstraints(data: data);
    expect(constraints['mixamorig:LeftLeg']!.allowedAxes, {'x'});
    expect(constraints['mixamorig:LeftLeg']!.hingeAxis, isNotNull);
    expect(
      constraints['mixamorig:Spine']!.allowedAxes,
      {'x', 'y', 'z'},
    );
  });

  test('parses optional FK rotation limits and clamps safely', () {
    final data = BuilderCloudData(
      config: BuilderCloudConfig(
        productId: 'p4',
        mode: 'character',
        config: {
          'rigProfile': {
            'format': 'freshstl_mixamo_rig_v3',
            'bones': [
              {
                'semantic': 'LeftLowerArm',
                'source_name': 'mixamorig:LeftForeArm',
                'hinge_axis': [1, 0, 0],
                'rotation_limits': {
                  'x': [-1.2, 0.15],
                },
              },
            ],
          },
        },
      ),
      categories: const [],
      assets: const [],
      articulatedChains: const [],
      jointStandards: const [],
      surfaceZones: const [],
    );

    final constraint =
        resolveRigBoneConstraints(data: data)['mixamorig:LeftForeArm']!;
    expect(constraint.clamp('x', -2.0), -1.2);
    expect(constraint.clamp('x', 0.8), 0.15);
    expect(constraint.clamp('x', -0.4), -0.4);
    expect(constraint.clamp('y', 9.0), 9.0);
  });

  test('infers four standard Mixamo chains when metadata is absent', () {
    const joints = [
      'mixamorig:LeftArm',
      'mixamorig:LeftForeArm',
      'mixamorig:LeftHand',
      'mixamorig:RightArm',
      'mixamorig:RightForeArm',
      'mixamorig:RightHand',
      'mixamorig:LeftUpLeg',
      'mixamorig:LeftLeg',
      'mixamorig:LeftFoot',
      'mixamorig:RightUpLeg',
      'mixamorig:RightLeg',
      'mixamorig:RightFoot',
    ];

    final chains = resolveIkChains(data: null, jointNames: joints);

    expect(chains.map((item) => item.effector).toSet(), {
      'LeftHand',
      'RightHand',
      'LeftFoot',
      'RightFoot',
    });
    expect(chains.every((item) => item.source == 'mixamo_fallback'), isTrue);
  });

  test('does not invent incomplete chains', () {
    final chains = inferMixamoIkChains(const [
      'LeftArm',
      'LeftHand',
      'RightUpLeg',
      'RightLeg',
    ]);

    expect(chains, isEmpty);
  });
  test('native web preset maps semantic Mixamo names and skips binding helpers', () {
    final result=resolvePresetRotations(data:null,jointNames:const [
      'mixamorig:RightArm','mixamorig:RightForeArm','mixamorig:Spine2','__freshstl_bind_42'
    ],pose:{
      'format':'freshstl_pose_v1',
      'bones':{
        'rightUpperArm':{'rotation':[0.4,0.2,-0.1]},
        'rightLowerArm':{'rotation':[0,0.6,0]},
        'chest':{'rotation':[0,0,0.2]},
        'leftFoot':{'rotation':[0,0,0]},
      }
    });
    expect(result.keys,containsAll(['mixamorig:RightArm','mixamorig:RightForeArm','mixamorig:Spine2']));
    expect(result.length,3);
    expect(result['mixamorig:RightArm'],[0.4,0.2,-0.1]);
  });

  test('native web preset rejects an unrelated rig', () {
    expect(()=>resolvePresetRotations(data:null,jointNames:const ['other'],
      pose:{'format':'freshstl_pose_v1','bones':{'rightUpperArm':{'rotation':[1,0,0]}}}),
      throwsFormatException);
  });

}
