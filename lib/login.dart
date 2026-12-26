import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'brand.dart';
import 'github.dart';

class LoginCard extends StatefulWidget {
  const LoginCard({super.key, required this.busy, required this.onToken});
  final bool busy;
  final Future<void> Function(String) onToken;
  @override
  State<LoginCard> createState() => _LoginCardState();
}

class _LoginCardState extends State<LoginCard> {
  final field = TextEditingController();
  // فارغ = الدخول بجيت هاب، clientId = إعداد أول مرة، token = البديل.
  String mode = '';
  String? code, url, error;
  bool waiting = false;
  int attempt = 0;

  @override
  void dispose() {
    attempt++;
    field.dispose();
    super.dispose();
  }

  void show(String m) => setState(() {
        attempt++;
        mode = m;
        code = error = null;
        waiting = false;
        field.clear();
      });

  Future<Map> post(String path, Map<String, String> body) async {
    final res = await http
        .post(Uri.https('github.com', path),
            headers: {'Accept': 'application/json'}, body: body)
        .timeout(const Duration(seconds: 30));
    return jsonDecode(res.body) as Map;
  }

  Future<void> openGitHub() async {
    await Clipboard.setData(ClipboardData(text: code!));
    if (!await launchUrl(Uri.parse(url!), mode: LaunchMode.externalApplication)) {
      if (mounted) setState(() => error = 'افتح يدويًا: $url');
    }
  }

  Future<void> githubLogin() async {
    final id = await store.read(key: 'clientId');
    if (!mounted) return;
    if (id == null) return show('clientId');
    final mine = ++attempt;
    bool stale() => !mounted || mine != attempt;
    setState(() {
      waiting = true;
      error = code = null;
    });
    try {
      final d = await post('/login/device/code', {'client_id': id, 'scope': 'repo workflow'});
      if (stale()) return;
      if (d['device_code'] == null) {
        await store.delete(key: 'clientId');
        throw const FormatException('تأكد من Client ID ومن تفعيل Device Flow');
      }
      setState(() {
        code = d['user_code'];
        url = d['verification_uri'];
      });
      await openGitHub();
      var wait = (d['interval'] as int? ?? 5) + 1;
      final end = DateTime.now().add(Duration(seconds: d['expires_in'] as int? ?? 900));
      while (DateTime.now().isBefore(end)) {
        await Future.delayed(Duration(seconds: wait));
        if (stale()) return;
        Map r;
        try {
          r = await post('/login/oauth/access_token', {
            'client_id': id,
            'device_code': d['device_code'],
            'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
          });
        } catch (_) {
          continue; // انقطاع مؤقت أثناء وجودك في المتصفح
        }
        if (stale()) return;
        if (r['access_token'] != null) {
          await widget.onToken(r['access_token']);
          break;
        }
        if (r['error'] == 'slow_down') {
          wait += 5;
        } else if (r['error'] != 'authorization_pending') {
          throw FormatException(r['error'] == 'access_denied'
              ? 'تم رفض الإذن'
              : 'فشل الدخول: ${r['error']}');
        }
      }
      if (!stale()) error = 'انتهت صلاحية الكود، حاول مرة أخرى';
    } catch (e) {
      if (!stale()) error = friendly(e);
    }
    if (!stale()) {
      setState(() {
        waiting = false;
        code = null;
      });
    }
  }

  Future<void> submit() async {
    final value = field.text.trim();
    if (value.isEmpty) return;
    if (mode == 'token') return widget.onToken(value);
    await store.write(key: 'clientId', value: value);
    if (!mounted) return;
    show('');
    await githubLogin();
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
            if (mode.isNotEmpty) ...[
              if (mode == 'clientId')
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                      'مرة واحدة فقط: من GitHub أنشئ OAuth App وفعّل Device Flow ثم الصق الـ Client ID.'),
                ),
              TextField(
                  controller: field,
                  obscureText: mode == 'token',
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                      labelText: mode == 'token' ? 'التوكن (repo و workflow)' : 'Client ID')),
              const SizedBox(height: 12),
              FilledButton(onPressed: widget.busy ? null : submit, child: const Text('دخول')),
              TextButton(onPressed: () => show(''), child: const Text('رجوع')),
            ] else ...[
              if (code != null) ...[
                const Text('الكود منسوخ، الصقه في صفحة GitHub:', textAlign: TextAlign.center),
                SelectableText(code!,
                    textAlign: TextAlign.center,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(fontSize: 32, letterSpacing: 4)),
                TextButton(onPressed: openGitHub, child: const Text('فتح GitHub')),
              ],
              if (waiting) ...[
                const LinearProgressIndicator(),
                TextButton(onPressed: () => show(''), child: const Text('إلغاء')),
              ] else ...[
                FilledButton.icon(
                    onPressed: widget.busy ? null : githubLogin,
                    icon: const Icon(Icons.login),
                    label: const Text('تسجيل الدخول بجيت هاب')),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                    onPressed: widget.busy ? null : () => show('token'),
                    icon: const Icon(Icons.key),
                    label: const Text('الدخول بالتوكن (بديل)')),
              ],
            ],
            if (error != null)
              Text(error!, style: const TextStyle(color: Colors.redAccent)),
          ]),
        ),
      );
}
