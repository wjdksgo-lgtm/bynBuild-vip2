import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'brand.dart';
import 'github.dart';
import 'login.dart';

void main() => runApp(MaterialApp(
      title: appName,
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFFFF9F1C), brightness: Brightness.dark),
        inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
        filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52))),
      ),
      home: const Home(),
    ));

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final nameField = TextEditingController();
  GitHub? gh;
  String? user, zipName, repo, sha, error, log;
  Map<String, List<int>>? files;
  Map? run;
  List steps = [];
  bool busy = false, private = true, polling = false, fullLog = false;
  double? progress;
  String status = '';
  Timer? timer;

  @override
  void initState() {
    super.initState();
    restore();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> guard(Future<void> Function() task) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    }
    if (mounted) {
      setState(() {
        busy = false;
        progress = null;
        status = '';
      });
    }
  }

  Future<void> restore() async {
    final token = await store.read(key: 'token');
    repo = await store.read(key: 'repo');
    sha = await store.read(key: 'sha');
    if (token != null) await login(token);
  }

  Future<void> login(String token) => guard(() async {
        final api = GitHub(token.trim());
        // نحتفظ بالجلسة حتى لو كان الإنترنت مقطوعًا عند الفتح.
        final saved = await store.read(key: 'user');
        if (saved != null) {
          gh = api;
          user = saved;
          watch();
        }
        user = (await api.call('/user'))['login'];
        gh = api;
        await store.write(key: 'token', value: api.token);
        await store.write(key: 'user', value: user);
        watch();
      });

  Future<void> logout() async {
    timer?.cancel();
    for (final k in ['token', 'user', 'repo', 'sha']) {
      await store.delete(key: k);
    }
    setState(() {
      gh = null;
      user = repo = sha = log = error = null;
      run = null;
      steps = [];
    });
  }

  Future<void> pick() => guard(() async {
        final r = await FilePicker.platform.pickFiles(
            type: FileType.custom, allowedExtensions: ['zip'], withData: true);
        if (r == null) return;
        files = null;
        final f = r.files.single;
        files = GitHub.unzip(f.bytes!);
        zipName = f.name;
        if (nameField.text.isEmpty) {
          nameField.text = f.name
              .replaceAll(RegExp(r'\.zip$', caseSensitive: false), '')
              .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '-');
        }
      });

  Future<void> upload() => guard(() async {
        final name = nameField.text.trim();
        if (!RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(name)) {
          throw const FormatException('اسم المستودع: حروف إنجليزية وأرقام و - _ . فقط');
        }
        timer?.cancel();
        final result = await gh!.push(name, private, files!, (s, p) {
          if (mounted) setState(() {
            status = s;
            progress = p;
          });
        });
        repo = result.$1;
        sha = result.$2;
        await store.write(key: 'repo', value: repo);
        await store.write(key: 'sha', value: sha);
        run = null;
        steps = [];
        log = null;
        watch();
      });

  void watch() {
    timer?.cancel();
    if (repo == null) return;
    poll();
    timer = Timer.periodic(const Duration(seconds: 6), (_) => poll());
  }

  Future<void> poll() async {
    if (polling || gh == null || sha == null) return;
    polling = true;
    final current = sha;
    try {
      final runs =
          (await gh!.call('/repos/$repo/actions/runs?head_sha=$current'))['workflow_runs'] as List;
      if (runs.isNotEmpty && current == sha) {
        final r = runs.first as Map;
        final jobs = (await gh!.call('/repos/$repo/actions/runs/${r['id']}/jobs'))['jobs'] as List;
        if (mounted && current == sha) {
          setState(() {
            run = r;
            steps = [for (final j in jobs) ...j['steps'] ?? []];
            error = null;
          });
          if (r['status'] == 'completed') {
            timer?.cancel();
            if (r['conclusion'] == 'failure' && log == null) loadLog();
          }
        }
      }
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    } finally {
      polling = false;
    }
  }

  Future<void> action(String name) => guard(() async {
        await gh!.call('/repos/$repo/actions/runs/${run!['id']}/$name', method: 'POST');
        log = null;
        await Future.delayed(const Duration(seconds: 3));
        watch();
      });

  Future<void> install() => guard(() async {
        final base = '/repos/$repo/actions';
        final list = (await gh!.call('$base/runs/${run!['id']}/artifacts'))['artifacts'] as List;
        if (list.isEmpty) throw const FormatException('لا يوجد ملف ناتج أو انتهت مدة حفظه');
        final dir = await getTemporaryDirectory();
        for (final a in list) {
          final zip = await gh!.download('$base/artifacts/${a['id']}/zip', (p) {
            if (mounted) setState(() {
              status = 'جارٍ التنزيل ${(p * 100).round()}%';
              progress = p;
            });
          });
          for (final f in ZipDecoder().decodeBytes(zip)) {
            if (!f.isFile || !f.name.endsWith('.apk')) continue;
            final apk = File('${dir.path}/${f.name.split('/').last}');
            await apk.writeAsBytes(f.content as List<int>);
            final res = await OpenFilex.open(apk.path);
            if (res.type != ResultType.done) {
              throw FormatException('تعذّر فتح المثبّت: ${res.message}');
            }
            return;
          }
        }
        throw const FormatException('الناتج لا يحتوي على ملف APK');
      });

  Future<void> loadLog() => guard(() async {
        final jobs =
            (await gh!.call('/repos/$repo/actions/runs/${run!['id']}/jobs'))['jobs'] as List;
        final job = jobs.firstWhere((j) => j['conclusion'] == 'failure',
            orElse: () => throw const FormatException('لا يوجد سجل خطأ'));
        final text = utf8.decode(
            await gh!.download('/repos/$repo/actions/jobs/${job['id']}/logs'),
            allowMalformed: true);
        // نزيل التوقيت من بداية كل سطر.
        log = text.replaceAll(RegExp(r'^\S+Z ', multiLine: true), '').replaceAll('\r', '');
        fullLog = false;
      });

  /// يبدأ قبل أول خطأ ترجمة، وإلا فآخر 80 سطرًا قبل نهاية الفشل.
  String get excerpt {
    final lines = log!.split('\n');
    final last = lines.lastIndexWhere((l) => l.contains('##[error]'));
    final end = last < 0 ? lines.length : last + 1;
    final first = lines.indexWhere(
        (l) => RegExp(r'(\.(dart|kt|java|xml):\d+.*[Ee]rror|^e: |What went wrong)').hasMatch(l));
    var start = first >= 0 && first < end ? first - 3 : end - 80;
    if (start < 0) start = 0;
    return lines.sublist(start, end > start + 120 ? start + 120 : end).join('\n');
  }

  List<Widget> errorView() {
    final failed = steps.where((s) => s['conclusion'] == 'failure');
    final text = fullLog ? log! : excerpt;
    final lines = text.split('\n');
    return [
      if (failed.isNotEmpty)
        Text('الخطوة الفاشلة: ${failed.first['name']}',
            style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold)),
      Container(
        height: 320,
        padding: const EdgeInsets.all(10),
        decoration:
            BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(12)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SelectionArea(
            child: ListView.builder(
                key: ValueKey(fullLog),
                itemCount: lines.length,
                itemBuilder: (_, i) => Text(lines[i],
                    style: const TextStyle(
                        color: Colors.white, fontFamily: 'monospace', fontSize: 11))),
          ),
        ),
      ),
      Row(children: [
        Expanded(
            child: OutlinedButton.icon(
                onPressed: () async {
                  // الحافظة لا تتحمل النصوص الضخمة.
                  final copy =
                      text.length > 100000 ? text.substring(text.length - 100000) : text;
                  await Clipboard.setData(ClipboardData(text: copy));
                  if (mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('تم نسخ الخطأ')));
                  }
                },
                icon: const Icon(Icons.copy),
                label: const Text('نسخ الخطأ'))),
        const SizedBox(width: 8),
        Expanded(
            child: OutlinedButton.icon(
                onPressed: () => setState(() => fullLog = !fullLog),
                icon: const Icon(Icons.article_outlined),
                label: Text(fullLog ? 'الخطأ فقط' : 'اللوج كاملًا'))),
      ]),
    ];
  }

  Widget box(List<Widget> children) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final c in children)
                  Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: c)
              ]),
        ),
      );

  Widget stepIcon(Map s) => Icon(
        switch (s['conclusion']) {
          'success' => Icons.check_circle,
          'failure' => Icons.cancel,
          'skipped' || 'cancelled' => Icons.remove_circle_outline,
          _ => s['status'] == 'in_progress' ? Icons.autorenew : Icons.circle_outlined,
        },
        color: switch (s['conclusion']) {
          'success' => Colors.greenAccent,
          'failure' => Colors.redAccent,
          _ => s['status'] == 'in_progress' ? Colors.orangeAccent : Colors.grey,
        },
      );

  List<Widget> mainView() {
    final done = run?['status'] == 'completed';
    final ok = run?['conclusion'] == 'success';
    return [
      box([
        OutlinedButton.icon(
            onPressed: busy ? null : pick,
            icon: const Icon(Icons.folder_zip),
            label: Text(files == null ? 'اختر ملف ZIP' : '$zipName (${files!.length} ملف)')),
        TextField(
            controller: nameField,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(labelText: 'اسم المستودع')),
        SwitchListTile(
            value: private,
            onChanged: (v) => setState(() => private = v),
            title: const Text('مستودع خاص'),
            subtitle: const Text('للمستودعات الجديدة فقط')),
        const Text('إذا كان المستودع موجودًا فستُستبدل كل ملفاته بمحتوى الـ ZIP.'),
        FilledButton.icon(
            onPressed: busy || files == null ? null : upload,
            icon: const Icon(Icons.rocket_launch),
            label: const Text('ارفع وابنِ')),
      ]),
      if (repo != null)
        box([
          Text(repo!, textDirection: TextDirection.ltr),
          Text(
              run == null
                  ? 'بانتظار بدء البناء…'
                  : !done
                      ? 'قيد البناء…'
                      : ok
                          ? 'نجح البناء ✅'
                          : 'لم ينجح البناء ❌',
              style: const TextStyle(fontSize: 20)),
          if (run != null && !done) const LinearProgressIndicator(),
          for (final s in steps)
            Row(children: [
              stepIcon(s),
              const SizedBox(width: 8),
              Expanded(child: Text('${s['name']}', textDirection: TextDirection.ltr)),
            ]),
          if (ok)
            FilledButton.icon(
                onPressed: busy ? null : install,
                icon: const Icon(Icons.install_mobile),
                label: const Text('تنزيل وتثبيت')),
          if (run != null && !done)
            OutlinedButton(
                onPressed: busy ? null : () => action('cancel'), child: const Text('إيقاف')),
          if (done)
            OutlinedButton(
                onPressed: busy ? null : () => action('rerun'),
                child: const Text('إعادة البناء')),
          if (done && !ok && log == null)
            OutlinedButton(onPressed: busy ? null : loadLog, child: const Text('عرض الخطأ')),
          TextButton(onPressed: watch, child: const Text('تحديث')),
          if (log != null) ...errorView(),
        ]),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text(appName), actions: [
          if (gh != null)
            IconButton(
                onPressed: busy ? null : logout,
                tooltip: 'خروج $user',
                icon: const Icon(Icons.logout)),
        ]),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(padding: const EdgeInsets.all(12), children: [
                if (gh != null) const Brand(),
                if (busy) ...[
                  LinearProgressIndicator(value: progress),
                  Padding(padding: const EdgeInsets.all(8), child: Text(status)),
                ],
                if (error != null)
                  box([Text(error!, style: const TextStyle(color: Colors.redAccent))]),
                if (gh == null)
                  LoginCard(busy: busy, onToken: login)
                else
                  ...mainView(),
              ]),
            ),
          ),
        ),
      );
}
