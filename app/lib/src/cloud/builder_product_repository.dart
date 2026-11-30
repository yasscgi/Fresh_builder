import 'package:supabase_flutter/supabase_flutter.dart';

import 'builder_cloud_models.dart';
import 'supabase_bootstrap.dart';

final class BuilderProductSummary {
  const BuilderProductSummary({
    required this.id,
    required this.name,
    required this.slug,
    required this.imageUrl,
    required this.price,
    required this.clientOnly,
    this.canOpen = false,
    this.creditsEnabled = false,
  });

  final String id;
  final String name;
  final String slug;
  final String? imageUrl;
  final int price;
  final bool clientOnly;
  final bool canOpen;
  final bool creditsEnabled;

  factory BuilderProductSummary.fromRow(JsonMap row, {bool canOpen = false}) {
    return BuilderProductSummary(
      id: row['id'].toString(),
      name: (row['name'] ?? 'Builder Product').toString(),
      slug: (row['slug'] ?? '').toString(),
      imageUrl: row['image_url']?.toString(),
      price: (row['price'] as num?)?.toInt() ?? 0,
      clientOnly: row['client_only'] == true,
      canOpen: canOpen,
      creditsEnabled: row['credits_enabled'] == true,
    );
  }
}

final class BuilderProductRepository {
  BuilderProductRepository({SupabaseClient? client})
      : _client = client ?? FreshSupabaseBootstrap.requireClient();

  final SupabaseClient _client;

  Future<List<BuilderProductSummary>> listBuilderProducts() async {
    final rows = jsonMapList(await _client
        .from('products')
        .select('id,name,slug,image_url,price,client_only,credits_enabled')
        .eq('builder_enabled', true)
        .eq('visible', true)
        .eq('status', 'published')
        .eq('environment', 'live')
        .order('name'));
    final result = <BuilderProductSummary>[];
    // Limit concurrent RPC requests while keeping the catalog responsive.
    for (var i = 0; i < rows.length; i += 8) {
      final batch = rows.skip(i).take(8);
      result.addAll(await Future.wait(batch.map((row) async {
        final access = await _client.rpc('user_has_builder_preview_access',
            params: {'p_product_id': row['id']});
        return BuilderProductSummary.fromRow(row, canOpen: access == true);
      })));
    }
    return result.where((p) => !p.clientOnly || p.canOpen).toList();
  }

  Future<List<BuilderProductSummary>> listAccessibleBuilderProducts() async =>
      (await listBuilderProducts()).where((p) => p.canOpen).toList();
}
