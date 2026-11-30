import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:fresh_builder_viewport_texture/fresh_builder_viewport_texture.dart';

import 'src/cloud/builder_asset_disk_cache.dart';
import 'src/cloud/builder_cloud_models.dart';
import 'src/cloud/builder_cloud_repository.dart';
import 'src/cloud/builder_product_repository.dart';
import 'src/cloud/cloud_account_button.dart';
import 'src/cloud/freshstl_login_gate.dart';
import 'src/cloud/cloud_asset_dock.dart';
import 'src/cloud/cloud_product_picker_button.dart';
import 'src/cloud/supabase_bootstrap.dart';
import 'src/rust/api/rig.dart';
import 'src/rust/api/builder.dart' show BridgeMaterialSet;
import 'src/rust/frb_generated.dart';
import 'src/workspace/asset_transform_ui.dart';
import 'src/workspace/builder_design_autosave.dart';
import 'src/workspace/builder_design_persistence.dart';
import 'src/workspace/builder_persistence_actions.dart';
import 'src/workspace/builder_saved_designs_picker.dart';
import 'src/workspace/builder_workspace.dart';
import 'src/workspace/current_builder_ui.dart';
import 'src/workspace/builder_3d_icon.dart';
import 'src/workspace/native_rig_controller.dart';
import 'src/workspace/native_viewport_controller.dart';
import 'src/workspace/native_viewport_surface.dart';
import 'src/workspace/rig_profile_resolver.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await FreshBuilderRust.init();
  final cloudReady = await FreshSupabaseBootstrap.initialize();
  runApp(FreshBuilderApp(cloudReady: cloudReady));
}

class FreshBuilderApp extends StatefulWidget {
  const FreshBuilderApp({super.key, required this.cloudReady});

  final bool cloudReady;

  @override
  State<FreshBuilderApp> createState() => _FreshBuilderAppState();
}

class _FreshBuilderAppState extends State<FreshBuilderApp> {
  ThemeMode _themeMode = ThemeMode.light;

  static ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF7C3AED),
      brightness: brightness,
      surface: dark ? const Color(0xFF181B24) : const Color(0xFFFFFFFF),
    ).copyWith(
      primary: dark ? const Color(0xFFB9A3FF) : const Color(0xFF6D28D9),
      onPrimary: dark ? const Color(0xFF241049) : Colors.white,
      primaryContainer: dark ? const Color(0xFF39275F) : const Color(0xFFEDE5FF),
      onPrimaryContainer: dark ? const Color(0xFFE9DFFF) : const Color(0xFF42168A),
      onSurface: dark ? const Color(0xFFF0F1F5) : const Color(0xFF20232D),
      onSurfaceVariant: dark ? const Color(0xFFB5BAC9) : const Color(0xFF535B6D),
      surfaceContainerHighest: dark ? const Color(0xFF292E3B) : const Color(0xFFE9EBF1),
      outlineVariant: dark ? const Color(0xFF353B49) : const Color(0xFFD9DDE7),
    );
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: dark ? const Color(0xFF101219) : const Color(0xFFF3F5F9),
      dividerColor: scheme.outlineVariant,
      fontFamily: 'Segoe UI',
      visualDensity: VisualDensity.standard,
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8), border: Border.all(color: scheme.outlineVariant)),
        textStyle: TextStyle(color: scheme.onSurface, fontSize: 12),
        waitDuration: const Duration(milliseconds: 450),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      ),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
        shape: shape, minimumSize: const Size(44, 44),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      )),
      outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(
        shape: shape, minimumSize: const Size(44, 42),
      )),
      snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: shape),
    );
  }

  Widget _builderPage() => BuilderPage(
    cloudReady: widget.cloudReady,
    onToggleTheme: () => setState(() {
      _themeMode = _themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    }),
  );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Fresh Builder',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: _themeMode,
      home: widget.cloudReady
          ? FreshStlLoginGate(builder: (_) => _builderPage())
          : _builderPage(),
    );
  }
}

class BuilderPage extends StatefulWidget {
  const BuilderPage({
    super.key,
    required this.onToggleTheme,
    required this.cloudReady,
  });

  final VoidCallback onToggleTheme;
  final bool cloudReady;

  @override
  State<BuilderPage> createState() => _BuilderPageState();
}

class _BuilderPageState extends State<BuilderPage> {
  static const _baseCharacterSceneKey = 'role:base_character';
  int _selectedCategory = 0;
  BuilderProductSummary? _selectedProduct;
  BuilderCloudData? _cloudData;
  BuilderAssetChoice? _selectedAsset;
  final Map<String, BuilderAssetChoice> _sceneSelections =
      <String, BuilderAssetChoice>{};
  CachedBuilderAsset? _cachedAsset;
  BuilderAssetDiskCache? _assetCache;
  bool _cloudLoading = false;
  bool _assetLoading = false;
  String? _cloudError;
  String? _assetError;
  static const _persistence = BuilderDesignPersistence();
  late final BuilderWorkspaceController _workspace;
  late final NativeRigController _nativeRig;
  late final BuilderDesignAutosaveController _autosave;
  late final NativeViewportController _nativeViewport;

  static const fallbackCategories = <(IconData, String)>[
    (Icons.accessibility_new_rounded, 'Pose'),
    (Icons.checkroom_rounded, 'Hat'),
    (Icons.shield_outlined, 'Back'),
    (Icons.sports_martial_arts_rounded, 'Hand'),
    (Icons.layers_rounded, 'Base'),
  ];

