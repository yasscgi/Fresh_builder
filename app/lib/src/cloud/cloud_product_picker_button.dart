import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'builder_product_repository.dart';

class CloudProductPickerButton extends StatelessWidget {
  const CloudProductPickerButton({super.key, required this.cloudReady,
    required this.selectedProduct, required this.onSelected});
  final bool cloudReady;
  final BuilderProductSummary? selectedProduct;
  final ValueChanged<BuilderProductSummary> onSelected;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Browse FreshSTL Builder products',
    onPressed: cloudReady ? () => showBuilderLibrary(context, selectedProduct, onSelected) : null,
    icon: const Icon(Icons.folder_open_rounded, size: 20),
  );
}

Future<void> showBuilderLibrary(BuildContext context,
    BuilderProductSummary? selected, ValueChanged<BuilderProductSummary> onSelected) async {
  final choice = await showDialog<BuilderProductSummary>(
    context: context,
    builder: (_) => _BuilderLibrary(selected: selected),
  );
  if (choice != null && context.mounted) onSelected(choice);
}

class _BuilderLibrary extends StatefulWidget {
  const _BuilderLibrary({this.selected});
  final BuilderProductSummary? selected;
  @override
  State<_BuilderLibrary> createState() => _BuilderLibraryState();
}

class _BuilderLibraryState extends State<_BuilderLibrary> {
  late Future<List<BuilderProductSummary>> _products;
  String _query = '';
  bool _accessibleOnly = false;
  @override
  void initState() {
    super.initState();
    _products = BuilderProductRepository().listBuilderProducts();
  }

  void _refresh() => setState(() {
    _products = BuilderProductRepository().listBuilderProducts();
  });

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Row(children: [
      const Expanded(child: Text('FreshSTL Builder Library')),
      IconButton(tooltip: 'Refresh catalog', onPressed: _refresh,
        icon: const Icon(Icons.refresh)),
    ]),
    content: SizedBox(width: 760, height: 530,
      child: Column(children: [
        TextField(onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search),
            hintText: 'Search Builder products', border: OutlineInputBorder())),
        const SizedBox(height: 8),
        Align(alignment: Alignment.centerLeft, child: FilterChip(
          label: const Text('Available to me'),
          selected: _accessibleOnly,
          onSelected: (value) => setState(() => _accessibleOnly = value),
        )),
        const SizedBox(height: 8),
        Expanded(child: FutureBuilder<List<BuilderProductSummary>>(
          future: _products,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('Unable to load the FreshSTL catalog.'),
                TextButton(onPressed: _refresh, child: const Text('Retry')),
              ]));
            }
            final products = (snapshot.data ?? []).where((p) =>
              (!_accessibleOnly || p.canOpen) && p.name.toLowerCase().contains(_query)).toList();
            if (products.isEmpty) return const Center(child: Text('No matching Builder products.'));
            return GridView.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 260, mainAxisExtent: 236, crossAxisSpacing: 14, mainAxisSpacing: 14),
              itemCount: products.length,
              itemBuilder: (context, i) {
                final p = products[i];
                final uri = Uri.tryParse(p.imageUrl ?? '');
                final colors = Theme.of(context).colorScheme;
                final active = widget.selected?.id == p.id;
                return Card(elevation: 0, shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: active ? colors.primary : colors.outlineVariant, width: active ? 2 : 1),
                ), clipBehavior: Clip.antiAlias, child: InkWell(
                  onTap: () async {
                    if (p.canOpen) {
                      Navigator.pop(context, p);
                    } else {
                      try {
                        final opened = await launchUrl(Uri.https('freshstl.com', '/builder/${p.id}'),
                          mode: LaunchMode.externalApplication);
                        if (opened) return;
                      } catch (_) {}
                      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Open FreshSTL.com in your browser.')));
                    }
                  },
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(child: uri != null && uri.scheme == 'https'
                      ? Image.network(uri.toString(), fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(Icons.view_in_ar, size: 48))
                      : const Icon(Icons.view_in_ar, size: 48)),
                    Padding(padding: const EdgeInsets.all(12), child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                        const SizedBox(height: 4),
                        Row(children: [
                          Icon(p.canOpen ? Icons.check_circle_outline : Icons.lock_outline,
                            size: 15, color: p.canOpen ? colors.primary : colors.onSurfaceVariant),
                          const SizedBox(width: 6),
                          Expanded(child: Text(active ? 'Current product' : p.canOpen
                            ? (p.creditsEnabled ? 'Credit preview' : 'Open in Builder')
                            : 'Unlock on website',
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall)),
                        ]),
                      ],
                    )),
                  ]),
                ));
              },
            );
          },
        )),
      ]),
    ),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
  );
}
