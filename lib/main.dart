import 'i18n.dart';
import 'package:url_launcher/url_launcher.dart';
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
import 'menu.dart';

void main() => runApp(ValueListenableBuilder(
    valueListenable: lang,
    builder: (_, code, __) => MaterialApp(
      title: appName,
      debugShowCheckedModeBanner: false,
      locale: Locale(code),
      supportedLocales: [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: blue, brightness: Brightness.dark)
            .copyWith(primary: blue, onPrimary: Color(0xFF07101F), surface: Color(0xFF0A0E14)),
        scaffoldBackgroundColor: Color(0xFF0A0E14),
        cardTheme: CardTheme(
            color: Color(0xFF151C28),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(color: Color(0xFF2A3A5C)))),
        inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: Color(0xFF0A0E14),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14))),
        filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
                minimumSize: Size.fromHeight(56),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)))),
        outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
                minimumSize: Size.fromHeight(50),
                side: BorderSide(color: blue),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)))),
      ),
      home: Home(),
    )));

const blue = Color(0xFF4F8CFF);
const green = Color(0xFF5BD68A);
const red = Color(0xFFFF6B6B);

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final nameField = TextEditingController();
  GitHub? gh;
  String? user, zipName, repo, sha, error, log;
  Map<String, List<int>>? files, patch;
  String? patchName;
  bool showProject = false, uploading = false, cancelled = false;
  int? selected;
  List history = [];
  Map? run;
  List steps = [];
  bool busy = false, private = true, polling = false, fullLog = false;
  double? progress;
  String status = '';
  Timer? timer;

  @override
  void initState() {
    super.initState();
    lang.addListener(relang);
    store.read(key: 'lang').then((v) => lang.value = v ?? 'ar');
    restore();
  }

  @override
  void dispose() {
    lang.removeListener(relang);
    timer?.cancel();
    super.dispose();
  }

  void relang() => setState(() {});

  Future<void> openProject(String full) => guard(() async {
        final commits = await gh!.call('/repos/$full/commits?per_page=1') as List;
        timer?.cancel();
        repo = full;
        selected = null;
        history = [];
        showProject = true;
        sha = commits.first['sha'];
        run = null;
        steps = [];
        log = null;
        await store.write(key: 'repo', value: repo);
        await store.write(key: 'sha', value: sha);
        watch();
      });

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
        uploading = false;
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
      history = [];
      showProject = false;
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

  Future<void> pickPatch() => guard(() async {
        final r = await FilePicker.platform.pickFiles(
            type: FileType.custom, allowedExtensions: ['zip'], withData: true);
        if (r == null) return;
        patch = null;
        final found = GitHub.unzip(r.files.single.bytes!, patch: true);
        if (found.isEmpty) throw FormatException(tr('الملف فارغ', 'The ZIP is empty'));
        patch = found;
        patchName = r.files.single.name;
      });

  Future<void> upload([bool only = false]) => guard(() async {
        final name = nameField.text.trim();
        if (!only && !RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(name)) {
          throw FormatException(tr('اسم المستودع: حروف إنجليزية وأرقام و - _ . فقط', 'Repo name: letters, digits and - _ . only'));
        }
        timer?.cancel();
        uploading = true;
        cancelled = false;
        final result = await gh!.push(name, private, only ? patch! : files!, (s, p) {
          if (cancelled) throw FormatException(tr('تم إلغاء الرفع', 'Upload cancelled'));
          if (mounted) setState(() {
            status = s;
            progress = p;
          });
        }, patchRepo: only ? repo : null);
        repo = result.$1;
        sha = result.$2;
        await store.write(key: 'repo', value: repo);
        await store.write(key: 'sha', value: sha);
        run = null;
        steps = [];
        log = null;
        selected = null;
        history = [];
        showProject = true;
        watch();
      });

  void watch() {
    timer?.cancel();
    if (repo == null) return;
    poll();
    timer = Timer.periodic(Duration(seconds: 6), (_) => poll());
  }

  Future<void> poll() async {
    if (polling || gh == null || sha == null) return;
    polling = true;
    final current = sha;
    try {
      final runs = (await gh!.call('/repos/$repo/actions/runs?per_page=10'))['workflow_runs'] as List;
      if (mounted && current == sha) {
        setState(() => history = runs);
      }
      final found = runs.where(
          (r) => selected != null ? r['id'] == selected : r['head_sha'] == current);
      if (found.isNotEmpty && current == sha) {
        final r = found.first as Map;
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
        await Future.delayed(Duration(seconds: 3));
        watch();
      });

  Future<void> startBuild() => guard(() async {
        await gh!.call('/repos/$repo/actions/workflows/${run!['workflow_id']}/dispatches',
            method: 'POST', body: {'ref': run!['head_branch']});
        selected = null;
        sha = run!['head_sha'];
        log = null;
        await Future.delayed(Duration(seconds: 5));
        watch();
      });

  Future<void> deleteRun() async {
    final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(tr('حذف التشغيلة؟', 'Delete this run?')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('رجوع', 'Back'))),
                TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('حذف', 'Delete'))),
              ],
            ));
    if (yes != true) return;
    await guard(() async {
      await gh!.call('/repos/$repo/actions/runs/${run!['id']}', method: 'DELETE');
      run = null;
      steps = [];
      log = null;
      selected = null;
      watch();
    });
  }

  Future<void> visibility() async {
    final value = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(tr('خصوصية المشروع', 'Project visibility')),
              content: Text(tr(
                  'العام: يرى أي شخص الكود وكل ما فيه من مفاتيح وأسرار.',
                  'Public: anyone can see the code, including any keys and secrets in it.')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('خاص', 'Private'))),
                TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('عام', 'Public'))),
              ],
            ));
    if (value == null) return;
    await guard(() async {
      await gh!.call('/repos/$repo', method: 'PATCH', body: {'private': value});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(value
                ? tr('المشروع الآن خاص', 'The project is now private')
                : tr('المشروع الآن عام', 'The project is now public'))));
      }
    });
  }

  Future<void> install() => guard(() async {
        final base = '/repos/$repo/actions';
        final list = (await gh!.call('$base/runs/${run!['id']}/artifacts'))['artifacts'] as List;
        if (list.isEmpty) throw FormatException(tr('لا يوجد ملف ناتج أو انتهت مدة حفظه', 'No output file, or it expired'));
        final dir = await getTemporaryDirectory();
        for (final a in list) {
          final zip = await gh!.download('$base/artifacts/${a['id']}/zip', (p) {
            if (mounted) setState(() {
              status = tr('جارٍ التنزيل ${(p * 100).round()}%', 'Downloading ${(p * 100).round()}%');
              progress = p;
            });
          });
          for (final f in ZipDecoder().decodeBytes(zip)) {
            if (!f.isFile || !f.name.endsWith('.apk')) continue;
            final apk = File('${dir.path}/${f.name.split('/').last}');
            await apk.writeAsBytes(f.content as List<int>);
            final res = await OpenFilex.open(apk.path);
            if (res.type != ResultType.done) {
              throw FormatException(tr('تعذّر فتح المثبّت: ${res.message}', 'Cannot open installer: ${res.message}'));
            }
            return;
          }
        }
        throw FormatException(tr('الناتج لا يحتوي على ملف APK', 'The output has no APK'));
      });

  Future<void> loadLog() => guard(() async {
        final jobs =
            (await gh!.call('/repos/$repo/actions/runs/${run!['id']}/jobs'))['jobs'] as List;
        final job = jobs.firstWhere((j) => j['conclusion'] == 'failure',
            orElse: () => throw FormatException(tr('لا يوجد سجل خطأ', 'No error log')));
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
        Text(tr('الخطوة الفاشلة: ${failed.first['name']}', "Failed step: ${failed.first['name']}"),
            style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold)),
      Container(
        height: 320,
        padding: EdgeInsets.all(10),
        decoration:
            BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(12)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SelectionArea(
            child: ListView.builder(
                key: ValueKey(fullLog),
                itemCount: lines.length,
                itemBuilder: (_, i) => Text(lines[i],
                    style: TextStyle(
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
                        .showSnackBar(SnackBar(content: Text(tr('تم نسخ الخطأ', 'Error copied'))));
                  }
                },
                icon: Icon(Icons.copy),
                label: Text(tr('نسخ الخطأ', 'Copy error')))),
        SizedBox(width: 8),
        Expanded(
            child: OutlinedButton.icon(
                onPressed: () => setState(() => fullLog = !fullLog),
                icon: Icon(Icons.article_outlined),
                label: Text(fullLog ? tr('الخطأ فقط', 'Error only') : tr('اللوج كاملًا', 'Full log')))),
      ]),
    ];
  }

  Widget box(List<Widget> children, [String? title]) => Card(
        margin: EdgeInsets.only(bottom: 14),
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (title != null)
              Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            for (final c in children)
              Padding(padding: EdgeInsets.symmetric(vertical: 6), child: c)
          ]),
        ),
      );

  Widget stepIcon(Map s) => Icon(
        switch (s['conclusion']) {
          'success' => Icons.check_circle,
          'failure' => Icons.error_outline,
          'skipped' || 'cancelled' => Icons.remove_circle_outline,
          _ => s['status'] == 'in_progress' ? Icons.autorenew : Icons.circle_outlined,
        },
        color: switch (s['conclusion']) {
          'success' => green,
          'failure' => red,
          _ => s['status'] == 'in_progress' ? blue : Colors.grey,
        },
      );

  Widget button(IconData icon, String label, VoidCallback? onTap, [Color color = blue]) =>
      OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
              foregroundColor: color, side: BorderSide(color: color)),
          onPressed: onTap,
          icon: Icon(icon),
          label: Text(label));

  List<Widget> homeView() => [
        box([
          Row(children: [
            CircleAvatar(
                radius: 26,
                foregroundImage: NetworkImage('https://github.com/$user.png?size=120'),
                onForegroundImageError: (_, __) {},
                child: Icon(Icons.person)),
            SizedBox(width: 12),
            Expanded(
                child: Text('$user',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.bold))),
            TextButton.icon(
                onPressed: busy ? null : logout,
                icon: Icon(Icons.logout),
                label: Text(tr('تسجيل خروج', 'Sign out'))),
          ]),
        ]),
        box([
          button(Icons.folder_zip_outlined,
              files == null ? tr('اختيار ملف ZIP', 'Choose ZIP file') : tr('تغيير ملف ZIP', 'Change ZIP file'),
              busy ? null : pick),
          if (files != null)
            ListTile(
                leading: Icon(Icons.archive, color: blue),
                title: Text('$zipName', textDirection: TextDirection.ltr),
                trailing: Text('${files!.length}')),
        ], tr('ملف السورس (ZIP)', 'Source file (ZIP)')),
        box([
          TextField(
              controller: nameField,
              decoration: InputDecoration(
                  hintText: tr('أدخل اسم المشروع بالإنجليزية', 'Project name in English'))),
          SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: true, label: Text(tr('خاص', 'Private'))),
                ButtonSegment(value: false, label: Text(tr('عام', 'Public'))),
              ],
              selected: {private},
              onSelectionChanged: (v) => setState(() => private = v.first)),
          Text(tr('إذا كان المستودع موجودًا فستُستبدل كل ملفاته.',
              'An existing repository will be replaced.')),
        ], tr('اسم المستودع', 'Repository name')),
        FilledButton.icon(
            onPressed: busy || files == null ? null : upload,
            icon: Icon(Icons.cloud_upload_outlined),
            label: Text(tr('رفع', 'Upload'))),
        SizedBox(height: 14),
        box([
          Text(repo == null
              ? tr('ارفع المشروع كاملًا أولًا أو اختره من "مشاريعي".',
                  'Upload the full project first, or pick it in "My projects".')
              : '${tr('المشروع', 'Project')}: $repo'),
          button(Icons.difference_outlined,
              patch == null ? tr('اختر ZIP التعديل', 'Choose changes ZIP') : '$patchName (${patch!.length})',
              busy ? null : pickPatch),
          FilledButton.icon(
              onPressed: busy || patch == null || repo == null ? null : () => upload(true),
              icon: Icon(Icons.upload),
              label: Text(tr('ارفع التعديل وابنِ', 'Upload changes and build'))),
        ], tr('رفع ملفات التعديل فقط', 'Upload changed files only')),
        if (repo != null)
          button(Icons.open_in_full, tr('متابعة البناء', 'Follow the build'), () {
            setState(() => showProject = true);
            watch();
          }),
      ];

  List<Widget> projectView() {
    final done = run?['status'] == 'completed';
    final ok = run?['conclusion'] == 'success';
    final color = !done ? blue : ok ? green : red;
    var time = '';
    if (run != null) {
      final from = DateTime.parse(run!['run_started_at'] ?? run!['created_at']);
      final to = done ? DateTime.parse(run!['updated_at']) : DateTime.now().toUtc();
      final d = to.difference(from);
      time = '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
    }
    final idle = busy || run == null;
    return [
      box([
        Row(children: [
          Icon(!done ? Icons.autorenew : ok ? Icons.check_circle : Icons.error_outline,
              color: color, size: 30),
          SizedBox(width: 10),
          Expanded(
              child: Text(
                  run == null
                      ? tr('بانتظار بدء البناء…', 'Waiting for the build…')
                      : !done
                          ? tr('قيد التشغيل', 'Running')
                          : ok
                              ? tr('نجح', 'Succeeded')
                              : tr('فشل', 'Failed'),
                  style: TextStyle(fontSize: 22, color: color, fontWeight: FontWeight.bold))),
          Text(time),
        ]),
        if (!done) LinearProgressIndicator(),
        if (ok)
          FilledButton.icon(
              onPressed: busy ? null : install,
              icon: Icon(Icons.install_mobile),
              label: Text(tr('تنزيل وتثبيت', 'Download and install'))),
        if (done && !ok && log == null) button(Icons.bug_report, tr('عرض الخطأ', 'Show error'), loadLog),
        if (log != null) ...errorView(),
      ]),
      if (steps.isNotEmpty)
        box([
          for (final s in steps)
            Row(children: [
              stepIcon(s),
              SizedBox(width: 10),
              Expanded(child: Text('${s['name']}', textDirection: TextDirection.ltr)),
            ]),
        ], tr('خطوات البناء', 'Build steps')),
      box([
        Row(children: [
          Expanded(child: button(Icons.play_arrow, tr('ابدأ بناء', 'Start build'), idle ? null : startBuild)),
          SizedBox(width: 8),
          Expanded(
              child: button(Icons.replay, tr('إعادة التشغيل', 'Rerun'),
                  idle || !done ? null : () => action('rerun'))),
        ]),
        Row(children: [
          Expanded(
              child: button(Icons.stop_circle_outlined, tr('إيقاف', 'Stop'),
                  idle || done ? null : () => action('cancel'), red)),
          SizedBox(width: 8),
          Expanded(
              child: button(Icons.delete_outline, tr('حذف التشغيلة', 'Delete run'),
                  idle || !done ? null : deleteRun, red)),
        ]),
        button(Icons.open_in_new, tr('فتح في GitHub', 'Open in GitHub'),
            () => launchUrl(Uri.parse(run?['html_url'] ?? 'https://github.com/$repo'),
                mode: LaunchMode.externalApplication)),
        button(Icons.lock_outline, tr('خاص / عام', 'Private / Public'), busy ? null : visibility),
      ], tr('الإجراءات', 'Actions')),
      if (history.isNotEmpty)
        box([
          for (final r in history)
            ListTile(
                selected: r['id'] == run?['id'],
                leading: stepIcon(r),
                title: Text('#${r['run_number']} • ${'${r['head_sha']}'.substring(0, 7)}',
                    textDirection: TextDirection.ltr),
                subtitle: Text('${DateTime.parse(r['created_at']).toLocal()}'.substring(0, 16),
                    textDirection: TextDirection.ltr),
                onTap: () {
                  setState(() {
                    selected = r['id'];
                    sha = r['head_sha'];
                    log = null;
                    steps = [];
                  });
                  watch();
                }),
        ], tr('سجل التشغيلات', 'Run history')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final project = gh != null && showProject;
    return PopScope(
      canPop: !project,
      onPopInvoked: (popped) {
        if (!popped) setState(() => showProject = false);
      },
      child: Scaffold(
        endDrawer: AppDrawer(gh: gh, onProject: openProject),
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: project ? BackButton(onPressed: () => setState(() => showProject = false)) : null,
          title: Text(project ? repo?.split('/').last ?? '' : appName,
              style: TextStyle(fontWeight: FontWeight.bold)),
          shape: Border(bottom: BorderSide(color: Color(0xFF1E2A44))),
          actions: [
            Builder(
                builder: (c) => IconButton(
                    onPressed: () => Scaffold.of(c).openEndDrawer(), icon: Icon(Icons.more_vert))),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 640),
              child: ListView(padding: EdgeInsets.all(14), children: [
                if (busy)
                  box([
                    Text(progress == null ? status : '$status  ${(progress! * 100).round()}%'),
                    LinearProgressIndicator(value: progress),
                    if (uploading)
                      button(Icons.close, tr('إلغاء الرفع', 'Cancel upload'),
                          () => cancelled = true, red),
                  ]),
                if (error != null) box([Text(error!, style: TextStyle(color: red))]),
                if (gh == null)
                  LoginCard(busy: busy, onToken: login)
                else if (project)
                  ...projectView()
                else
                  ...homeView(),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
