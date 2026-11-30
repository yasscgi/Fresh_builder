import 'dart:io';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'cloud_auth_repository.dart';
import 'supabase_bootstrap.dart';

/// Uses the same Supabase Auth account as freshstl.com, not a second account.
class FreshStlLoginGate extends StatefulWidget {
  const FreshStlLoginGate({super.key, required this.builder});
  final WidgetBuilder builder;

  @override
  State<FreshStlLoginGate> createState() => _FreshStlLoginGateState();
}

class _FreshStlLoginGateState extends State<FreshStlLoginGate> {
  late final CloudAuthRepository _auth = CloudAuthRepository();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _busy = false;
  bool _hidden = true;
  String? _message;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    setState(() { _busy = true; _message = null; });
    try {
      final response = await _auth.signInWithPassword(
        email: _email.text,
        password: _password.text,
      );
      if (!mounted) return;
      _password.clear();
      if (response.session == null) {
        setState(() => _message = 'No session was created. Please verify your email and try again.');
      }
    } catch (_) {
      if (mounted) setState(() => _message = 'Unable to sign in. Check your credentials, email confirmation and internet connection.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _googleSignIn() async {
    if (_busy) return;
    setState(() { _busy = true; _message = 'Complete Google sign-in in your browser.'; });
    HttpServer? server;
    try {
      final callback = await HttpServer.bind(InternetAddress.loopbackIPv4, 53682);
      server = callback;
      final auth = FreshSupabaseBootstrap.requireClient().auth;
      final opened = await auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: 'http://127.0.0.1:53682/freshbuilder/auth/callback',
        authScreenLaunchMode: LaunchMode.externalApplication,
      );
      if (!opened) throw StateError('Could not open browser');
      final request = await callback.firstWhere((r) {
        if (r.method == 'GET' && r.uri.path == '/freshbuilder/auth/callback' &&
            (r.uri.queryParameters.containsKey('code') ||
             r.uri.queryParameters.containsKey('error'))) return true;
        r.response.statusCode = HttpStatus.notFound;
        r.response.close();
        return false;
      }).timeout(const Duration(minutes: 3));
      var success = false;
      try {
        final code = request.uri.queryParameters['code'];
        if (code == null || code.isEmpty) throw StateError('Google sign-in was not completed');
        final result = await auth.exchangeCodeForSession(code);
        success = result.session != null;
      } finally {
        request.response.headers.contentType = ContentType.text;
        request.response.headers.set('Cache-Control', 'no-store');
        request.response.headers.set('Referrer-Policy', 'no-referrer');
        request.response.write(success
            ? 'FreshBuilder sign-in complete. Close this tab and return to the app.'
            : 'FreshBuilder sign-in failed. Return to the app and try again.');
        await request.response.close();
      }
      if (!success) throw StateError('No session created');
      if (mounted) setState(() => _message = null);
    } catch (_) {
      if (mounted) setState(() => _message = 'Google sign-in could not complete. Check your connection and the FreshSTL OAuth redirect configuration, then try again.');
    } finally {
      await server?.close(force: true);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openWebsite(String path) async {
    try {
      if (await launchUrl(Uri.https('freshstl.com', path),
          mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The user can open the official website manually.
    }
    if (mounted) setState(() => _message = 'Open https://freshstl.com$path in your browser.');
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: _auth.authStateChanges,
      builder: (context, snapshot) {
        final session = _auth.currentSession;
        if (session != null) {
          return KeyedSubtree(
            key: ValueKey(session.user.id),
            child: widget.builder(context),
          );
        }
        return Scaffold(
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Card(
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: AutofillGroup(
                        child: Form(
                          key: _form,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Center(child: Container(width: 64, height: 64,
                                decoration: BoxDecoration(color: Theme.of(context).colorScheme.primaryContainer, borderRadius: BorderRadius.circular(16)),
                                child: Icon(Icons.view_in_ar_rounded, size: 36, color: Theme.of(context).colorScheme.onPrimaryContainer))),
                              const SizedBox(height: 20),
                              Text('FreshBuilder', textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.headlineMedium),
                              const SizedBox(height: 8),
                              const Text('Sign in with your FreshSTL.com account',
                                textAlign: TextAlign.center),
                              const SizedBox(height: 28),
                              TextFormField(
                                controller: _email,
                                enabled: !_busy,
                                keyboardType: TextInputType.emailAddress,
                                autofillHints: const [AutofillHints.email],
                                decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder()),
                                validator: (v) => (v ?? '').trim().contains('@') ? null : 'Enter your email address',
                              ),
                              const SizedBox(height: 14),
                              TextFormField(
                                controller: _password,
                                enabled: !_busy,
                                obscureText: _hidden,
                                autofillHints: const [AutofillHints.password],
                                onFieldSubmitted: (_) => _submit(),
                                validator: (v) => (v ?? '').isEmpty ? 'Enter your password' : null,
                                decoration: InputDecoration(
                                  labelText: 'Password', border: const OutlineInputBorder(),
                                  suffixIcon: IconButton(
                                    tooltip: _hidden ? 'Show password' : 'Hide password',
                                    onPressed: () => setState(() => _hidden = !_hidden),
                                    icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                                  ),
                                ),
                              ),
                              if (_message != null) ...[
                                const SizedBox(height: 12),
                                Text(_message!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                              ],
                              const SizedBox(height: 20),
                              FilledButton(
                                onPressed: _busy ? null : _submit,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  child: Text(_busy ? 'Signing in...' : 'Sign in'),
                                ),
                              ),
                              TextButton(onPressed: _busy ? null : () => _openWebsite('/forgot-password'),
                                child: const Text('Forgot password?')),
                              TextButton(onPressed: _busy ? null : () => _openWebsite('/login'),
                                child: const Text('Create or manage account on FreshSTL.com')),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: _busy ? null : _googleSignIn,
                                icon: const Icon(Icons.language),
                                label: const Text('Continue with Google'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