  @override
  void initState() {
    super.initState();
    _workspace = BuilderWorkspaceController();
    _nativeRig = NativeRigController();
    _nativeViewport = NativeViewportController();
    _autosave = BuilderDesignAutosaveController();
    _nativeRig.addListener(_scheduleLocalAutosave);
    unawaited(_nativeRig.ensureInitialized());
    if (widget.cloudReady) {
      _assetCache = BuilderAssetDiskCache();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Theme changes are propagated after layout, not during widget build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_nativeViewport.setDarkBackground(dark));
    });
  }

  void _scheduleLocalAutosave() {
    final product = _selectedProduct;
    if (product == null || _sceneSelections.isEmpty) return;

    _autosave.schedule(
      productId: product.id,
      productName: product.name,
      sceneSelections: _sceneSelections,
      viewport: _nativeViewport,
      rig: _nativeRig,
    );
  }

  Future<void> _preloadBaseCharacter(BuilderCloudData data) async {
    final cache = _assetCache;
    if (cache == null) return;

    final config = data.config;
    final mode = config?.mode ?? 'character';
    final rootId = config?.config[mode == 'character'
        ? 'baseCharacterAssetId'
        : mode == 'surface_svg' ? 'surfaceBaseAssetId' : 'articulatedRootAssetId'];
    BuilderCloudAsset? base;
    for (final asset in data.assets) {
      if (asset.id == rootId) { base = asset; break; }
    }
    if (base == null && mode == 'character') {
      for (final asset in data.assets) {
        if (asset.role == 'base_character' || asset.type == 'base_character') {
          base = asset; break;
        }
      }
    }
    if (base == null && mode == 'static') {
      final candidates = data.assets.where((asset) =>
        asset.role == 'regular' &&
        !['pose', 'motion', 'rig', 'curve_text'].contains(asset.type) &&
        asset.metadata['deformationMode'] != 'skinned' &&
        !data.categories.any((cat) =>
          (cat.id == asset.categoryId || cat.slug == asset.categorySlug) &&
          ['pose', 'text', 'material', 'svg'].contains(cat.type)) &&
        (asset.modelRef != null || asset.variations.any((v) => v.modelRef != null))
      ).toList();
      final named = candidates.where((asset) =>
        ['base','root','body','static','base-model','static-base','root-body','root-model'].contains(asset.categorySlug?.toLowerCase()) ||
        ['base','body','root','root body','base model','static base'].contains(asset.name.toLowerCase()) ||
        asset.metadata['slot'] == 'root' ||
        data.categories.any((cat) => (cat.id == asset.categoryId || cat.slug == asset.categorySlug) && cat.slot == 'root')
      ).toList();
      if (named.length == 1) { base = named.single; }
      else if (named.isEmpty && candidates.length == 1) { base = candidates.single; }
    }
    if (base == null) {
      _workspace.setBusy(false, status: 'No configured base model. Select an asset to begin.');
      return;
    }
    final sceneKey = mode == 'character' ? _baseCharacterSceneKey : _nativeSceneKey(BuilderAssetChoice(asset: base));
    final baseChoices = _modelChoices(base);
    final choice = baseChoices.isEmpty ? null : baseChoices.first;
    if (choice == null) {
      _workspace.setBusy(false, status: 'No model file for the configured base.');
      return;
    }

    try {
      _workspace.setBusy(true, status: 'Loading base character');
      void progress(String status) {
        if (mounted && _workspace.status != status) {
          NativeViewportController.traceLoadStage(status);
          _workspace.setBusy(true, status: status);
        }
      }
      final local = await cache.getOrDownload(choice, onProgress: progress);
      if (!mounted) return;
      progress('Opening ${local.sourceFormat.toUpperCase()} model · ${((await local.file.length()) / 1048576).toStringAsFixed(1)} MB');
      if (!mounted) return;
      await _nativeViewport.upsertLocalScene(
        sceneKey: sceneKey,
        path: local.file.path,
        metersPerUnit: _metersPerUnit(choice),
        onProgress: progress,
      );
      if (!mounted) return;
      if (!_nativeViewport.hasLoadedScene(sceneKey) || !_nativeViewport.textureAvailable) {
        throw StateError('Base model did not reach the visible viewport.');
      }
      _sceneSelections[sceneKey] = choice;
      setState(() { _selectedAsset = choice; _cachedAsset = local; _cloudError = null; });
      _scheduleLocalAutosave();
      NativeViewportController.traceLoadStage('Base model rendered');
      _workspace.setBusy(false, status: 'Base model rendered');
    } catch (error) {
      if (!mounted) return;
      setState(() => _cloudError = 'Base model load failed: $error');
      NativeViewportController.traceLoadStage('Base model load failed');
      _workspace.setBusy(false, status: 'Base model load failed');
    }
  }


  // One successful geometric variation per category/slot, not all alternatives.
  Iterable<BuilderAssetChoice> _modelChoices(BuilderCloudAsset asset) sync* {
    for (final variation in asset.variations) {
      if (variation.modelRef?.trim().isNotEmpty == true) {
        yield BuilderAssetChoice(asset: asset, variation: variation);
      }
    }
    if (asset.modelRef?.trim().isNotEmpty == true) yield BuilderAssetChoice(asset: asset);
  }

  Future<void> _preloadDefaultAssets(BuilderCloudData data) async {
    final cache = _assetCache;
    if (cache == null || _nativeViewport.error != null) return;
    final categories = [...data.categories]..sort((a,b) => a.sortOrder.compareTo(b.sortOrder));
    final equipped = _sceneSelections.values.toList();
    final occupied = <String>{..._sceneSelections.keys};
    final failures = <String>[];
    var loaded = 0;
    var expected = 0;
    final groups = <(BuilderCloudCategory, List<BuilderAssetChoice>)>[];
    for (final category in categories) {
      if (['pose','motion','rig','text','curve_text','material','svg','surface_svg','base_character'].contains(category.type.toLowerCase())) continue;
      if (equipped.any((choice) => choice.asset.categoryId == category.id || choice.asset.categorySlug == category.slug)) continue;
      final candidates = <BuilderAssetChoice>[];
      for (final asset in data.assets) {
        if (asset.categoryId != category.id && asset.categorySlug != category.slug) continue;
        if (['rig','pose','motion','base_character','curve_text','material','text','svg'].contains(asset.role.toLowerCase()) ||
            ['rig','pose','motion','base_character','curve_text','material','text','svg'].contains(asset.type?.toLowerCase())) continue;
        candidates.addAll(_modelChoices(asset));
      }
      if (candidates.isNotEmpty) groups.add((category,candidates));
    }
    expected = groups.length;
    for (final (category, candidates) in groups) {
      if (!mounted || _nativeViewport.error != null) break;
      if (candidates.any((choice) => occupied.contains(_nativeSceneKey(choice)))) continue;
      var success = false;
      for (final choice in candidates) {
        if (!mounted || _nativeViewport.error != null) break;
        final key = _nativeSceneKey(choice);
        if (occupied.contains(key)) { success = true; break; }
        try {
          final label = 'Equipping ${category.name} · ${loaded+1}/$expected';
          _workspace.setBusy(true, status: label);
          final local = await cache.getOrDownload(choice, onProgress: (status) {
            if (mounted) _workspace.setBusy(true, status: '$label · $status');
          });
          if (!mounted) return;
          await _nativeViewport.upsertLocalScene(sceneKey: key, path: local.file.path,
            metersPerUnit: _metersPerUnit(choice));
          if (!_nativeViewport.hasLoadedScene(key)) throw StateError('Asset did not load.');
          _sceneSelections[key] = choice;
          occupied.add(key);
          loaded++;
          success = true;
          NativeViewportController.traceLoadStage('Equipped ${category.name}: ${choice.name}');
          break;
        } catch (error) {
          NativeViewportController.traceLoadStage('Skipped ${category.name}: ${choice.name} (${error.runtimeType})');
        }
      }
      if (!success) failures.add(category.name);
    }
    if (!mounted) return;
    if (_nativeViewport.error == null) await _nativeViewport.frameAllModels();
    if (!mounted) return;
    if (failures.isNotEmpty) setState(() => _assetError = 'Could not equip: ${failures.join(", ")}. Choose another variation.');
    _workspace.setBusy(false, status: 'Equipped ${_sceneSelections.length} models' +
        (failures.isEmpty ? '' : ' · ${failures.length} categories unavailable'));
    _scheduleLocalAutosave();
  }

  Future<void> _showMaterials() async {
    if (_cloudLoading || _assetLoading) return;
    final selectedKey = _selectedAsset == null ? null : _nativeSceneKey(_selectedAsset!);
    final names = <String, String>{
      for (final entry in _sceneSelections.entries) entry.key: entry.value.name,
    };
    await showDialog<void>(context: context, barrierColor: Colors.black12, builder: (_) => _BuilderMaterialDialog(
      viewport: _nativeViewport, selectedScene: selectedKey, assetNames: names,
    ));
  }

  Future<void> _saveCurrentDesign() async {
    final product = _selectedProduct;
    if (product == null) {
      _workspace.setBusy(false, status: 'Select a product before saving');
      return;
    }

    _workspace.setBusy(true, status: 'Saving Builder design…');
    try {
      await _persistence.saveSnapshot(
        productId: product.id,
        productName: product.name,
        sceneSelections: _sceneSelections,
        viewport: _nativeViewport,
        rig: _nativeRig,
      );
      final cloudId = await _persistence.saveCloudSnapshot(
        productId: product.id,
        productName: product.name,
        sceneSelections: _sceneSelections,
        viewport: _nativeViewport,
        rig: _nativeRig,
      );
      if (!mounted) return;
      _workspace.setBusy(
        false,
        status: cloudId == null
            ? 'Design v5 saved locally · ${_sceneSelections.length} scenes'
            : 'Design v5 saved locally + cloud · ${_sceneSelections.length} scenes',
      );
    } catch (_) {
      if (!mounted) return;
      _workspace.setBusy(false, status: 'Design save failed');
    }
  }

  Future<void> _exportCurrentStl() async {
    if (_selectedProduct?.creditsEnabled == true) {
      _workspace.setBusy(false, status: 'Credit-based exports must be completed on FreshSTL.com.');
      return;
    }
    final productName = _selectedProduct?.name ?? 'fresh-builder';
    _workspace.setBusy(true, status: 'Baking current pose to STL…');
    try {
      final result = await _persistence.exportCurrentStl(
        productName: productName,
        viewport: _nativeViewport,
      );
      if (!mounted) return;
      final validation = result.validation;
      final quality = validation.watertight
          ? 'Clean'
          : 'Warnings: ${validation.connectedComponents} shells, '
              '${validation.boundaryEdges} boundary, '
              '${validation.nonManifoldEdges} non-manifold, '
              '${validation.inconsistentWindingEdges} winding';
      _workspace.setBusy(
        false,
        status:
            'STL saved · $quality · '
            '${result.triangleCount} triangles',
      );
    } on BuilderExportValidationException catch (error) {
      if (!mounted) return;
      _workspace.setBusy(false, status: error.message);
    } catch (_) {
      if (!mounted) return;
      _workspace.setBusy(false, status: 'STL export failed');
    }
  }

  BuilderAssetChoice? _savedChoice(BuilderSavedAsset saved) {
    final data = _cloudData;
    if (data == null) return null;

    BuilderCloudAsset? asset;
    for (final candidate in data.assets) {
      if (candidate.id == saved.assetId) {
        asset = candidate;
        break;
      }
    }
    if (asset == null) return null;

    BuilderCloudVariation? variation;
    final variationId = saved.variationId;
    if (variationId != null && variationId.isNotEmpty) {
      for (final candidate in asset.variations) {
        if (candidate.id == variationId) {
          variation = candidate;
          break;
        }
      }
    }
    return BuilderAssetChoice(asset: asset, variation: variation);
  }

  Future<void> _restoreCurrentDesign() async {
    final product = _selectedProduct;
    final cache = _assetCache;
    if (product == null || cache == null || _cloudData == null) {
      _workspace.setBusy(false, status: 'Open a cloud product before restore');
      return;
    }

    _workspace.setBusy(true, status: 'Restoring Design v5…');
    try {
      final choice = await showBuilderSavedDesignPicker(
        context: context,
        productId: product.id,
      );
      if (!mounted || choice == null) {
        _workspace.setBusy(false, status: null);
        return;
      }

      final saved = switch (choice) {
        BuilderCloudRestoreChoice(:final design) =>
          BuilderDesignSnapshot.fromJson(design.design),
        BuilderLocalRestoreChoice() => await _persistence.loadSnapshot(
            productName: product.name,
          ),
      };
      if (saved == null) {
        _workspace.setBusy(false, status: 'No saved Design v5 found');
        return;
      }
      if (saved.productId.isNotEmpty && saved.productId != product.id) {
        _workspace.setBusy(false, status: 'Saved design belongs to another product');
        return;
      }

      await _nativeRig.reset();
      _workspace.cancelPoseGesture();
      _workspace.cancelAssetTransformGesture();
      await _nativeViewport.clearScenes();
      _sceneSelections.clear();

      BuilderAssetChoice? selected;
      for (final item in saved.assets) {
        final choice = _savedChoice(item);
        if (choice == null) continue;
        final local = await cache.getOrDownload(choice);
        await _nativeViewport.upsertLocalScene(
          sceneKey: item.sceneKey,
          path: local.file.path,
          metersPerUnit: _metersPerUnit(choice),
        );
        _sceneSelections[item.sceneKey] = choice;
        if (item.sceneKey != _baseCharacterSceneKey) {
          selected ??= choice;
        }
      }

      for (final entry in saved.transforms.entries) {
        if (_nativeViewport.hasLoadedScene(entry.key)) {
          await _nativeViewport.setSceneTransform(
            sceneKey: entry.key,
            transform: entry.value,
          );
        }
      }

      if (_nativeViewport.hasLoadedScene(_baseCharacterSceneKey)) {
        await _nativeRig.restoreDesignPose(
          viewport: _nativeViewport,
          sceneKey: _baseCharacterSceneKey,
          pose: saved.pose,
        );
      }

      if (mounted) {
        setState(() {
          _selectedAsset = selected;
          _cachedAsset = null;
          _assetError = null;
          _assetLoading = false;
        });
      }
      _workspace.setRigVisible(_nativeRig.mode != BridgeRigMode.none);
    if(mode!=BridgeRigMode.none && _nativeViewport.hasLoadedScene(_baseCharacterSceneKey)) {
      await _nativeViewport.refreshJointScreenPoints(_baseCharacterSceneKey);
    }
      _workspace.setBusy(
        false,
        status: 'Design v5 restored · ${_sceneSelections.length} scenes',
      );
    } catch (_) {
      if (!mounted) return;
      _workspace.setBusy(false, status: 'Design restore failed');
    }
  }

  Future<void> _validateCurrentPrint() async {
    _workspace.setBusy(true, status: 'Validating printable geometry…');
    try {
      final report = await _persistence.validateCurrentPrint(
        viewport: _nativeViewport,
      );
      if (!mounted) return;
      final state = report.watertight ? 'Watertight' : 'Needs repair';
      _workspace.setBusy(
        false,
        status:
            '$state · '
            '${report.sizeXmm.toStringAsFixed(1)} × '
            '${report.sizeYmm.toStringAsFixed(1)} × '
            '${report.sizeZmm.toStringAsFixed(1)} mm · '
            '${report.connectedComponents} shells · '
            '${report.triangleCount} tris · '
            '${report.boundaryEdges} boundary · '
            '${report.nonManifoldEdges} non-manifold · '
            '${report.inconsistentWindingEdges} winding · '
            '${report.degenerateTriangles} degenerate',
      );
    } catch (_) {
      if (!mounted) return;
      _workspace.setBusy(false, status: 'Print validation failed');
    }
  }

  Future<void> _repairAndExport() async {
    if (_selectedProduct?.creditsEnabled == true) {
      _workspace.setBusy(false, status: 'Credit-based exports must be completed on FreshSTL.com.');
      return;
    }
    final productName = _selectedProduct?.name ?? 'fresh-builder';
    _workspace.setBusy(true, status: 'Previewing safe print repair…');
    try {
      final preview = await _persistence.previewSafeRepair(
        viewport: _nativeViewport,
      );
      if (!mounted) return;

      _workspace.setBusy(false, status: null);
      final choice = await showDialog<String>(
        context: context,
        builder: (dialogContext) {
          final colors = Theme.of(dialogContext).colorScheme;
          final topology = preview.watertight
              ? 'Watertight after safe repair'
              : 'Topology warnings remain after safe repair';
          return AlertDialog(
            title: const Text('Safe Repair & Export'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    topology,
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: preview.watertight
                          ? colors.primary
                          : colors.error,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Removed ${preview.removedInvalidTriangles} invalid and '
                    '${preview.removedDegenerateTriangles} degenerate triangles. '
                    '${preview.keptTriangles} triangles remain.',
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Remaining: ${preview.remainingShells} shells · '
                    '${preview.remainingBoundaryEdges} boundary · '
                    '${preview.remainingNonManifoldEdges} non-manifold · '
                    '${preview.remainingWindingEdges} winding.',
                    style: TextStyle(
                      fontSize: 11,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Safe Repair does not boolean-union shells or change the '
                    'Builder scene. It only cleans the baked export copy.',
                    style: TextStyle(
                      fontSize: 10,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              OutlinedButton(
                onPressed: () =>
                    Navigator.of(dialogContext).pop('stl'),
                child: const Text('Repair → STL'),
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.of(dialogContext).pop('3mf'),
                child: const Text('Repair → 3MF'),
              ),
            ],
          );
        },
      );

      if (!mounted || choice == null) return;
      _workspace.setBusy(
        true,
        status: choice == 'stl'
            ? 'Repairing baked geometry → STL…'
            : 'Repairing baked geometry → 3MF…',
      );

      final result = choice == 'stl'
          ? await _persistence.exportRepairedStl(
              productName: productName,
              viewport: _nativeViewport,
            )
          : await _persistence.exportRepaired3mf(
              productName: productName,
              viewport: _nativeViewport,
            );

      if (!mounted) return;
      final repair = result.repair;
      final quality = repair.watertight
          ? 'Watertight'
          : 'Warnings remain: ${repair.remainingShells} shells, '
              '${repair.remainingBoundaryEdges} boundary, '
              '${repair.remainingNonManifoldEdges} non-manifold, '
              '${repair.remainingWindingEdges} winding';
      _workspace.setBusy(
        false,
        status:
            'Repaired ${choice.toUpperCase()} saved · $quality · '
            '${result.triangleCount} triangles',
      );
    } catch (_) {
      if (!mounted) return;
      _workspace.setBusy(false, status: 'Safe repair/export failed');
    }
  }

  Future<void> _exportCurrent3mf() async {
    if (_selectedProduct?.creditsEnabled == true) {
      _workspace.setBusy(false, status: 'Credit-based exports must be completed on FreshSTL.com.');
      return;
    }
    final productName = _selectedProduct?.name ?? 'fresh-builder';
    _workspace.setBusy(true, status: 'Baking current pose to 3MF…');
    try {
      final result = await _persistence.exportCurrent3mf(
        productName: productName,
        viewport: _nativeViewport,
      );
      if (!mounted) return;
      final validation = result.validation;
      final quality = validation.watertight
          ? 'Clean'
          : 'Warnings: ${validation.connectedComponents} shells, '
              '${validation.boundaryEdges} boundary, '
              '${validation.nonManifoldEdges} non-manifold, '
              '${validation.inconsistentWindingEdges} winding';
      _workspace.setBusy(
        false,
        status:
            '3MF saved · $quality · '
            '${result.triangleCount} triangles',
      );
    } on BuilderExportValidationException catch (error) {
      if (!mounted) return;
      _workspace.setBusy(false, status: error.message);
    } catch (_) {
      if (!mounted) return;
      _workspace.setBusy(false, status: '3MF export failed');
    }
  }

  Future<void> _setRigMode(BridgeRigMode mode) async {
    if (_workspace.navigationLocked || _workspace.busy) return;
    await _nativeRig.setMode(mode);
    if (!mounted) return;
    _workspace.setRigVisible(_nativeRig.mode != BridgeRigMode.none);
  }

  Future<void> _setHandOpen(bool open) async {
    await _nativeRig.setHandOpen(open);
    if (_nativeViewport.hasLoadedScene(_baseCharacterSceneKey)) {
      final affected = await _nativeViewport.setSceneHandOpen(
        sceneKey: _baseCharacterSceneKey,
        openAmount: open ? 1.0 : 0.0,
      );
      await _nativeViewport.refreshJointScreenPoints(
        _baseCharacterSceneKey,
      );
      if (affected == 0) {
        _workspace.setBusy(
          false,
          status: 'Hand pose saved · no Mixamo finger joints detected',
        );
      } else if (affected != null) {
        _workspace.setBusy(
          false,
          status: open
              ? 'Hands opened · $affected finger joints'
              : 'Hands closed · $affected finger joints',
        );
      }
    }
  }

  Future<void> _selectFkBone(String? bone) async {
    await _nativeRig.selectBone(bone);
  }

  Future<void> _beginFkGesture() async {
    if (!_nativeViewport.hasLoadedScene(_baseCharacterSceneKey)) return;
    _workspace.beginPoseGesture();
    await _nativeRig.beginGesture();
  }

  void _updateFkAxis(String axis, double value) {
    final bone = _nativeRig.selectedBone;
    if (bone == null || !_nativeViewport.hasLoadedScene(_baseCharacterSceneKey)) return;
    final constraint = resolveRigBoneConstraints(data: _cloudData)[bone];
    if (constraint != null && !constraint.allows(axis)) return;
    final clampedValue = constraint?.clamp(axis, value) ?? value;
    final current = _nativeRig.selectedFkRotation;
    _nativeRig.updateFkRotation(
      viewport: _nativeViewport,
      sceneKey: _baseCharacterSceneKey,
      bone: bone,
      x: axis == 'x' ? clampedValue : (current?.x ?? 0.0),
      y: axis == 'y' ? clampedValue : (current?.y ?? 0.0),
      z: axis == 'z' ? clampedValue : (current?.z ?? 0.0),
    );
  }

  Future<void> _commitFkGesture() async {
    try {
      await _nativeRig.commitGesture();
      await _nativeViewport.refreshJointScreenPoints(
        _baseCharacterSceneKey,
      );
    } finally {
      _workspace.commitPoseGesture();
    }
  }

  Future<void> _cancelFkGesture() async {
    try {
      await _nativeRig.cancelGesture(
        viewport: _nativeViewport,
        sceneKey: _baseCharacterSceneKey,
      );
    } finally {
      _workspace.cancelPoseGesture();
    }
  }

  Future<void> _undoRig() async {
    if (!_nativeRig.canUndo ||
        !_nativeViewport.hasLoadedScene(_baseCharacterSceneKey)) {
      return;
    }
    await _nativeRig.undo(
      viewport: _nativeViewport,
      sceneKey: _baseCharacterSceneKey,
    );
  }

  Future<void> _redoRig() async {
    if (!_nativeRig.canRedo ||
        !_nativeViewport.hasLoadedScene(_baseCharacterSceneKey)) {
      return;
    }
    await _nativeRig.redo(
      viewport: _nativeViewport,
      sceneKey: _baseCharacterSceneKey,
    );
  }

  Future<void> _toggleMobileRigEditor(BridgeRigMode mode) async {
    final next = _nativeRig.mode == mode ? BridgeRigMode.none : mode;
    await _setRigMode(next);
    if (!mounted || next == BridgeRigMode.none) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final colors = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.only(
              left: 14,
              right: 14,
              bottom: MediaQuery.viewInsetsOf(sheetContext).bottom + 14,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.72,
              ),
              child: SingleChildScrollView(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: ListenableBuilder(
                      listenable: Listenable.merge([
                        _nativeRig,
                        _nativeViewport,
                        _workspace,
                      ]),
                      builder: (context, _) {
                        if (next == BridgeRigMode.ik) {
                          return _IkEditor(
                            chains: resolveIkChains(
                              data: _cloudData,
                              jointNames: _nativeViewport.sceneJointNames(
                                _baseCharacterSceneKey,
                              ),
                            ),
                            rigController: _nativeRig,
                            viewportController: _nativeViewport,
                            workspace: _workspace,
                            sceneKey: _baseCharacterSceneKey,
                          );
                        }
                        return _FkEditor(
                          jointNames: _nativeViewport.sceneJointNames(
                            _baseCharacterSceneKey,
                          ),
                          boneConstraints: resolveRigBoneConstraints(
                            data: _cloudData,
                          ),
                          selectedBone: _nativeRig.selectedBone,
                          rotation: _nativeRig.selectedFkRotation,
                          onBoneSelected: (bone) =>
                              unawaited(_selectFkBone(bone)),
                          onGestureStart: () =>
                              unawaited(_beginFkGesture()),
                          onAxisChanged: _updateFkAxis,
                          onGestureEnd: () =>
                              unawaited(_commitFkGesture()),
                          onGestureCancel: () =>
                              unawaited(_cancelFkGesture()),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );

    if (_workspace.navigationLocked) {
      await _cancelFkGesture();
    }
  }

  @override
  void dispose() {
    _nativeRig.removeListener(_scheduleLocalAutosave);
    _autosave.dispose();
    _assetCache?.dispose();
    _nativeRig.dispose();
    _nativeViewport.dispose();
    _workspace.dispose();
    super.dispose();
  }

  List<BuilderCloudCategory?> get _cloudNavigationCategories {
    final cloud = _cloudData;
    if (cloud == null) return const <BuilderCloudCategory?>[];

    final categories = <BuilderCloudCategory?>[...cloud.categories];
    final characterMode = cloud.config?.mode == null ||
        cloud.config?.mode == 'character';

    if (characterMode &&
        !cloud.categories.any((category) => category.type == 'pose')) {
      categories.insert(0, null);
    }
    return categories;
  }

  List<(IconData, String)> get _navigationCategories {
    final cloudCategories = _cloudNavigationCategories;
    if (cloudCategories.isEmpty) return fallbackCategories;

    return cloudCategories
        .map(
          (category) => category == null
              ? (Icons.accessibility_new_rounded, 'Pose')
              : (_iconForCategory(category), category.name),
        )
        .toList(growable: false);
  }

  BuilderCloudCategory? get _selectedCloudCategory {
    final categories = _cloudNavigationCategories;
    if (_selectedCategory < 0 || _selectedCategory >= categories.length) {
      return null;
    }
    return categories[_selectedCategory];
  }

  List<BuilderCloudAsset> get _visibleAssets {
    final cloud = _cloudData;
    if (cloud == null) return const <BuilderCloudAsset>[];

    final category = _selectedCloudCategory;
    if (category == null) {
      return cloud.assets
          .where((asset) => asset.type == 'pose')
          .toList(growable: false);
    }

    return cloud.assets
        .where(
          (asset) =>
              asset.categoryId == category.id ||
              asset.categorySlug == category.slug,
        )
        .toList(growable: false);
  }

  void _selectCategory(int index) {
    if (_cloudLoading || _assetLoading || _workspace.navigationLocked) return;
    setState(() {
      _selectedCategory = index;
      final category = _selectedCloudCategory;
      final choices = category == null ? const <BuilderAssetChoice>[] : _sceneSelections.values.where((choice) =>
        choice.asset.categoryId == category.id || choice.asset.categorySlug == category.slug);
      _selectedAsset = choices.isEmpty ? null : choices.first;
      _cachedAsset = null;
      _assetError = null;
      _assetLoading = false;
    });
  }

  Future<void> _applyPoseChoice(BuilderAssetChoice choice) async {
    if (!_nativeViewport.hasLoadedScene(_baseCharacterSceneKey)) {
      setState(()=>_assetError='Load a rigged base character first.');
      return;
    }
    final previous=_selectedAsset;
    setState(() { _assetLoading=true; _assetError=null; _selectedAsset=choice; _cachedAsset=null; });
    _workspace.setBusy(true,status:'Applying ${choice.name}');
    try {
      final pose=jsonMap(choice.metadata['pose']);
      if(pose['format']!='freshstl_pose_v1') {
        throw const FormatException('This preset uses a file-based animation clip. Native clip sampling is not yet supported.');
      }
      final rotations=resolvePresetRotations(data:_cloudData,
        jointNames:_nativeViewport.sceneJointNames(_baseCharacterSceneKey),pose:pose);
      await _nativeRig.applyPreset(viewport:_nativeViewport,sceneKey:_baseCharacterSceneKey,
        name:choice.name,rotations:rotations);
      if(!mounted) return;
      _workspace.setRigVisible(false);
      _workspace.setBusy(false,status:'Pose: ${choice.name}');
      _scheduleLocalAutosave();
    } catch(error) {
      if(!mounted) return;
      setState((){_selectedAsset=previous; _assetError=error.toString();});
      _workspace.setBusy(false,status:'Pose failed');
    } finally {
      if(mounted) setState(()=>_assetLoading=false);
    }
  }

  Future<void> _selectAsset(BuilderAssetChoice choice) async {
    if (_cloudLoading || _assetLoading || _workspace.navigationLocked) return;
    if (choice.asset.type == 'pose' || choice.asset.role == 'pose') {
      await _applyPoseChoice(choice);
      return;
    }
    final selectionKey = choice.selectionKey;
    final existingKey = _nativeSceneKey(choice);
    if (_sceneSelections[existingKey]?.selectionKey == selectionKey && _nativeViewport.hasLoadedScene(existingKey)) {
      setState(() { _selectedAsset = choice; _assetError = null; });
      return;
    }
    final previousChoice = _sceneSelections[existingKey];
    setState(() {
      _selectedAsset = choice;
      _cachedAsset = null;
      _assetError = null;
      _assetLoading = choice.asset.type != 'pose';
    });
    _workspace.setBusy(choice.asset.type != 'pose', status: 'Preparing ${choice.name}');

    if (choice.asset.type == 'curve_text') {
      setState(() { _assetLoading = false; _assetError = 'This asset editor is available on FreshSTL.com; desktop support is pending.'; });
      _workspace.setBusy(false, status: 'Use the web Builder for this asset type');
      return;
    }

    final cache = _assetCache;
    if (cache == null) {
      if (!mounted) return;
      setState(() {
        _assetLoading = false;
        _assetError = 'Cloud asset cache is unavailable.';
        _selectedAsset = previousChoice;
      });
      _workspace.setBusy(false, status: 'Cloud cache unavailable');
      return;
    }

    try {
      void progress(String status) {
        if (mounted && _selectedAsset?.selectionKey == selectionKey && _workspace.status != status) {
          _workspace.setBusy(true, status: status);
        }
      }
      final local = await cache.getOrDownload(choice, onProgress: progress);
      if (!mounted || _selectedAsset?.selectionKey != selectionKey) return;
      setState(() {
        _cachedAsset = local;
      });

      _workspace.setBusy(true, status: 'Loading native scene');
      final nativeSceneKey = _nativeSceneKey(choice);
      await _nativeViewport.upsertLocalScene(
        sceneKey: nativeSceneKey,
        path: local.file.path,
        metersPerUnit: _metersPerUnit(choice),
        onProgress: progress,
      );
      if (!mounted || _selectedAsset?.selectionKey != selectionKey) return;
      if (!_nativeViewport.hasLoadedScene(nativeSceneKey) || !_nativeViewport.textureAvailable) {
        throw StateError('Asset did not reach the visible viewport.');
      }
      setState(() { _assetLoading = false; _cloudError = null; });
      _sceneSelections[nativeSceneKey] = choice;
      if (_nativeRig.snapshot?.preset.isNotEmpty == true && _nativeViewport.hasLoadedScene(_baseCharacterSceneKey)) {
        await _nativeRig.syncViewport(_nativeViewport,_baseCharacterSceneKey);
      }
      _scheduleLocalAutosave();

      if (!mounted || _selectedAsset?.selectionKey != selectionKey) return;
      final nativeScene = _nativeViewport.sceneStatus;
      _workspace.setBusy(
        false,
        status: nativeScene?.loadedToGpu == true
            ? 'GPU scene ready'
            : local.cacheHit
                ? 'Loaded from cache'
                : 'Asset ready',
      );
    } catch (error) {
      if (!mounted || _selectedAsset?.selectionKey != selectionKey) return;
      setState(() {
        _assetLoading = false;
        _assetError = error.toString();
        _selectedAsset = previousChoice;
        _cachedAsset = null;
      });
      _workspace.setBusy(false, status: 'Asset failed');
    }
  }

  String _nativeSceneKey(BuilderAssetChoice choice) {
    final role = choice.asset.role.trim().toLowerCase();
    if (role == 'base_character' || choice.asset.type == 'base_character') {
      return 'role:base_character';
    }
    if (role == 'stand' || role == 'pedestal') {
      return 'role:stand';
    }

    BuilderCloudCategory? category;
    for (final item in _cloudData?.categories ?? const <BuilderCloudCategory>[]) {
      if (item.id == choice.asset.categoryId ||
          item.slug == choice.asset.categorySlug) {
        category = item;
        break;
      }
    }

    final selectionMode = category?.selectionMode.toLowerCase();
    if (selectionMode == 'multiple' ||
        selectionMode == 'multi' ||
        selectionMode == 'many') {
      return 'selection:${choice.selectionKey}';
    }

    final slot = category?.slot?.trim();
    if (slot != null && slot.isNotEmpty) return 'slot:$slot';
    if (choice.asset.categoryId?.isNotEmpty == true) {
      return 'category:${choice.asset.categoryId}';
    }
    if (choice.asset.categorySlug?.isNotEmpty == true) {
      return 'category:${choice.asset.categorySlug}';
    }
    return 'asset:${choice.assetId}';
  }

  String? get _selectedTransformSceneKey {
    final choice = _selectedAsset;
    if (choice == null || choice.asset.type == 'pose') return null;
    final sceneKey = _nativeSceneKey(choice);
    if (_cloudLoading || _assetLoading || _sceneSelections[sceneKey]?.selectionKey != choice.selectionKey) return null;
    if (!_nativeViewport.hasLoadedScene(sceneKey)) return null;
    return sceneKey;
  }

  String? _activeTransformSceneKey;

  void _beginSelectedAssetTransform() {
    if (_workspace.busy || _workspace.navigationLocked) return;
    final sceneKey = _selectedTransformSceneKey;
    if (sceneKey == null) return;
    _activeTransformSceneKey = sceneKey;
    _workspace.beginAssetTransformGesture();
    _nativeViewport.beginSceneTransformGesture(sceneKey);
  }

  Future<void> _commitSelectedAssetTransform() async {
    final sceneKey = _activeTransformSceneKey;
    if (sceneKey == null) return;
    try {
      await _nativeViewport.commitSceneTransformGesture(sceneKey);
    } catch (error) {
      if (mounted) setState(() => _assetError = 'Transform failed: $error');
    } finally {
      _activeTransformSceneKey = null;
      _workspace.commitAssetTransformGesture();
      _scheduleLocalAutosave();
    }
  }

  Future<void> _cancelSelectedAssetTransform() async {
    final sceneKey = _activeTransformSceneKey;
    if (sceneKey == null) return;
    try {
      await _nativeViewport.cancelSceneTransformGesture(sceneKey);
    } catch (error) {
      if (mounted) setState(() => _assetError = 'Transform cancellation failed: $error');
    } finally {
      _activeTransformSceneKey = null;
      _workspace.cancelAssetTransformGesture();
    }
  }

  Future<void> _undoSelectedAssetTransform() async {
    final sceneKey = _selectedTransformSceneKey;
    if (sceneKey == null) return;
    await _nativeViewport.undoSceneTransform(sceneKey);
    _scheduleLocalAutosave();
  }

  Future<void> _redoSelectedAssetTransform() async {
    final sceneKey = _selectedTransformSceneKey;
    if (sceneKey == null) return;
    await _nativeViewport.redoSceneTransform(sceneKey);
    _scheduleLocalAutosave();
  }

  Future<void> _updateSelectedAssetTransform(NativeSceneTransform transform) async {
    final sceneKey = _activeTransformSceneKey;
    if (sceneKey == null) return;
    try {
      await _nativeViewport.setSceneTransform(sceneKey: sceneKey, transform: transform);
    } catch (_) {
      // The controller exposes sceneError. The gesture completion reports
      // the failure once, rather than rebuilding the UI for each mouse event.
    }
  }

  double _metersPerUnit(BuilderAssetChoice choice) {
    final metadata = choice.metadata;
    final raw = metadata['metersPerBlenderUnit'] ??
        metadata['meters_per_blender_unit'] ??
        metadata['metersPerUnit'];
    if (raw is num && raw.toDouble().isFinite && raw.toDouble() > 0) {
      return raw.toDouble();
    }

    final sourceUnit = (metadata['sourceUnit'] ?? metadata['unit'])
        ?.toString()
        .trim()
        .toLowerCase();
    return switch (sourceUnit) {
      'mm' || 'millimeter' || 'millimeters' => 0.001,
      'cm' || 'centimeter' || 'centimeters' => 0.01,
      _ => 1.0,
    };
  }

  IconData _iconForCategory(BuilderCloudCategory category) {
    final value = '${category.slug} ${category.type}'.toLowerCase();
    if (value.contains('pose')) return Icons.accessibility_new_rounded;
    if (value.contains('hat') || value.contains('head')) {
      return Icons.checkroom_rounded;
    }
    if (value.contains('base') || value.contains('stand')) {
      return Icons.layers_rounded;
    }
    if (value.contains('hand') || value.contains('sword')) {
      return Icons.sports_martial_arts_rounded;
    }
    if (value.contains('back')) return Icons.shield_outlined;
    if (value.contains('svg')) return Icons.draw_rounded;
    return Icons.category_outlined;
  }

  Future<void> _openProduct(BuilderProductSummary product) async {
    if (_cloudLoading || _assetLoading || _workspace.navigationLocked || !mounted) return;
    setState(() {
      _selectedProduct = product;
      _cloudLoading = true;
      _cloudData = null;
      _cloudError = null;
      _selectedCategory = 0;
      _selectedAsset = null;
      _cachedAsset = null;
      _assetError = null;
      _assetLoading = false;
    });

    try {
      _autosave.cancel();
      await _nativeRig.reset();
      if (!mounted) return;
      _workspace.cancelPoseGesture();
      _workspace.setRigVisible(false);
      await _nativeViewport.clearScenes();
      if (!mounted) return;
      _sceneSelections.clear();
      final data = await BuilderCloudRepository().loadBuilderData(product.id);
      if (!mounted || _selectedProduct?.id != product.id) return;
      setState(() { _cloudData = data; });
      if (data.assets.isEmpty) {
        setState(() { _cloudLoading = false; _cloudError = 'This published product has no uploaded Builder assets yet.'; });
        return;
      }
      await _preloadBaseCharacter(data);
      if (mounted && (_sceneSelections.isNotEmpty || data.config?.mode == 'static')) await _preloadDefaultAssets(data);
      if (mounted) setState(() => _cloudLoading = false);
    } catch (error) {
      if (!mounted || _selectedProduct?.id != product.id) return;
      setState(() {
        _cloudData = null;
        _cloudLoading = false;
        _cloudError = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 760;
            final desktop = constraints.maxWidth >= 1120;
            return Column(
              children: [
                _TopBar(
                  onToggleTheme: widget.onToggleTheme,
                  cloudReady: widget.cloudReady,
                  selectedProduct: _selectedProduct,
                  onProductSelected: _openProduct,
                  onMaterials: _cloudLoading || _assetLoading || _selectedProduct == null ? null : _showMaterials,
                  rigController: _nativeRig,
                  onUndo: () => unawaited(_undoRig()),
                  onRedo: () => unawaited(_redoRig()),
                ),
                Expanded(
                  child: widget.cloudReady && _selectedProduct == null
                      ? Center(child: FilledButton.icon(
                          onPressed: () => showBuilderLibrary(context, null, _openProduct),
                          icon: const Icon(Icons.grid_view_rounded),
                          label: const Text('Browse FreshSTL Builder products'),
                        ))
                      : compact
                      ? _mobileLayout()
                      : _wideLayout(desktop: desktop),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _wideLayout({required bool desktop}) {
    return Row(
      children: [
        CurrentBuilderCategoryRail(
          selected: _selectedCategory,
          categories: _navigationCategories,
          onSelect: _selectCategory,
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(children: [
              Expanded(child: Stack(
              children: [
                Positioned.fill(
                  child: NativeViewportSurface(
                    nativeController: _nativeViewport,
                    workspaceController: _workspace,
                    allowDirectOrbit: true,
                    child: BuilderViewport(
                    nativeController: _nativeViewport,
                    rigController: _nativeRig,
                    workspaceController: _workspace,
                    rigSceneKey: _baseCharacterSceneKey,
                    ikChains: resolveIkChains(
                      data: _cloudData,
                      jointNames: _nativeViewport.sceneJointNames(_baseCharacterSceneKey),
                    ),
                    boneConstraints: resolveRigBoneConstraints(data: _cloudData),
                    productName: _selectedProduct?.name,
                    assetCount: _cloudData?.assets.length,
                    cloudLoading: _cloudLoading,
                    cloudError: _cloudError,
                    selectedAssetName: _selectedAsset?.name,
                    localAssetPath: _cachedAsset?.file.path,
                    assetCacheHit: _cachedAsset?.cacheHit,
                    assetLoading: _assetLoading,
                    assetError: _assetError,
                  ),
                  ),
                ),
                Positioned.fill(
                  child: AssetViewportGizmo(
                    workspace: _workspace,
                    viewport: _nativeViewport,
                    sceneKey: _selectedTransformSceneKey,
                    onChanged: (transform) =>
                        unawaited(_updateSelectedAssetTransform(transform)),
                    onGestureStart: _beginSelectedAssetTransform,
                    onGestureEnd: () =>
                        unawaited(_commitSelectedAssetTransform()),
                    onGestureCancel: () =>
                        unawaited(_cancelSelectedAssetTransform()),
                  ),
                ),
                Positioned(
                  left: desktop ? 16 : 8,
                  top: desktop ? 54 : 38,
                  child: BuilderToolRail(
                    controller: _workspace,
                    compact: !desktop,
                  ),
                ),
                Positioned(
                  left: desktop ? 78 : 60,
                  top: desktop ? 54 : 38,
                  child: AssetTransformPanel(
                    workspace: _workspace,
                    viewport: _nativeViewport,
                    sceneKey: _selectedTransformSceneKey,
                    onChanged: (transform) =>
                        unawaited(_updateSelectedAssetTransform(transform)),
                    onGestureStart: _beginSelectedAssetTransform,
                    onGestureEnd: () =>
                        unawaited(_commitSelectedAssetTransform()),
                    onGestureCancel: () =>
                        unawaited(_cancelSelectedAssetTransform()),
                    onUndo: () =>
                        unawaited(_undoSelectedAssetTransform()),
                    onRedo: () =>
                        unawaited(_redoSelectedAssetTransform()),
                    compact: !desktop,
                  ),
                ),
                Positioned(
                  right: 10,
                  top: 8,
                  child: ListenableBuilder(
                    listenable: Listenable.merge([_workspace, _nativeViewport]),
                    builder: (context, _) => CurrentBuilderViewControls(
                      yaw: _nativeViewport.camera?.yaw ?? 0,
                      pitch: _nativeViewport.camera?.pitch ?? 0,
                      onZoom: (steps) => _nativeViewport.zoom(-steps, sensitivity: 0.18),
                      onFit: () => unawaited(_nativeViewport.frameAllModels()),
                      onPan: (dx, dy) => _nativeViewport.pan(dx, dy),
                      panActive: _workspace.panActive,
                      onTogglePan: _workspace.togglePan,
                      onView: (preset) {
                        _workspace.setViewPreset(preset.name);
                        unawaited(_nativeViewport.setViewPreset(preset.name));
                      },
                      onOrbit: (dx, dy) {
                        _nativeViewport.orbit(dx, dy);
                        _workspace.markOrbit();
                      },
                      disabled: _workspace.navigationLocked || _workspace.busy,
                    ),
                  ),
                ),
                if (!desktop)
                  Positioned(
                    right: 10,
                    top: 178,
                    child: ListenableBuilder(
                      listenable: Listenable.merge([_workspace, _nativeRig]),
                      builder: (context, _) => CurrentBuilderRigRail(
                        tablet: true,
                        ikActive: _nativeRig.mode == BridgeRigMode.ik,
                        fkActive: _nativeRig.mode == BridgeRigMode.fk,
                        handOpen: _nativeRig.handOpen,
                        onIk: () => unawaited(
                          _setRigMode(
                            _nativeRig.mode == BridgeRigMode.ik
                                ? BridgeRigMode.none
                                : BridgeRigMode.ik,
                          ),
                        ),
                        onFk: () => unawaited(
                          _setRigMode(
                            _nativeRig.mode == BridgeRigMode.fk
                                ? BridgeRigMode.none
                                : BridgeRigMode.fk,
                          ),
                        ),
                        onOpenHand: () => unawaited(_setHandOpen(true)),
                        onCloseHand: () => unawaited(_setHandOpen(false)),
                      ),
                    ),
                  ),
                Positioned(
                  left: 16,
                  bottom: 12,
                  right: 16,
                  child: BuilderViewportStatus(
                    controller: _workspace,
                    nativeController: _nativeViewport,
                    assetName: _selectedAsset?.name,
                    assetLoading: _assetLoading,
                    cacheHit: _cachedAsset?.cacheHit,
                  ),
                ),
              ],
            )),
            if (_cloudData != null) ...[
              const SizedBox(height: 10),
              CloudAssetDock(
                title: _selectedCloudCategory?.name ?? 'Pose',
                assets: _visibleAssets,
                selectedSelectionKey: _selectedAsset?.selectionKey,
                onSelected: _selectAsset,
              ),
            ],
            ]),
          ),
        ),
        if (desktop)
          SizedBox(
            width: 310,
            child: _RigPanel(
              rigController: _nativeRig,
              onModeChanged: (mode) => unawaited(_setRigMode(mode)),
              workspace: _workspace,
              jointNames: _nativeViewport.sceneJointNames(_baseCharacterSceneKey),
              onBoneSelected: (bone) => unawaited(_selectFkBone(bone)),
              onFkGestureStart: () => unawaited(_beginFkGesture()),
              onFkAxisChanged: _updateFkAxis,
              onFkGestureEnd: () => unawaited(_commitFkGesture()),
              onFkGestureCancel: () => unawaited(_cancelFkGesture()),
              viewportController: _nativeViewport,
              sceneKey: _baseCharacterSceneKey,
              ikChains: resolveIkChains(
                data: _cloudData,
                jointNames: _nativeViewport.sceneJointNames(_baseCharacterSceneKey),
              ),
              boneConstraints: resolveRigBoneConstraints(data: _cloudData),
              onOpenHand: () => unawaited(_setHandOpen(true)),
              onCloseHand: () => unawaited(_setHandOpen(false)),
              onSaveDesign: () => unawaited(_saveCurrentDesign()),
              onRestoreDesign: () => unawaited(_restoreCurrentDesign()),
              onValidatePrint: () => unawaited(_validateCurrentPrint()),
              onExportStl: () => unawaited(_exportCurrentStl()),
              onExport3mf: () => unawaited(_exportCurrent3mf()),
              onRepairExport: () => unawaited(_repairAndExport()),
            ),
          ),
      ],
    );
  }

  Widget _mobileLayout() {
    return Stack(
      children: [
        Positioned.fill(
          child: NativeViewportSurface(
            nativeController: _nativeViewport,
            workspaceController: _workspace,
            allowDirectOrbit: true,
            child: BuilderViewport(
            nativeController: _nativeViewport,
            rigController: _nativeRig,
            workspaceController: _workspace,
            rigSceneKey: _baseCharacterSceneKey,
            ikChains: resolveIkChains(
              data: _cloudData,
              jointNames: _nativeViewport.sceneJointNames(_baseCharacterSceneKey),
            ),
            boneConstraints: resolveRigBoneConstraints(data: _cloudData),
            productName: _selectedProduct?.name,
            assetCount: _cloudData?.assets.length,
            cloudLoading: _cloudLoading,
            cloudError: _cloudError,
            selectedAssetName: _selectedAsset?.name,
            localAssetPath: _cachedAsset?.file.path,
            assetCacheHit: _cachedAsset?.cacheHit,
            assetLoading: _assetLoading,
            assetError: _assetError,
          ),
          ),
        ),
        Positioned.fill(
          child: AssetViewportGizmo(
            workspace: _workspace,
            viewport: _nativeViewport,
            sceneKey: _selectedTransformSceneKey,
            onChanged: (transform) =>
                unawaited(_updateSelectedAssetTransform(transform)),
            onGestureStart: _beginSelectedAssetTransform,
            onGestureEnd: () =>
                unawaited(_commitSelectedAssetTransform()),
            onGestureCancel: () =>
                unawaited(_cancelSelectedAssetTransform()),
          ),
        ),
        Positioned(
          left: 0,
          top: 44,
          child: BuilderToolRail(controller: _workspace, compact: true),
        ),
        Positioned(
          left: 50,
          top: 44,
          child: AssetTransformPanel(
            workspace: _workspace,
            viewport: _nativeViewport,
            sceneKey: _selectedTransformSceneKey,
            onChanged: (transform) =>
                unawaited(_updateSelectedAssetTransform(transform)),
            onGestureStart: _beginSelectedAssetTransform,
            onGestureEnd: () =>
                unawaited(_commitSelectedAssetTransform()),
            onGestureCancel: () =>
                unawaited(_cancelSelectedAssetTransform()),
            onUndo: () =>
                unawaited(_undoSelectedAssetTransform()),
            onRedo: () =>
                unawaited(_redoSelectedAssetTransform()),
            compact: true,
          ),
        ),
        Positioned(
          right: 8,
          top: 8,
          child: ListenableBuilder(
            listenable: Listenable.merge([_workspace, _nativeViewport]),
            builder: (context, _) => CurrentBuilderViewControls(
              yaw: _nativeViewport.camera?.yaw ?? 0,
              pitch: _nativeViewport.camera?.pitch ?? 0,
              onZoom: (steps) => _nativeViewport.zoom(-steps, sensitivity: 0.18),
              onFit: () => unawaited(_nativeViewport.frameAllModels()),
              onPan: (dx, dy) => _nativeViewport.pan(dx, dy),
              panActive: _workspace.panActive,
              onTogglePan: _workspace.togglePan,
              onView: (preset) {
                _workspace.setViewPreset(preset.name);
                unawaited(_nativeViewport.setViewPreset(preset.name));
              },
              onOrbit: (dx, dy) {
                _nativeViewport.orbit(dx, dy);
                _workspace.markOrbit();
              },
              disabled: _workspace.navigationLocked || _workspace.busy,
            ),
          ),
        ),
        Positioned(
          right: 8,
          top: 178,
          child: ListenableBuilder(
            listenable: Listenable.merge([_workspace, _nativeRig]),
                      builder: (context, _) => CurrentBuilderRigRail(
              ikActive: _nativeRig.mode == BridgeRigMode.ik,
              fkActive: _nativeRig.mode == BridgeRigMode.fk,
              handOpen: _nativeRig.handOpen,
              onIk: () => unawaited(
                _toggleMobileRigEditor(BridgeRigMode.ik),
              ),
              onFk: () => unawaited(
                _toggleMobileRigEditor(BridgeRigMode.fk),
              ),
              onOpenHand: () => unawaited(_setHandOpen(true)),
                        onCloseHand: () => unawaited(_setHandOpen(false)),
            ),
          ),
        ),
        Positioned(
          left: 52,
          top: 8,
          right: 92,
          child: BuilderViewportStatus(
            controller: _workspace,
            nativeController: _nativeViewport,
            assetName: _selectedAsset?.name,
            assetLoading: _assetLoading,
            cacheHit: _cachedAsset?.cacheHit,
          ),
        ),
        Positioned(
          right: 8,
          bottom: _cloudData == null ? 72 : 164,
          child: BuilderPersistenceActions(
            compact: true,
            onSave: () => unawaited(_saveCurrentDesign()),
            onRestore: () => unawaited(_restoreCurrentDesign()),
            onValidate: () => unawaited(_validateCurrentPrint()),
            onExportStl: () => unawaited(_exportCurrentStl()),
            onExport3mf: () => unawaited(_exportCurrent3mf()),
            onRepairExport: () => unawaited(_repairAndExport()),
          ),
        ),
        if (_cloudData != null)
          Positioned(
            left: 8,
            right: 8,
            bottom: 72,
            child: CloudAssetDock(
              compact: true,
              title: _selectedCloudCategory?.name ?? 'Pose',
              assets: _visibleAssets,
              selectedSelectionKey: _selectedAsset?.selectionKey,
              onSelected: _selectAsset,
            ),
          ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: CurrentBuilderMobileCategoryNav(
            selected: _selectedCategory,
            categories: _navigationCategories,
            onSelect: _selectCategory,
          ),
        ),
      ],
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.onToggleTheme, required this.cloudReady,
    required this.selectedProduct, required this.onProductSelected,
    required this.rigController, required this.onUndo, required this.onRedo,
    required this.onMaterials,
  });
  final VoidCallback onToggleTheme;
  final bool cloudReady;
  final BuilderProductSummary? selectedProduct;
  final ValueChanged<BuilderProductSummary> onProductSelected;
  final NativeRigController rigController;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback? onMaterials;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: rigController,
      builder: (context, _) => LayoutBuilder(builder: (context, constraints) {
        final wide = constraints.maxWidth >= 850;
        return Container(
          height: 60,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: colors.surface,
            border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor))),
          child: Row(children: [
            Container(width: 36, height: 36,
              decoration: BoxDecoration(color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(10)),
              child: const Builder3DIcon('view-cube', size: 30)),
            if (wide) ...[
              const SizedBox(width: 10),
              const Text('FreshBuilder', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(width: 16),
              const SizedBox(height: 26, child: VerticalDivider(width: 1)),
              const SizedBox(width: 16),
            ],
            const SizedBox(width: 8),
            Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(selectedProduct?.name ?? 'Product library', maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                if (wide) Text(selectedProduct == null ? 'Choose a model to customize' : 'Builder workspace',
                  style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant)),
              ])),
            if (wide) ...[
              OutlinedButton.icon(onPressed: cloudReady
                ? () => showBuilderLibrary(context, selectedProduct, onProductSelected) : null,
                icon: const Icon(Icons.grid_view_rounded, size: 17),
                label: const Text('Library')),
              const SizedBox(width: 12),
            ] else CloudProductPickerButton(cloudReady: cloudReady,
              selectedProduct: selectedProduct, onSelected: onProductSelected),
            if (wide) ...[
              OutlinedButton.icon(onPressed: onMaterials, icon: const Icon(Icons.palette_outlined, size: 18),
                label: const Text('Colors & Material')),
              const SizedBox(width: 8),
            ] else _HeaderIconButton(icon: Icons.palette_outlined, tooltip: 'Colors & Material', onPressed: onMaterials),
            _HeaderIconButton(icon: Icons.undo_rounded, tooltip: 'Undo pose',
              onPressed: rigController.canUndo ? onUndo : null),
            _HeaderIconButton(icon: Icons.redo_rounded, tooltip: 'Redo pose',
              onPressed: rigController.canRedo ? onRedo : null),
            _HeaderIconButton(icon: Theme.of(context).brightness == Brightness.dark
              ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              tooltip: 'Switch light / dark theme', onPressed: onToggleTheme),
            CloudAccountButton(cloudReady: cloudReady),
          ]),
        );
      }),
    );
  }
}

class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: Tooltip(
        message: tooltip,
        child: AnimatedOpacity(
          opacity: onPressed == null ? 0.38 : 1,
          duration: const Duration(milliseconds: 120),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onPressed,
            child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
              child: Icon(icon, size: 17),
            ),
          ),
        ),
      ),
    );
  }
}

