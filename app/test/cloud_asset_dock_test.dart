import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fresh_builder/src/cloud/builder_cloud_models.dart';
import 'package:fresh_builder/src/cloud/cloud_asset_dock.dart';

BuilderCloudAsset asset(String id,{List<BuilderCloudVariation> variants=const [],String? thumb,String? type}) =>
  BuilderCloudAsset(id:id,productId:'p',name:id,type:type,categoryId:'c',
    categorySlug:'category',modelRef:null,thumbnailRef:thumb,role:'regular',
    metadata:const {},variations:variants,updatedAt:null);
BuilderCloudVariation variant(String id,String? thumb) =>
  BuilderCloudVariation(id:id,name:id,modelRef:null,thumbnailRef:thumb,metadata:const {});

void main() {
  test('every variation and metadata-only pose gets its own card', () {
    final cards=buildAssetCards([asset('Hat',variants:[variant('Red','red.png'),variant('Green','green.png')]),asset('Wave',type:'pose')]);
    expect(cards.map((c)=>c.selectionKey),['Hat|Red','Hat|Green','Wave']);
    expect(assetCardThumbnail(cards[0])?.variationId,'Red');
    expect(assetCardThumbnail(cards[1])?.reference,'green.png');
  });
  test('missing thumbnail uses only parent preview, not a sibling', () {
    final a=asset('Hat',thumb:'parent.png',variants:[variant('Red',null),variant('Green','green.png')]);
    final cards=buildAssetCards([a]);
    expect(assetCardThumbnail(cards.first)?.reference,'parent.png');
    expect(assetCardThumbnail(cards.first)?.variationId,isNull);
    final noParent=asset('Other',variants:[variant('A','a.png'),variant('B',null)]);
    expect(assetCardThumbnail(buildAssetCards([noParent]).last),isNull);
  });
  testWidgets('variation cards are directly selectable', (tester) async {
    BuilderAssetChoice? selected;
    final a=asset('Hat',variants:[variant('Red',null),variant('Green',null)]);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:CloudAssetDock(
      assets:[a],selectedSelectionKey:'Hat|Red',onSelected:(choice)=>selected=choice,
    ))));
    await tester.tap(find.text('Green'));
    expect(selected?.selectionKey,'Hat|Green');
    expect(tester.takeException(),isNull);
  });
}
