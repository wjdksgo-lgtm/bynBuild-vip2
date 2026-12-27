import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'github.dart';
import 'i18n.dart';
import 'theme.dart';
import 'ui.dart';

/// ملف داخل المستودع.
class _Node {
  _Node({required this.path, required this.size, required this.sha});

  final String path;
  final int size;
  final String sha;

  String get name => path.split('/').last;
}

/// عنصر معروض داخل المجلد الحالي.
class _Entry {
  _Entry.dir(this.name, this.count) : file = null;
  _Entry.file(_Node node)
      : name = node.name,
        count = 0,
        file = node;

  final String name;
  final int count;
  final _Node? file;

  bool get isDir => file == null;
}

class ProjectPage extends StatefulWidget {
  const ProjectPage({
    super.key,
    required this.gh,
    required this.repo,
    this.branch,
    this.isPrivate = true,
    this.pushedAt,
  });

  final GitHub gh;
  final String repo;
  final String? branch;
  final bool isPrivate;
  final DateTime? pushedAt;

  @override
  State<ProjectPage> createState() => _ProjectPageState();
}

class _ProjectPageState extends State<ProjectPage> {
  late String branch;
  late bool isPrivate;
  DateTime? pushedAt;

  int tab = 0;

  // حالة البناء
  Map? run;
  int? selected;
  List history = [];
  List steps = [];
  bool polling = false;
  bool busy = false;
  String? error;
  String? status;
  String? log;
  bool fullLog = false;
  double? progress;
  Timer? timer;

  // حالة الملفات
  List<_Node> nodes = [];
  bool filesLoading = true;
  String filesError = '';
  String dir = '';
  String fileQuery = '';
  final fileSearch = TextEditingController();

  String get name => widget.repo.split('/').last;