class _RigPanel extends StatelessWidget {
  const _RigPanel({
    required this.rigController,
    required this.onModeChanged,
    required this.workspace,
    required this.jointNames,
    required this.onBoneSelected,
    required this.onFkGestureStart,
    required this.onFkAxisChanged,
    required this.onFkGestureEnd,
    required this.onFkGestureCancel,
    required this.viewportController,
    required this.sceneKey,
    required this.ikChains,
    required this.boneConstraints,
    required this.onOpenHand,
    required this.onCloseHand,
    required this.onSaveDesign,
    required this.onRestoreDesign,
    required this.onValidatePrint,
    required this.onExportStl,
    required this.onExport3mf,
    required this.onRepairExport,
  });

  final NativeRigController rigController;
  final ValueChanged<BridgeRigMode> onModeChanged;
  final BuilderWorkspaceController workspace;
  final List<String> jointNames;
  final ValueChanged<String?> onBoneSelected;
  final VoidCallback onFkGestureStart;
  final void Function(String axis, double value) onFkAxisChanged;
  final VoidCallback onFkGestureEnd;
  final VoidCallback onFkGestureCancel;
  final NativeViewportController viewportController;
  final String sceneKey;
  final List<IkChainBinding> ikChains;
  final Map<String, RigBoneConstraintBinding> boneConstraints;
  final VoidCallback onOpenHand;
  final VoidCallback onCloseHand;
  final VoidCallback onSaveDesign;
  final VoidCallback onRestoreDesign;
  final VoidCallback onValidatePrint;
  final VoidCallback onExportStl;
  final VoidCallback onExport3mf;
  final VoidCallback onRepairExport;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.985),
        border: Border(
          left: BorderSide(color: Theme.of(context).dividerColor),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 42,
            offset: const Offset(-14, 0),
          ),
        ],
      ),
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: colors.primary.withValues(alpha: 0.18),
              ),
              boxShadow: [
                BoxShadow(
                  color: colors.primary.withValues(alpha: 0.07),
                  blurRadius: 22,
                ),
              ],
            ),
            child: ListenableBuilder(
              listenable: Listenable.merge([workspace, rigController, viewportController]),
              builder: (context, _) {
                final mode = rigController.mode;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Pose & Rig',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      mode == BridgeRigMode.none
                          ? 'Rig controls'
                          : '${mode.name.toUpperCase()} active',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.3,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest.withValues(alpha: 0.38),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Theme.of(context).dividerColor),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _SegmentRigButton(
                              label: 'IK',
                              selected: mode == BridgeRigMode.ik,
                              onTap: () => onModeChanged(
                                mode == BridgeRigMode.ik ? BridgeRigMode.none : BridgeRigMode.ik,
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: _SegmentRigButton(
                              label: 'FK',
                              selected: mode == BridgeRigMode.fk,
                              onTap: () => onModeChanged(
                                mode == BridgeRigMode.fk ? BridgeRigMode.none : BridgeRigMode.fk,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () {},
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 52),
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHighest.withValues(alpha: 0.24),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Theme.of(context).dividerColor),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: colors.primary.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Icon(
                                Icons.auto_awesome_rounded,
                                size: 17,
                                color: colors.primary,
                              ),
                            ),
                            const SizedBox(width: 9),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'POSE',
                                    style: TextStyle(
                                      fontSize: 8,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 1.1,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    'Default',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right_rounded, size: 18),
                          ],
                        ),
                      ),
                    ),
                    if (mode == BridgeRigMode.ik) ...[
                      const SizedBox(height: 14),
                      _IkEditor(
                        chains: ikChains,
                        rigController: rigController,
                        viewportController: viewportController,
                        workspace: workspace,
                        sceneKey: sceneKey,
                      ),
                    ],
                    if (mode == BridgeRigMode.fk) ...[
                      const SizedBox(height: 14),
                      _FkEditor(
                        jointNames: jointNames,
                        boneConstraints: boneConstraints,
                        selectedBone: rigController.selectedBone,
                        rotation: rigController.selectedFkRotation,
                        onBoneSelected: onBoneSelected,
                        onGestureStart: onFkGestureStart,
                        onAxisChanged: onFkAxisChanged,
                        onGestureEnd: onFkGestureEnd,
                        onGestureCancel: onFkGestureCancel,
                      ),
                    ],
                    const SizedBox(height: 14),
                    const Text(
                      'Hands',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _HandStateButton(
                            label: 'Open',
                            selected: rigController.handOpen,
                            onTap: onOpenHand,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: _HandStateButton(
                            label: 'Close',
                            selected: !rigController.handOpen,
                            onTap: onCloseHand,
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          BuilderPersistenceActions(
            onSave: onSaveDesign,
            onRestore: onRestoreDesign,
            onValidate: onValidatePrint,
            onExportStl: onExportStl,
            onExport3mf: onExport3mf,
            onRepairExport: onRepairExport,
          ),
        ],
      ),
    );
  }
}

