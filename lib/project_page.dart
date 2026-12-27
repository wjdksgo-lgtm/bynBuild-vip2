import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'brand.dart';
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

/// آخر حالة معروفة لكل مشروع: تفتح الشاشة فورًا ثم تتحدث في الخلفية.
class _RunCache {
  static final Map<String, Map<String, dynamic>> _memory = {};

  static Map<String, dynamic>? memory(String repo) => _memory[repo];

  static void save(String repo, Map<String, dynamic> data) => _memory[repo] = data;
}

/// يفك الـ ZIP خارج الواجهة حتى لا يتجمد التطبيق.
Uint8List? _apkFromZip(Uint8List bytes) {
  for (final f in ZipDecoder().decodeBytes(bytes)) {
    if (f.isFile && f.name.toLowerCase().endsWith('.apk')) {
      return Uint8List.fromList(f.content as List<int>);
    }
  }
  return null;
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

class _ProjectPageState extends State<ProjectPage> with WidgetsBindingObserver {
  late String branch;
  late bool isPrivate;
  DateTime? pushedAt;

  int tab = 0;

  // ---- حالة التشغيل ----
  Map? run;
  List steps = [];
  List history = [];
  int? selectedRun;
  bool _loading = true;
  bool _polling = false;
  bool _refreshing = false;
  bool _visible = true;
  bool _awaitingRun = false;
  DateTime? _dispatchedAt;
  String? _pollError;
  String? _notice;
  int _pollTicks = 0;
  int _failures = 0;
  String? _busyAction;
  String? _savedStage;
  Timer? _pollTimer;
  Timer? _ticker;
  final _clock = ValueNotifier<DateTime>(DateTime.now());

  // ---- التنزيل والتثبيت ----
  bool _installing = false;
  double? _download;

  // ---- السجل ----
  String? _log;
  bool _fullLog = false;

  // ---- الملفات ----
  List<_Node> nodes = [];
  bool filesLoading = true;
  String filesError = '';
  String dir = '';
  String fileQuery = '';
  final fileSearch = TextEditingController();
  bool _zipping = false;

  String get name => widget.repo.split('/').last;

  @override
  void initState() {
    super.initState();
    branch = widget.branch ?? 'main';
    isPrivate = widget.isPrivate;
    pushedAt = widget.pushedAt;
    WidgetsBinding.instance.addObserver(this);
    final cached = _RunCache.memory(widget.repo);
    if (cached != null) _applySnapshot(cached, persist: false);
    _restoreSnapshot();
    if (widget.branch == null) unawaited(loadRepo());
    _poll(initial: true);
    loadFiles();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _ticker?.cancel();
    _clock.dispose();
    fileSearch.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    if (!_visible) {
      _pollTimer?.cancel();
      _stopTicker();
    } else if (mounted) {
      _poll();
    }
  }

  // ---------- التشغيل ----------

  void _applySnapshot(Map<String, dynamic> data, {bool persist = true}) {
    final r = data['run'];
    if (!mounted) return;
    setState(() {
      run = r is Map ? r : null;
      steps = (data['steps'] as List?) ?? const [];
      history = (data['history'] as List?) ?? const [];
      _loading = false;
    });
    if (persist) _persist();
  }

  Future<void> _restoreSnapshot() async {
    if (run != null) return;
    try {
      final raw = await store.read(key: 'run_${widget.repo}');
      if (raw == null || !mounted || run != null) return;
      final data = jsonDecode(raw);
      if (data is Map<String, dynamic>) _applySnapshot(data);
    } catch (_) {
      // لا شيء محفوظ أو تلف؛ نتجاهل بهدوء.
    }
  }

  void _persist() {
    final stage = _stageOf(run);
    if (stage == _savedStage) return;
    _savedStage = stage;
    final data = <String, dynamic>{
      'run': run,
      'steps': steps,
      'history': history,
      'at': DateTime.now().toIso8601String(),
    };
    _RunCache.save(widget.repo, data);
    store
        .write(key: 'run_${widget.repo}', value: jsonEncode(data))
        .catchError((Object _) {});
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
    } catch (_) {
      // الاسم والفرع المحفوظان يكفيان للعرض.
    }
  }

  /// تحديث واحد. لا يمنع الواجهة أبدًا.
  Future<void> _poll({bool manual = false, bool initial = false}) async {
    if (_polling) return;
    _polling = true;
    _pollTimer?.cancel();
    if (manual && mounted) setState(() => _refreshing = true);
    try {
      final runs = await widget.gh.runs(widget.repo);
      if (!mounted) return;
      final changed = _absorb(runs);
      setState(() {
        _pollError = null;
        _loading = false;
      });
      if (changed || initial || steps.isEmpty) await _loadSteps();
      _failures = 0;
      _afterPoll();
    } catch (e) {
      if (!mounted) return;
      _failures++;
      setState(() {
        _loading = false;
        _pollError = friendly(e);
      });
      _afterPoll();
    } finally {
      _polling = false;
      if (mounted) setState(() => _refreshing = false);
    }
  }

  /// يدمج قائمة التشغيلات ويعيد true إذا تغيّر التشغيل المعروض.
  bool _absorb(List runs) {
    if (runs.isEmpty) {
      final had = run != null;
      if (mounted) {
        setState(() {
          run = null;
          steps = [];
          history = [];
        });
      }
      return had;
    }
    dynamic current;
    if (selectedRun != null) {
      for (final r in runs) {
        if (r['id'] == selectedRun) {
          current = r;
          break;
        }
      }
      if (current == null) {
        selectedRun = null;
        _notice = tr('التشغيلة المحددة لم تعد موجودة، عرضنا آخر تشغيلة.',
            'That run is gone, showing the latest one.');
      }
    }
    current ??= runs.first;
    final changed = current['id'] != run?['id'] ||
        current['status'] != run?['status'] ||
        current['conclusion'] != run?['conclusion'];
    if (mounted) {
      setState(() {
        history = runs;
        run = current as Map;
      });
    }
    return changed;
  }

  Future<void> _loadSteps() async {
    final current = run;
    if (current == null) return;
    try {
      final list = await widget.gh.steps(widget.repo, current['id']);
      if (!mounted) return;
      setState(() => steps = list);
      if (_stageOf(current) == 'failed' && _log == null) {
        unawaited(_loadLog());
      }
    } catch (_) {
      // الخطوات تكمّل في المحاولة التالية.
    }
  }

  void _afterPoll() {
    _pollTicks++;
    final stage = _stageOf(run);
    final active = _awaitingRun || stage == 'queued' || stage == 'building';
    if (!active) {
      _pollTimer?.cancel();
      _stopTicker();
      _persist();
      return;
    }
    if (_awaitingRun &&
        stage != 'none' &&
        stage != 'success' &&
        stage != 'failed') {
      _awaitingRun = false;
    }
    final dispatched = _dispatchedAt;
    if (_awaitingRun &&
        dispatched != null &&
        DateTime.now().difference(dispatched) > const Duration(minutes: 3)) {
      _awaitingRun = false;
      _notice = tr('لم يظهر تشغيل جديد بعد الطلب. اسحب للتحديث أو أعد المحاولة.',
          'No new run appeared yet. Pull to refresh or try again.');
    }
    _startTicker();
    _scheduleNext();
  }

  void _scheduleNext() {
    const ladder = [3, 5, 8, 12, 20, 30];
    var seconds =
        ladder[_pollTicks < ladder.length ? _pollTicks : ladder.length - 1];
    if (_failures > 0) {
      seconds = 5 * _failures;
      if (seconds > 60) seconds = 60;
    }
    _pollTimer?.cancel();
    _pollTimer = Timer(Duration(seconds: seconds), _tick);
  }

  void _tick() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    final visible = _visible && (route == null || route.isCurrent);
    if (!visible) {
      _pollTimer = Timer(const Duration(seconds: 5), _tick);
      return;
    }
    _poll();
  }

  void _startTicker() {
    if (_ticker != null) return;
    _clock.value = DateTime.now();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      _clock.value = DateTime.now();
    });
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  String _stageOf(Map? r) {
    if (r == null) return 'none';
    final status = '${r['status']}';
    final conclusion = '${r['conclusion']}';
    if (status == 'completed') {
      if (conclusion == 'success') return 'success';
      if (conclusion == 'cancelled') return 'cancelled';
      return 'failed';
    }
    if (status == 'in_progress') return 'building';
    return 'queued';
  }

  String _stageLabel(String stage) {
    if (stage == 'none' && _loading) return tr('جارٍ التحميل…', 'Loading…');
    if (stage == 'none' && _pollError != null) {
      return tr('تعذّر التحميل', 'Could not load');
    }
    return _plainStageLabel(stage);
  }

  String _plainStageLabel(String stage) => switch (stage) {
        'queued' => tr('في الانتظار', 'Queued'),
        'building' => tr('جارٍ البناء', 'Building'),
        'success' => tr('نجح', 'Succeeded'),
        'failed' => tr('فشل', 'Failed'),
        'cancelled' => tr('أُلغي', 'Cancelled'),
        _ => tr('لا يوجد بناء بعد', 'No build yet'),
      };

  Color _stageColor(String stage) => switch (stage) {
        'queued' => const Color(0xFF9FB0CC),
        'building' => accent,
        'success' => successColor,
        'failed' => dangerColor,
        'cancelled' => mutedColor,
        _ => mutedColor,
      };

  IconData _stageIcon(String stage) => switch (stage) {
        'queued' => Icons.schedule,
        'building' => Icons.sync,
        'success' => Icons.check_circle,
        'failed' => Icons.error_outline,
        'cancelled' => Icons.remove_circle_outline,
        _ => Icons.hourglass_empty,
      };

  DateTime? _startedAt(Map? r) => r == null
      ? null
      : DateTime.tryParse('${r['run_started_at'] ?? r['created_at']}');

  Duration _duration(Map? r) {
    final start = _startedAt(r);
    if (start == null) return Duration.zero;
    final end = r?['status'] == 'completed'
        ? (DateTime.tryParse('${r?['updated_at']}') ?? DateTime.now())
        : DateTime.now();
    final d = end.difference(start);
    return d.isNegative ? Duration.zero : d;
  }

  String _clockText(Duration d) {
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
  }

  String _spell(Duration d) {
    if (d.inSeconds < 60) return tr('${d.inSeconds} ثانية', '${d.inSeconds}s');
    if (d.inMinutes < 60) {
      final rest = d.inSeconds % 60;
      return rest == 0
          ? tr('${d.inMinutes} دقيقة', '${d.inMinutes}m')
          : tr('${d.inMinutes} دقيقة $rest ثانية', '${d.inMinutes}m ${rest}s');
    }
    final rest = d.inMinutes % 60;
    return rest == 0
        ? tr('${d.inHours} ساعة', '${d.inHours}h')
        : tr('${d.inHours} ساعة $rest دقيقة', '${d.inHours}h ${rest}m');
  }

  int get _stepsDone => steps.where((s) => s['status'] == 'completed').length;

  Map? get _currentStep {
    for (final s in steps) {
      if (s['status'] == 'in_progress') return s as Map;
    }
    return null;
  }

  Future<void> _loadLog() async {
    final current = run;
    if (current == null) return;
    try {
      final data = await widget.gh
          .call('/repos/${widget.repo}/actions/runs/${current['id']}/jobs')
          as Map;
      final jobs = (data['jobs'] as List?) ?? const [];
      dynamic failed;
      for (final j in jobs) {
        if (j['conclusion'] == 'failure') {
          failed = j;
          break;
        }
      }
      if (failed == null) {
        if (mounted) _toast(tr('لا يوجد سجل خطأ', 'No error log'), error: true);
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
        _log = text;
        _fullLog = false;
      });
    } catch (e) {
      if (mounted) _toast(friendly(e), error: true);
    }
  }

  String get _excerpt {
    final lines = (_log ?? '').split('\n');
    final last = lines.lastIndexWhere((l) => l.contains('##[error]'));
    final end = last < 0 ? lines.length : last + 1;
    final first = lines.indexWhere((l) => RegExp(
            r'(\.(dart|kt|java|xml):\d+.*[Ee]rror|^e: |What went wrong)')
        .hasMatch(l));
    var start = first >= 0 && first < end ? first - 3 : end - 80;
    if (start < 0) start = 0;
    return lines.sublist(start, end > start + 120 ? start + 120 : end).join('\n');
  }

  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: error ? const Color(0xFF3A1B20) : cardColor,
    ));
  }

  Future<void> install() async {
    final current = run;
    if (current == null || _installing) return;
    setState(() {
      _installing = true;
      _download = null;
    });
    try {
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
          if (mounted) setState(() => _download = p);
        });
        final apkBytes = await compute(_apkFromZip, bytes);
        if (apkBytes == null) continue;
        final apk = File('${folder.path}/forge-${current['id']}.apk');
        await apk.writeAsBytes(apkBytes);
        final res = await OpenFilex.open(apk.path);
        if (res.type != ResultType.done) {
          throw FormatException(tr('تعذّر فتح المثبّت: ${res.message}',
              'Cannot open installer: ${res.message}'));
        }
        return;
      }
      throw FormatException(
          tr('الناتج لا يحتوي على ملف APK', 'The output has no APK'));
    } catch (e) {
      _toast(friendly(e), error: true);
    } finally {
      if (mounted) {
        setState(() {
          _installing = false;
          _download = null;
        });
      }
    }
  }

  Future<void> _action(String key, Future<void> Function() task,
      {String? done}) async {
    if (_busyAction != null) return;
    setState(() => _busyAction = key);
    try {
      await task();
      if (done != null) _toast(done);
    } catch (e) {
      _toast(friendly(e), error: true);
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
  }

  Future<void> rerun() => _action('rerun', () async {
        final current = run;
        if (current == null) return;
        await widget.gh.call(
            '/repos/${widget.repo}/actions/runs/${current['id']}/rerun',
            method: 'POST',
            timeout: const Duration(seconds: 25));
        selectedRun = null;
        _awaitingRun = true;
        _dispatchedAt = DateTime.now();
        _pollTicks = 0;
        _scheduleNext();
      }, done: tr('تم إرسال إعادة التشغيل', 'Rerun requested'));

  Future<void> startBuild() => _action('start', () async {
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
            body: {'ref': branch},
            timeout: const Duration(seconds: 25));
        _awaitingRun = true;
        _dispatchedAt = DateTime.now();
        _pollTicks = 0;
        _scheduleNext();
      }, done: tr('تم إرسال طلب البناء', 'Build requested'));

  Future<void> cancelRun() => _action('cancel', () async {
        final current = run;
        if (current == null) return;
        await widget.gh.call(
            '/repos/${widget.repo}/actions/runs/${current['id']}/cancel',
            method: 'POST',
            timeout: const Duration(seconds: 25));
        _pollTicks = 0;
        _scheduleNext();
      }, done: tr('تم إرسال طلب الإيقاف', 'Cancel requested'));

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
    await _action('delete', () async {
      final current = run;
      if (current == null) return;
      await widget.gh.call(
          '/repos/${widget.repo}/actions/runs/${current['id']}',
          method: 'DELETE',
          timeout: const Duration(seconds: 25));
      if (!mounted) return;
      setState(() {
        run = null;
        steps = [];
        _log = null;
        selectedRun = null;
      });
      unawaited(_poll(manual: true));
    }, done: tr('تم حذف التشغيلة', 'Run deleted'));
  }

  Future<void> openGithub() async {
    final url = run?['html_url'] ?? 'https://github.com/${widget.repo}';
    try {
      final ok = await launchUrl(Uri.parse('$url'),
          mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        _toast(tr('تعذّر فتح الرابط', 'Could not open the link'), error: true);
      }
    } catch (_) {
      if (mounted) {
        _toast(tr('تعذّر فتح الرابط', 'Could not open the link'), error: true);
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
    await _action('visibility', () async {
      await widget.gh.call('/repos/${widget.repo}',
          method: 'PATCH', body: {'private': value});
      if (!mounted) return;
      setState(() => isPrivate = value);
    },
        done: value
            ? tr('المشروع الآن خاص', 'The project is now private')
            : tr('المشروع الآن عام', 'The project is now public'));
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

  Future<void> showFile(_Node node) async {
    try {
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
                        style:
                            const TextStyle(color: mutedColor, fontSize: 12)),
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
                          fontFamily: 'monospace', fontSize: 12.5, height: 1.5),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } catch (e) {
      _toast(friendly(e), error: true);
    }
  }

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
    await _action('delete-file', () async {
      await widget.gh.deleteFile(widget.repo, node.path, node.sha);
      await loadFiles();
    }, done: tr('تم حذف الملف', 'File deleted'));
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
    await _action('add-file', () async {
      await widget.gh.putFile(widget.repo, path, contentText);
      await loadFiles();
    }, done: tr('تمت إضافة الملف', 'File added'));
  }

  Future<void> uploadZip() async {
    final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: ['zip'], withData: true);
    if (picked == null) return;
    final bytes = picked.files.single.bytes;
    if (bytes == null) {
      _toast(tr('تعذّر قراءة الملف', 'Could not read the file'), error: true);
      return;
    }
    final found = GitHub.unzip(bytes, patch: true);
    if (found.isEmpty) {
      _toast(tr('الملف فارغ', 'The ZIP is empty'), error: true);
      return;
    }
    if (_zipping) return;
    setState(() => _zipping = true);
    try {
      await widget.gh.push(name, isPrivate, found, (s, p) {}, patchRepo: widget.repo);
      if (!mounted) return;
      setState(() {
        tab = 0;
        _awaitingRun = true;
        _dispatchedAt = DateTime.now();
        _pollTicks = 0;
      });
      _scheduleNext();
      unawaited(loadFiles());
      _toast(tr('تم رفع الملفات وبدأ البناء', 'Files uploaded, build started'));
    } catch (e) {
      _toast(friendly(e), error: true);
    } finally {
      if (mounted) setState(() => _zipping = false);
    }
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
                  const SizedBox(width: 4),
                  SizedBox(
                    width: 44,
                    height: 44,
                    child: _refreshing
                        ? const Center(
                            child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : IconButton(
                            tooltip: tr('تحديث', 'Refresh'),
                            onPressed: _refreshTab,
                            icon: const Icon(Icons.refresh,
                                size: 22, color: Color(0xFF9FB0CC)),
                          ),
                  ),
                  const SizedBox(width: 4),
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

  Future<void> _refreshTab() async {
    if (tab == 0) {
      await _poll(manual: true);
    } else {
      if (mounted) setState(() => _refreshing = true);
      await loadFiles();
      if (mounted) setState(() => _refreshing = false);
    }
  }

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

  Widget _liveClock(DateTime started, Color color) =>
      ValueListenableBuilder<DateTime>(
        valueListenable: _clock,
        builder: (_, now, __) {
          var d = now.difference(started);
          if (d.isNegative) d = Duration.zero;
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: deepColor,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: borderColor),
            ),
            child: Text(
              _clockText(d),
              textDirection: TextDirection.ltr,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: color,
                  fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          );
        },
      );

  Widget _pollErrorLine() => Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        decoration: BoxDecoration(
          color: const Color(0xFF2A1518),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFF7A2C33)),
        ),
        child: Row(
          children: [
            const Icon(Icons.cloud_off, color: dangerColor, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text('${_pollError ?? ''}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Color(0xFFFFB4B4), fontSize: 12.5)),
            ),
            TextButton(
              onPressed: () => _poll(manual: true),
              child: Text(tr('إعادة المحاولة', 'Retry'),
                  style: const TextStyle(fontSize: 12.5)),
            ),
          ],
        ),
      );

  Widget _noticeLine() => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(
          children: [
            const Icon(Icons.info_outline, color: mutedColor, size: 16),
            const SizedBox(width: 8),
            Expanded(
              child: Text('${_notice ?? ''}',
                  style: const TextStyle(color: mutedColor, fontSize: 12.5)),
            ),
          ],
        ),
      );

  Widget statusPanel() {
    final current = run;
    final stage = _stageOf(current);
    final color = _stageColor(stage);
    final started = _startedAt(current);
    final live = stage == 'queued' || stage == 'building';
    final done = _stepsDone;
    final total = steps.length;
    final running = _currentStep;
    final loadingOnly = _loading && current == null;

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(_stageIcon(stage), color: color, size: 26),
              const SizedBox(width: 8),
              Expanded(
                child: Text(_stageLabel(stage),
                    style: TextStyle(
                        color: color,
                        fontSize: 20,
                        fontWeight: FontWeight.w800)),
              ),
              if (live && started != null)
                _liveClock(started, color)
              else
                Text(
                    current == null
                        ? ''
                        : rel(DateTime.tryParse('${current['created_at']}') ??
                            DateTime.now()),
                    style: const TextStyle(color: mutedColor, fontSize: 13)),
            ],
          ),
          if (loadingOnly) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: const LinearProgressIndicator(
                  minHeight: 5, backgroundColor: bgColor),
            ),
          ],
          if (live) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: total == 0 ? null : done / total,
                minHeight: 6,
                backgroundColor: bgColor,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              stage == 'queued'
                  ? tr('في الانتظار منذ ${_spell(_duration(current))}',
                      'Queued for ${_spell(_duration(current))}')
                  : total == 0
                      ? tr('جارٍ البناء…', 'Building…')
                      : running != null
                          ? tr(
                              'الخطوة ${done + 1} من $total · ${running['name']}',
                              'Step ${done + 1} of $total · ${running['name']}')
                          : tr('$done من $total خطوة', '$done of $total steps'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: mutedColor, fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _busyAction == null ? cancelRun : null,
              icon: const Icon(Icons.stop_circle_outlined, size: 18),
              label: Text(tr('إيقاف البناء', 'Stop build')),
              style: OutlinedButton.styleFrom(
                foregroundColor: dangerColor,
                side: const BorderSide(color: dangerColor),
                minimumSize: const Size.fromHeight(46),
              ),
            ),
          ],
          if (stage == 'success') ...[
            const SizedBox(height: 10),
            Text(
                tr('اكتمل في ${_spell(_duration(current))}',
                    'Finished in ${_spell(_duration(current))}'),
                style: const TextStyle(color: mutedColor, fontSize: 12.5)),
            const SizedBox(height: 12),
            if (_installing) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                    value: _download, minHeight: 6, backgroundColor: bgColor),
              ),
              const SizedBox(height: 8),
              Text(
                  _download == null
                      ? tr('جارٍ تجهيز الملف…', 'Preparing the file…')
                      : tr('جارٍ التنزيل ${(_download! * 100).round()}%',
                          'Downloading ${(_download! * 100).round()}%'),
                  style: const TextStyle(color: mutedColor, fontSize: 12.5)),
            ] else
              FilledButton.icon(
                onPressed: install,
                icon: const Icon(Icons.download, size: 20),
                label: Text(
                    tr('تنزيل وتثبيت التطبيق', 'Download and install app')),
              ),
          ],
          if (stage == 'failed' || stage == 'cancelled') ...[
            const SizedBox(height: 10),
            Text(
                stage == 'failed'
                    ? tr('فشل بعد ${_spell(_duration(current))}',
                        'Failed after ${_spell(_duration(current))}')
                    : tr('أُلغي بعد ${_spell(_duration(current))}',
                        'Cancelled after ${_spell(_duration(current))}'),
                style: const TextStyle(color: mutedColor, fontSize: 12.5)),
            if (stage == 'failed') ...[
              const SizedBox(height: 12),
              if (_log == null)
                OutlinedButton.icon(
                  onPressed: _loadLog,
                  icon: const Icon(Icons.bug_report, size: 18),
                  label: Text(tr('عرض الخطأ', 'Show error')),
                )
              else
                ...errorView(),
            ],
          ],
          if (_pollError != null) _pollErrorLine(),
          if (_notice != null) _noticeLine(),
        ],
      ),
    );
  }

  List<Widget> errorView() {
    final failed = steps.where((s) => s['conclusion'] == 'failure').toList();
    final text = _fullLog ? (_log ?? '') : _excerpt;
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
              key: ValueKey(_fullLog),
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
                _toast(tr('تم نسخ الخطأ', 'Error copied'));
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
              onPressed: () => setState(() => _fullLog = !_fullLog),
              icon: const Icon(Icons.article_outlined, size: 18),
              label: Text(_fullLog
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
          {Color color = accent, String? key}) =>
      OutlinedButton.icon(
        onPressed: onTap,
        icon: _busyAction == key
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(icon, size: 18),
        label: Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5)),
        style: OutlinedButton.styleFrom(
          foregroundColor: onTap == null ? const Color(0xFF5A6A85) : color,
          disabledForegroundColor: const Color(0xFF5A6A85),
          side: BorderSide(color: onTap == null ? borderColor : color),
          minimumSize: const Size.fromHeight(50),
          padding: const EdgeInsets.symmetric(horizontal: 6),
        ),
      );

  Widget actionsPanel() {
    final current = run;
    final idle = _busyAction != null;
    final canAct = current != null && !idle;
    return Panel(
      title: tr('الإجراءات', 'Actions'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: actionButton(Icons.replay, tr('إعادة التشغيل', 'Rerun'),
                    canAct ? rerun : null,
                    key: 'rerun'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: actionButton(
                    Icons.play_arrow, tr('ابدأ بناء', 'Start build'),
                    idle ? null : startBuild,
                    key: 'start'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          actionButton(Icons.delete_outline, tr('حذف التشغيلة', 'Delete run'),
              canAct ? deleteRun : null,
              color: dangerColor, key: 'delete'),
          const SizedBox(height: 10),
          actionButton(Icons.open_in_new, tr('فتح في GitHub', 'Open in GitHub'),
              openGithub,
              color: const Color(0xFF9FB0CC)),
          const SizedBox(height: 10),
          actionButton(
              Icons.lock_outline, tr('خصوصية المشروع', 'Project visibility'),
              idle ? null : visibility,
              color: const Color(0xFF9FB0CC)),
        ],
      ),
    );
  }

  Widget historyRow(Map item) {
    final stage = _stageOf(item);
    final color = _stageColor(stage);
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
            setState(() {
              selectedRun = item['id'] as int?;
              run = item;
              steps = const [];
              _log = null;
            });
            _pollTicks = 0;
            unawaited(_poll(manual: true));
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
                Icon(_stageIcon(stage), color: color, size: 22),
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
                          Text(_stageLabel(stage),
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
        onRefresh: () => _poll(manual: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 30),
          children: [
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
          if (_zipping)
            ProgressPanel(
              text: tr('جارٍ رفع الملفات…', 'Uploading files…'),
              progress: null,
            ),
          if (filesError.isNotEmpty) ErrorBanner(message: filesError),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _zipping ? null : addFile,
                  icon: const Icon(Icons.add, size: 20),
                  label: Text(tr('إضافة', 'Add')),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _zipping ? null : uploadZip,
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
          SearchBox(
            hint: tr('ابحث عن ملف أو مجلد...', 'Search files or folders...'),
            controller: fileSearch,
            onChanged: (v) => setState(() => fileQuery = v),
          ),
          const SizedBox(height: 12),
          breadcrumb(),
          const SizedBox(height: 12),
          if (filesLoading)
            const Padding(
              padding: EdgeInsets.only(top: 50),
              child: Center(child: CircularProgressIndicator()),
            )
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
