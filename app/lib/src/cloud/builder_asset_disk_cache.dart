import 'dart:io';
import 'dart:async';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'builder_asset_url_resolver.dart';
import 'builder_cloud_models.dart';

final class CachedBuilderAsset {
  const CachedBuilderAsset({
    required this.choice,
    required this.file,
    required this.sourceFormat,
    required this.metersPerUnit,
    required this.cacheHit,
    required this.version,
  });

  final BuilderAssetChoice choice;
  final File file;
  final String sourceFormat;
  final double metersPerUnit;
  final bool cacheHit;
  final String? version;
}

final class BuilderAssetDiskCache {
  BuilderAssetDiskCache({
    BuilderAssetUrlResolver? resolver,
    http.Client? httpClient,
  })  : _resolver = resolver ?? BuilderAssetUrlResolver(),
        _httpClient = httpClient ?? http.Client();

  final BuilderAssetUrlResolver _resolver;
  final http.Client _httpClient;
  Directory? _cacheDirectory;
  final Map<String, Future<CachedBuilderAsset>> _inFlight = {};
  final Map<String, Set<String>> _knownFiles = {};

  Future<CachedBuilderAsset> getOrDownload(BuilderAssetChoice choice, {void Function(String)? onProgress}) {
    final key = choice.selectionKey;
    return _inFlight.putIfAbsent(
      key,
      () => _getOrDownload(choice, onProgress: onProgress).whenComplete(
        () { _inFlight.remove(key); },
      ),
    );
  }

  Future<CachedBuilderAsset> _getOrDownload(
    BuilderAssetChoice choice, {
    void Function(String)? onProgress,
  }) async {
    onProgress?.call('Authorizing protected model…');
    final resolved = await _resolver.resolve(
      assetId: choice.assetId,
      kind: 'model',
      variationId: choice.variationId,
    ).timeout(const Duration(seconds: 30), onTimeout: () =>
      throw TimeoutException('Model authorization did not respond. Check your connection and retry.'));

    final sourceFormat = _sourceFormat(choice);
    final extension = _safeExtension(sourceFormat);
    final metersPerUnit = _metersPerUnit(choice);
    final version = resolved.version ?? choice.asset.updatedAt ?? 'unversioned';
    final cacheKey = '${choice.selectionKey}|$version|$extension';
    final digest = sha256.convert(cacheKey.codeUnits).toString();

    final directory = await _directory();
    final file = File('${directory.path}/$digest.$extension');

    if (await file.exists() && await file.length() > 0) {
      onProgress?.call('Using cached model');
      _remember(choice.selectionKey, file);
      return CachedBuilderAsset(
        choice: choice,
        file: file,
        sourceFormat: sourceFormat,
        metersPerUnit: metersPerUnit,
        cacheHit: true,
        version: resolved.version,
      );
    }

    onProgress?.call('Connecting to model storage…');
    final temp = File('${file.path}.part');
    // Bound both connection and idle read time. Never include signed URLs in
    // diagnostics, and never promote a partial download to the cache.
    try {
      final response = await _httpClient.send(http.Request('GET', resolved.uri))
          .timeout(const Duration(seconds: 30), onTimeout: () =>
            throw TimeoutException('Model storage did not respond. Retry the product.'));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        // Cancel the response stream without waiting for the whole error body.
        final sub = response.stream.listen((_) {});
        await sub.cancel();
        throw HttpException('Builder asset download failed with HTTP ${response.statusCode}.');
      }
      final total = response.contentLength;
      var received = 0;
      final clock = Stopwatch()..start();
      final sink = temp.openWrite();
      try {
        await for (final chunk in response.stream.timeout(const Duration(seconds: 30))) {
          if (clock.elapsed > const Duration(minutes: 5)) {
            throw TimeoutException('Model download exceeded five minutes. Retry on a faster connection.');
          }
          sink.add(chunk);
          received += chunk.length;
          final mb = (received / 1048576).toStringAsFixed(1);
          onProgress?.call(total != null && total > 0
              ? 'Downloading model · ${(received * 100 / total).clamp(0, 100).round()}%'
              : 'Downloading model · $mb MB');
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (received == 0 || (total != null && received != total)) {
        throw const FileSystemException('Incomplete model download. Retry the product.');
      }
      if (await file.exists()) await file.delete();
      await temp.rename(file.path);
    } catch (error) {
      if (await temp.exists()) await temp.delete();
      if (error is TimeoutException) {
        throw TimeoutException('Model download timed out. Check the internet connection and retry.');
      }
      if (error is http.ClientException || error is SocketException) {
        throw const HttpException('Unable to download model. Check the network and retry.');
      }
      rethrow;
    }
    _remember(choice.selectionKey, file);

    return CachedBuilderAsset(
      choice: choice,
      file: file,
      sourceFormat: sourceFormat,
      metersPerUnit: metersPerUnit,
      cacheHit: false,
      version: resolved.version,
    );
  }

  Future<void> invalidate(BuilderAssetChoice choice) async {
    _resolver.invalidateAsset(choice.assetId);
    final paths = _knownFiles.remove(choice.selectionKey);
    if (paths == null) return;

    for (final path in paths) {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    }
  }

  void _remember(String selectionKey, File file) {
    _knownFiles.putIfAbsent(selectionKey, () => <String>{}).add(file.path);
  }

  String _sourceFormat(BuilderAssetChoice choice) {
    final metadata = choice.metadata;
    final declared = metadata['sourceFormat']?.toString().trim().toLowerCase();
    if (declared != null && declared.isNotEmpty) {
      return declared.replaceFirst('.', '');
    }

    final source = choice.variation?.modelRef ?? choice.asset.modelRef ?? '';
    final clean = source.split('?').first;
    final dot = clean.lastIndexOf('.');
    if (dot >= 0 && dot < clean.length - 1) {
      return clean.substring(dot + 1).toLowerCase();
    }

    return 'bin';
  }

  double _metersPerUnit(BuilderAssetChoice choice) {
    final raw = choice.metadata['metersPerBlenderUnit'];
    return raw is num ? raw.toDouble() : 1.0;
  }

  String _safeExtension(String format) {
    final normalized = format.trim().toLowerCase().replaceAll('.', '');
    switch (normalized) {
      case 'fbx':
      case 'glb':
      case 'gltf':
      case 'stl':
      case '3mf':
        return normalized;
      default:
        return 'bin';
    }
  }

  Future<Directory> _directory() async {
    final existing = _cacheDirectory;
    if (existing != null) return existing;

    final root = await getApplicationSupportDirectory();
    final directory = Directory('${root.path}/fresh_builder/assets');
    await directory.create(recursive: true);
    _cacheDirectory = directory;
    return directory;
  }

  void dispose() {
    _httpClient.close();
  }
}
