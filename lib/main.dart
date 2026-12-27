import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'api.dart';
import 'project.dart';
import 'ui.dart';

const storage = FlutterSecureStorage();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    Api.token = await storage.read(key: 'token') ?? '';
  } catch (_) {}
  runApp(MaterialApp(
    title: 'ALMAKSEKE',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: blue, brightness: Brightness.dark)
          .copyWith(primary: blue, surface: bg),
      scaffoldBackgroundColor: bg,
    ),
    builder: (_, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
    home: Api.token.isEmpty ? const Login() : const Projects(),
  ));
}

class Login extends StatefulWidget {
  const Login({super.key});
  @override
  State<Login> createState() => _LoginState();
}

class _LoginState extends State<Login> {
  final input = TextEditingController();

  Future<void> login() async {
    Api.token = input.text.trim();
    if (Api.token.isEmpty) return;
    final ok = await busy(context, (_) async {
      await Api.call('GET', '/user');
      await storage.write(key: 'token', value: Api.token);
    });
    if (ok && mounted) {
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const Projects()));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(children: [
              const Text('ALMAKSEKE', style: TextStyle(fontSize: 34, fontWeight: FontWeight.bold)),
              const SizedBox(height: 24),
              TextField(
                controller: input,
                obscureText: true,
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(
                    labelText: 'توكن GitHub (صلاحيتا repo و workflow)',
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 16),
              SizedBox(width: double.infinity, child: FilledButton(onPressed: login, child: const Text('دخول'))),
            ]),
          ),
        ),
      );
}

class Projects extends StatefulWidget {
  const Projects({super.key});
  @override
  State<Projects> createState() => _ProjectsState();
}

class _ProjectsState extends State<Projects> {
  List repos = [];
  String query = '';
  String? error;
  bool loading = true, byName = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final all = [];
      for (var page = 1; page <= 10; page++) {
        final part = await Api.call(
            'GET', '/user/repos?affiliation=owner&sort=pushed&per_page=100&page=$page') as List;
        all.addAll(part);
        if (part.length < 100) break;
      }
      repos = all;
      error = null;
    } catch (e) {
      error = errorText(e);
    }
    if (mounted) setState(() => loading = false);
  }

  void open(Map repo) => Navigator.push(
          context, MaterialPageRoute(builder: (_) => ProjectPage(repo)))
      .then((_) => load());

  Future<void> create() async {
    final name = TextEditingController();
    var private = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('مشروع جديد'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم المستودع (بالإنجليزية)')),
            SwitchListTile(title: const Text('خاص'), value: private, onChanged: (v) => set(() => private = v)),
          ]),
          actions: [
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('اختر ZIP وارفع')),
          ],
        ),
      ),
    );
    if (ok != true || name.text.trim().isEmpty || !mounted) return;
    Map? repo;
    await busy(context, (progress) async {
      final bytes = await pickZip();
      if (bytes == null) return;
      final files = Api.readZip(bytes);
      final created = await Api.call('POST', '/user/repos',
          {'name': name.text.trim(), 'private': private, 'auto_init': true});
      await Api.push(created['full_name'], created['default_branch'], files, true, progress);
      repo = created;
    });
    if (repo != null && mounted) open(repo!);
  }

  Future<void> logout() async {
    if (!await confirm(context, 'تسجيل الخروج؟')) return;
    await storage.delete(key: 'token');
    Api.token = '';
    if (mounted) {
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const Login()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final shown = repos
        .where((r) => r['name'].toString().toLowerCase().contains(query.toLowerCase()))
        .toList();
    if (byName) {
      shown.sort((a, b) => a['name'].toString().toLowerCase().compareTo(b['name'].toString().toLowerCase()));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('مشاريعي'), actions: [
        IconButton(
            tooltip: byName ? 'ترتيب بالأحدث' : 'ترتيب بالاسم',
            icon: const Icon(Icons.filter_list),
            onPressed: () => setState(() => byName = !byName)),
        IconButton(tooltip: 'خروج', icon: const Icon(Icons.logout), onPressed: logout),
      ]),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: create, icon: const Icon(Icons.add), label: const Text('مشروع جديد')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
                children: [
                  TextField(
                    onChanged: (v) => setState(() => query = v),
                    decoration: const InputDecoration(
                        hintText: 'ابحث باسم المشروع...',
                        prefixIcon: Icon(Icons.search),
                        border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 14),
                  if (error != null) box(Text(error!, style: const TextStyle(color: red))),
                  if (error == null && shown.isEmpty) const Center(child: Text('لا توجد مشاريع')),
                  for (final r in shown)
                    box(
                      Row(children: [
                        Icon(r['private'] ? Icons.lock_outline : Icons.public, color: blue),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(r['name'], style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                            Text('الفرع: ${r['default_branch']} • ${ago(r['pushed_at'] ?? r['created_at'])}',
                                style: const TextStyle(color: Colors.white54)),
                          ]),
                        ),
                        const Icon(Icons.chevron_right),
                      ]),
                      onTap: () => open(r),
                    ),
                ],
              ),
            ),
    );
  }
}
