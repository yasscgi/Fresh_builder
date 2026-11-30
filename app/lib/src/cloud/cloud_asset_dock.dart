import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'builder_asset_url_resolver.dart';
import 'builder_cloud_models.dart';
import 'supabase_bootstrap.dart';

/// Each variation is a directly selectable card, just as in the web dock.
List<BuilderAssetChoice> buildAssetCards(List<BuilderCloudAsset> assets) => [
  for (final asset in assets)
    if (asset.variations.isEmpty)
      BuilderAssetChoice(asset: asset)
    else
      for (final variation in asset.variations)
        BuilderAssetChoice(asset: asset, variation: variation),
];

/// A missing variation thumbnail may use the asset's own preview, but
/// never use the thumbnail of a different variation.
({String reference, String? variationId})? assetCardThumbnail(BuilderAssetChoice choice) {
  final variation = choice.variation;
  final variationRef = variation?.thumbnailRef?.trim();
  if (variationRef != null && variationRef.isNotEmpty) {
    return (reference: variationRef, variationId: variation!.id);
  }
  final assetRef = choice.asset.thumbnailRef?.trim();
  if (assetRef != null && assetRef.isNotEmpty) {
    return (reference: assetRef, variationId: null);
  }
  return null;
}

class CloudAssetDock extends StatefulWidget {
  const CloudAssetDock({
    super.key,
    required this.assets,
    required this.selectedSelectionKey,
    required this.onSelected,
    this.compact = false,
    this.title,
  });

  final List<BuilderCloudAsset> assets;
  final String? selectedSelectionKey;
  final ValueChanged<BuilderAssetChoice> onSelected;
  final bool compact;
  final String? title;

  @override
  State<CloudAssetDock> createState() => _CloudAssetDockState();
}

class _CloudAssetDockState extends State<CloudAssetDock> {
  BuilderAssetUrlResolver? _resolver;
  String? _accountId;

  void _syncAccount() {
    final id = FreshSupabaseBootstrap.client?.auth.currentUser?.id;
    if (id == _accountId) return;
    _accountId = id;
    _resolver?.clear();
    _resolver = id == null ? null : BuilderAssetUrlResolver();
  }

  @override
  void initState() {
    super.initState();
    _syncAccount();
  }

  @override
  Widget build(BuildContext context) {
    final stream = FreshSupabaseBootstrap.client?.auth.onAuthStateChange;
    if (stream == null) return _buildDock(context);

    return StreamBuilder<AuthState>(
      stream: stream,
      builder: (context, _) {
        _syncAccount();
        return _buildDock(context);
      },
    );
  }

