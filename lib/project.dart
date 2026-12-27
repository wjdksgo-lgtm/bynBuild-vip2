import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';
import 'api.dart';
import 'ui.dart';

class ProjectPage extends StatelessWidget {
  final Map repo;
  const ProjectPage(this.repo, {super.key});

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        initialIndex: 1,
        child: Scaffold(
          appBar: AppBar(
            title: Text(repo['name']),
            bottom: const TabBar(
                indicatorSize: TabBarIndicatorSize.tab,
                tabs: [Tab(text: 'الملفات'), Tab(text: 'البناء')]),
          ),
          body: TabBarView(children: [
            FilesTab(repo['full_name'], repo['default_branch']),
            BuildTab(repo['full_name'], repo['default_branch']),
          ]),
        ),
      );
}

class BuildTab extends StatefulWidget {
  final String repo, branch;
  const BuildTab(this.repo, this.branch, {super.key});
  @override
  State<BuildTab> createState() => _BuildTabState();
}

class _BuildTabState extends State<BuildTab> {
  List runs = [], steps = [];
  int? selected;
  String? error;
  bool loading = true, fetching = false;
  Timer? timer;

  String get base => '/repos/${widget.repo}/actions';
  Map? get run {
    for (final r in runs) {
      if (r['id'] == selected) return r;
    }
    return runs.isEmpty ? null : runs.first;
  }

  @override
  void initState() {
    super.initState();
    load();
    timer = Timer.periodic(const Duration(seconds: 10), (_) => load());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    if (fetching) return;
    fetching = true;
    try {
      runs = (await Api.call('GET', '$base/runs?per_page=20'))['workflow_runs'];
      final current = run;
      if (current == null) {
        steps = [];
      } else {
        final jobs = (await Api.call('GET', '$base/runs/${current['id']}/jobs'))['jobs'] as List;
        steps = [for (final j in jobs) ...(j['steps'] ?? [])];
      }
      error = null;
    } catch (e) {
      error = errorText(e);
    }
    fetching = false;
    if (mounted) setState(() => loading = false);
  }

  Widget icon(Map x) {
    if (x['status'] != 'completed') return const Icon(Icons.hourglass_top, color: Colors.amber);
    if (x['conclusion'] == 'success') return const Icon(Icons.check_circle, color: green);
    if (x['conclusion'] == 'skipped') return const Icon(Icons.remove_circle_outline);
    return const Icon(Icons.error_outline, color: red);
  }

  String label(Map x) {
    if (x['status'] != 'completed') return 'قيد التنفيذ';
    return const {'success': 'نجح', 'failure': 'فشل', 'cancelled': 'أُلغي'}[x['conclusion']] ?? '${x['conclusion']}';
  }

  Future<void> install(int id) async {
    String? path;
    await busy(context, (progress) async {
      progress('جارٍ تنزيل التطبيق...');
      path = await Api.downloadApk(widget.repo, id);
    });
    if (path == null) return;
    final result = await OpenFilex.open(path!, type: 'application/vnd.android.package-archive');
    if (result.type != ResultType.done && mounted) {
      toast(context, 'اسمح بتثبيت التطبيقات من هذا المصدر ثم حاول مجددًا');
    }
  }

  Future<void> action(String done, Future<void> Function() task) async {
    final ok = await busy(context, (_) => task());
    if (ok && mounted) toast(context, done);
    await load();
  }

  Future<void> start() => action('بدأ البناء، اسحب للتحديث', () async {
        final list = (await Api.call('GET', '$base/workflows'))['workflows'] as List;
        if (list.isEmpty) throw Exception('لا يوجد ملف workflow في المشروع');
        await Api.call('POST', '$base/workflows/${list.first['id']}/dispatches', {'ref': widget.branch});
        selected = null;
      });

  Widget button(IconData i, String text, VoidCallback? onTap, [Color color = blue]) => Padding(
        padding: const EdgeInsets.all(4),
        child: OutlinedButton.icon(
          onPressed: onTap,
          icon: Icon(i),
          label: Text(text),
          style: OutlinedButton.styleFrom(
              foregroundColor: color, side: BorderSide(color: color), minimumSize: const Size.fromHeight(48)),
        ),
      );

