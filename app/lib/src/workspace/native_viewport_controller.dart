import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:fresh_builder_viewport_texture/fresh_builder_viewport_texture.dart';

import '../rust/api/builder.dart';
import '../rust/api/rig.dart' show BridgeFkRotation;

class NativeViewportController extends ChangeNotifier {
  NativeViewportSession? _session;
  final FreshBuilderViewportTexture _textureBridge =
      FreshBuilderViewportTexture();
  int? _textureId;
  ui.Image? _frameImage;
  int _frameRequest = 0;
  bool _disposed = false;
  bool _darkBackground = false;
  bool _backgroundUpdating = false;
  ui.Image? get frameImage => _frameImage;
  static const _preferReadback = bool.fromEnvironment('FRESHBUILDER_READBACK', defaultValue: true);
  String? _textureError;
  BridgeCameraState? _camera;
  NativeSceneStatus? _sceneStatus;
  String? _sceneError;
  String? _error;
  final Map<String, ({String path, double metersPerUnit})> _pendingScenes = {};
  final Set<String> _loadedSceneKeys = <String>{};
  final Map<String, List<String>> _jointNamesByScene = <String, List<String>>{};
  final Map<String, List<NativeJointScreenPoint>> _jointScreenPointsByScene =
      <String, List<NativeJointScreenPoint>>{};
  final Map<String, NativeSceneTransform> _sceneTransforms =
      <String, NativeSceneTransform>{};
  final Map<String, List<NativeSceneTransform>> _transformUndo =
      <String, List<NativeSceneTransform>>{};
  final Map<String, List<NativeSceneTransform>> _transformRedo =
      <String, List<NativeSceneTransform>>{};
  final Map<String, NativeSceneTransform> _transformGestureOrigin =
      <String, NativeSceneTransform>{};
  final Map<String, Map<String,dynamic>> editableTextSettings = {};
  final Map<String, NativeSceneTransform> _transformTargets = {};
  final Map<String, NativeSceneTransform> _pendingTransforms = {};
  final Map<String, Future<void>> _transformWriteTail =
      <String, Future<void>>{};
  bool _initializing = false;
  bool _importing = false;
  Completer<void>? _initDone;
  bool _orbitInFlight = false;
  bool _zoomInFlight = false;
  double _pendingOrbitX = 0;
  double _pendingOrbitY = 0;
  double _pendingZoom = 0;
  int _width = 0;
  int _height = 0;

  Future<List<BridgeMaterialSet>> materialSets() async {
    final session = _session;
    if (!ready || _importing || session == null) return [];
    return await session.materialSets();
  }

  Future<void> setMaterialColor(BridgeMaterialSet material, int rgb, {bool reset = false}) async {
    final session = _session;
    if (!ready || _importing || session == null) throw StateError('Load a model first.');
    await session.setMaterialColor(sceneKey: material.sceneKey, name: material.name, color: rgb, reset: reset);
    if(editableTextSettings.containsKey(material.sceneKey)) editableTextSettings[material.sceneKey]!['color']=reset?material.originalColor:rgb;
    await _markTextureFrame();
    if (_textureError != null) throw StateError(_textureError!);
    if (!_disposed) notifyListeners();
  }

  bool get ready => !_initializing && _session != null && _error == null;
  bool get initializing => _initializing;
  String? get error => _error;
  BridgeCameraState? get camera => _camera;
  NativeSceneStatus? get sceneStatus => _sceneStatus;
  String? get sceneError => _sceneError;
  int? get textureId => _textureId;
  String? get textureError => _textureError;
  bool get textureAvailable => _textureId != null || _frameImage != null;
  int get physicalWidth => _width;
  int get physicalHeight => _height;
  bool hasLoadedScene(String sceneKey) => _loadedSceneKeys.contains(sceneKey);
  List<String> sceneJointNames(String sceneKey) =>
      List<String>.unmodifiable(_jointNamesByScene[sceneKey] ?? const <String>[]);
  List<NativeJointScreenPoint> sceneJointScreenPoints(String sceneKey) =>
      List<NativeJointScreenPoint>.unmodifiable(
        _jointScreenPointsByScene[sceneKey] ?? const <NativeJointScreenPoint>[],
      );
  NativeSceneTransform sceneTransform(String sceneKey) =>
      _transformTargets[sceneKey] ?? _sceneTransforms[sceneKey] ?? const NativeSceneTransform();
  Map<String, NativeSceneTransform> get sceneTransformsSnapshot =>
      Map<String, NativeSceneTransform>.unmodifiable(_sceneTransforms);