class _IkEditor extends StatefulWidget {
  const _IkEditor({
    required this.chains,
    required this.rigController,
    required this.viewportController,
    required this.workspace,
    required this.sceneKey,
  });

  final List<IkChainBinding> chains;
  final NativeRigController rigController;
  final NativeViewportController viewportController;
  final BuilderWorkspaceController workspace;
  final String sceneKey;

  @override
  State<_IkEditor> createState() => _IkEditorState();
}

class _IkEditorState extends State<_IkEditor> {
  IkChainBinding? _selected;
  ({double x, double y, double z})? _baseTarget;
  ({double x, double y, double z})? _pole;
  double _reach = 0.1;
  double _offsetX = 0;
  double _offsetY = 0;
  double _offsetZ = 0;
  bool _loading = false;

  @override
  void didUpdateWidget(covariant _IkEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final authoritative = widget.rigController.selectedEffector;
    if (authoritative != null && authoritative != _selected?.effector) {
      IkChainBinding? match;
      for (final chain in widget.chains) {
        if (chain.effector == authoritative) {
          match = chain;
          break;
        }
      }
      if (match != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_selectChain(match));
        });
        return;
      }
    }

    final effector = _selected?.effector;
    if (effector == null) return;

    IkChainBinding? refreshed;
    for (final chain in widget.chains) {
      if (chain.effector == effector) {
        refreshed = chain;
        break;
      }
    }

    if (refreshed == null) {
      _selected = null;
      _baseTarget = null;
      _pole = null;
      _offsetX = 0;
      _offsetY = 0;
      _offsetZ = 0;
    } else {
      _selected = refreshed;
    }
  }

  Future<void> _selectChain(IkChainBinding? chain) async {
    if (chain == null) {
      setState(() {
        _selected = null;
        _baseTarget = null;
        _pole = null;
      });
      return;
    }

    setState(() => _loading = true);
    final upper = await widget.viewportController.sceneJointWorldPosition(
      widget.sceneKey,
      chain.upper,
    );
    final lower = await widget.viewportController.sceneJointWorldPosition(
      widget.sceneKey,
      chain.lower,
    );
    final end = await widget.viewportController.sceneJointWorldPosition(
      widget.sceneKey,
      chain.end,
    );

    if (!mounted) return;
    if (upper == null || lower == null || end == null) {
      setState(() => _loading = false);
      return;
    }

    final upperLength = _distance3(upper, lower);
    final lowerLength = _distance3(lower, end);
    final reach = math.max(upperLength + lowerLength, 0.001);
    final poleDirection = _normalizedPole(chain.poleDirection);
    final pole = (
      x: upper.x + poleDirection.$1 * reach,
      y: upper.y + poleDirection.$2 * reach,
      z: upper.z + poleDirection.$3 * reach,
    );

    setState(() {
      _selected = chain;
      _baseTarget = end;
      _pole = pole;
      _reach = reach;
      _offsetX = 0;
      _offsetY = 0;
      _offsetZ = 0;
      _loading = false;
    });
  }

  Future<void> _beginGesture() async {
    if (_selected == null || _baseTarget == null || _pole == null) return;
    widget.workspace.beginPoseGesture();
    await widget.rigController.beginGesture();
  }

  void _updateAxis(String axis, double value) {
    final chain = _selected;
    final base = _baseTarget;
    final pole = _pole;
    if (chain == null || base == null || pole == null) return;

    setState(() {
      if (axis == 'x') _offsetX = value;
      if (axis == 'y') _offsetY = value;
      if (axis == 'z') _offsetZ = value;
    });

    widget.rigController.updateIkTarget(
      viewport: widget.viewportController,
      sceneKey: widget.sceneKey,
      effector: chain.effector,
      upper: chain.upper,
      lower: chain.lower,
      end: chain.end,
      targetX: base.x + _offsetX,
      targetY: base.y + _offsetY,
      targetZ: base.z + _offsetZ,
      poleX: pole.x,
      poleY: pole.y,
      poleZ: pole.z,
    );
  }

  Future<void> _commitGesture() async {
    final base = _baseTarget;
    try {
      await widget.rigController.commitGesture();
      await widget.viewportController.refreshJointScreenPoints(
        widget.sceneKey,
      );
      if (mounted && base != null) {
        setState(() {
          _baseTarget = (
            x: base.x + _offsetX,
            y: base.y + _offsetY,
            z: base.z + _offsetZ,
          );
          _offsetX = 0;
          _offsetY = 0;
          _offsetZ = 0;
        });
      }
    } finally {
      widget.workspace.commitPoseGesture();
    }
  }

  Future<void> _cancelGesture() async {
    final chain = _selected;
    try {
      await widget.rigController.cancelGesture(
        viewport: widget.viewportController,
        sceneKey: widget.sceneKey,
      );
      if (chain != null) {
        final end = await widget.viewportController.sceneJointWorldPosition(
          widget.sceneKey,
          chain.end,
        );
        if (mounted && end != null) {
          setState(() {
            _baseTarget = end;
            _offsetX = 0;
            _offsetY = 0;
            _offsetZ = 0;
          });
        }
      }
    } finally {
      widget.workspace.cancelPoseGesture();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final selected = widget.chains.any((chain) => chain.effector == _selected?.effector)
        ? _selected
        : null;

    if (widget.chains.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: colors.errorContainer.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Text(
          'No valid IK chains found. Upload Rig V3 metadata or a supported Mixamo skeleton.',
          style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text('IK effector', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900)),
            const Spacer(),
            Text(
              widget.chains.every((chain) => chain.source == 'rig_v3') ? 'Rig V3' : 'Fallback',
              style: TextStyle(fontSize: 8, fontWeight: FontWeight.w800, color: colors.primary),
            ),
          ],
        ),
        const SizedBox(height: 7),
        DropdownButtonFormField<String>(
          initialValue: selected?.effector,
          isExpanded: true,
          hint: const Text('Select hand or foot'),
          items: widget.chains
              .map((chain) => DropdownMenuItem<String>(
                    value: chain.effector,
                    child: Text(chain.effector),
                  ))
              .toList(growable: false),
          onChanged: _loading
              ? null
              : (value) {
                  IkChainBinding? match;
                  for (final chain in widget.chains) {
                    if (chain.effector == value) {
                      match = chain;
                      break;
                    }
                  }
                  if (match != null) {
                    unawaited(widget.rigController.selectEffector(match.effector));
                  }
                  unawaited(_selectChain(match));
                },
          decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
        ),
        if (_loading)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        if (selected != null && _baseTarget != null && _pole != null) ...[
          const SizedBox(height: 10),
          _IkAxisSlider(
            axis: 'X',
            value: _offsetX,
            limit: _reach,
            onStart: () => unawaited(_beginGesture()),
            onChanged: (value) => _updateAxis('x', value),
            onEnd: () => unawaited(_commitGesture()),
          ),
          _IkAxisSlider(
            axis: 'Y',
            value: _offsetY,
            limit: _reach,
            onStart: () => unawaited(_beginGesture()),
            onChanged: (value) => _updateAxis('y', value),
            onEnd: () => unawaited(_commitGesture()),
          ),
          _IkAxisSlider(
            axis: 'Z',
            value: _offsetZ,
            limit: _reach,
            onStart: () => unawaited(_beginGesture()),
            onChanged: (value) => _updateAxis('z', value),
            onEnd: () => unawaited(_commitGesture()),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${selected.upper} → ${selected.lower} → ${selected.end}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 7, color: colors.onSurfaceVariant),
                ),
              ),
              TextButton(
                onPressed: () => unawaited(_cancelGesture()),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  double _distance3(
    ({double x, double y, double z}) a,
    ({double x, double y, double z}) b,
  ) {
    final dx = a.x - b.x;
    final dy = a.y - b.y;
    final dz = a.z - b.z;
    return math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  (double, double, double) _normalizedPole(List<double> value) {
    final x = value.isNotEmpty ? value[0] : 0.0;
    final y = value.length > 1 ? value[1] : 0.0;
    final z = value.length > 2 ? value[2] : 1.0;
    final length = math.sqrt(x * x + y * y + z * z);
    if (!length.isFinite || length < 1.0e-8) return (0.0, 0.0, 1.0);
    return (x / length, y / length, z / length);
  }
}

class _IkAxisSlider extends StatelessWidget {
  const _IkAxisSlider({
    required this.axis,
    required this.value,
    required this.limit,
    required this.onStart,
    required this.onChanged,
    required this.onEnd,
  });

  final String axis;
  final double value;
  final double limit;
  final VoidCallback onStart;
  final ValueChanged<double> onChanged;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final safeLimit = math.max(limit, 0.001);
    return Row(
      children: [
        SizedBox(
          width: 18,
          child: Text(axis, style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900)),
        ),
        Expanded(
          child: Slider(
            min: -safeLimit,
            max: safeLimit,
            value: value.clamp(-safeLimit, safeLimit),
            onChangeStart: (_) => onStart(),
            onChanged: onChanged,
            onChangeEnd: (_) => onEnd(),
          ),
        ),
        SizedBox(
          width: 52,
          child: Text(
            '${(value * 1000).round()} mm',
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 8, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }
}

class _FkEditor extends StatelessWidget {
  const _FkEditor({
    required this.jointNames,
    required this.boneConstraints,
    required this.selectedBone,
    required this.rotation,
    required this.onBoneSelected,
    required this.onGestureStart,
    required this.onAxisChanged,
    required this.onGestureEnd,
    required this.onGestureCancel,
  });

  final List<String> jointNames;
  final Map<String, RigBoneConstraintBinding> boneConstraints;
  final String? selectedBone;
  final BridgeEuler? rotation;
  final ValueChanged<String?> onBoneSelected;
  final VoidCallback onGestureStart;
  final void Function(String axis, double value) onAxisChanged;
  final VoidCallback onGestureEnd;
  final VoidCallback onGestureCancel;

  @override
  Widget build(BuildContext context) {
    final selected = jointNames.contains(selectedBone) ? selectedBone : null;
    final allowed = selected == null
        ? const <String>{'x', 'y', 'z'}
        : boneConstraints[selected]?.allowedAxes ??
            const <String>{'x', 'y', 'z'};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('FK bone', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900)),
        const SizedBox(height: 7),
        DropdownButtonFormField<String>(
          initialValue: selected,
          isExpanded: true,
          hint: Text(jointNames.isEmpty ? 'Load a skinned character' : 'Select bone'),
          items: jointNames.map((bone) => DropdownMenuItem<String>(
            value: bone,
            child: Text(bone, overflow: TextOverflow.ellipsis),
          )).toList(growable: false),
          onChanged: jointNames.isEmpty ? null : onBoneSelected,
          decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
        ),
        if (selected != null) ...[
          const SizedBox(height: 10),
          if (boneConstraints[selected]?.hingeAxis != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                'Hinge axis · ${allowed.single.toUpperCase()}',
                style: TextStyle(
                  fontSize: 8,
                  fontWeight: FontWeight.w800,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
          if (allowed.contains('x'))
            _FkAxisSlider(
              axis: 'X',
              value: rotation?.x ?? 0,
              min: boneConstraints[selected]?.rotationLimits['x']?.min,
              max: boneConstraints[selected]?.rotationLimits['x']?.max,
              onStart: onGestureStart,
              onChanged: (value) => onAxisChanged('x', value),
              onEnd: onGestureEnd,
            ),
          if (allowed.contains('y'))
            _FkAxisSlider(
              axis: 'Y',
              value: rotation?.y ?? 0,
              min: boneConstraints[selected]?.rotationLimits['y']?.min,
              max: boneConstraints[selected]?.rotationLimits['y']?.max,
              onStart: onGestureStart,
              onChanged: (value) => onAxisChanged('y', value),
              onEnd: onGestureEnd,
            ),
          if (allowed.contains('z'))
            _FkAxisSlider(
              axis: 'Z',
              value: rotation?.z ?? 0,
              min: boneConstraints[selected]?.rotationLimits['z']?.min,
              max: boneConstraints[selected]?.rotationLimits['z']?.max,
              onStart: onGestureStart,
              onChanged: (value) => onAxisChanged('z', value),
              onEnd: onGestureEnd,
            ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: onGestureCancel,
              icon: const Icon(Icons.close_rounded, size: 14),
              label: const Text('Cancel edit'),
            ),
          ),
        ],
      ],
    );
  }
}

class _FkAxisSlider extends StatelessWidget {
  const _FkAxisSlider({
    required this.axis,
    required this.value,
    this.min,
    this.max,
    required this.onStart,
    required this.onChanged,
    required this.onEnd,
  });

  final String axis;
  final double value;
  final double? min;
  final double? max;
  final VoidCallback onStart;
  final ValueChanged<double> onChanged;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final minValue = min ?? -math.pi;
    final maxValue = max ?? math.pi;
    return Row(
      children: [
        SizedBox(width: 18, child: Text(axis,
          style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900))),
        Expanded(
          child: Slider(
            min: minValue,
            max: maxValue,
            value: value.clamp(minValue, maxValue),
            onChangeStart: (_) => onStart(),
            onChanged: onChanged,
            onChangeEnd: (_) => onEnd(),
          ),
        ),
        SizedBox(
          width: 42,
          child: Text(
            '${(value * 180 / math.pi).round()}°',
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 8, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }
}

class _SegmentRigButton extends StatelessWidget {
  const _SegmentRigButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? colors.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: colors.primary.withValues(alpha: 0.24),
                    blurRadius: 16,
                  ),
                ]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w900,
            color: selected ? colors.onPrimary : colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _HandStateButton extends StatelessWidget {
  const _HandStateButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        constraints: const BoxConstraints(minHeight: 58),
        decoration: BoxDecoration(
          color: selected
              ? colors.primary.withValues(alpha: 0.16)
              : colors.surfaceContainerHighest.withValues(alpha: 0.20),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? colors.primary.withValues(alpha: 0.82)
                : Theme.of(context).dividerColor,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              label == 'Open'
                  ? Icons.pan_tool_alt_rounded
                  : Icons.back_hand_outlined,
              size: 19,
              color: selected ? colors.primary : colors.onSurfaceVariant,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w900,
                color: selected ? colors.primary : colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class BuilderViewport extends StatelessWidget {
  const BuilderViewport({
    super.key,
    required this.nativeController,
    required this.rigController,
    required this.workspaceController,
    required this.rigSceneKey,
    required this.ikChains,
    required this.boneConstraints,
    this.productName,
    this.assetCount,
    this.cloudLoading = false,
    this.cloudError,
    this.selectedAssetName,
    this.localAssetPath,
    this.assetCacheHit,
    this.assetLoading = false,
    this.assetError,
  });

  final NativeViewportController nativeController;
  final NativeRigController rigController;
  final BuilderWorkspaceController workspaceController;
  final String rigSceneKey;
  final List<IkChainBinding> ikChains;
  final Map<String, RigBoneConstraintBinding> boneConstraints;
  final String? productName;
  final int? assetCount;
  final bool cloudLoading;
  final String? cloudError;
  final String? selectedAssetName;
  final String? localAssetPath;
  final bool? assetCacheHit;
  final bool assetLoading;
  final String? assetError;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([nativeController, rigController, workspaceController]),
      builder: (context, _) {
        final textureId = nativeController.textureId;
        final rigMode = rigController.mode;

        return ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFF101219)
                  : const Color(0xFFF2F4F8),
              border: Border.all(color: Theme.of(context).dividerColor),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (textureId != null)
                  FreshBuilderTextureView(textureId: textureId)
                else if (nativeController.frameImage != null)
                  RawImage(image: nativeController.frameImage, fit: BoxFit.fill, filterQuality: FilterQuality.medium)
                else
                  CustomPaint(
                    painter: _ViewportPainter(
                      grid: Theme.of(context).dividerColor,
                      accent: colors.primary,
                      foreground: colors.onSurface,
                      showRig: rigMode != BridgeRigMode.none,
                      ik: rigMode == BridgeRigMode.ik,
                    ),
                    child: const SizedBox.expand(),
                  ),
                if (rigMode == BridgeRigMode.fk)
                  _RigJointOverlay(
                    nativeController: nativeController,
                    rigController: rigController,
                    sceneKey: rigSceneKey,
                  ),
                if (rigMode == BridgeRigMode.fk)
                  _FkGizmoOverlay(
                    nativeController: nativeController,
                    rigController: rigController,
                    workspaceController: workspaceController,
                    sceneKey: rigSceneKey,
                    boneConstraints: boneConstraints,
                  ),
                if (rigMode == BridgeRigMode.ik)
                  _RigIkOverlay(
                    nativeController: nativeController,
                    rigController: rigController,
                    workspaceController: workspaceController,
                    sceneKey: rigSceneKey,
                    chains: ikChains,
                  ),
                if (cloudLoading || assetLoading || nativeController.initializing)
                  Center(child: IgnorePointer(child: Card(child: Padding(
                    padding: const EdgeInsets.all(18), child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
                      const SizedBox(height: 12),
                      const Text('Loading 3D workspace'),
                      const SizedBox(height: 6),
                      Text(workspaceController.status ?? 'Starting renderer…',
                        textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
                    ]),
                  )))),
                if (!cloudLoading && !assetLoading &&
                    (cloudError != null || assetError != null || nativeController.error != null ||
                     nativeController.sceneError != null || nativeController.textureError != null))
                  Positioned(left: 12, right: 12, top: 8,
                    child: Material(color: colors.errorContainer, borderRadius: BorderRadius.circular(10),
                      child: Padding(padding: const EdgeInsets.all(12), child: Row(children: [
                        Icon(Icons.error_outline, color: colors.onErrorContainer, size: 19),
                        const SizedBox(width: 9),
                        Expanded(child: SelectableText(
                          cloudError ?? assetError ?? nativeController.error ??
                          nativeController.sceneError ?? nativeController.textureError ?? '',
                          maxLines: 4,
                          style: TextStyle(fontSize: 12, color: colors.onErrorContainer),
                        )),
                      ])),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _RigIkOverlay extends StatefulWidget {
  const _RigIkOverlay({
    required this.nativeController,
    required this.rigController,
    required this.workspaceController,
    required this.sceneKey,
    required this.chains,
  });

  final NativeViewportController nativeController;
  final NativeRigController rigController;
  final BuilderWorkspaceController workspaceController;
  final String sceneKey;
  final List<IkChainBinding> chains;

  @override
  State<_RigIkOverlay> createState() => _RigIkOverlayState();
}

class _RigIkOverlayState extends State<_RigIkOverlay> {
  IkChainBinding? _activeChain;
  bool _dragPole = false;
  ({double x, double y, double z})? _target;
  ({double x, double y, double z})? _pole;
  double _pendingDx = 0;
  double _pendingDy = 0;
  Future<void>? _dragFlush;
  Future<void>? _startFuture;

  void _beginDrag(IkChainBinding chain, {bool pole = false}) {
    if (_activeChain != null || widget.workspaceController.navigationLocked) return;
    _dragPole = pole;
    final future = _startDrag(chain);
    _startFuture = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_startFuture, future)) {
          _startFuture = null;
        }
      }),
    );
  }

  Future<void> _startDrag(IkChainBinding chain) async {
    _pendingDx = 0;
    _pendingDy = 0;
    _activeChain = chain;

    widget.workspaceController.beginPoseGesture();
    await widget.rigController.selectEffector(chain.effector);
    await widget.rigController.beginGesture();

    final upper = await widget.nativeController.sceneJointWorldPosition(
      widget.sceneKey,
      chain.upper,
    );
    final lower = await widget.nativeController.sceneJointWorldPosition(
      widget.sceneKey,
      chain.lower,
    );
    final end = await widget.nativeController.sceneJointWorldPosition(
      widget.sceneKey,
      chain.end,
    );

    if (!mounted || upper == null || lower == null || end == null) {
      await widget.rigController.cancelGesture(viewport:widget.nativeController,sceneKey:widget.sceneKey);
      widget.workspaceController.cancelPoseGesture();
      _activeChain=null;
      return;
    }

    final upperLength = _distance3(upper, lower);
    final lowerLength = _distance3(lower, end);
    final reach = math.max(upperLength + lowerLength, 0.001);
    final direction = _normalizedPole(chain.poleDirection);

    _target = end;
    _pole = (
      x: upper.x + direction.$1 * reach,
      y: upper.y + direction.$2 * reach,
      z: upper.z + direction.$3 * reach,
    );
    for(final saved in widget.rigController.snapshot?.ik ?? const <BridgeIkTarget>[]) {
      if(saved.effector==chain.effector) {
        _target=(x:saved.target.x,y:saved.target.y,z:saved.target.z);
        _pole=(x:saved.pole.x,y:saved.pole.y,z:saved.pole.z);
        break;
      }
    }
    if(mounted) setState(() {});
    _ensureDragFlush();
  }

  void _queueDrag(Offset logicalDelta, Size logicalSize) {
    if (_activeChain == null) return;
    if (logicalSize.width <= 0 || logicalSize.height <= 0) return;

    final scaleX = widget.nativeController.physicalWidth / logicalSize.width;
    final scaleY = widget.nativeController.physicalHeight / logicalSize.height;
    _pendingDx += logicalDelta.dx * scaleX;
    _pendingDy += logicalDelta.dy * scaleY;
    _ensureDragFlush();
  }

  void _ensureDragFlush() {
    if (_dragFlush != null || _target == null || _pole == null) return;
    if (_pendingDx.abs() <= 0.001 && _pendingDy.abs() <= 0.001) return;

    final future = _flushDrag();
    _dragFlush = future;
    unawaited(
      future.whenComplete(() {
        _dragFlush = null;
        if (_pendingDx.abs() > 0.001 || _pendingDy.abs() > 0.001) {
          _ensureDragFlush();
        }
      }),
    );
  }

  Future<void> _flushPendingDrag() async {
    while (_pendingDx.abs() > 0.001 ||
        _pendingDy.abs() > 0.001 ||
        _dragFlush != null) {
      _ensureDragFlush();
      final active = _dragFlush;
      if (active != null) {
        await active;
      } else {
        break;
      }
    }
  }

  Future<void> _flushDrag() async {
    while (_activeChain != null &&
        (_pendingDx.abs() > 0.001 || _pendingDy.abs() > 0.001)) {
      final chain = _activeChain!;
      final target = _target;
      final pole = _pole;
      if (target == null || pole == null) return;

      final dx = _pendingDx;
      final dy = _pendingDy;
      _pendingDx = 0;
      _pendingDy = 0;

      final worldDelta =
          await widget.nativeController.screenDragWorldDeltaAt(
        x: _dragPole?pole.x:target.x,y:_dragPole?pole.y:target.y,z:_dragPole?pole.z:target.z,
        deltaX:dx,deltaY:dy,
      );
      if (worldDelta == null || _activeChain != chain) continue;

      final nextTarget = _dragPole ? target : (x:target.x+worldDelta.x,y:target.y+worldDelta.y,z:target.z+worldDelta.z);
      final nextPole = _dragPole ? (x:pole.x+worldDelta.x,y:pole.y+worldDelta.y,z:pole.z+worldDelta.z) : pole;
      _target = nextTarget;
      _pole = nextPole;
      if(mounted) setState(() {});

      widget.rigController.updateIkTarget(
        viewport: widget.nativeController,
        sceneKey: widget.sceneKey,
        effector: chain.effector,
        upper: chain.upper,
        lower: chain.lower,
        end: chain.end,
        targetX: nextTarget.x,
        targetY: nextTarget.y,
        targetZ: nextTarget.z,
        poleX: nextPole.x,
        poleY: nextPole.y,
        poleZ: nextPole.z,
      );
    }
  }

  Future<void> _endDrag() async {
    if (_activeChain == null) return;
    try {
      await _startFuture;
      if (_activeChain == null) return;
      await _flushPendingDrag();
      await widget.rigController.commitGesture();
      await widget.nativeController.refreshJointScreenPoints(
        widget.sceneKey,
      );
    } finally {
      widget.workspaceController.commitPoseGesture();
      _activeChain = null;
      _target = null;
      _pole = null;
      if(mounted) setState(() {});
      _pendingDx = 0;
      _pendingDy = 0;
    }
  }

  Future<void> _cancelDrag() async {
    if (_activeChain == null) return;
    _pendingDx = 0;
    _pendingDy = 0;
    try {
      await _startFuture;
      await _dragFlush;
      if (_activeChain == null) return;
      await widget.rigController.cancelGesture(
        viewport: widget.nativeController,
        sceneKey: widget.sceneKey,
      );
    } finally {
      widget.workspaceController.cancelPoseGesture();
      _activeChain = null;
      _target = null;
      _pole = null;
      if(mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    if (_activeChain != null && widget.workspaceController.navigationLocked) {
      widget.workspaceController.cancelPoseGesture();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.chains.isEmpty ||
        widget.nativeController.physicalWidth <= 0 ||
        widget.nativeController.physicalHeight <= 0) {
      return const SizedBox.shrink();
    }

    final byBone = <String, NativeJointScreenPoint>{
      for (final point
          in widget.nativeController.sceneJointScreenPoints(widget.sceneKey))
        if (point.visible) point.bone: point,
    };
    final colors = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final logicalSize = Size(
          constraints.maxWidth,
          constraints.maxHeight,
        );
        final scaleX =
            constraints.maxWidth / widget.nativeController.physicalWidth;
        final scaleY =
            constraints.maxHeight / widget.nativeController.physicalHeight;

        final links=<({Offset a,Offset b,Color color,bool dashed})>[];
        final handles=<Widget>[];
        Offset at(NativeJointScreenPoint p)=>Offset(p.x*scaleX,p.y*scaleY);
        Offset? projected(({double x,double y,double z}) p) {
          final q=widget.nativeController.projectWorldPointLocal(x:p.x,y:p.y,z:p.z);
          return q!=null&&q.visible?Offset(q.x*scaleX,q.y*scaleY):null;
        }
        for(final chain in widget.chains) {
          final end=byBone[chain.end],lower=byBone[chain.lower],upper=byBone[chain.upper];
          if(end==null) continue;
          final selected=widget.rigController.selectedEffector==chain.effector || _activeChain==chain;
          final color=_rigLimbColor(chain.effector);
          if(upper!=null&&lower!=null) links.add((a:at(upper),b:at(lower),color:color,dashed:false));
          if(lower!=null) links.add((a:at(lower),b:at(end),color:color,dashed:false));
          ({double x,double y,double z})? targetWorld,poleWorld;
          for(final saved in widget.rigController.snapshot?.ik ?? const <BridgeIkTarget>[]) {
            if(saved.effector==chain.effector) {
              targetWorld=(x:saved.target.x,y:saved.target.y,z:saved.target.z);
              poleWorld=(x:saved.pole.x,y:saved.pole.y,z:saved.pole.z);
              break;
            }
          }
          if(_activeChain==chain) {targetWorld=_target??targetWorld;poleWorld=_pole??poleWorld;}
          if(poleWorld==null&&upper!=null&&lower!=null) {
            final u=(x:upper.worldX,y:upper.worldY,z:upper.worldZ);
            final m=(x:lower.worldX,y:lower.worldY,z:lower.worldZ);
            final e=(x:end.worldX,y:end.worldY,z:end.worldZ);
            final reach=math.max(_distance3(u,m)+_distance3(m,e),.001);
            final dir=_normalizedPole(chain.poleDirection);
            poleWorld=(x:u.x+dir.$1*reach,y:u.y+dir.$2*reach,z:u.z+dir.$3*reach);
          }
          final target=targetWorld==null?at(end):projected(targetWorld)??at(end);
          if((target-at(end)).distance>3) links.add((a:at(end),b:target,color:color,dashed:true));
          handles.add(_IkEffectorHandle(key:ValueKey('ik-target-${chain.effector}'),label:chain.effector,
            x:target.dx,y:target.dy,selected:selected,accent:color,
            onTap:()=>unawaited(widget.rigController.selectEffector(chain.effector)),
            onPanStart:()=>_beginDrag(chain),onPanUpdate:(d)=>_queueDrag(d,logicalSize),
            onPanEnd:()=>unawaited(_endDrag()),onPanCancel:()=>unawaited(_cancelDrag())));
          final polePoint=poleWorld==null?null:projected(poleWorld);
          if(selected&&polePoint!=null&&lower!=null) {
            links.add((a:at(lower),b:polePoint,color:color,dashed:true));
            handles.add(_IkEffectorHandle(key:ValueKey('ik-pole-${chain.effector}'),label:'${chain.effector} pole',
              x:polePoint.dx,y:polePoint.dy,selected:true,accent:color,pole:true,
              onTap:()=>unawaited(widget.rigController.selectEffector(chain.effector)),
              onPanStart:()=>_beginDrag(chain,pole:true),onPanUpdate:(d)=>_queueDrag(d,logicalSize),
              onPanEnd:()=>unawaited(_endDrag()),onPanCancel:()=>unawaited(_cancelDrag())));
          }
        }
        return Stack(fit:StackFit.expand,children:[
          IgnorePointer(child:CustomPaint(painter:_IkChainPainter(links))),
          ...handles,
        ]);
      },
    );
  }

  double _distance3(
    ({double x, double y, double z}) a,
    ({double x, double y, double z}) b,
  ) {
    final dx = a.x - b.x;
    final dy = a.y - b.y;
    final dz = a.z - b.z;
    return math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  (double, double, double) _normalizedPole(List<double> value) {
    final x = value.isNotEmpty ? value[0] : 0.0;
    final y = value.length > 1 ? value[1] : 0.0;
    final z = value.length > 2 ? value[2] : 1.0;
    final length = math.sqrt(x * x + y * y + z * z);
    if (!length.isFinite || length < 1.0e-8) return (0.0, 0.0, 1.0);
    return (x / length, y / length, z / length);
  }
}

class _IkEffectorHandle extends StatelessWidget {
  const _IkEffectorHandle({
    super.key,
    this.pole = false,
    required this.label,
    required this.x,
    required this.y,
    required this.selected,
    required this.accent,
    required this.onTap,
    required this.onPanStart,
    required this.onPanUpdate,
    required this.onPanEnd,
    required this.onPanCancel,
  });

  final bool pole;
  final String label;
  final double x;
  final double y;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;
  final VoidCallback onPanStart;
  final ValueChanged<Offset> onPanUpdate;
  final VoidCallback onPanEnd;
  final VoidCallback onPanCancel;

  @override
  Widget build(BuildContext context) {
    final size = pole ? 34.0 : selected ? 40.0 : 34.0;
    return Positioned(
      left: x - size / 2,
      top: y - size / 2,
      width: size,
      height: size,
      child: Tooltip(
        message: '$label · drag',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onPanStart: (_) => onPanStart(),
          onPanUpdate: (details) => onPanUpdate(details.delta),
          onPanEnd: (_) => onPanEnd(),
          onPanCancel: onPanCancel,
          child: Center(child: Transform.rotate(angle:pole?math.pi/4:0,
            child: Container(width:pole?19:30,height:pole?19:30,
              decoration:BoxDecoration(color:accent.withValues(alpha:selected ? .95 : .78),
                borderRadius:BorderRadius.circular(pole?2:6),
                border:Border.all(color:Colors.white,width:2),
                boxShadow:const [BoxShadow(color:Colors.black45,blurRadius:4)]),
              child:Transform.rotate(angle:pole?-math.pi/4:0,child:Icon(
                pole?Icons.adjust_rounded:Icons.open_with_rounded,color:Colors.white,size:pole?12:19)),
            ),
          )),
        ),
      ),
    );
  }
}

class _IkChainPainter extends CustomPainter {
  _IkChainPainter(this.links);
  final List<({Offset a,Offset b,Color color,bool dashed})> links;
  @override
  void paint(Canvas canvas,Size size) {
    for(final link in links) {
      final delta=link.b-link.a,length=delta.distance;
      if(length<1)continue;
      final paint=Paint()..color=link.color..strokeWidth=link.dashed?2.0:3.0..strokeCap=StrokeCap.round;
      if(!link.dashed) {
        canvas.drawLine(link.a,link.b,Paint()..color=const Color(0xff172033).withValues(alpha:.65)..strokeWidth=5..strokeCap=StrokeCap.round);
        canvas.drawLine(link.a,link.b,paint);
      } else {
        final unit=delta/length;
        for(double x=0;x<length;x+=10) canvas.drawLine(link.a+unit*x,link.a+unit*math.min(x+5,length),paint);
      }
    }
  }
  @override
  bool shouldRepaint(covariant _IkChainPainter oldDelegate)=>true;
}

class _FkGizmoOverlay extends StatefulWidget {
  const _FkGizmoOverlay({
    required this.nativeController,
    required this.rigController,
    required this.workspaceController,
    required this.sceneKey,
    required this.boneConstraints,
  });

  final NativeViewportController nativeController;
  final NativeRigController rigController;
  final BuilderWorkspaceController workspaceController;
  final String sceneKey;
  final Map<String, RigBoneConstraintBinding> boneConstraints;

  @override
  State<_FkGizmoOverlay> createState() => _FkGizmoOverlayState();
}

class _FkGizmoOverlayState extends State<_FkGizmoOverlay> {
  String? _axis;
  double _delta = 0;
  BridgeEuler? _base;
  Future<void>? _startFuture;

  void _begin(String axis) {
    final future = _start(axis);
    _startFuture = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_startFuture, future)) {
          _startFuture = null;
        }
      }),
    );
  }

  Future<void> _start(String axis) async {
    final bone = widget.rigController.selectedBone;
    if (bone == null) return;
    if (widget.workspaceController.navigationLocked) return;
    setState(() { _axis = axis; _delta = 0; });
    _base = widget.rigController.selectedFkRotation ??
        const BridgeEuler(x: 0, y: 0, z: 0);
    widget.workspaceController.beginPoseGesture();
    await widget.rigController.beginGesture();
  }

  void _update(DragUpdateDetails details) {
    final bone = widget.rigController.selectedBone;
    final axis = _axis;
    final base = _base;
    if (bone == null || axis == null || base == null) return;

    final movement = axis == 'x' ? details.delta.dy : axis == 'y' ? details.delta.dx : (details.delta.dx + details.delta.dy) * .7071;
    _delta += movement * 0.012;

    final constraint = widget.boneConstraints[bone];
    final nextX = axis == 'x'
        ? (constraint?.clamp('x', base.x + _delta) ?? base.x + _delta)
        : base.x;
    final nextY = axis == 'y'
        ? (constraint?.clamp('y', base.y + _delta) ?? base.y + _delta)
        : base.y;
    final nextZ = axis == 'z'
        ? (constraint?.clamp('z', base.z + _delta) ?? base.z + _delta)
        : base.z;

    widget.rigController.updateFkRotation(
      viewport: widget.nativeController,
      sceneKey: widget.sceneKey,
      bone: bone,
      x: nextX,
      y: nextY,
      z: nextZ,
    );
  }

  Future<void> _end() async {
    await _startFuture;
    try {
      await widget.rigController.commitGesture();
    } finally {
      widget.workspaceController.commitPoseGesture();
      _axis = null;
      _delta = 0;
      _base = null;
      if (mounted) setState(() {});
    }
  }

  Future<void> _cancel() async {
    await _startFuture;
    try {
      await widget.rigController.cancelGesture(
        viewport: widget.nativeController,
        sceneKey: widget.sceneKey,
      );
    } finally {
      widget.workspaceController.cancelPoseGesture();
      _axis = null;
      _delta = 0;
      _base = null;
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final bone = widget.rigController.selectedBone;
    if (bone == null ||
        widget.nativeController.physicalWidth <= 0 ||
        widget.nativeController.physicalHeight <= 0) {
      return const SizedBox.shrink();
    }

    NativeJointScreenPoint? point;
    for (final item
        in widget.nativeController.sceneJointScreenPoints(widget.sceneKey)) {
      if (item.visible && item.bone == bone) {
        point = item;
        break;
      }
    }
    if (point == null) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final x = point!.x *
            constraints.maxWidth /
            widget.nativeController.physicalWidth;
        final y = point.y *
            constraints.maxHeight /
            widget.nativeController.physicalHeight;

        final allowed = widget.boneConstraints[bone]?.allowedAxes ??
            const <String>{'x', 'y', 'z'};

        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              left: x - 66,
              top: y - 66,
              width: 132,
              height: 132,
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _FkRotationRingPainter(
                    allowedAxes: allowed,
                    activeAxis: _axis,
                    accent: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ),
            if (allowed.contains('x'))
            _FkAxisHandle(
              axis: 'X',
              x: x + 34,
              y: y,
              active: _axis == 'x',
              onStart: () => _begin('x'),
              onUpdate: _update,
              onEnd: () => unawaited(_end()),
              onCancel: () => unawaited(_cancel()),
            ),
            if (allowed.contains('y'))
            _FkAxisHandle(
              axis: 'Y',
              x: x,
              y: y - 46,
              active: _axis == 'y',
              onStart: () => _begin('y'),
              onUpdate: _update,
              onEnd: () => unawaited(_end()),
              onCancel: () => unawaited(_cancel()),
            ),
            if (allowed.contains('z'))
            _FkAxisHandle(
              axis: 'Z',
              x: x - 40,
              y: y + 40,
              active: _axis == 'z',
              onStart: () => _begin('z'),
              onUpdate: _update,
              onEnd: () => unawaited(_end()),
              onCancel: () => unawaited(_cancel()),
            ),
          ],
        );
      },
    );
  }
}

