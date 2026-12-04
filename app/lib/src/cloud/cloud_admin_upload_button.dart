import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_windows/webview_windows.dart';

import 'supabase_bootstrap.dart';

final _adminProductsUrl = Uri.https('freshstl.com', '/admin', {'tab': 'products'});

/// Fail closed. The website also performs its own admin authorization and
/// Storage/database RLS; this check only controls the desktop entry point.
Future<bool> _isActiveAdmin(String userId) async {
  try {
    final client = FreshSupabaseBootstrap.requireClient();
    if (client.auth.currentUser?.id != userId) return false;
    final allowed = await client.rpc('is_admin_user');
    if (allowed != true) return false;
    final profile = await client.from('profiles').select('role,status')
        .eq('id', userId).maybeSingle();
    final status = profile?['status']?.toString().toLowerCase();
    return client.auth.currentUser?.id == userId &&
        profile?['role'] == 'admin' && status == 'active';
  } catch (_) {
    return false;
  }
}

class CloudAdminUploadButton extends StatefulWidget {
  const CloudAdminUploadButton({super.key, required this.cloudReady});
  final bool cloudReady;

  @override
  State<CloudAdminUploadButton> createState() => _CloudAdminUploadButtonState();
}

class _CloudAdminUploadButtonState extends State<CloudAdminUploadButton> {
  String? _checkedUser;
  Future<bool>? _permission;
  bool _opening = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.cloudReady) return const SizedBox.shrink();
    final client = FreshSupabaseBootstrap.requireClient();
    return StreamBuilder(
      stream: client.auth.onAuthStateChange,
      builder: (context, _) {
        final id = client.auth.currentUser?.id;
        if (id == null) {
          _checkedUser = null;
          _permission = null;
          return const SizedBox.shrink();
        }
        if (_checkedUser != id) {
          _checkedUser = id;
          _permission = _isActiveAdmin(id);
        }
        return FutureBuilder<bool>(
          key: ValueKey(id),
          future: _permission,
          builder: (context, snapshot) {
            if (snapshot.data != true) return const SizedBox.shrink();
            return IconButton(
              tooltip: 'Admin · Upload Builder product',
              icon: const Icon(Icons.cloud_upload_outlined, size: 21),
              onPressed: _opening ? null : () => _open(id),
            );
          },
        );
      },
    );
  }

  Future<void> _open(String id) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final allowed = await _isActiveAdmin(id);
      if (!mounted) return;
      if (!allowed) {
        setState(() => _permission = Future.value(false));
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('An active admin account is required.')),
        );
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => const _AdminUploadPage()),
      );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }
}

/// Reuses the existing web product editor and its .freshbuilder importer.
/// No tokens are transferred into the browser or inserted into URLs.
class _AdminUploadPage extends StatefulWidget {
  const _AdminUploadPage();

  @override
  State<_AdminUploadPage> createState() => _AdminUploadPageState();
}

class _AdminUploadPageState extends State<_AdminUploadPage> {
  WebviewController? _controller;
  bool _ready = false;
  String? _error;
  StreamSubscription? _loadErrors;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      unawaited(_initialize());
    } else {
      _error = 'Embedded upload is currently available on Windows. Use the browser to upload.';
    }
  }

  Future<void> _initialize() async {
    WebviewController? controller;
    try {
      if (await WebviewController.getWebViewVersion() == null) {
        throw StateError('Microsoft Edge WebView2 Runtime is not installed.');
      }
      if (!mounted) return;
      controller = WebviewController();
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      _controller = controller;
      _loadErrors = controller.onLoadError.listen((_) {
        if (mounted) setState(() => _error = 'The admin page could not load. Open it in your browser or retry.');
      });
      await controller.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      await controller.loadUrl(_adminProductsUrl.toString());
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      if (mounted) setState(() => _error =
          'Could not start the embedded admin page. Check WebView2 or open in your browser.');
    }
  }

  Future<void> _openBrowser() async {
    try {
      if (await launchUrl(_adminProductsUrl, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to open freshstl.com/admin in your browser.')),
      );
    }
  }

  @override
  void dispose() {
    unawaited(_loadErrors?.cancel() ?? Future<void>.value());
    final controller = _controller;
    if (controller != null) unawaited(controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin · Upload Builder product'),
        actions: [
          if (_ready)
            IconButton(
              tooltip: 'Return to product management',
              onPressed: () {
                setState(() => _error = null);
                unawaited(_controller!.loadUrl(_adminProductsUrl.toString()));
              },
              icon: const Icon(Icons.home_outlined),
            ),
          TextButton.icon(
            onPressed: _openBrowser,
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open in browser'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Sign in to FreshSTL Admin if prompted. Create or edit a product, '
              'open its Builder tab, then import your Blender .freshbuilder package. '
              'Use the website sign-out when finished. The website session is separate '
              'from your desktop account.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_error!, style: TextStyle(
                color: Theme.of(context).colorScheme.error,
              )),
            ),
          Expanded(
            child: _ready && _controller != null
                ? Webview(_controller!)
                : _error == null
                    ? const Center(child: CircularProgressIndicator())
                    : Center(child: FilledButton.icon(
                        onPressed: _openBrowser,
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Open FreshSTL Admin'),
                      )),
          ),
        ],
      ),
    );
  }
}