  static void traceLoadStage(String stage) {
    try {
      final path = Platform.environment['FRESHBUILDER_RUNTIME_LOG'];
      if (path != null && path.isNotEmpty) {
        File(path).writeAsStringSync('${DateTime.now().toIso8601String()} Dart: $stage\n',
          mode: FileMode.append, flush: true);
      }
    } catch (_) { /* diagnostics must never prevent loading */ }
  }

  Future<T> _nativeStep<T>(String stage, Future<T> operation, {int seconds = 45}) async {
    // Avoid synchronous disk logging for every interactive viewport frame.
    final logStage = stage != 'GPU color readback';
    if (logStage) traceLoadStage('$stage started');
    try {
      final value = await operation.timeout(Duration(seconds: seconds));
      if (logStage) traceLoadStage('$stage completed');
      return value;
    } on TimeoutException {
      _error = '$stage timed out. Restart FreshBuilder before trying another model.';
      traceLoadStage('$stage TIMEOUT');
      throw StateError(_error!);
    } catch (_) {
      traceLoadStage('$stage failed');
      rethrow;
    }
  }

  Future<void> ensureInitialized({
    required double logicalWidth,
    required double logicalHeight,
    required double devicePixelRatio,
  }) async {
    final largest = logicalWidth > logicalHeight ? logicalWidth : logicalHeight;
    final scale = largest * devicePixelRatio > 2048 ? 2048 / largest : devicePixelRatio;
    final width = _physicalExtent(logicalWidth, scale);
    final height = _physicalExtent(logicalHeight, scale);

    if (_disposed) return;
    final inFlight = _initDone;
    if (inFlight != null) {
      await inFlight.future;
      if (_disposed || _session == null || _error != null) return;
    }
    if (_session != null) {
      await resize(logicalWidth: logicalWidth, logicalHeight: logicalHeight,
        devicePixelRatio: devicePixelRatio);
      return;
    }

    final done = Completer<void>();
    _initDone = done;
    _initializing = true;
    _error = null;
    notifyListeners();
    try {
      final session = await _nativeStep('GPU initialization', NativeViewportSession.create(width: width, height: height));
      if (_disposed) { session.dispose(); return; }
      _session = session;
      _width = width;
      _height = height;
      _camera = await session.cameraState();
      await _ensureTexture();
      await session.setViewportDark(dark: _darkBackground);
      await _markTextureFrame(alreadyRendered: true);
    } catch (error) {
      _error = error.toString();
      _session?.dispose();
      _session = null;
    } finally {
      _initializing = false;
      _initDone = null;
      done.complete();
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> setDarkBackground(bool dark) async {
    if (_darkBackground == dark) return;
    _darkBackground = dark;
    if (_backgroundUpdating || !ready || _disposed) return;
    _backgroundUpdating = true;
    try {
      bool applied;
      do {
        applied = _darkBackground;
        await _session!.setViewportDark(dark: applied);
        await _markTextureFrame(alreadyRendered: true);
      } while (!_disposed && applied != _darkBackground);
      if (!_disposed) notifyListeners();
    } catch (error) {
      if (!_disposed) { _sceneError = error.toString(); notifyListeners(); }
    } finally { _backgroundUpdating = false; }
  }

  Future<void> resize({
    required double logicalWidth,
    required double logicalHeight,
    required double devicePixelRatio,
  }) async {
    final session = _session;
    if (session == null || _importing || _error != null) return;

    final largest = logicalWidth > logicalHeight ? logicalWidth : logicalHeight;
    final scale = largest * devicePixelRatio > 2048 ? 2048 / largest : devicePixelRatio;
    final width = _physicalExtent(logicalWidth, scale);
    final height = _physicalExtent(logicalHeight, scale);
    if (width == _width && height == _height) return;

    try {
      await session.resize(width: width, height: height);
      _width = width;
      _height = height;
      await _markTextureFrame();
      for (final sceneKey in _loadedSceneKeys) {
        await _refreshJointScreenPoints(sceneKey, depthAware: false);
      }
      notifyListeners();
    } catch (error) {
      _error = error.toString();
      notifyListeners();
    }
  }

  void orbit(double deltaX, double deltaY, {double sensitivity = 0.0105}) {
    if (_session == null || _error != null || _importing || _initializing) return;
    _pendingOrbitX += deltaX;
    _pendingOrbitY -= deltaY; // Web spherical phi decreases as screen Y increases.
    if (!_orbitInFlight) {
      unawaited(_flushOrbit(sensitivity));
    }
  }

  Future<void> _flushOrbit(double sensitivity) async {
    final session = _session;
    if (session == null || _orbitInFlight) return;

    _orbitInFlight = true;
    try {
      while (_session != null &&
          (_pendingOrbitX.abs() > 0.0001 || _pendingOrbitY.abs() > 0.0001)) {
        final dx = _pendingOrbitX;
        final dy = _pendingOrbitY;
        _pendingOrbitX = 0;
        _pendingOrbitY = 0;

        _camera = await session.orbit(
          deltaX: dx,
          deltaY: dy,
          sensitivity: sensitivity,
        );
      }
      await _markTextureFrame();
      for (final sceneKey in _loadedSceneKeys) {
        await _refreshJointScreenPoints(sceneKey, depthAware: false);
      }
      notifyListeners();
    } catch (error) {
      _error = error.toString();
      notifyListeners();
    } finally {
      _orbitInFlight = false;
      if (_pendingOrbitX.abs() > 0.0001 || _pendingOrbitY.abs() > 0.0001) {
        unawaited(_flushOrbit(sensitivity));
      }
    }
  }

  void zoom(double delta, {double sensitivity = 0.06}) {
    if (_session == null || _error != null || _importing || _initializing) return;
    _pendingZoom += delta;
    if (!_zoomInFlight) {
      unawaited(_flushZoom(sensitivity));
    }
  }

  Future<void> _flushZoom(double sensitivity) async {
    final session = _session;
    if (session == null || _zoomInFlight) return;

    _zoomInFlight = true;
    try {
      while (_session != null && _pendingZoom.abs() > 0.0001) {
        final delta = _pendingZoom;
        _pendingZoom = 0;
        _camera = await session.zoom(
          delta: delta,
          sensitivity: sensitivity,
        );
      }
      await _markTextureFrame();
      for (final sceneKey in _loadedSceneKeys) {
        await _refreshJointScreenPoints(sceneKey, depthAware: false);
      }
      notifyListeners();
    } catch (error) {
      _error = error.toString();
      notifyListeners();
    } finally {
      _zoomInFlight = false;
      if (_pendingZoom.abs() > 0.0001) {
        unawaited(_flushZoom(sensitivity));
      }
    }
  }

  Future<void> upsertLocalScene({
    required String sceneKey,
    required String path,
    required double metersPerUnit,
    void Function(String)? onProgress,
  }) async {
    if (sceneKey.isEmpty || path.isEmpty) throw ArgumentError('Model path is empty');
    if (_disposed) throw StateError('Viewport was closed');
    onProgress?.call('Waiting for native renderer…');
    final pendingInit = _initDone;
    if (pendingInit != null) await pendingInit.future;
    if (_session == null && _error == null && !_disposed) {
      await ensureInitialized(logicalWidth: 960, logicalHeight: 540, devicePixelRatio: 1);
    }
    if (_disposed || !ready) {
      throw StateError(_error ?? 'Native viewport did not initialize.');
    }
    await _transformWriteTail[sceneKey];
    _pendingScenes[sceneKey] = (
      path: path,
      metersPerUnit: metersPerUnit.isFinite && metersPerUnit > 0 ? metersPerUnit : 1,
    );
    if (_importing) throw StateError('Another model is being imported.');
    _importing = true;
    try {
      await _loadSceneKey(sceneKey, onProgress: onProgress);
    } finally { _importing = false; }
  }

  Future<void> _loadSceneKey(String sceneKey, {void Function(String)? onProgress}) async {
    final session = _session;
    final pending = _pendingScenes[sceneKey];
    if (session == null || pending == null) return;

    try {
      onProgress?.call('Decoding model and uploading mesh to GPU…');
      _sceneStatus = await _nativeStep('FBX/mesh decode and GPU upload', session.upsertLocalScene(
        sceneKey: sceneKey,
        path: pending.path,
        metersPerUnit: pending.metersPerUnit,
      ), seconds: 90);
      if (_sceneStatus?.loadedToGpu == true) {
        _camera = await _nativeStep('Camera state', session.cameraState());
        _loadedSceneKeys.add(sceneKey);
        _jointNamesByScene[sceneKey] =
            await _nativeStep('Joint names', session.sceneJointNames(sceneKey: sceneKey));
        _sceneTransforms[sceneKey] = const NativeSceneTransform();
        _transformUndo.remove(sceneKey);
        _transformRedo.remove(sceneKey);
        // First frame does not need a costly GPU depth readback for rig overlays.
        onProgress?.call('Preparing rig controls…');
        await _nativeStep('Initial rig projection', _refreshJointScreenPoints(sceneKey, depthAware: false));
      } else {
        _loadedSceneKeys.remove(sceneKey);
        _jointNamesByScene.remove(sceneKey);
        _jointScreenPointsByScene.remove(sceneKey);
        _sceneTransforms.remove(sceneKey);
        _transformUndo.remove(sceneKey);
        _transformRedo.remove(sceneKey);
        _transformGestureOrigin.remove(sceneKey);
        _transformWriteTail.remove(sceneKey);
      }
      if (_sceneStatus?.loadedToGpu != true) {
        throw StateError('Model could not be uploaded: ${_sceneStatus?.format ?? "unknown"} (${_sceneStatus?.readiness ?? "unknown"})');
      }
      _sceneError = null;
      onProgress?.call('Rendering first 3D frame…');
      await _markTextureFrame(requireGeometry: true);
      if (_textureError != null) throw StateError(_textureError!);
      notifyListeners();
    } catch (error) {
      _sceneError = error.toString();
      if (!_disposed) notifyListeners();
      rethrow;
    }
  }

  Future<({double x, double y, double z})?> sceneJointWorldPosition(
    String sceneKey,
    String bone,
  ) async {
    final session = _session;
    if (session == null || _error != null) return null;
    try {
      final value = await session.sceneJointWorldPosition(
        sceneKey: sceneKey,
        bone: bone,
      );
      return (x: value.x, y: value.y, z: value.z);
    } catch (error) {
      _sceneError = error.toString();
      notifyListeners();
      return null;
    }
  }

  Future<({double x, double y, double z})?> sceneJointScreenDragDelta({
    required String sceneKey,
    required String bone,
    required double deltaX,
    required double deltaY,
  }) async {
    final session = _session;
    if (session == null || _error != null) return null;
    try {
      final value = await session.sceneJointScreenDragDelta(
        sceneKey: sceneKey,
        bone: bone,
        deltaXPixels: deltaX,
        deltaYPixels: deltaY,
      );
      return (x: value.x, y: value.y, z: value.z);
    } catch (error) {
      _sceneError = error.toString();
      notifyListeners();
      return null;
    }
  }

  Future<void> _refreshJointScreenPoints(
    String sceneKey, {
    bool depthAware = false,
  }) async {
    final session = _session;
    if (session == null || !_loadedSceneKeys.contains(sceneKey)) return;
    try {
      final values = depthAware
          ? await session.sceneJointScreenPositions(sceneKey: sceneKey)
          : await session.sceneJointScreenPositionsFast(sceneKey: sceneKey);
      _jointScreenPointsByScene[sceneKey] = values
          .map(
            (value) => NativeJointScreenPoint(
              bone: value.bone,
              parent: value.parent,
              worldX: value.world.x, worldY: value.world.y, worldZ: value.world.z,
              x: value.x.toDouble(),
              y: value.y.toDouble(),
              depth: value.depth.toDouble(),
              visible: value.visible,
            ),
          )
          .toList(growable: false);
    } catch (error) {
      _sceneError = error.toString();
    }
  }

  Future<void> refreshJointScreenPoints(String sceneKey) async {
    await _refreshJointScreenPoints(sceneKey);
    notifyListeners();
  }

  Future<BridgeSafeRepairReport?> previewSafeRepair() async {
    await Future.wait(_transformWriteTail.values.toList());
    final session = _session;
    if (session == null || _error != null) return null;
    try {
      final result = await session.previewSafeRepair();
      _sceneError = null;
      return result;
    } catch (error) {
      _sceneError = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<BridgeExportStatus?> exportRepairedStl(String path) async {
    await Future.wait(_transformWriteTail.values.toList());
    final session = _session;
    if (session == null || _error != null) return null;
    try {
      final result = await session.exportRepairedStl(path: path);
      _sceneError = null;
      return result;
    } catch (error) {
      _sceneError = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<BridgeExportStatus?> exportRepaired3mf(String path) async {
    await Future.wait(_transformWriteTail.values.toList());
    final session = _session;
    if (session == null || _error != null) return null;
    try {
      final result = await session.exportRepairedThreeMf(path: path);
      _sceneError = null;
      return result;
    } catch (error) {
      _sceneError = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<BridgePrintValidation?> validateCurrentPrint() async {
    await Future.wait(_transformWriteTail.values.toList());
    final session = _session;
    if (session == null || _error != null) return null;
    try {
      final result = await session.validateCurrentPrint();
      _sceneError = null;
      return result;
    } catch (error) {
      _sceneError = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<BridgeExportStatus?> exportCurrent3mf(String path) async {
    await Future.wait(_transformWriteTail.values.toList());
    final session = _session;
    if (session == null || _error != null) return null;
    try {
      final result = await session.exportCurrentThreeMf(path: path);
      _sceneError = null;
      return result;
    } catch (error) {
      _sceneError = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<BridgeExportStatus?> exportCurrentStl(String path) async {
    await Future.wait(_transformWriteTail.values.toList());
    final session = _session;
    if (session == null || _error != null) return null;
    try {
      final result = await session.exportCurrentStl(path: path);
      _sceneError = null;
      return result;
    } catch (error) {
      _sceneError = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> removeScene(String sceneKey) async {
    await _transformWriteTail[sceneKey];
    _transformTargets.remove(sceneKey);
    _pendingTransforms.remove(sceneKey);
    editableTextSettings.remove(sceneKey);
    _pendingScenes.remove(sceneKey);
    _loadedSceneKeys.remove(sceneKey);
    _jointNamesByScene.remove(sceneKey);
    _jointScreenPointsByScene.remove(sceneKey);
    _sceneTransforms.remove(sceneKey);
    final session = _session;
    if (session != null) {
      try {
        await session.removeScene(sceneKey: sceneKey);
        await _markTextureFrame();
      } catch (error) {
        _error = error.toString();
      }
    }
    notifyListeners();
  }

  Future<void> clearScenes() async {
    if (_error != null) throw StateError(_error!);
    await Future.wait(_transformWriteTail.values.toList());
    _transformTargets.clear();
    _pendingTransforms.clear();
    editableTextSettings.clear();
    _pendingScenes.clear();
    _loadedSceneKeys.clear();
    _jointNamesByScene.clear();
    _jointScreenPointsByScene.clear();
    _sceneTransforms.clear();
    _transformUndo.clear();
    _transformRedo.clear();
    _transformGestureOrigin.clear();
    _transformWriteTail.clear();
    _sceneStatus = null;
    _sceneError = null;
    final session = _session;
    if (session != null) {
      try {
        await session.clearScenes();
        await _markTextureFrame();
      } catch (error) {
        _error = error.toString();
      }
    }
    notifyListeners();
  }

  void beginSceneTransformGesture(String sceneKey) {
    _transformGestureOrigin.putIfAbsent(
      sceneKey,
      () => sceneTransform(sceneKey),
    );
  }

  Future<void> commitSceneTransformGesture(String sceneKey) async {
    await _transformWriteTail[sceneKey];
    final origin = _transformGestureOrigin.remove(sceneKey);
    if (origin == null) return;
    final current = sceneTransform(sceneKey);
    if (origin == current) return;
    (_transformUndo[sceneKey] ??= <NativeSceneTransform>[]).add(origin);
    _transformRedo[sceneKey]?.clear();
    notifyListeners();
  }

  Future<void> cancelSceneTransformGesture(String sceneKey) async {
    await _transformWriteTail[sceneKey];
    final origin = _transformGestureOrigin.remove(sceneKey);
    if (origin == null) return;
    await setSceneTransform(sceneKey: sceneKey, transform: origin);
  }

  bool canUndoSceneTransform(String sceneKey) =>
      _transformUndo[sceneKey]?.isNotEmpty == true;

  bool canRedoSceneTransform(String sceneKey) =>
      _transformRedo[sceneKey]?.isNotEmpty == true;

  Future<void> undoSceneTransform(String sceneKey) async {
    final stack = _transformUndo[sceneKey];
    if (stack == null || stack.isEmpty) return;
    final previous = stack.removeLast();
    final current = sceneTransform(sceneKey);
    (_transformRedo[sceneKey] ??= <NativeSceneTransform>[]).add(current);
    await setSceneTransform(sceneKey: sceneKey, transform: previous);
  }

  Future<void> redoSceneTransform(String sceneKey) async {
    final stack = _transformRedo[sceneKey];
    if (stack == null || stack.isEmpty) return;
    final next = stack.removeLast();
    final current = sceneTransform(sceneKey);
    (_transformUndo[sceneKey] ??= <NativeSceneTransform>[]).add(current);
    await setSceneTransform(sceneKey: sceneKey, transform: next);
  }

  Future<NativeScreenPoint?> projectWorldPoint({
    required double x,
    required double y,
    required double z,
  }) async {
    final session = _session;
    if (session == null || _error != null) return null;
    try {
      final point = await session.worldPointScreenPosition(
        point: BridgeVec3(x: x, y: y, z: z),
      );
      return NativeScreenPoint(
        x: point.x.toDouble(),
        y: point.y.toDouble(),
        depth: point.depth.toDouble(),
        visible: point.visible,
      );
    } catch (error) {
      _sceneError = error.toString();
      notifyListeners();
      return null;
    }
  }

  Future<({double x, double y, double z})?> screenDragWorldDeltaAt({
    required double x,
    required double y,
    required double z,
    required double deltaX,
    required double deltaY,
  }) async {
    final session = _session;
    if (session == null || _error != null) return null;
    try {
      final delta = await session.screenDragWorldDeltaAt(
        point: BridgeVec3(x: x, y: y, z: z),
        deltaXPixels: deltaX,
        deltaYPixels: deltaY,
      );
      return (x: delta.x, y: delta.y, z: delta.z);
    } catch (error) {
      _sceneError = error.toString();
      notifyListeners();
      return null;
    }
  }

  /// A single native write/readback can be in flight per asset. New mouse
  /// samples overwrite the pending target instead of adding to a FIFO.
  Future<void> setSceneTransform({
    required String sceneKey,
    required NativeSceneTransform transform,
  }) {
    if (_disposed || !ready || !_loadedSceneKeys.contains(sceneKey)) {
      return Future<void>.error(StateError('Select a loaded asset first.'));
    }
    _transformTargets[sceneKey] = transform;
    _pendingTransforms[sceneKey] = transform;
    final active = _transformWriteTail[sceneKey];
    if (active != null) return active;
    final done = Completer<void>();
    _transformWriteTail[sceneKey] = done.future;
    unawaited(_drainTransforms(sceneKey, done));
    return done.future;
  }

  Future<void> _drainTransforms(String sceneKey, Completer<void> done) async {
    try {
      while (!_disposed && _loadedSceneKeys.contains(sceneKey)) {
        final transform = _pendingTransforms.remove(sceneKey);
        if (transform == null) break;
        final session = _session;
        if (session == null || _error != null) throw StateError(_error ?? 'Viewport closed.');
        await session.setSceneModelTransform(
          sceneKey: sceneKey,
          transform: BridgeSceneTransform(
            translation: BridgeVec3(x: transform.tx, y: transform.ty, z: transform.tz),
            rotation: BridgeVec3(x: transform.rx, y: transform.ry, z: transform.rz),
            scale: transform.scale,
          ),
        );
        if (_disposed) break;
        _sceneTransforms[sceneKey] = transform;
        // The transform call already submitted a rendered frame.
        await _markTextureFrame(alreadyRendered: true);
        if (_textureError != null) throw StateError(_textureError!);
        _sceneError = null;
        if (!_disposed) notifyListeners();
      }
      _transformTargets.remove(sceneKey);
      _pendingTransforms.remove(sceneKey);
      _transformWriteTail.remove(sceneKey);
      done.complete();
    } catch (error, stack) {
      _transformTargets.remove(sceneKey);
      _pendingTransforms.remove(sceneKey);
      _transformWriteTail.remove(sceneKey);
      _sceneError = error.toString();
      if (!_disposed) notifyListeners();
      done.completeError(error, stack);
    }
  }

  /// Same perspective projection as Rust (Y-up, 45 degree vertical FOV).
  /// Local calculation avoids waiting for the renderer lock on every drag.
  NativeScreenPoint? projectWorldPointLocal({required double x, required double y, required double z}) {
    final c = _camera;
    if (c == null || _width <= 0 || _height <= 0) return null;
    return projectGizmoPoint(x:x,y:y,z:z,yaw:c.yaw,pitch:c.pitch,distance:c.distance,
      targetX:c.targetX,targetY:c.targetY,targetZ:c.targetZ,width:_width.toDouble(),height:_height.toDouble());
  }

  Future<void> setSceneFkRotation({
    required String sceneKey,
    required String bone,
    required double x,
    required double y,
    required double z,
  }) async {
    final session = _session;
    if (session == null || _error != null) return;

    try {
      await session.setSceneFkRotation(
        sceneKey: sceneKey,
        bone: bone,
        x: x,
        y: y,
        z: z,
      );
      await _markTextureFrame();
      await _refreshJointScreenPoints(sceneKey, depthAware: false);
      _sceneError = null;
    } catch (error) {
      _sceneError = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<BridgeIkResult?> setSceneTwoBoneIk({
    required String sceneKey,
    required String upper,
    required String lower,
    required String end,
    required double targetX,
    required double targetY,
    required double targetZ,
    required double poleX,
    required double poleY,
    required double poleZ,
  }) async {
    final session = _session;
    if (session == null || _error != null) return null;

    try {
      final result = await session.setSceneTwoBoneIk(
        sceneKey: sceneKey,
        upper: upper,
        lower: lower,
        end: end,
        target: BridgeVec3(x: targetX, y: targetY, z: targetZ),
        pole: BridgeVec3(x: poleX, y: poleY, z: poleZ),
      );
      await _markTextureFrame();
      await _refreshJointScreenPoints(sceneKey, depthAware: false);
      _sceneError = null;
      notifyListeners();
      return result;
    } catch (error) {
      _sceneError = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<int?> setSceneHandOpen({
    required String sceneKey,
    required double openAmount,
  }) async {
    final session = _session;
    if (session == null || _error != null) return null;

    try {
      final affected = await session.setSceneHandOpen(
        sceneKey: sceneKey,
        openAmount: openAmount,
      );
      await _markTextureFrame();
      await _refreshJointScreenPoints(sceneKey, depthAware: false);
      _sceneError = null;
      notifyListeners();
      return affected;
    } catch (error) {
      _sceneError = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<int> applyWebPreset(String sceneKey, List<BridgeFkRotation> rotations) async {
    final session = _session;
    if (!ready || _importing || session == null) throw StateError('Load a character before applying a pose.');
    final matched = await session.applySceneWebPreset(sceneKey: sceneKey, rotations: rotations);
    await _markTextureFrame();
    await _refreshJointScreenPoints(sceneKey, depthAware: false);
    _sceneError = null;
    if (!_disposed) notifyListeners();
    return matched;
  }

  Future<void> resetScenePose(String sceneKey) async {
    final session = _session;
    if (session == null || _error != null) return;

    try {
      await session.resetScenePose(sceneKey: sceneKey);
      await _markTextureFrame();
      await _refreshJointScreenPoints(sceneKey);
      _sceneError = null;
    } catch (error) {
      _sceneError = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  double _panX = 0, _panY = 0;
  bool _panning = false;

  void pan(double dx, double dy) {
    if (!ready || _importing || _disposed) return;
    _panX += dx;
    _panY += dy;
    if (!_panning) unawaited(_flushPan());
  }

  Future<void> _flushPan() async {
    final session = _session;
    if (session == null || _panning) return;
    _panning = true;
    try {
      while (ready && !_disposed && (_panX.abs() + _panY.abs() > 0.001)) {
        final dx = _panX, dy = _panY;
        _panX = 0; _panY = 0;
        _camera = await session.panCamera(deltaX: dx, deltaY: dy);
        await _markTextureFrame();
        for (final key in _loadedSceneKeys.toList()) {
          await _refreshJointScreenPoints(key, depthAware: false);
        }
        if (!_disposed) notifyListeners();
      }
    } catch (error) {
      _error = error.toString();
      if (!_disposed) notifyListeners();
    } finally { _panning = false; }
  }

  Future<void> frameAllModels() async {
    final session = _session;
    if (!ready || _importing || session == null) return;
    try {
      _camera = await session.frameAllModels();
      await _markTextureFrame();
      for (final key in _loadedSceneKeys.toList()) {
        await _refreshJointScreenPoints(key, depthAware: false);
      }
      if (!_disposed) notifyListeners();
    } catch (error) {
      _sceneError = error.toString();
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> setViewPreset(String preset) async {
    final session = _session;
    if (session == null || _error != null || _importing) return;
    _pendingOrbitX = 0; _pendingOrbitY = 0;

    final nativePreset = switch (preset.toLowerCase()) {
      'front' => BridgeViewPreset.front,
      'back' => BridgeViewPreset.back,
      'left' => BridgeViewPreset.left,
      'right' => BridgeViewPreset.right,
      'top' => BridgeViewPreset.top,
      'bottom' => BridgeViewPreset.bottom,
      _ => BridgeViewPreset.front,
    };

    try {
      _camera = await session.setViewPreset(preset: nativePreset);
      await _markTextureFrame();
      for (final sceneKey in _loadedSceneKeys) {
        await _refreshJointScreenPoints(sceneKey, depthAware: false);
      }
      notifyListeners();
    } catch (error) {
      _error = error.toString();
      notifyListeners();
    }
  }

  Future<void> _ensureTexture() async {
    if ((_preferReadback && defaultTargetPlatform == TargetPlatform.windows) ||
        !_textureBridge.supported || _textureId != null) return;
    try {
      _textureId = await _textureBridge.create();
      _textureError = null;
    } catch (error) {
      _textureError = error.toString();
    }
  }

  Future<void> _markTextureFrame({bool requireGeometry = false, bool alreadyRendered = false}) async {
    final session = _session;
    if (session == null || _disposed) return;
    if (_textureId != null) {
      try {
        await session.publishFrame();
        await _textureBridge.markFrame();
        _textureError = null;
        return;
      } catch (_) {
        try { await _textureBridge.dispose(); } catch (_) {}
        _textureId = null;
      }
    }
    final request = ++_frameRequest;
    try {
      final frame = await _nativeStep('GPU color readback', alreadyRendered ? session.readRenderedViewportFrame() : session.readViewportFrame());
      if (_disposed || request != _frameRequest) return;
      if (frame.width <= 0 || frame.height <= 0 ||
          frame.rgba.length != frame.width * frame.height * 4) {
        throw StateError('Native renderer returned invalid RGBA data');
      }
      final bytes = frame.rgba is Uint8List ? frame.rgba as Uint8List : Uint8List.fromList(frame.rgba);
      if (requireGeometry && !frameHasVisibleGeometry(bytes)) {
        throw StateError('Mesh uploaded but GPU returned a uniform background. Try another model or restart the renderer.');
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      ui.Image? image;
      try {
        final descriptor = ui.ImageDescriptor.raw(buffer,
          width: frame.width, height: frame.height,
          pixelFormat: ui.PixelFormat.rgba8888);
        try {
          final codec = await descriptor.instantiateCodec();
          try { image = (await codec.getNextFrame()).image; }
          finally { codec.dispose(); }
        } finally { descriptor.dispose(); }
      } finally { buffer.dispose(); }
      if (_disposed || request != _frameRequest) {
        image?.dispose();
        return;
      }
      final previous = _frameImage;
      _frameImage = image;
      _textureError = null;
      previous?.dispose();
    } catch (error) {
      if (!_disposed && request == _frameRequest) {
        _textureError = 'GPU frame readback failed: $error';
      }
    }
  }

  @visibleForTesting
  static bool frameHasVisibleGeometry(Uint8List rgba) {
    if (rgba.length < 8 || rgba.length % 4 != 0) return false;
    final r = rgba[0], g = rgba[1], b = rgba[2];
    for (var i = 4; i < rgba.length; i += 4) {
      if ((rgba[i] - r).abs() > 3 || (rgba[i+1] - g).abs() > 3 ||
          (rgba[i+2] - b).abs() > 3) return true;
    }
    return false;
  }

  int _physicalExtent(double logical, double ratio) {
    final value = (logical * ratio).round();
    return value.clamp(1, 16384).toInt();
  }

  @override
  void dispose() {
    _disposed = true;
    _frameRequest++;
    _frameImage?.dispose();
    _frameImage = null;
    unawaited(_textureBridge.dispose());
    _textureId = null;
    _session?.dispose();
    _session = null;
    super.dispose();
  }
}


class NativeJointScreenPoint {
  const NativeJointScreenPoint({
    required this.bone,
    this.parent,
    this.worldX = 0, this.worldY = 0, this.worldZ = 0,
    required this.x,
    required this.y,
    required this.depth,
    required this.visible,
  });

  final String bone;
  final String? parent;
  final double worldX, worldY, worldZ;
  final double x;
  final double y;
  final double depth;
  final bool visible;
}


class NativeSceneTransform {
  const NativeSceneTransform({
    this.tx = 0,
    this.ty = 0,
    this.tz = 0,
    this.rx = 0,
    this.ry = 0,
    this.rz = 0,
    this.scale = 1,
  });

  final double tx;
  final double ty;
  final double tz;
  final double rx;
  final double ry;
  final double rz;
  final double scale;

  @override
  bool operator ==(Object other) =>
      other is NativeSceneTransform &&
      other.tx == tx &&
      other.ty == ty &&
      other.tz == tz &&
      other.rx == rx &&
      other.ry == ry &&
      other.rz == rz &&
      other.scale == scale;

  @override
  int get hashCode => Object.hash(tx, ty, tz, rx, ry, rz, scale);

  NativeSceneTransform copyWith({
    double? tx,
    double? ty,
    double? tz,
    double? rx,
    double? ry,
    double? rz,
    double? scale,
  }) {
    return NativeSceneTransform(
      tx: tx ?? this.tx,
      ty: ty ?? this.ty,
      tz: tz ?? this.tz,
      rx: rx ?? this.rx,
      ry: ry ?? this.ry,
      rz: rz ?? this.rz,
      scale: scale ?? this.scale,
    );
  }
}


class NativeScreenPoint {
  const NativeScreenPoint({
    required this.x,
    required this.y,
    required this.depth,
    required this.visible,
  });

  final double x;
  final double y;
  final double depth;
  final bool visible;
}


@visibleForTesting
NativeScreenPoint projectGizmoPoint({required double x, required double y, required double z,
  required double yaw, required double pitch, required double distance,
  required double targetX, required double targetY, required double targetZ,
  required double width, required double height}) {
  final dx=x-targetX,dy=y-targetY,dz=z-targetZ;
  final sy=math.sin(yaw),cy=math.cos(yaw),sp=math.sin(pitch),cp=math.cos(pitch);
  final depth=distance-(dx*sy*cp+dy*sp+dz*cy*cp);
  if (!depth.isFinite || depth<=.01 || width<=0 || height<=0) {
    return const NativeScreenPoint(x:0,y:0,depth:1,visible:false);
  }
  final focal=height/(2*math.tan(math.pi/8));
  final px=width/2+(cy*dx-sy*dz)*focal/depth;
  final py=height/2-(-sy*sp*dx+cp*dy-cy*sp*dz)*focal/depth;
  return NativeScreenPoint(x:px,y:py,depth:depth,
    visible:px.isFinite && py.isFinite && px>=0 && px<=width && py>=0 && py<=height && depth<=1000);
}