class _FkRotationRingPainter extends CustomPainter {
  const _FkRotationRingPainter({
    required this.allowedAxes,
    required this.activeAxis,
    required this.accent,
  });

  final Set<String> allowedAxes;
  final String? activeAxis;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = 34.0;

    void drawRing(String axis, double radius, double start, double sweep) {
      if (!allowedAxes.contains(axis)) return;
      final active = activeAxis == axis;
      final color = _rigAxisColor(axis);
      final paint = Paint()..style=PaintingStyle.stroke..strokeWidth=active?4.5:3.0..strokeCap=StrokeCap.round..color=color;
      canvas.drawArc(Rect.fromCircle(center:center,radius:radius),start,sweep,false,
        Paint()..style=PaintingStyle.stroke..strokeWidth=active?7:5..color=const Color(0xff172033).withValues(alpha:.65));
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        start,
        sweep,
        false,
        paint,
      );
    }

    drawRing('x',baseRadius,-math.pi*.65,math.pi*1.6);
    drawRing('y',baseRadius+12,-math.pi*.95,math.pi*1.6);
    drawRing('z',baseRadius+22,math.pi*.2,math.pi*1.6);

    canvas.drawCircle(
      center,
      3.2,
      Paint()..color = accent.withValues(alpha: 0.9),
    );
  }

  @override
  bool shouldRepaint(covariant _FkRotationRingPainter oldDelegate) {
    return oldDelegate.activeAxis != activeAxis ||
        oldDelegate.accent != accent ||
        oldDelegate.allowedAxes.length != allowedAxes.length ||
        !oldDelegate.allowedAxes.containsAll(allowedAxes);
  }
}

