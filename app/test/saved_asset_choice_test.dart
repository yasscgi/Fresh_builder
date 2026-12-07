import 'package:flutter_test/flutter_test.dart';
import 'package:fresh_builder/src/cloud/builder_cloud_models.dart';

void main() {
  final asset = BuilderCloudAsset.fromRow({
    'id': 'hand',
    'name': 'Hand',
    'variations': [
      {'id': 'open', 'name': 'Open', 'modelUrl': 'open.glb'},
      {'id': 'closed', 'name': 'Closed', 'modelUrl': 'closed.glb'},
    ],
  });

  test('restore resolves the exact saved variation', () {
    final choice = resolveSavedAssetChoice([asset], 'hand', 'closed');
    expect(choice?.selectionKey, 'hand|closed');
    expect(choice?.variation?.modelRef, 'closed.glb');
  });

  test('removed variation never falls back to another asset', () {
    expect(resolveSavedAssetChoice([asset], 'hand', 'removed'), isNull);
    expect(resolveSavedAssetChoice([asset], 'missing', 'open'), isNull);
  });

  test('explicit parent selection remains backward compatible', () {
    expect(resolveSavedAssetChoice([asset], 'hand', null)?.selectionKey, 'hand');
  });
}
