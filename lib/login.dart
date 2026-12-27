import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'brand.dart';
import 'github.dart';

// للاستخدام الشخصي فقط: لا تنشر الـ APK ولا تجعل المستودع عامًا.
const _clientId = 'Ov23liV7nmeQAHCGNsuM';
const _clientSecret = '91ed83c2756bbade0b41ea9898afe037f794b425';
const _redirect = 'almakseke://login';

class LoginCard extends StatefulWidget {
  const LoginCard({super.key, required this.busy, required this.onToken});
  final bool busy;
  final Future<void> Function(String) onToken;
  @override
  State<LoginCard> createState() => _LoginCardState();
}

class _LoginCardState extends State<LoginCard> {
  final field = TextEditingController();
  late final StreamSubscription<Uri> links;
  bool tokenMode = false, working = false;
  String? error;

  @override
  void initState() {
    super.initState();
    links = AppLinks().uriLinkStream.listen(handle);
  }

  @override
  void dispose() {
    links.cancel();
    field.dispose();
    super.dispose();
  }

  Future<void> githubLogin() async {
    setState(() => error = null);
    final random = Random.secure();
    final state = List.generate(24, (_) => random.nextInt(36).toRadixString(36)).join();
    await store.write(key: 'state', value: state);
    final url = Uri.https('github.com', '/login/oauth/authorize', {
      'client_id': _clientId,
      'redirect_uri': _redirect,
      'scope': 'repo workflow',
      'state': state,
    });
    if (!await launchUrl(url, mode: LaunchMode.externalApplication) && mounted) {
      setState(() => error = 'تعذّر فتح المتصفح');
    }
  }

  /// يستقبل الرجوع من GitHub ويبدّل الكود بتوكن.
  Future<void> handle(Uri uri) async {
    if (uri.scheme != 'almakseke') return;
    final saved = await store.read(key: 'state');
    if (saved == null || uri.queryParameters['state'] != saved) return;
    await store.delete(key: 'state');
    final code = uri.queryParameters['code'];
    if (!mounted) return;
    if (code == null) {
      setState(() => error = 'لم تتم الموافقة على الدخول');
      return;
    }
    setState(() => working = true);
    try {
      final res = await http.post(
        Uri.https('github.com', '/login/oauth/access_token'),
        headers: {'Accept': 'application/json'},
        body: {
          'client_id': _clientId,
          'client_secret': _clientSecret,
          'code': code,
          'redirect_uri': _redirect,
        },
      ).timeout(const Duration(seconds: 30));
      final data = jsonDecode(res.body) as Map;
      final token = data['access_token'];
      if (token == null) throw FormatException('فشل الدخول: ${data['error']}');
      await widget.onToken(token as String);
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    }
    if (mounted) setState(() => working = false);
  }

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Brand(),
            const Text('سجّل الدخول بحسابك في GitHub لرفع مشاريعك ومتابعة البناء من هاتفك.',
                textAlign: TextAlign.center),
            const SizedBox(height: 20),
            if (working) const LinearProgressIndicator(),
            if (tokenMode) ...[
              TextField(
                  controller: field,
                  obscureText: true,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(labelText: 'التوكن (repo و workflow)')),
              const SizedBox(height: 12),
              FilledButton(
                  onPressed: widget.busy ? null : () => widget.onToken(field.text.trim()),
                  child: const Text('دخول')),
              TextButton(
                  onPressed: () => setState(() => tokenMode = false),
                  child: const Text('رجوع')),
            ] else ...[
              FilledButton.icon(
                  onPressed: widget.busy || working ? null : githubLogin,
                  icon: const Icon(Icons.login),
                  label: const Text('تسجيل الدخول بجيت هاب')),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                  onPressed: widget.busy || working
                      ? null
                      : () => setState(() => tokenMode = true),
                  icon: const Icon(Icons.key),
                  label: const Text('الدخول بالتوكن (بديل)')),
            ],
            if (error != null)
              Text(error!, style: const TextStyle(color: Colors.redAccent)),
          ]),
        ),
      );
}