class _FkAxisHandle extends StatelessWidget {
  const _FkAxisHandle({
    required this.axis,
    required this.x,
    required this.y,
    required this.active,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.onCancel,
  });

  final String axis;
  final double x;
  final double y;
  final bool active;
  final VoidCallback onStart;
  final ValueChanged<DragUpdateDetails> onUpdate;
  final VoidCallback onEnd;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final axisColor = _rigAxisColor(axis);
    const size = 30.0;
    return Positioned(
      left: x - size / 2,
      top: y - size / 2,
      width: size,
      height: size,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => onStart(),
        onPanUpdate: onUpdate,
        onPanEnd: (_) => onEnd(),
        onPanCancel: onCancel,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: active
                ? axisColor
                : colors.surface.withValues(alpha: 0.94),
            border: Border.all(
              color: active ? Colors.white : axisColor,
              width: active ? 2 : 1.4,
            ),
            boxShadow: [
              BoxShadow(
                color: axisColor.withValues(alpha: active ? 0.4 : 0.18),
                blurRadius: active ? 12 : 7,
              ),
            ],
          ),
          child: Text(
            axis,
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w900,
              color: active ? Colors.white : axisColor,
            ),
          ),
        ),
      ),
    );
  }
}

// Rig colors are anatomical, never reused as XYZ axis labels.
Color _rigLimbColor(String bone) {
  final name = bone.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'),'');
  final leg = ['leg','thigh','calf','shin','foot','ankle','toe','knee'].any(name.contains);
  final raw=bone.toLowerCase();
  if (name.contains('left') || RegExp(r'[._-]l
  if (name.contains('tail')) return const Color(0xff0d9488);
  return const Color(0xff7c3aed);
}

Color _rigAxisColor(String axis) => switch(axis.toLowerCase()) {
  'x' => const Color(0xffef4444), 'y' => const Color(0xff16a34a), _ => const Color(0xff2563eb),
};

class _RigJointOverlay extends StatelessWidget {
  const _RigJointOverlay({required this.nativeController,required this.rigController,required this.sceneKey});
  final NativeViewportController nativeController;
  final NativeRigController rigController;
  final String sceneKey;

  @override
  Widget build(BuildContext context) {
    final points = nativeController.sceneJointScreenPoints(sceneKey).where((p)=>p.visible).toList()
      ..sort((a,b)=>b.depth.compareTo(a.depth));
    if(points.isEmpty || nativeController.physicalWidth<=0 || nativeController.physicalHeight<=0) return const SizedBox.shrink();
    final selected=rigController.selectedBone;
    return LayoutBuilder(builder:(context,constraints) {
      final sx=constraints.maxWidth/nativeController.physicalWidth;
      final sy=constraints.maxHeight/nativeController.physicalHeight;
      final byName={for(final p in points) p.bone:Offset(p.x*sx,p.y*sy)};
      return Stack(fit:StackFit.expand,children:[
        IgnorePointer(child:CustomPaint(painter:_SkeletonOverlayPainter(points,byName,selected))),
        for(final point in points)
          _RigJointHandle(key:ValueKey(point.bone),point:point,selected:point.bone==selected,
            x:byName[point.bone]!.dx,y:byName[point.bone]!.dy,
            accent:_rigLimbColor(point.bone),onTap:()=>unawaited(rigController.selectBone(point.bone))),
      ]);
    });
  }
}

class _SkeletonOverlayPainter extends CustomPainter {
  _SkeletonOverlayPainter(this.points,this.positions,this.selected);
  final List<NativeJointScreenPoint> points;
  final Map<String,Offset> positions;
  final String? selected;
  @override
  void paint(Canvas canvas,Size size) {
    for(final child in points) {
      final parent=child.parent;
      if(parent==null || !positions.containsKey(parent)) continue;
      final a=positions[parent]!,b=positions[child.bone]!;
      final d=b-a;
      if(d.distance<3) continue;
      final u=d/d.distance;
      final side=Offset(-u.dy,u.dx)*math.min(5.5,d.distance*.15);
      final wide=a+d*.25;
      final path=Path()..moveTo(a.dx,a.dy)..lineTo((wide+side).dx,(wide+side).dy)
        ..lineTo(b.dx,b.dy)..lineTo((wide-side).dx,(wide-side).dy)..close();
      final active=parent==selected || child.bone==selected;
      final color=_rigLimbColor(child.bone);
      canvas.drawPath(path,Paint()..color=color.withValues(alpha:active ? .98 : .76));
      canvas.drawPath(path,Paint()..color=const Color(0xff172033).withValues(alpha:.78)..style=PaintingStyle.stroke..strokeWidth=active?2:1.2);
      if(active) canvas.drawLine(a,b,Paint()..color=Colors.white.withValues(alpha:.8)..strokeWidth=1);
    }
  }
  @override
  bool shouldRepaint(covariant _SkeletonOverlayPainter oldDelegate)=>true;
}

class _RigJointHandle extends StatelessWidget {
  const _RigJointHandle({super.key,required this.point,required this.selected,required this.x,required this.y,required this.accent,required this.onTap});
  final NativeJointScreenPoint point;
  final bool selected;
  final double x,y;
  final Color accent;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    const hit=22.0;
    final size=selected?15.0:9.0;
    return Positioned(left:x-hit/2,top:y-hit/2,width:hit,height:hit,
      child:Tooltip(message:point.bone,child:MouseRegion(cursor:SystemMouseCursors.click,
        child:GestureDetector(behavior:HitTestBehavior.opaque,onTap:onTap,
          child:Center(child:Container(width:size,height:size,
            decoration:BoxDecoration(shape:BoxShape.circle,color:accent,
              border:Border.all(color:selected?Colors.white:const Color(0xff172033),width:selected?2.5:1.3),
              boxShadow:selected?[const BoxShadow(color:Colors.black45,blurRadius:5)]:null),
          )),
        ),
      )),
    );
  }
}

class _ViewportPainter extends CustomPainter {
  const _ViewportPainter({
    required this.grid,
    required this.accent,
    required this.foreground,
    required this.showRig,
    required this.ik,
  });

  final Color grid;
  final Color accent;
  final Color foreground;
  final bool showRig;
  final bool ik;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = grid.withValues(alpha: 0.055),
    );

    final center = Offset(size.width / 2, size.height * 0.55);
    final gridPaint = Paint()
      ..color = grid.withValues(alpha: 0.38)
      ..strokeWidth = 1;

    final horizon = size.height * 0.72;
    for (var i = -8; i <= 8; i++) {
      final x = center.dx + i * math.max(26.0, size.width / 22);
      canvas.drawLine(
        Offset(x, horizon - 85),
        Offset(x, size.height),
        gridPaint,
      );
    }
    for (var i = 0; i < 7; i++) {
      final y = horizon + i * 24;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

  }

  @override
  bool shouldRepaint(covariant _ViewportPainter oldDelegate) {
    return oldDelegate.showRig != showRig ||
        oldDelegate.ik != ik ||
        oldDelegate.accent != accent ||
        oldDelegate.foreground != foreground ||
        oldDelegate.grid != grid;
  }
}