  Widget title(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)));

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    final r = run;
    final done = r != null && r['status'] == 'completed';
    return RefreshIndicator(
      onRefresh: load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          if (error != null) box(Text(error!, style: const TextStyle(color: red))),
          if (r != null)
            box(Column(children: [
              Row(children: [
                icon(r),
                const SizedBox(width: 8),
                Text(label(r), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                const Spacer(),
                Text(ago(r['created_at']), style: const TextStyle(color: Colors.white54)),
              ]),
              const SizedBox(height: 12),
              if (!done) const LinearProgressIndicator(),
              if (r['conclusion'] == 'success')
                FilledButton.icon(
                  onPressed: () => install(r['id']),
                  icon: const Icon(Icons.install_mobile),
                  label: const Text('تنزيل وتثبيت التطبيق'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                ),
            ])),
          if (steps.isNotEmpty)
            box(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              title('خطوات البناء'),
              for (final s in steps)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(children: [
                    icon(s),
                    const SizedBox(width: 10),
                    Expanded(child: Text(s['name'])),
                  ]),
                ),
            ])),
          box(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            title('الإجراءات'),
            Row(children: [
              Expanded(child: button(Icons.play_arrow, 'ابدأ بناء', start)),
              Expanded(
                  child: button(
                      Icons.replay,
                      'إعادة التشغيل',
                      done
                          ? () => action('أعيد التشغيل', () async {
                                await Api.call('POST', '$base/runs/${r['id']}/rerun');
                              })
                          : null)),
            ]),
            if (done)
              button(Icons.delete_outline, 'حذف التشغيلة', () async {
                if (!await confirm(context, 'حذف هذه التشغيلة؟')) return;
                await action('تم الحذف', () async {
                  await Api.call('DELETE', '$base/runs/${r['id']}');
                  selected = null;
                });
              }, red),
            button(Icons.open_in_new, 'فتح في GitHub', () async {
              final url = r?['html_url'] ?? 'https://github.com/${widget.repo}';
              if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) && mounted) {
                toast(this.context, 'تعذّر فتح الرابط');
              }
            }, Colors.white70),
          ])),
          if (runs.isNotEmpty)
            box(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              title('سجل التشغيلات'),
              for (final x in runs)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  selected: x['id'] == r?['id'],
                  leading: icon(x),
                  title: Text('${label(x)} • ${x['head_sha'].toString().substring(0, 7)}'),
                  subtitle: Text(ago(x['created_at'])),
                  onTap: () {
                    setState(() {
                      selected = x['id'];
                      steps = [];
                    });
                    load();
                  },
                ),
            ])),
        ],
      ),
    );
  }
}

class FilesTab extends StatefulWidget {
  final String repo, branch;
  const FilesTab(this.repo, this.branch, {super.key});
  @override
  State<FilesTab> createState() => _FilesTabState();
}