  @override
  void initState() {
    super.initState();
    branch = widget.branch ?? 'main';
    isPrivate = widget.isPrivate;
    pushedAt = widget.pushedAt;
    bootstrap();
    timer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!mounted) return;
      if (run?['status'] != 'completed') poll();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    fileSearch.dispose();
    super.dispose();
  }

  Future<void> bootstrap() async {
    await loadRepo();
    await poll();
    await loadFiles();
  }

  Future<void> guard(Future<void> Function() task) async {
    if (!mounted) return;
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
        status = null;
        progress = null;
      });
    }
  }

  Future<void> loadRepo() async {
    try {
      final data = await widget.gh.repoInfo(widget.repo);
      if (!mounted) return;
      setState(() {
        branch = '${data['default_branch'] ?? branch}';
        isPrivate = data['private'] == true;
        pushedAt = DateTime.tryParse('${data['pushed_at']}') ?? pushedAt;
      });
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    }
  }

  Future<void> poll() async {
    if (polling) return;
    polling = true;
    try {
      final runs = await widget.gh.runs(widget.repo);
      if (!mounted) return;
      setState(() {
        history = runs;
        error = null;
      });
      if (runs.isEmpty) {
        if (mounted) {
          setState(() {
            run = null;
            steps = [];
          });
        }
        return;
      }
      final dynamic current = selected == null
          ? runs.first
          : runs.firstWhere((r) => r['id'] == selected,
              orElse: () => runs.first);
      final changed = current['id'] != run?['id'] ||
          current['status'] != run?['status'] ||
          current['conclusion'] != run?['conclusion'];
      if (changed) {
        final list = await widget.gh.steps(widget.repo, current['id']);
        if (!mounted) return;
        setState(() {
          run = current as Map;
          steps = list;
        });
        if (current['conclusion'] == 'failure' && log == null) {
          await loadLog();
        }
      }
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    } finally {
      polling = false;
    }
  }

  Future<void> loadLog() async {
    final current = run;
    if (current == null) return;
    try {
      final data = await widget.gh
          .call('/repos/${widget.repo}/actions/runs/${current['id']}/jobs') as Map;
      final jobs = (data['jobs'] as List?) ?? const [];
      dynamic failed;
      for (final j in jobs) {
        if (j['conclusion'] == 'failure') {
          failed = j;
          break;
        }
      }
      if (failed == null) {
        if (mounted) setState(() => error = tr('لا يوجد سجل خطأ', 'No error log'));
        return;
      }
      final bytes = await widget.gh
          .download('/repos/${widget.repo}/actions/jobs/${failed['id']}/logs');
      final text = utf8
          .decode(bytes, allowMalformed: true)
          .replaceAll(RegExp(r'^\S+Z ', multiLine: true), '')
          .replaceAll('\r', '');
      if (!mounted) return;
      setState(() {
        log = text;
        fullLog = false;
      });
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    }
  }

  /// يبدأ قبل أول خطأ ترجمة، وإلا فآخر 80 سطرًا قبل نهاية الفشل.
  String get excerpt {
    final lines = (log ?? '').split('\n');
    final last = lines.lastIndexWhere((l) => l.contains('##[error]'));
    final end = last < 0 ? lines.length : last + 1;
    final first = lines.indexWhere((l) => RegExp(
            r'(\.(dart|kt|java|xml):\d+.*[Ee]rror|^e: |What went wrong)')
        .hasMatch(l));
    var start = first >= 0 && first < end ? first - 3 : end - 80;
    if (start < 0) start = 0;
    return lines.sublist(start, end > start + 120 ? start + 120 : end).join('\n');
  }

  Future<void> install() => guard(() async {
        final current = run;
        if (current == null) return;
        final base = '/repos/${widget.repo}/actions';
        final data =
            await widget.gh.call('$base/runs/${current['id']}/artifacts') as Map;
        final list = (data['artifacts'] as List?) ?? const [];
        if (list.isEmpty) {
          throw FormatException(tr('لا يوجد ملف ناتج أو انتهت مدة حفظه',
              'No output file, or it expired'));
        }
        final folder = await getTemporaryDirectory();
        for (final a in list) {
          final bytes =
              await widget.gh.download('$base/artifacts/${a['id']}/zip', (p) {
            if (mounted) {
              setState(() {
                status = tr('جارٍ التنزيل ${(p * 100).round()}%',
                    'Downloading ${(p * 100).round()}%');
                progress = p;
              });
            }
          });
          for (final f in ZipDecoder().decodeBytes(bytes)) {
            if (!f.isFile || !f.name.endsWith('.apk')) continue;
            final apk = File('${folder.path}/${f.name.split('/').last}');
            await apk.writeAsBytes(f.content as List<int>);
            final res = await OpenFilex.open(apk.path);
            if (res.type != ResultType.done) {
              throw FormatException(tr('تعذّر فتح المثبّت: ${res.message}',
                  'Cannot open installer: ${res.message}'));
            }
            return;
          }
        }
        throw FormatException(
            tr('الناتج لا يحتوي على ملف APK', 'The output has no APK'));
      });

  Future<void> rerun() => guard(() async {
        final current = run;
        if (current == null) return;
        await widget.gh.call(
            '/repos/${widget.repo}/actions/runs/${current['id']}/rerun',
            method: 'POST');
        selected = null;
        await Future<void>.delayed(const Duration(seconds: 3));
        await poll();
      });

  Future<void> startBuild() => guard(() async {
        dynamic workflow = run?['workflow_id'];
        if (workflow == null) {
          final data = await widget.gh
              .call('/repos/${widget.repo}/actions/workflows') as Map;
          final list = (data['workflows'] as List?) ?? const [];
          if (list.isEmpty) {
            throw FormatException(tr(
                'لا يوجد workflow في المستودع', 'No workflow in the repository'));
          }
          workflow = list.first['id'];
        }
        await widget.gh.call(
            '/repos/${widget.repo}/actions/workflows/$workflow/dispatches',
            method: 'POST',
            body: {'ref': branch});
        selected = null;
        await Future<void>.delayed(const Duration(seconds: 5));
        await poll();
      });

  Future<void> cancelRun() => guard(() async {
        final current = run;
        if (current == null) return;
        await widget.gh.call(
            '/repos/${widget.repo}/actions/runs/${current['id']}/cancel',
            method: 'POST');
        await Future<void>.delayed(const Duration(seconds: 2));
        await poll();
      });

  Future<void> deleteRun() async {
    final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(tr('حذف التشغيلة؟', 'Delete this run?')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: Text(tr('رجوع', 'Back'))),
                TextButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: Text(tr('حذف', 'Delete'),
                        style: const TextStyle(color: dangerColor))),
              ],
            ));
    if (yes != true) return;
    await guard(() async {
      final current = run;
      if (current == null) return;
      await widget.gh.call(
          '/repos/${widget.repo}/actions/runs/${current['id']}',
          method: 'DELETE');
      if (!mounted) return;
      setState(() {
        run = null;
        steps = [];
        log = null;
        selected = null;
      });
      await poll();
    });
  }

  Future<void> openGithub() async {
    final url = run?['html_url'] ?? 'https://github.com/${widget.repo}';
    try {
      final ok = await launchUrl(Uri.parse('$url'),
          mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        setState(() => error = tr('تعذّر فتح الرابط', 'Could not open the link'));
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = tr('تعذّر فتح الرابط', 'Could not open the link'));
      }
    }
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
                TextButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: Text(tr('خاص', 'Private'))),
                TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: Text(tr('عام', 'Public'))),
              ],
            ));
    if (value == null) return;
    await guard(() async {
      await widget.gh.call('/repos/${widget.repo}',
          method: 'PATCH', body: {'private': value});
      if (!mounted) return;
      setState(() => isPrivate = value);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(value
              ? tr('المشروع الآن خاص', 'The project is now private')
              : tr('المشروع الآن عام', 'The project is now public'))));
    });
  }

  // ---------- الملفات ----------

  Future<void> loadFiles() async {
    if (mounted) {
      setState(() {
        filesLoading = true;
        filesError = '';
      });
    }
    try {
      final list = await widget.gh.tree(widget.repo, branch);
      final found = <_Node>[
        for (final e in list)
          if (e['type'] == 'blob')
            _Node(
              path: '${e['path']}',
              size: (e['size'] as num?)?.toInt() ?? 0,
              sha: '${e['sha']}',
            ),
      ];
      if (!mounted) return;
      setState(() {
        nodes = found;
        filesLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        filesError = friendly(e);
        filesLoading = false;
      });
    }
  }

  List<_Entry> get entries {
    final prefix = dir.isEmpty ? '' : '$dir/';
    final query = fileQuery.trim().toLowerCase();
    final folders = <String, int>{};
    final files = <_Node>[];
    for (final n in nodes) {
      if (!n.path.startsWith(prefix)) continue;
      final rest = n.path.substring(prefix.length);
      if (rest.isEmpty) continue;
      final slash = rest.indexOf('/');
      if (slash >= 0) {
        final folder = rest.substring(0, slash);
        folders[folder] = (folders[folder] ?? 0) + 1;
      } else if (query.isEmpty || rest.toLowerCase().contains(query)) {
        files.add(n);
      }
    }
    final list = <_Entry>[
      for (final f in folders.entries)
        if (query.isEmpty || f.key.toLowerCase().contains(query))
          _Entry.dir(f.key, f.value),
      for (final f in files) _Entry.file(f),
    ];
    list.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  String typeOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return tr('ملف', 'file');
    return fileName.substring(dot + 1).toUpperCase();
  }

  IconData iconOf(String fileName) {
    final ext = typeOf(fileName).toLowerCase();
    switch (ext) {
      case 'yaml':
      case 'yml':
        return Icons.tune;
      case 'md':
        return Icons.description_outlined;
      case 'dart':
      case 'kt':
      case 'java':
      case 'xml':
        return Icons.code;
      case 'json':
        return Icons.data_object;
      case 'png':
      case 'jpg':
      case 'jpeg':
      case 'webp':
        return Icons.image_outlined;
      case 'zip':
        return Icons.folder_zip_outlined;
      default:
        return Icons.insert_drive_file_outlined;
    }
  }

  Future<void> showFile(_Node node) => guard(() async {
        final text = await widget.gh.fileText(widget.repo, node.path);
        if (!mounted) return;
        await showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          builder: (c) => DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.82,
            minChildSize: 0.4,
            maxChildSize: 0.95,
            builder: (c, scroll) => Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(node.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                                fontSize: 15.5, fontWeight: FontWeight.w800)),
                      ),
                      Text('${node.size} ${tr('بايت', 'bytes')}',
                          style: const TextStyle(
                              color: mutedColor, fontSize: 12)),
                      IconButton(
                          onPressed: () => Navigator.pop(c),
                          icon: const Icon(Icons.close, size: 20)),
                    ],
                  ),
                ),
                const Divider(height: 1, color: hairline),
                Expanded(
                  child: SingleChildScrollView(
                    controller: scroll,
                    padding: const EdgeInsets.all(16),
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: SelectableText(
                        text.isEmpty
                            ? tr('لا يمكن عرض هذا الملف',
                                'This file cannot be shown')
                            : text,
                        style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12.5,
                            height: 1.5),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      });

  Future<void> deleteFile(_Node node) async {
    final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(tr('حذف الملف؟', 'Delete this file?')),
              content: Text(node.path, textDirection: TextDirection.ltr),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: Text(tr('رجوع', 'Back'))),
                TextButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: Text(tr('حذف', 'Delete'),
                        style: const TextStyle(color: dangerColor))),
              ],
            ));
    if (yes != true) return;
    await guard(() async {
      await widget.gh.deleteFile(widget.repo, node.path, node.sha);
      await loadFiles();
    });
  }

  Future<void> addFile() async {
    final fileName = TextEditingController();
    final content = TextEditingController();
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(tr('إضافة ملف', 'Add file')),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                      controller: fileName,
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(
                          hintText: tr('اسم الملف', 'File name'))),
                  const SizedBox(height: 12),
                  TextField(
                      controller: content,
                      textDirection: TextDirection.ltr,
                      maxLines: 6,
                      style: const TextStyle(
                          fontFamily: 'monospace', fontSize: 12.5),
                      decoration: InputDecoration(
                          hintText: tr('المحتوى', 'Content'))),
                ],
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: Text(tr('إلغاء', 'Cancel'))),
                FilledButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: Text(tr('إضافة', 'Add'))),
              ],
            ));
    final fileNameText = fileName.text.trim();
    final contentText = content.text;
    fileName.dispose();
    content.dispose();
    if (ok != true || fileNameText.isEmpty) return;
    final path = dir.isEmpty ? fileNameText : '$dir/$fileNameText';
    await guard(() async {
      await widget.gh.putFile(widget.repo, path, contentText);
      await loadFiles();
    });
  }

  Future<void> uploadZip() async {
    final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: ['zip'], withData: true);
    if (picked == null) return;
    final bytes = picked.files.single.bytes;
    if (bytes == null) {
      setState(() => error = tr('تعذّر قراءة الملف', 'Could not read the file'));
      return;
    }
    final found = GitHub.unzip(bytes, patch: true);
    if (found.isEmpty) {
      setState(() => error = tr('الملف فارغ', 'The ZIP is empty'));
      return;
    }
    await guard(() async {
      await widget.gh.push(name, isPrivate, found, (s, p) {
        if (mounted) {
          setState(() {
            status = s;
            progress = p;
          });
        }
      }, patchRepo: widget.repo);
      if (!mounted) return;
      setState(() => tab = 0);
      await poll();
      await loadFiles();
    });
  }

  // ---------- الواجهة ----------

  Widget topBar() => Container(
        decoration: const BoxDecoration(
          color: bgColor,
          border: Border(bottom: BorderSide(color: hairline)),
        ),
        child: SafeArea(
          bottom: false,
          child: SizedBox(
            height: 58,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                children: [
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 21, fontWeight: FontWeight.w800)),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_forward, size: 24),
                  ),
                  const SizedBox(width: 6),
                ],
              ),
            ),
          ),
        ),
      );

  Widget stepIcon(dynamic step) {
    final conclusion = step['conclusion'];
    final running = step['status'] == 'in_progress';
    late IconData icon;
    late Color color;
    switch (conclusion) {
      case 'success':
        icon = Icons.check_circle;
        color = successColor;
      case 'failure':
        icon = Icons.cancel;
        color = dangerColor;
      case 'skipped':
      case 'cancelled':
        icon = Icons.remove_circle_outline;
        color = mutedColor;
      default:
        icon = running ? Icons.autorenew : Icons.radio_button_unchecked;
        color = running ? accent : mutedColor;
    }
    return Icon(icon, color: color, size: 20);
  }

  Widget statusPanel() {
    final current = run;
    final done = current?['status'] == 'completed';
    final ok = current?['conclusion'] == 'success';
    final color = current == null
        ? mutedColor
        : !done
            ? accent
            : ok
                ? successColor
                : dangerColor;
    final label = current == null
        ? tr('لا يوجد بناء بعد', 'No build yet')
        : !done
            ? tr('قيد التشغيل', 'Running')
            : ok
                ? tr('نجح', 'Succeeded')
                : tr('فشل', 'Failed');
    final started = current == null
        ? null
        : DateTime.tryParse(
            '${current['run_started_at'] ?? current['created_at']}');
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                  current == null
                      ? Icons.hourglass_empty
                      : !done
                          ? Icons.autorenew
                          : ok
                              ? Icons.check_circle
                              : Icons.error_outline,
                  color: color,
                  size: 26),
              const SizedBox(width: 8),
              Text(label,
                  style: TextStyle(
                      color: color, fontSize: 20, fontWeight: FontWeight.w800)),
              const Spacer(),
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: deepColor,
                  border: Border.all(color: borderColor),
                ),
                child: IconButton(
                  padding: EdgeInsets.zero,
                  iconSize: 20,
                  onPressed: busy ? null : poll,
                  icon: const Icon(Icons.refresh, color: accent),
                ),
              ),
              const Spacer(),
              Text(started == null ? '' : rel(started),
                  style: const TextStyle(color: mutedColor, fontSize: 13)),
            ],
          ),
          if (current != null && !done) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: const LinearProgressIndicator(
                  minHeight: 6, backgroundColor: bgColor),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: busy ? null : cancelRun,
              icon: const Icon(Icons.stop_circle_outlined, size: 19),
              label: Text(tr('إيقاف البناء', 'Stop build')),
              style: OutlinedButton.styleFrom(
                foregroundColor: dangerColor,
                side: const BorderSide(color: dangerColor),
              ),
            ),
          ],
          if (ok) ...[
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: busy ? null : install,
              icon: const Icon(Icons.download, size: 20),
              label: Text(tr('تنزيل وتثبيت التطبيق', 'Download and install app')),
            ),
          ],
          if (done && !ok && current != null) ...[
            const SizedBox(height: 14),
            if (log == null)
              OutlinedButton.icon(
                onPressed: busy ? null : loadLog,
                icon: const Icon(Icons.bug_report, size: 19),
                label: Text(tr('عرض الخطأ', 'Show error')),
              )
            else
              ...errorView(),
          ],
        ],
      ),
    );
  }

  List<Widget> errorView() {
    final failed = steps.where((s) => s['conclusion'] == 'failure').toList();
    final text = fullLog ? (log ?? '') : excerpt;
    final lines = text.split('\n');
    return [
      if (failed.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
              tr('الخطوة الفاشلة: ${failed.first['name']}',
                  "Failed step: ${failed.first['name']}"),
              style: const TextStyle(
                  color: dangerColor, fontWeight: FontWeight.bold)),
        ),
      Container(
        height: 300,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
            color: const Color(0xFF05080D),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SelectionArea(
            child: ListView.builder(
              key: ValueKey(fullLog),
              itemCount: lines.length,
              itemBuilder: (_, i) => Text(lines[i],
                  style: const TextStyle(
                      color: Colors.white,
                      fontFamily: 'monospace',
                      fontSize: 11)),
            ),
          ),
        ),
      ),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () async {
                final copy = text.length > 100000
                    ? text.substring(text.length - 100000)
                    : text;
                await Clipboard.setData(ClipboardData(text: copy));
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(tr('تم نسخ الخطأ', 'Error copied'))));
              },
              icon: const Icon(Icons.copy, size: 18),
              label: Text(tr('نسخ الخطأ', 'Copy error')),
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(46)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => setState(() => fullLog = !fullLog),
              icon: const Icon(Icons.article_outlined, size: 18),
              label: Text(fullLog
                  ? tr('الخطأ فقط', 'Error only')
                  : tr('اللوج كاملًا', 'Full log')),
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(46)),
            ),
          ),
        ],
      ),
    ];
  }

  Widget stepsPanel() => Panel(
        title: tr('خطوات البناء', 'Build steps'),
        child: Column(
          children: [
            for (final s in steps)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  children: [
                    stepIcon(s),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('${s['name']}',
                          textAlign: TextAlign.end,
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(fontSize: 13.5)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );

  Widget actionButton(IconData icon, String label, VoidCallback? onTap,
          {Color color = accent}) =>
      OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 18),
        label: Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5)),
        style: OutlinedButton.styleFrom(
          foregroundColor: color,
          side: BorderSide(color: color),
          minimumSize: const Size.fromHeight(50),
          padding: const EdgeInsets.symmetric(horizontal: 6),
        ),
      );

  Widget actionsPanel() {
    final current = run;
    final canAct = current != null && !busy;
    return Panel(
      title: tr('الإجراءات', 'Actions'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: actionButton(Icons.replay, tr('إعادة التشغيل', 'Rerun'),
                    canAct ? rerun : null),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: actionButton(
                    Icons.play_arrow, tr('ابدأ بناء', 'Start build'),
                    busy ? null : startBuild),
              ),
            ],
          ),
          const SizedBox(height: 10),
          actionButton(Icons.delete_outline, tr('حذف التشغيلة', 'Delete run'),
              canAct ? deleteRun : null,
              color: dangerColor),
          const SizedBox(height: 10),
          actionButton(Icons.open_in_new, tr('فتح في GitHub', 'Open in GitHub'),
              openGithub,
              color: const Color(0xFF9FB0CC)),
          const SizedBox(height: 10),
          actionButton(
              Icons.lock_outline, tr('خصوصية المشروع', 'Project visibility'),
              busy ? null : visibility,
              color: const Color(0xFF9FB0CC)),
        ],
      ),
    );
  }

  Widget historyRow(Map item) {
    final done = item['status'] == 'completed';
    final ok = item['conclusion'] == 'success';
    final color = !done
        ? accent
        : ok
            ? successColor
            : dangerColor;
    final id = '${item['id']}';
    final short = id.length > 7 ? id.substring(0, 7) : id;
    final created = DateTime.tryParse('${item['created_at']}');
    final active = run?['id'] == item['id'];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            setState(() => selected = item['id'] as int?);
            poll();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              color: active ? const Color(0xFF17243C) : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              border:
                  Border.all(color: active ? borderColor : Colors.transparent),
            ),
            child: Row(
              children: [
                Icon(
                    !done
                        ? Icons.autorenew
                        : ok
                            ? Icons.check_circle
                            : Icons.error_outline,
                    color: color,
                    size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(short,
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(
                                  fontSize: 13.5, fontWeight: FontWeight.w700)),
                          const Text(' • ',
                              style:
                                  TextStyle(color: mutedColor, fontSize: 13)),
                          Text(
                              !done
                                  ? tr('قيد التشغيل', 'Running')
                                  : ok
                                      ? tr('نجح', 'Succeeded')
                                      : tr('فشل', 'Failed'),
                              style: TextStyle(
                                  color: color,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(created == null ? '' : rel(created),
                          style:
                              const TextStyle(color: mutedColor, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget historyPanel() => Panel(
        title: tr('سجل التشغيلات', 'Run history'),
        child: history.isEmpty
            ? EmptyHint(
                icon: Icons.history,
                text: tr('لا توجد تشغيلات بعد', 'No runs yet'),
                padding: 16)
            : Column(
                children: [for (final r in history) historyRow(r as Map)],
              ),
      );

  Widget buildTab() => RefreshIndicator(
        onRefresh: poll,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 30),
          children: [
            if (busy)
              ProgressPanel(
                text: progress == null
                    ? (status ?? tr('جارٍ العمل…', 'Working…'))
                    : '${status ?? ''}  ${(progress! * 100).round()}%',
                progress: progress,
              ),
            if (error != null) ErrorBanner(message: error!),
            statusPanel(),
            if (steps.isNotEmpty) stepsPanel(),
            actionsPanel(),
            historyPanel(),
          ],
        ),
      );

  Widget breadcrumb() {
    final parts = dir.isEmpty ? <String>[] : dir.split('/');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: deepColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          InkWell(
            onTap: () => setState(() => dir = ''),
            child: const Padding(
              padding: EdgeInsets.all(2),
              child: Icon(Icons.home_outlined, size: 18, color: accent),
            ),
          ),
          const Text(' / ', style: TextStyle(color: mutedColor, fontSize: 12)),
          for (var i = 0; i < parts.length; i++) ...[
            Flexible(
              child: InkWell(
                onTap: () =>
                    setState(() => dir = parts.sublist(0, i + 1).join('/')),
                child: Text(parts[i],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: i == parts.length - 1 ? Colors.white : mutedColor,
                      fontSize: 12.5,
                      fontWeight: i == parts.length - 1
                          ? FontWeight.w700
                          : FontWeight.w400,
                    )),
              ),
            ),
            if (i < parts.length - 1)
              const Text(' / ',
                  style: TextStyle(color: mutedColor, fontSize: 12)),
          ],
        ],
      ),
    );
  }

  Widget entryRow(_Entry entry) {
    final node = entry.file;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            if (entry.isDir) {
              setState(() {
                dir = dir.isEmpty ? entry.name : '$dir/${entry.name}';
                fileQuery = '';
                fileSearch.clear();
              });
            } else if (node != null) {
              showFile(node);
            }
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 5),
                      Text(
                        entry.isDir
                            ? '${entry.count} ${tr('ملف', 'files')}'
                            : '${typeOf(entry.name)} · ${node?.size ?? 0} ${tr('بايت', 'bytes')}',
                        style: const TextStyle(color: mutedColor, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: deepColor,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: borderColor),
                  ),
                  child: Icon(entry.isDir ? Icons.folder : iconOf(entry.name),
                      color: entry.isDir ? folderColor : accent, size: 22),
                ),
                const SizedBox(width: 6),
                if (entry.isDir)
                  const Icon(Icons.chevron_left,
                      color: Color(0xFF5A6A85), size: 24)
                else
                  PopupMenuButton<int>(
                    icon: const Icon(Icons.more_vert,
                        color: mutedColor, size: 20),
                    onSelected: (v) {
                      if (v == 0 && node != null) showFile(node);
                      if (v == 1 && node != null) deleteFile(node);
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem<int>(
                          value: 0, child: Text(tr('عرض', 'View'))),
                      PopupMenuItem<int>(
                          value: 1,
                          child: Text(tr('حذف', 'Delete'),
                              style: const TextStyle(color: dangerColor))),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget filesTab() {
    final items = entries;
    return RefreshIndicator(
      onRefresh: loadFiles,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 30),
        children: [
          if (busy && tab == 1)
            ProgressPanel(
              text: progress == null
                  ? (status ?? tr('جارٍ العمل…', 'Working…'))
                  : '${status ?? ''}  ${(progress! * 100).round()}%',
              progress: progress,
            ),
          if (error != null) ErrorBanner(message: error!),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: busy ? null : addFile,
                  icon: const Icon(Icons.add, size: 20),
                  label: Text(tr('إضافة', 'Add')),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: busy ? null : uploadZip,
                  icon: const Icon(Icons.upload_file, size: 19),
                  label: Text(tr('رفع ZIP', 'Upload ZIP')),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF9FB0CC),
                    side: const BorderSide(color: borderColor),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: SearchBox(
                  hint: tr('ابحث عن ملف أو مجلد...', 'Search files or folders...'),
                  controller: fileSearch,
                  onChanged: (v) => setState(() => fileQuery = v),
                ),
              ),
              const SizedBox(width: 10),
              IconButton(
                onPressed: filesLoading ? null : loadFiles,
                icon: const Icon(Icons.refresh, color: accent),
              ),
            ],
          ),
          const SizedBox(height: 12),
          breadcrumb(),
          const SizedBox(height: 12),
          if (filesLoading)
            const Padding(
              padding: EdgeInsets.only(top: 50),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (filesError.isNotEmpty)
            ErrorBanner(message: filesError)
          else if (items.isEmpty)
            EmptyHint(
                icon: Icons.folder_open_outlined,
                text: tr('المجلد فارغ', 'This folder is empty'))
          else
            for (final e in items) entryRow(e),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              topBar(),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
                child: Segmented(
                  labels: [tr('البناء', 'Build'), tr('الملفات', 'Files')],
                  index: tab,
                  filled: true,
                  onChanged: (i) => setState(() => tab = i),
                ),
              ),
              Expanded(child: tab == 0 ? buildTab() : filesTab()),
            ],
          ),
        ),
      );
}