/// Solid-color editor. Material groups are supplied by the real native model.
class _BuilderMaterialDialog extends StatefulWidget {
  const _BuilderMaterialDialog({required this.viewport, required this.selectedScene, required this.assetNames});
  final NativeViewportController viewport;
  final String? selectedScene;
  final Map<String, String> assetNames;
  @override
  State<_BuilderMaterialDialog> createState() => _BuilderMaterialDialogState();
}

class _BuilderMaterialDialogState extends State<_BuilderMaterialDialog> {
  static const _palette = <int>[0xf8fafc,0x334155,0xe11d48,0xfb7185,0xfacc15,0x22c55e,
    0x14b8a6,0x38bdf8,0x6366f1,0xa855f7,0xc4b5fd,0xf472b6];
  List<BridgeMaterialSet> _sets = [];
  String? _selection;
  bool _all = false, _loading = true, _saving = false;
  String? _error;
  final _hex = TextEditingController();
  int _draft = 0xffffff;
  String _key(BridgeMaterialSet m) => '${m.sceneKey}\u0000${m.name}';
  List<BridgeMaterialSet> get _visible => _all || widget.selectedScene == null
      ? _sets : _sets.where((m) => m.sceneKey == widget.selectedScene).toList();
  BridgeMaterialSet? get _current {
    final list = _visible;
    for (final m in list) { if (_key(m) == _selection) return m; }
    return list.isEmpty ? null : list.first;
  }
  String _format(int value) => '#${value.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  void _sync() {
    final m = _current;
    _selection = m == null ? null : _key(m);
    _draft = m?.color ?? 0xffffff;
    _hex.text = _format(_draft);
  }
  @override
  void initState() {
    super.initState();
    _all = widget.selectedScene == null;
    _refresh();
  }
  @override
  void dispose() { _hex.dispose(); super.dispose(); }
  Future<void> _refresh() async {
    try {
      final values = await widget.viewport.materialSets();
      if (!mounted) return;
      setState(() {
        _sets = values;
        if (_visible.isEmpty && _sets.isNotEmpty) _all = true;
        _loading = false; _error = null; _sync();
      });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _error = 'Unable to read materials from the native model.'; });
    }
  }
  void _pick(int value) {
    setState(() { _draft = value; _hex.text = _format(value); _error = null; });
  }
  Future<void> _apply({bool reset = false}) async {
    final target = _current;
    if (target == null || _saving) return;
    final value = reset ? target.originalColor : int.tryParse(_hex.text.trim().replaceFirst('#',''), radix: 16);
    if (!reset && (!RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(_hex.text.trim()) || value == null)) {
      setState(() => _error = 'Enter a valid six-digit hex color.'); return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      await widget.viewport.setMaterialColor(target, value!, reset: reset);
      await _refresh();
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to update the material. Try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
  @override
  Widget build(BuildContext context) {
    final target = _current;
    final colors = Theme.of(context).colorScheme;
    final hsv = HSVColor.fromColor(Color(0xff000000 | _draft));
    return AlertDialog(
      alignment: Alignment.centerRight,
      insetPadding: const EdgeInsets.all(16),
      title: const Row(children: [Icon(Icons.palette_outlined), SizedBox(width: 10), Expanded(child: Text('Colors & Material'))]),
      content: SizedBox(width: 470, child: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_loading) const Center(child: CircularProgressIndicator()) else ...[
            const Text('Edit the Blender material sets on loaded models.'),
            const SizedBox(height: 14),
            SegmentedButton<bool>(
              segments: [ButtonSegment(value: false, label: const Text('Selected model'), enabled: widget.selectedScene != null),
                const ButtonSegment(value: true, label: Text('All equipped'))],
              selected: {_all},
              onSelectionChanged: _saving ? null : (values) => setState(() { _all = values.first; _selection = null; _sync(); }),
            ),
            const SizedBox(height: 12),
            if (target == null) const Text('No material sets on loaded models. Select or load a model first.')
            else ...[
              Text('${_visible.length} material sets', style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                key: ValueKey(_key(target)),
                initialValue: _key(target),
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Material set', border: OutlineInputBorder()),
                items: _visible.map((m) => DropdownMenuItem(value: _key(m),
                  child: Row(children: [
                    Container(width: 20, height: 20, decoration: BoxDecoration(color: Color(0xff000000 | m.color),
                      borderRadius: BorderRadius.circular(4), border: Border.all(color: colors.outlineVariant))),
                    const SizedBox(width: 8),
                    Expanded(child: Text('${widget.assetNames[m.sceneKey] ?? m.sceneKey} / ${m.name}', overflow: TextOverflow.ellipsis)),
                  ]))).toList(),
                onChanged: _saving ? null : (value) => setState(() { _selection = value; _sync(); }),
              ),
              const SizedBox(height: 14),
              Row(children: [
                Container(width: 52, height: 52, decoration: BoxDecoration(color: Color(0xff000000 | _draft),
                  borderRadius: BorderRadius.circular(10), border: Border.all(color: colors.outline))),
                const SizedBox(width: 12),
                Expanded(child: TextField(controller: _hex, enabled: !_saving,
                  decoration: const InputDecoration(labelText: 'Hex color', border: OutlineInputBorder()),
                  onChanged: (text) {
                    if (RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(text.trim())) {
                      setState(() => _draft = int.parse(text.trim().replaceFirst('#',''), radix: 16));
                    }
                  },
                  onSubmitted: (_) => _apply(),
                )),
              ]),
              const SizedBox(height: 10),
              Text('Hue ${hsv.hue.round()}°'),
              Slider(value: hsv.hue, max: 360, onChanged: _saving ? null : (v) => _pick(hsv.withHue(v).toColor().toARGB32() & 0xffffff)),
              Text('Saturation ${(hsv.saturation * 100).round()}%'),
              Slider(value: hsv.saturation, onChanged: _saving ? null : (v) => _pick(hsv.withSaturation(v).toColor().toARGB32() & 0xffffff)),
              Text('Brightness ${(hsv.value * 100).round()}%'),
              Slider(value: hsv.value, onChanged: _saving ? null : (v) => _pick(hsv.withValue(v).toColor().toARGB32() & 0xffffff)),
              const Text('Presets'),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: _palette.map((rgb) =>
                Tooltip(message: _format(rgb), child: InkWell(
                  onTap: _saving ? null : () => _pick(rgb),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(width: 36, height: 36, decoration: BoxDecoration(
                    color: Color(0xff000000 | rgb), borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _draft == rgb ? colors.primary : colors.outlineVariant, width: _draft == rgb ? 3 : 1)),
                  ),
                ))).toList()),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: OutlinedButton(onPressed: _saving ? null : () => _apply(reset: true), child: const Text('Reset material'))),
                const SizedBox(width: 8),
                Expanded(child: FilledButton(onPressed: _saving ? null : () => _apply(), child: Text(_saving ? 'Applying…' : 'Apply color'))),
              ]),
              const SizedBox(height: 10),
              Text('Solid viewport colors only. Textures, PBR appearance and saved-design/export colors are not supported in this version.', style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 10),
            child: Text(_error!, style: TextStyle(color: colors.error))),
        ],
      ))),
      actions: [TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Close'))],
    );
  }
}
).hasMatch(raw)) return leg ? const Color(0xff0891b2) : const Color(0xff2563eb);
  if (name.contains('right') || RegExp(r'[._-]r
  if (name.contains('tail')) return const Color(0xff0d9488);
  return const Color(0xff7c3aed);
}

Color _rigAxisColor(String axis) => switch(axis.toLowerCase()) {
  'x' => const Color(0xffef4444), 'y' => const Color(0xff16a34a), _ => const Color(0xff2563eb),
};

class _RigJointOverlay extends StatelessWidget {
  const _RigJointOverlay({required this.nativeController,required this.rigController,required this.sceneKey});
  final NativeViewportController nativeController;
  final NativeRigController rigController;
  final String sceneKey;

  @override
  Widget build(BuildContext context) {
    final points = nativeController.sceneJointScreenPoints(sceneKey).where((p)=>p.visible).toList()
      ..sort((a,b)=>b.depth.compareTo(a.depth));
    if(points.isEmpty || nativeController.physicalWidth<=0 || nativeController.physicalHeight<=0) return const SizedBox.shrink();
    final selected=rigController.selectedBone;
    return LayoutBuilder(builder:(context,constraints) {
      final sx=constraints.maxWidth/nativeController.physicalWidth;
      final sy=constraints.maxHeight/nativeController.physicalHeight;
      final byName={for(final p in points) p.bone:Offset(p.x*sx,p.y*sy)};
      return Stack(fit:StackFit.expand,children:[
        IgnorePointer(child:CustomPaint(painter:_SkeletonOverlayPainter(points,byName,selected))),
        for(final point in points)
          _RigJointHandle(key:ValueKey(point.bone),point:point,selected:point.bone==selected,
            x:byName[point.bone]!.dx,y:byName[point.bone]!.dy,
            accent:_rigLimbColor(point.bone),onTap:()=>unawaited(rigController.selectBone(point.bone))),
      ]);
    });
  }
}

class _SkeletonOverlayPainter extends CustomPainter {
  _SkeletonOverlayPainter(this.points,this.positions,this.selected);
  final List<NativeJointScreenPoint> points;
  final Map<String,Offset> positions;
  final String? selected;
  @override
  void paint(Canvas canvas,Size size) {
    for(final child in points) {
      final parent=child.parent;
      if(parent==null || !positions.containsKey(parent)) continue;
      final a=positions[parent]!,b=positions[child.bone]!;
      final d=b-a;
      if(d.distance<3) continue;
      final u=d/d.distance;
      final side=Offset(-u.dy,u.dx)*math.min(5.5,d.distance*.15);
      final wide=a+d*.25;
      final path=Path()..moveTo(a.dx,a.dy)..lineTo((wide+side).dx,(wide+side).dy)
        ..lineTo(b.dx,b.dy)..lineTo((wide-side).dx,(wide-side).dy)..close();
      final active=parent==selected || child.bone==selected;
      final color=_rigLimbColor(child.bone);
      canvas.drawPath(path,Paint()..color=color.withValues(alpha:active ? .98 : .76));
      canvas.drawPath(path,Paint()..color=const Color(0xff172033).withValues(alpha:.78)..style=PaintingStyle.stroke..strokeWidth=active?2:1.2);
      if(active) canvas.drawLine(a,b,Paint()..color=Colors.white.withValues(alpha:.8)..strokeWidth=1);
    }
  }
  @override
  bool shouldRepaint(covariant _SkeletonOverlayPainter oldDelegate)=>true;
}

class _RigJointHandle extends StatelessWidget {
  const _RigJointHandle({super.key,required this.point,required this.selected,required this.x,required this.y,required this.accent,required this.onTap});
  final NativeJointScreenPoint point;
  final bool selected;
  final double x,y;
  final Color accent;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    const hit=22.0;
    final size=selected?15.0:9.0;
    return Positioned(left:x-hit/2,top:y-hit/2,width:hit,height:hit,
      child:Tooltip(message:point.bone,child:MouseRegion(cursor:SystemMouseCursors.click,
        child:GestureDetector(behavior:HitTestBehavior.opaque,onTap:onTap,
          child:Center(child:Container(width:size,height:size,
            decoration:BoxDecoration(shape:BoxShape.circle,color:accent,
              border:Border.all(color:selected?Colors.white:const Color(0xff172033),width:selected?2.5:1.3),
              boxShadow:selected?[const BoxShadow(color:Colors.black45,blurRadius:5)]:null),
          )),
        ),
      )),
    );
  }
}

class _ViewportPainter extends CustomPainter {
  const _ViewportPainter({
    required this.grid,
    required this.accent,
    required this.foreground,
    required this.showRig,
    required this.ik,
  });

  final Color grid;
  final Color accent;
  final Color foreground;
  final bool showRig;
  final bool ik;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = grid.withValues(alpha: 0.055),
    );

    final center = Offset(size.width / 2, size.height * 0.55);
    final gridPaint = Paint()
      ..color = grid.withValues(alpha: 0.38)
      ..strokeWidth = 1;

    final horizon = size.height * 0.72;
    for (var i = -8; i <= 8; i++) {
      final x = center.dx + i * math.max(26.0, size.width / 22);
      canvas.drawLine(
        Offset(x, horizon - 85),
        Offset(x, size.height),
        gridPaint,
      );
    }
    for (var i = 0; i < 7; i++) {
      final y = horizon + i * 24;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

  }

  @override
  bool shouldRepaint(covariant _ViewportPainter oldDelegate) {
    return oldDelegate.showRig != showRig ||
        oldDelegate.ik != ik ||
        oldDelegate.accent != accent ||
        oldDelegate.foreground != foreground ||
        oldDelegate.grid != grid;
  }
}


/// Solid-color editor. Material groups are supplied by the real native model.
class _BuilderMaterialDialog extends StatefulWidget {
  const _BuilderMaterialDialog({required this.viewport, required this.selectedScene, required this.assetNames});
  final NativeViewportController viewport;
  final String? selectedScene;
  final Map<String, String> assetNames;
  @override
  State<_BuilderMaterialDialog> createState() => _BuilderMaterialDialogState();
}

