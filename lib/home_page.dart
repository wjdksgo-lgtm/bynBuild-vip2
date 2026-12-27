import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'brand.dart';
import 'github.dart';
import 'i18n.dart';
import 'login.dart';
import 'menu.dart';
import 'project_page.dart';
import 'projects_page.dart';
import 'theme.dart';
import 'ui.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final nameField = TextEditingController();
  final scaffoldKey = GlobalKey<ScaffoldState>();

  GitHub? gh;
  String? user;
  String? zipName;
  String? error;
  String? status;
  Map<String, List<int>>? files;

  bool restoring = true;
  bool busy = false;
  bool private = true;
  bool uploading = false;
  bool cancelled = false;
  double? progress;

  @override
  void initState() {
    super.initState();
    store.read(key: 'lang').then((v) {
      if (v != null && v != lang.value) lang.value = v;
    });
    restore();
  }

  @override
  void dispose() {
    nameField.dispose();
    super.dispose();
  }

  Future<void> restore() async {
    final token = await store.read(key: 'token');
    final saved = await store.read(key: 'user');
    if (!mounted) return;
    if (token == null || token.isEmpty) {
      setState(() => restoring = false);
      return;
    }
    setState(() {
      gh = GitHub(token);
      user = saved;
      restoring = false;
    });
    try {
      final login = '${(await gh!.call('/user'))['login']}';
      await store.write(key: 'user', value: login);
      if (mounted) setState(() => user = login);
    } catch (_) {
      // نبقى على الجلسة المحفوظة حتى لو كان الاتصال مقطوعًا.
    }
  }

  Future<void> signIn(String token) async {
    final api = GitHub(token.trim());
    await guard(() async {
      final login = '${(await api.call('/user'))['login']}';
      await store.write(key: 'token', value: api.token);
      await store.write(key: 'user', value: login);
      if (!mounted) return;
      setState(() {
        gh = api;
        user = login;
      });
    });
  }

  Future<void> signOut() async {
    await store.delete(key: 'token');
    await store.delete(key: 'user');
    if (!mounted) return;
    setState(() {
      gh = null;
      user = null;
      files = null;
      zipName = null;
      error = null;
      status = null;
      nameField.clear();
    });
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
        uploading = false;
        progress = null;
        status = null;
      });
    }
  }

  Future<void> pick() => guard(() async {
        final r = await FilePicker.platform.pickFiles(
            type: FileType.custom, allowedExtensions: ['zip'], withData: true);
        if (r == null) return;
        final f = r.files.single;
        final bytes = f.bytes;
        if (bytes == null) {
          throw FormatException(tr('تعذّر قراءة الملف', 'Could not read the file'));
        }
        final found = GitHub.unzip(bytes);
        if (nameField.text.isEmpty) {
          nameField.text = f.name
              .replaceAll(RegExp(r'\.zip$', caseSensitive: false), '')
              .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '-');
        }
        if (mounted) {
          setState(() {
            files = found;
            zipName = f.name;
          });
        }
      });

  Future<void> upload() async {
    final name = nameField.text.trim();
    if (!RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(name)) {
      setState(() => error = tr('اسم المستودع: حروف إنجليزية وأرقام و - _ . فقط',
          'Repo name: letters, digits and - _ . only'));
      return;
    }
    if (files == null) return;
    await guard(() async {
      setState(() {
        uploading = true;
        cancelled = false;
      });
      final result = await gh!.push(name, private, files!, (s, p) {
        if (cancelled) {
          throw FormatException(tr('تم إلغاء الرفع', 'Upload cancelled'));
        }
        if (mounted) {
          setState(() {
            status = s;
            progress = p;
          });
        }
      });
      if (!mounted) return;
      setState(() {
        uploading = false;
        status = null;
        progress = null;
      });
      await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ProjectPage(gh: gh!, repo: result.$1)));
    });
  }

  void openProjects() {
    final api = gh;
    if (api == null) return;
    Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => ProjectsPage(gh: api)));
  }

  Widget userCard() => Panel(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            CircleAvatar(
              radius: 26,
              backgroundColor: deepColor,
              foregroundImage: NetworkImage('https://github.com/$user.png?size=160'),
              onForegroundImageError: (_, __) {},
              child: const Icon(Icons.person, color: mutedColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(user ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 3),
                  Text('@${user ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(color: mutedColor, fontSize: 12.5)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: busy ? null : signOut,
              icon: const Icon(Icons.logout, size: 17),
              label: Text(tr('تسجيل خروج', 'Sign out'),
                  style: const TextStyle(fontSize: 13)),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: borderColor),
                minimumSize: const Size(0, 46),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13)),
              ),
            ),
          ],
        ),
      );

  Widget sourceCard() => Panel(
        title: tr('ملف السورس (ZIP)', 'Source file (ZIP)'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton.icon(
              onPressed: busy ? null : pick,
              icon: const Icon(Icons.folder_open, size: 19),
              label: Text(files == null
                  ? tr('اختيار ملف ZIP', 'Choose ZIP file')
                  : tr('تغيير ملف ZIP', 'Change ZIP file')),
            ),
            if (files != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  children: [
                    const Icon(Icons.archive_outlined, color: accent, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(zipName ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(fontSize: 13)),
                    ),
                    Text('${files!.length} ${tr('ملف', 'files')}',
                        style: const TextStyle(color: mutedColor, fontSize: 12)),
                  ],
                ),
              ),
          ],
        ),
      );

  Widget repoCard() => Panel(
        title: tr('اسم المستودع', 'Repository name'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: nameField,
              textDirection: TextDirection.ltr,
              style: const TextStyle(fontSize: 14.5),
              decoration: InputDecoration(
                  hintText: tr('أدخل اسم المشروع بالإنجليزية',
                      'Project name in English')),
            ),
            const SizedBox(height: 14),
            Segmented(
              labels: [tr('خاص', 'Private'), tr('عام', 'Public')],
              index: private ? 0 : 1,
              onChanged: (i) => setState(() => private = i == 0),
            ),
            const SizedBox(height: 12),
            Text(
              tr('إذا كان المستودع موجودًا فستُستبدل كل ملفاته.',
                  'An existing repository will be replaced.'),
              style: const TextStyle(color: mutedColor, fontSize: 12),
            ),
          ],
        ),
      );

  List<Widget> form() => [
        if (busy)
          ProgressPanel(
            text: progress == null
                ? (status ?? tr('جارٍ العمل…', 'Working…'))
                : '${status ?? ''}  ${(progress! * 100).round()}%',
            progress: progress,
            onCancel: uploading ? () => cancelled = true : null,
          ),
        if (error != null) ErrorBanner(message: error!),
        userCard(),
        sourceCard(),
        repoCard(),
        FilledButton.icon(
          onPressed: busy || files == null ? null : upload,
          icon: const Icon(Icons.cloud_upload_outlined),
          label: Text(tr('رفع', 'Upload')),
        ),
      ];

  @override
  Widget build(BuildContext context) => Scaffold(
        key: scaffoldKey,
        endDrawer: AppDrawer(gh: gh, user: user, onProjects: openProjects),
        appBar: AppBar(
          title: Text(appName),
          shape: const Border(bottom: BorderSide(color: hairline)),
          actions: [
            IconButton(
              onPressed: () => scaffoldKey.currentState?.openEndDrawer(),
              icon: const Icon(Icons.more_vert),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: restoring
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(14, 16, 14, 30),
                      children: gh == null
                          ? [LoginCard(busy: busy, error: error, onToken: signIn)]
                          : form(),
                    ),
            ),
          ),
        ),
      );
}