  Widget _buildDock(BuildContext context) {
    if (widget.assets.isEmpty) {
      return Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.all(12),
        decoration: _decoration(context),
        child: Text(
          'No assets in this category',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
    }

    final cards = buildAssetCards(widget.assets);
    final colors = Theme.of(context).colorScheme;
    return Container(
      height: widget.compact ? 124 : 178,
      decoration: _decoration(context),
      child: Column(
        children: [
          SizedBox(
            height: widget.compact ? 30 : 44,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 9 : 12,
              ),
              child: Row(
                children: [
                  Text(
                    widget.title ?? 'Assets',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: widget.compact ? 11 : 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: widget.compact ? 6 : 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${cards.length}',
                      style: TextStyle(
                        fontSize: widget.compact ? 10 : 12,
                        fontWeight: FontWeight.w600,
                        color: colors.primary,
                      ),
                    ),
                  ),
                  if (!widget.compact) ...[
                    const SizedBox(width: 8),
                    Icon(
                      Icons.grid_view_rounded,
                      size: 14,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ],
              ),
            ),
          ),
          Divider(height: 1, color: Theme.of(context).dividerColor),
          Expanded(
            child: Padding(
              padding: EdgeInsets.all(widget.compact ? 5 : 8),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: cards.length,
                separatorBuilder: (_, __) =>
                    SizedBox(width: widget.compact ? 5 : 7),
                itemBuilder: (context, index) {
                  final choice = cards[index];
                  return _AssetCard(
                    key: ValueKey('${_accountId ?? "-"}|${choice.selectionKey}|${choice.asset.updatedAt ?? "-"}'),
                    choice: choice,
                    selected: widget.selectedSelectionKey == choice.selectionKey,
                    resolver: _resolver,
                    compact: widget.compact,
                    onTap: () => widget.onSelected(choice),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  BoxDecoration _decoration(BuildContext context) {
    return BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Theme.of(context).dividerColor),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.09),
          blurRadius: 8,
          offset: const Offset(0, -6),
        ),
      ],
    );
  }
}

class _AssetCard extends StatefulWidget {
  const _AssetCard({
    super.key,
    required this.choice,
    required this.selected,
    required this.resolver,
    required this.onTap,
    required this.compact,
  });

  final BuilderAssetChoice choice;
  final bool selected;
  final BuilderAssetUrlResolver? resolver;
  final VoidCallback onTap;
  final bool compact;

  @override
  State<_AssetCard> createState() => _AssetCardState();
}

class _AssetCardState extends State<_AssetCard> {
  Future<BuilderAssetUrl>? _thumbnailFuture;
  bool _retried = false;

  @override
  void initState() {
    super.initState();
    _loadThumbnail();
  }

  @override
  void didUpdateWidget(covariant _AssetCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resolver != widget.resolver ||
        oldWidget.choice.selectionKey != widget.choice.selectionKey ||
        oldWidget.choice.asset.updatedAt != widget.choice.asset.updatedAt ||
        assetCardThumbnail(oldWidget.choice) != assetCardThumbnail(widget.choice)) {
      _retried = false;
      _loadThumbnail();
    }
  }

  void _loadThumbnail({bool refresh = false}) {
    final thumbnail = assetCardThumbnail(widget.choice);
    final resolver = widget.resolver;
    _thumbnailFuture = thumbnail == null || resolver == null ? null :
      resolver.resolve(assetId: widget.choice.assetId, kind: 'thumbnail',
        variationId: thumbnail.variationId, forceRefresh: refresh)
        .timeout(const Duration(seconds: 20));
  }

  void _retryThumbnail() {
    if (_retried || !mounted) return;
    _retried = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _loadThumbnail(refresh: true));
    });
  }

  @override
  Widget build(BuildContext context) {
    final choice = widget.choice;
    final colors = Theme.of(context).colorScheme;
    final sharedPreview = choice.variation != null &&
        assetCardThumbnail(choice)?.variationId == null && assetCardThumbnail(choice) != null;
    return SizedBox(
      width: widget.compact ? 86 : 128,
      child: Tooltip(message: '${choice.name}${sharedPreview ? " · Shared asset preview" : ""}',
        child: Material(
          color: widget.selected ? colors.primaryContainer : colors.surfaceContainerHighest.withValues(alpha: .35),
          borderRadius: BorderRadius.circular(11),
          child: InkWell(onTap: widget.onTap, borderRadius: BorderRadius.circular(11),
            child: Container(
              padding: EdgeInsets.all(widget.compact ? 4 : 6),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(11),
                border: Border.all(color: widget.selected ? colors.primary : colors.outlineVariant.withValues(alpha: .35),
                  width: widget.selected ? 2 : 1)),
              child: Column(children: [
                Expanded(child: Stack(fit: StackFit.expand,children: [
                  _thumbnail(context),
                  if (widget.selected) Positioned(right: 3, top: 3,
                    child: Icon(Icons.check_circle_rounded, color: colors.primary, size: 19)),
                  if (sharedPreview) Positioned(left: 3,bottom: 3,
                    child: Icon(Icons.collections_outlined,color: colors.onSurfaceVariant,size: 14)),
                ])),
                const SizedBox(height: 4),
                Text(choice.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: widget.compact ? 10 : 12,fontWeight: FontWeight.w700)),
                if (!widget.compact && choice.variation != null)
                  Text(choice.asset.name,maxLines: 1,overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10,color: colors.onSurfaceVariant)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _thumbnail(BuildContext context) {
    final future = _thumbnailFuture;
    if (future == null) return _fallback(context, assetCardThumbnail(widget.choice) == null ? 'No preview' : 'Sign in');
    return FutureBuilder<BuilderAssetUrl>(
      future: future,
      builder: (context,snapshot) {
        if(snapshot.connectionState != ConnectionState.done) {
          return const Center(child: SizedBox(width: 17,height: 17,child: CircularProgressIndicator(strokeWidth: 2)));
        }
        final url = snapshot.data?.uri.toString();
        if(url == null) {
          _retryThumbnail();
          return _fallback(context,'Preview unavailable');
        }
        return ClipRRect(borderRadius: BorderRadius.circular(8),
          child: Image.network(url,fit:BoxFit.contain,width:double.infinity,height:double.infinity,
            errorBuilder: (_,__,___) {
              _retryThumbnail();
              return _fallback(context,'Preview unavailable');
            },
          ),
        );
      },
    );
  }

  Widget _fallback(BuildContext context,String label) {
    final asset=widget.choice.asset;
    final colors=Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(color:colors.surfaceContainerHighest.withValues(alpha:.6),
        borderRadius:BorderRadius.circular(8)),
      alignment:Alignment.center,
      child: Column(mainAxisSize:MainAxisSize.min,children:[
        Icon(asset.role=='stand'?Icons.layers_rounded:asset.type=='pose'?Icons.accessibility_new_rounded:Icons.view_in_ar_rounded,
          size:24,color:colors.onSurfaceVariant),
        Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:9,color:colors.onSurfaceVariant)),
      ]),
    );
  }
}