class _BuilderMaterialDialogState extends State<_BuilderMaterialDialog> {
  static const _palette = <int>[0xf8fafc,0x334155,0xe11d48,0xfb7185,0xfacc15,0x22c55e,
    0x14b8a6,0x38bdf8,0x6366f1,0xa855f7,0xc4b5fd,0xf472b6];
  List<BridgeMaterialSet> _sets = [];
  String? _selection;
  bool _all = false, _loading = true, _saving = false;
  String? _error;
  final _hex = TextEditingController();
  int _draft = 0xffffff;
  String _key(BridgeMaterialSet m) => '${m.sceneKey}\u0000${m.name}';
  List<BridgeMaterialSet> get _visible => _all || widget.selectedScene == null
      ? _sets : _sets.where((m) => m.sceneKey == widget.selectedScene).toList();
  BridgeMaterialSet? get _current {
    final list = _visible;
    for (final m in list) { if (_key(m) == _selection) return m; }
    return list.isEmpty ? null : list.first;
  }
  String _format(int value) => '#${value.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  void _sync() {
    final m = _current;
    _selection = m == null ? null : _key(m);
    _draft = m?.color ?? 0xffffff;
    _hex.text = _format(_draft);
  }
  @override
  void initState() {
    super.initState();
    _all = widget.selectedScene == null;
    _refresh();
  }
  @override
  void dispose() { _hex.dispose(); super.dispose(); }
  Future<void> _refresh() async {
    try {
      final values = await widget.viewport.materialSets();
      if (!mounted) return;
      setState(() {
        _sets = values;
        if (_visible.isEmpty && _sets.isNotEmpty) _all = true;
        _loading = false; _error = null; _sync();
      });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _error = 'Unable to read materials from the native model.'; });
    }
  }
  void _pick(int value) {
    setState(() { _draft = value; _hex.text = _format(value); _error = null; });
  }
  Future<void> _apply({bool reset = false}) async {
    final target = _current;
    if (target == null || _saving) return;
    final value = reset ? target.originalColor : int.tryParse(_hex.text.trim().replaceFirst('#',''), radix: 16);
    if (!reset && (!RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(_hex.text.trim()) || value == null)) {
      setState(() => _error = 'Enter a valid six-digit hex color.'); return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      await widget.viewport.setMaterialColor(target, value!, reset: reset);
      await _refresh();
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to update the material. Try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
  @override
  Widget build(BuildContext context) {
    final target = _current;
    final colors = Theme.of(context).colorScheme;
    final hsv = HSVColor.fromColor(Color(0xff000000 | _draft));
    return AlertDialog(
      alignment: Alignment.centerRight,
      insetPadding: const EdgeInsets.all(16),
      title: const Row(children: [Icon(Icons.palette_outlined), SizedBox(width: 10), Expanded(child: Text('Colors & Material'))]),
      content: SizedBox(width: 470, child: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_loading) const Center(child: CircularProgressIndicator()) else ...[
            const Text('Edit the Blender material sets on loaded models.'),
            const SizedBox(height: 14),
            SegmentedButton<bool>(
              segments: [ButtonSegment(value: false, label: const Text('Selected model'), enabled: widget.selectedScene != null),
                const ButtonSegment(value: true, label: Text('All equipped'))],
              selected: {_all},
              onSelectionChanged: _saving ? null : (values) => setState(() { _all = values.first; _selection = null; _sync(); }),
            ),
            const SizedBox(height: 12),
            if (target == null) const Text('No material sets on loaded models. Select or load a model first.')
            else ...[
              Text('${_visible.length} material sets', style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                key: ValueKey(_key(target)),
                initialValue: _key(target),
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Material set', border: OutlineInputBorder()),
                items: _visible.map((m) => DropdownMenuItem(value: _key(m),
                  child: Row(children: [
                    Container(width: 20, height: 20, decoration: BoxDecoration(color: Color(0xff000000 | m.color),
                      borderRadius: BorderRadius.circular(4), border: Border.all(color: colors.outlineVariant))),
                    const SizedBox(width: 8),
                    Expanded(child: Text('${widget.assetNames[m.sceneKey] ?? m.sceneKey} / ${m.name}', overflow: TextOverflow.ellipsis)),
                  ]))).toList(),
                onChanged: _saving ? null : (value) => setState(() { _selection = value; _sync(); }),
              ),
              const SizedBox(height: 14),
              Row(children: [
                Container(width: 52, height: 52, decoration: BoxDecoration(color: Color(0xff000000 | _draft),
                  borderRadius: BorderRadius.circular(10), border: Border.all(color: colors.outline))),
                const SizedBox(width: 12),
                Expanded(child: TextField(controller: _hex, enabled: !_saving,
                  decoration: const InputDecoration(labelText: 'Hex color', border: OutlineInputBorder()),
                  onChanged: (text) {
                    if (RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(text.trim())) {
                      setState(() => _draft = int.parse(text.trim().replaceFirst('#',''), radix: 16));
                    }
                  },
                  onSubmitted: (_) => _apply(),
                )),
              ]),
              const SizedBox(height: 10),
              Text('Hue ${hsv.hue.round()}°'),
              Slider(value: hsv.hue, max: 360, onChanged: _saving ? null : (v) => _pick(hsv.withHue(v).toColor().toARGB32() & 0xffffff)),
              Text('Saturation ${(hsv.saturation * 100).round()}%'),
              Slider(value: hsv.saturation, onChanged: _saving ? null : (v) => _pick(hsv.withSaturation(v).toColor().toARGB32() & 0xffffff)),
              Text('Brightness ${(hsv.value * 100).round()}%'),
              Slider(value: hsv.value, onChanged: _saving ? null : (v) => _pick(hsv.withValue(v).toColor().toARGB32() & 0xffffff)),
              const Text('Presets'),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: _palette.map((rgb) =>
                Tooltip(message: _format(rgb), child: InkWell(
                  onTap: _saving ? null : () => _pick(rgb),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(width: 36, height: 36, decoration: BoxDecoration(
                    color: Color(0xff000000 | rgb), borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _draft == rgb ? colors.primary : colors.outlineVariant, width: _draft == rgb ? 3 : 1)),
                  ),
                ))).toList()),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: OutlinedButton(onPressed: _saving ? null : () => _apply(reset: true), child: const Text('Reset material'))),
                const SizedBox(width: 8),
                Expanded(child: FilledButton(onPressed: _saving ? null : () => _apply(), child: Text(_saving ? 'Applying…' : 'Apply color'))),
              ]),
              const SizedBox(height: 10),
              Text('Solid viewport colors only. Textures, PBR appearance and saved-design/export colors are not supported in this version.', style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 10),
            child: Text(_error!, style: TextStyle(color: colors.error))),
        ],
      ))),
      actions: [TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Close'))],
    );
  }
}
).hasMatch(raw)) return leg ? const Color(0xffd97706) : const Color(0xffe11d48);
  if (name.contains('tail')) return const Color(0xff0d9488);
  return const Color(0xff7c3aed);
}

Color _rigAxisColor(String axis) => switch(axis.toLowerCase()) {
  'x' => const Color(0xffef4444), 'y' => const Color(0xff16a34a), _ => const Color(0xff2563eb),
};

class _RigJointOverlay extends StatelessWidget {
  const _RigJointOverlay({required this.nativeController,required this.rigController,required this.sceneKey});
  final NativeViewportController nativeController;
  final NativeRigController rigController;
  final String sceneKey;

  @override
  Widget build(BuildContext context) {
    final points = nativeController.sceneJointScreenPoints(sceneKey).where((p)=>p.visible).toList()
      ..sort((a,b)=>b.depth.compareTo(a.depth));
    if(points.isEmpty || nativeController.physicalWidth<=0 || nativeController.physicalHeight<=0) return const SizedBox.shrink();
    final selected=rigController.selectedBone;
    return LayoutBuilder(builder:(context,constraints) {
      final sx=constraints.maxWidth/nativeController.physicalWidth;
      final sy=constraints.maxHeight/nativeController.physicalHeight;
      final byName={for(final p in points) p.bone:Offset(p.x*sx,p.y*sy)};
      return Stack(fit:StackFit.expand,children:[
        IgnorePointer(child:CustomPaint(painter:_SkeletonOverlayPainter(points,byName,selected))),
        for(final point in points)
          _RigJointHandle(key:ValueKey(point.bone),point:point,selected:point.bone==selected,
            x:byName[point.bone]!.dx,y:byName[point.bone]!.dy,
            accent:_rigLimbColor(point.bone),onTap:()=>unawaited(rigController.selectBone(point.bone))),
      ]);
    });
  }
}

class _SkeletonOverlayPainter extends CustomPainter {
  _SkeletonOverlayPainter(this.points,this.positions,this.selected);
  final List<NativeJointScreenPoint> points;
  final Map<String,Offset> positions;
  final String? selected;
  @override
  void paint(Canvas canvas,Size size) {
    for(final child in points) {
      final parent=child.parent;
      if(parent==null || !positions.containsKey(parent)) continue;
      final a=positions[parent]!,b=positions[child.bone]!;
      final d=b-a;
      if(d.distance<3) continue;
      final u=d/d.distance;
      final side=Offset(-u.dy,u.dx)*math.min(5.5,d.distance*.15);
      final wide=a+d*.25;
      final path=Path()..moveTo(a.dx,a.dy)..lineTo((wide+side).dx,(wide+side).dy)
        ..lineTo(b.dx,b.dy)..lineTo((wide-side).dx,(wide-side).dy)..close();
      final active=parent==selected || child.bone==selected;
      final color=_rigLimbColor(child.bone);
      canvas.drawPath(path,Paint()..color=color.withValues(alpha:active ? .98 : .76));
      canvas.drawPath(path,Paint()..color=const Color(0xff172033).withValues(alpha:.78)..style=PaintingStyle.stroke..strokeWidth=active?2:1.2);
      if(active) canvas.drawLine(a,b,Paint()..color=Colors.white.withValues(alpha:.8)..strokeWidth=1);
    }
  }
  @override
  bool shouldRepaint(covariant _SkeletonOverlayPainter oldDelegate)=>true;
}

class _RigJointHandle extends StatelessWidget {
  const _RigJointHandle({super.key,required this.point,required this.selected,required this.x,required this.y,required this.accent,required this.onTap});
  final NativeJointScreenPoint point;
  final bool selected;
  final double x,y;
  final Color accent;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    const hit=22.0;
    final size=selected?15.0:9.0;
    return Positioned(left:x-hit/2,top:y-hit/2,width:hit,height:hit,
      child:Tooltip(message:point.bone,child:MouseRegion(cursor:SystemMouseCursors.click,
        child:GestureDetector(behavior:HitTestBehavior.opaque,onTap:onTap,
          child:Center(child:Container(width:size,height:size,
            decoration:BoxDecoration(shape:BoxShape.circle,color:accent,
              border:Border.all(color:selected?Colors.white:const Color(0xff172033),width:selected?2.5:1.3),
              boxShadow:selected?[const BoxShadow(color:Colors.black45,blurRadius:5)]:null),
          )),
        ),
      )),
    );
  }
}

class _ViewportPainter extends CustomPainter {
  const _ViewportPainter({
    required this.grid,
    required this.accent,
    required this.foreground,
    required this.showRig,
    required this.ik,
  });

  final Color grid;
  final Color accent;
  final Color foreground;
  final bool showRig;
  final bool ik;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = grid.withValues(alpha: 0.055),
    );

    final center = Offset(size.width / 2, size.height * 0.55);
    final gridPaint = Paint()
      ..color = grid.withValues(alpha: 0.38)
      ..strokeWidth = 1;

    final horizon = size.height * 0.72;
    for (var i = -8; i <= 8; i++) {
      final x = center.dx + i * math.max(26.0, size.width / 22);
      canvas.drawLine(
        Offset(x, horizon - 85),
        Offset(x, size.height),
        gridPaint,
      );
    }
    for (var i = 0; i < 7; i++) {
      final y = horizon + i * 24;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

  }

  @override
  bool shouldRepaint(covariant _ViewportPainter oldDelegate) {
    return oldDelegate.showRig != showRig ||
        oldDelegate.ik != ik ||
        oldDelegate.accent != accent ||
        oldDelegate.foreground != foreground ||
        oldDelegate.grid != grid;
  }
}


/// Solid-color editor. Material groups are supplied by the real native model.
class _BuilderMaterialDialog extends StatefulWidget {
  const _BuilderMaterialDialog({required this.viewport, required this.selectedScene, required this.assetNames});
  final NativeViewportController viewport;
  final String? selectedScene;
  final Map<String, String> assetNames;
  @override
  State<_BuilderMaterialDialog> createState() => _BuilderMaterialDialogState();
}

class _BuilderMaterialDialogState extends State<_BuilderMaterialDialog> {
  static const _palette = <int>[0xf8fafc,0x334155,0xe11d48,0xfb7185,0xfacc15,0x22c55e,
    0x14b8a6,0x38bdf8,0x6366f1,0xa855f7,0xc4b5fd,0xf472b6];
  List<BridgeMaterialSet> _sets = [];
  String? _selection;
  bool _all = false, _loading = true, _saving = false;
  String? _error;
  final _hex = TextEditingController();
  int _draft = 0xffffff;
  String _key(BridgeMaterialSet m) => '${m.sceneKey}\u0000${m.name}';
  List<BridgeMaterialSet> get _visible => _all || widget.selectedScene == null
      ? _sets : _sets.where((m) => m.sceneKey == widget.selectedScene).toList();
  BridgeMaterialSet? get _current {
    final list = _visible;
    for (final m in list) { if (_key(m) == _selection) return m; }
    return list.isEmpty ? null : list.first;
  }
  String _format(int value) => '#${value.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  void _sync() {
    final m = _current;
    _selection = m == null ? null : _key(m);
    _draft = m?.color ?? 0xffffff;
    _hex.text = _format(_draft);
  }
  @override
  void initState() {
    super.initState();
    _all = widget.selectedScene == null;
    _refresh();
  }
  @override
  void dispose() { _hex.dispose(); super.dispose(); }
  Future<void> _refresh() async {
    try {
      final values = await widget.viewport.materialSets();
      if (!mounted) return;
      setState(() {
        _sets = values;
        if (_visible.isEmpty && _sets.isNotEmpty) _all = true;
        _loading = false; _error = null; _sync();
      });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _error = 'Unable to read materials from the native model.'; });
    }
  }
  void _pick(int value) {
    setState(() { _draft = value; _hex.text = _format(value); _error = null; });
  }
  Future<void> _apply({bool reset = false}) async {
    final target = _current;
    if (target == null || _saving) return;
    final value = reset ? target.originalColor : int.tryParse(_hex.text.trim().replaceFirst('#',''), radix: 16);
    if (!reset && (!RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(_hex.text.trim()) || value == null)) {
      setState(() => _error = 'Enter a valid six-digit hex color.'); return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      await widget.viewport.setMaterialColor(target, value!, reset: reset);
      await _refresh();
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to update the material. Try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
  @override
  Widget build(BuildContext context) {
    final target = _current;
    final colors = Theme.of(context).colorScheme;
    final hsv = HSVColor.fromColor(Color(0xff000000 | _draft));
    return AlertDialog(
      alignment: Alignment.centerRight,
      insetPadding: const EdgeInsets.all(16),
      title: const Row(children: [Icon(Icons.palette_outlined), SizedBox(width: 10), Expanded(child: Text('Colors & Material'))]),
      content: SizedBox(width: 470, child: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_loading) const Center(child: CircularProgressIndicator()) else ...[
            const Text('Edit the Blender material sets on loaded models.'),
            const SizedBox(height: 14),
            SegmentedButton<bool>(
              segments: [ButtonSegment(value: false, label: const Text('Selected model'), enabled: widget.selectedScene != null),
                const ButtonSegment(value: true, label: Text('All equipped'))],
              selected: {_all},
              onSelectionChanged: _saving ? null : (values) => setState(() { _all = values.first; _selection = null; _sync(); }),
            ),
            const SizedBox(height: 12),
            if (target == null) const Text('No material sets on loaded models. Select or load a model first.')
            else ...[
              Text('${_visible.length} material sets', style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                key: ValueKey(_key(target)),
                initialValue: _key(target),
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Material set', border: OutlineInputBorder()),
                items: _visible.map((m) => DropdownMenuItem(value: _key(m),
                  child: Row(children: [
                    Container(width: 20, height: 20, decoration: BoxDecoration(color: Color(0xff000000 | m.color),
                      borderRadius: BorderRadius.circular(4), border: Border.all(color: colors.outlineVariant))),
                    const SizedBox(width: 8),
                    Expanded(child: Text('${widget.assetNames[m.sceneKey] ?? m.sceneKey} / ${m.name}', overflow: TextOverflow.ellipsis)),
                  ]))).toList(),
                onChanged: _saving ? null : (value) => setState(() { _selection = value; _sync(); }),
              ),
              const SizedBox(height: 14),
              Row(children: [
                Container(width: 52, height: 52, decoration: BoxDecoration(color: Color(0xff000000 | _draft),
                  borderRadius: BorderRadius.circular(10), border: Border.all(color: colors.outline))),
                const SizedBox(width: 12),
                Expanded(child: TextField(controller: _hex, enabled: !_saving,
                  decoration: const InputDecoration(labelText: 'Hex color', border: OutlineInputBorder()),
                  onChanged: (text) {
                    if (RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(text.trim())) {
                      setState(() => _draft = int.parse(text.trim().replaceFirst('#',''), radix: 16));
                    }
                  },
                  onSubmitted: (_) => _apply(),
                )),
              ]),
              const SizedBox(height: 10),
              Text('Hue ${hsv.hue.round()}°'),
              Slider(value: hsv.hue, max: 360, onChanged: _saving ? null : (v) => _pick(hsv.withHue(v).toColor().toARGB32() & 0xffffff)),
              Text('Saturation ${(hsv.saturation * 100).round()}%'),
              Slider(value: hsv.saturation, onChanged: _saving ? null : (v) => _pick(hsv.withSaturation(v).toColor().toARGB32() & 0xffffff)),
              Text('Brightness ${(hsv.value * 100).round()}%'),
              Slider(value: hsv.value, onChanged: _saving ? null : (v) => _pick(hsv.withValue(v).toColor().toARGB32() & 0xffffff)),
              const Text('Presets'),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: _palette.map((rgb) =>
                Tooltip(message: _format(rgb), child: InkWell(
                  onTap: _saving ? null : () => _pick(rgb),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(width: 36, height: 36, decoration: BoxDecoration(
                    color: Color(0xff000000 | rgb), borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _draft == rgb ? colors.primary : colors.outlineVariant, width: _draft == rgb ? 3 : 1)),
                  ),
                ))).toList()),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: OutlinedButton(onPressed: _saving ? null : () => _apply(reset: true), child: const Text('Reset material'))),
                const SizedBox(width: 8),
                Expanded(child: FilledButton(onPressed: _saving ? null : () => _apply(), child: Text(_saving ? 'Applying…' : 'Apply color'))),
              ]),
              const SizedBox(height: 10),
              Text('Solid viewport colors only. Textures, PBR appearance and saved-design/export colors are not supported in this version.', style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 10),
            child: Text(_error!, style: TextStyle(color: colors.error))),
        ],
      ))),
      actions: [TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Close'))],
    );
  }
}