class _FilesTabState extends State<FilesTab> {
  List files = [];
  String folder = '', query = '';
  String? error;
  bool loading = true, reverse = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final tree = await Api.call('GET', '/repos/${widget.repo}/git/trees/${widget.branch}?recursive=1');
      files = (tree['tree'] as List).where((f) => f['type'] == 'blob').toList();
      error = null;
    } catch (e) {
      error = errorText(e);
    }
    if (mounted) setState(() => loading = false);
  }

  String contents(String path) =>
      '/repos/${widget.repo}/contents/${path.split('/').map(Uri.encodeComponent).join('/')}';

  Future<void> uploadZip(bool replace) async {
    if (replace && !await confirm(context, 'سيتم استبدال كل ملفات المشروع. متابعة؟')) return;
    if (!mounted) return;
    var uploaded = false;
    await busy(context, (progress) async {
      final bytes = await pickZip();
      if (bytes == null) return;
      await Api.push(widget.repo, widget.branch, Api.readZip(bytes), replace, progress);
      uploaded = true;
    });
    if (uploaded && mounted) {
      toast(context, 'تم الرفع وبدأ البناء');
      DefaultTabController.of(context).animateTo(1);
    }
  }

  Future<void> addFile() async {
    final picked = await FilePicker.platform.pickFiles();
    final file = picked?.files.single;
    if (file?.path == null || !mounted) return;
    final path = '$folder${file!.name}';
    final old = files.where((f) => f['path'] == path);
    if (old.isNotEmpty && !await confirm(context, 'الملف موجود، استبداله؟')) return;
    if (!mounted) return;
    await busy(context, (_) async {
      await Api.call('PUT', contents(path), {
        'message': 'إضافة $path',
        'content': base64Encode(await File(file.path!).readAsBytes()),
        'branch': widget.branch,
        if (old.isNotEmpty) 'sha': old.first['sha'],
      });
    });
    await load();
  }

  Future<void> remove(Map f) async {
    if (!await confirm(context, 'حذف ${f['path']}؟') || !mounted) return;
    await busy(context, (_) async {
      await Api.call('DELETE', contents(f['path']),
          {'message': 'حذف ${f['path']}', 'sha': f['sha'], 'branch': widget.branch});
    });
    await load();
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    final folders = <String, int>{};
    final direct = <Map>[];
    for (final f in files) {
      final String path = f['path'];
      if (query.isNotEmpty) {
        if (path.toLowerCase().contains(query.toLowerCase())) direct.add(f);
      } else if (path.startsWith(folder)) {
        final rest = path.substring(folder.length);
        if (rest.contains('/')) {
          final name = rest.split('/').first;
          folders[name] = (folders[name] ?? 0) + 1;
        } else {
          direct.add(f);
        }
      }
    }
    var names = folders.keys.toList()..sort();
    direct.sort((a, b) => a['path'].toString().compareTo(b['path']));
    if (reverse) {
      names = names.reversed.toList();
      direct.setAll(0, direct.reversed.toList());
    }
    return RefreshIndicator(
      onRefresh: load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          Row(children: [
            Expanded(child: OutlinedButton.icon(onPressed: addFile, icon: const Icon(Icons.add), label: const Text('إضافة'))),
            const SizedBox(width: 10),
            Expanded(child: OutlinedButton.icon(onPressed: () => uploadZip(true), icon: const Icon(Icons.folder_zip_outlined), label: const Text('رفع ZIP كامل'))),
          ]),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
                onPressed: () => uploadZip(false),
                icon: const Icon(Icons.difference_outlined),
                label: const Text('رفع ملفات التعديل فقط (ZIP)')),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TextField(
                onChanged: (v) => setState(() => query = v),
                decoration: const InputDecoration(
                    hintText: 'ابحث عن ملف أو مجلد...', prefixIcon: Icon(Icons.search), border: OutlineInputBorder()),
              ),
            ),
            IconButton(tooltip: 'عكس الترتيب', icon: const Icon(Icons.sort), onPressed: () => setState(() => reverse = !reverse)),
          ]),
          Row(children: [
            IconButton(icon: const Icon(Icons.home_outlined, color: blue), onPressed: () => setState(() => folder = '')),
            Expanded(child: Text('/$folder', textDirection: TextDirection.ltr, textAlign: TextAlign.right)),
          ]),
          if (error != null) box(Text(error!, style: const TextStyle(color: red))),
          for (final n in names)
            box(
              Row(children: [
                const Icon(Icons.folder, color: Color(0xFFFFB86B)),
                const SizedBox(width: 14),
                Expanded(child: Text('$n\n${folders[n]} ملف')),
                const Icon(Icons.chevron_right),
              ]),
              onTap: () => setState(() => folder = '$folder$n/'),
            ),
          for (final f in direct)
            box(Row(children: [
              const Icon(Icons.description_outlined, color: blue),
              const SizedBox(width: 14),
              Expanded(child: Text('${query.isEmpty ? f['path'].toString().split('/').last : f['path']}\n${f['size']} بايت')),
              PopupMenuButton(
                onSelected: (_) => remove(f),
                itemBuilder: (_) => [const PopupMenuItem(value: 1, child: Text('حذف'))],
              ),
            ])),
        ],
      ),
    );
  }
}
