import 'i18n.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

class ApiError implements Exception {
  ApiError(this.code, this.message);
  final int code;
  final String message;
  @override
  String toString() => switch (code) {
        401 => tr('التوكن غير صالح أو منتهي', 'Invalid or expired token'),
        403 || 404 => tr('رفض GitHub الطلب. تأكد من صلاحيتي repo و workflow ($message)', 'GitHub refused. Check repo and workflow scopes ($message)'),
        _ => tr('خطأ من GitHub ($code): $message', 'GitHub error ($code): $message'),
      };
}

class GitHub {
  GitHub(this.token);
  final String token;

  Map<String, String> get _headers => {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
      };

  Future<dynamic> call(String path,
      {String method = 'GET',
      Object? body,
      Duration timeout = const Duration(seconds: 90)}) async {
    final req = http.Request(method, Uri.parse('https://api.github.com$path'))
      ..headers.addAll(_headers);
    if (body != null) req.body = jsonEncode(body);
    final res =
        await http.Response.fromStream(await req.send().timeout(timeout));
    final data = res.body.isEmpty ? null : jsonDecode(utf8.decode(res.bodyBytes));
    if (res.statusCode >= 300) {
      throw ApiError(res.statusCode, data is Map ? '${data['message']}' : '');
    }
    return data;
  }

  /// قائمة مستودعات المستخدم.
  Future<List> repos() async =>
      (await call('/user/repos?sort=pushed&per_page=100&affiliation=owner,collaborator')) as List;

  /// معلومات مستودع واحد.
  Future<Map> repoInfo(String full) async => (await call('/repos/$full')) as Map;

  /// شجرة المستودع كاملة (ملفات فقط) من الفرع.
  Future<List> tree(String full, String branch,
      {Duration timeout = const Duration(seconds: 25)}) async {
    final data = await call('/repos/$full/git/trees/$branch?recursive=1',
        timeout: timeout) as Map;
    return (data['tree'] as List?) ?? [];
  }

  /// نص ملف.
  Future<String> fileText(String full, String path) async {
    final data = await call('/repos/$full/contents/$path');
    if (data is Map && data['content'] is String) {
      return utf8.decode(base64Decode(('${data['content']}').replaceAll('\n', '')),
          allowMalformed: true);
    }
    return '';
  }

  /// إنشاء أو تعديل ملف.
  Future<void> putFile(String full, String path, String content, {String? message}) =>
      call('/repos/$full/contents/$path',
          method: 'PUT',
          body: {
            'message': message ?? 'Update $path',
            'content': base64Encode(utf8.encode(content)),
          });

  /// حذف ملف.
  Future<void> deleteFile(String full, String path, String sha) =>
      call('/repos/$full/contents/$path',
          method: 'DELETE', body: {'message': 'Delete $path', 'sha': sha});

  /// تشغيلات الـ workflow.
  Future<List> runs(String full,
      {int limit = 10, Duration timeout = const Duration(seconds: 20)}) async {
    final data = await call('/repos/$full/actions/runs?per_page=$limit',
        timeout: timeout) as Map;
    return (data['workflow_runs'] as List?) ?? [];
  }

  /// خطوات تشغيل واحد.
  Future<List> steps(String full, Object runId,
      {Duration timeout = const Duration(seconds: 20)}) async {
    final data = await call('/repos/$full/actions/runs/$runId/jobs',
        timeout: timeout) as Map;
    final jobs = (data['jobs'] as List?) ?? const [];
    return [
      for (final j in jobs) ...((j['steps'] as List?) ?? const []),
    ];
  }

  /// GitHub يعيد توجيه التنزيلات لرابط خارجي؛ لا نرسل له التوكن.
  Future<Uint8List> download(String path, [void Function(double)? progress]) async {
    final client = http.Client();
    try {
      final first = http.Request('GET', Uri.parse('https://api.github.com$path'))
        ..headers.addAll(_headers)
        ..followRedirects = false;
      var res = await client.send(first);
      final location = res.headers['location'];
      if (location != null) {
        res = await client.send(http.Request('GET', Uri.parse(location)));
      }
      if (res.statusCode != 200) throw ApiError(res.statusCode, tr('تعذّر التنزيل', 'Download failed'));
      final out = BytesBuilder(copy: false);
      await for (final chunk in res.stream.timeout(Duration(seconds: 60))) {
        out.add(chunk);
        final total = res.contentLength ?? 0;
        if (total > 0) progress?.call(out.length / total);
      }
      return out.takeBytes();
    } finally {
      client.close();
    }
  }

  /// يقرأ الـ ZIP ويزيل المجلد الأب إن وُجد حتى يكون المشروع في الجذر.
  static Map<String, List<int>> unzip(List<int> bytes, {bool patch = false}) {
    final files = <String, List<int>>{
      for (final f in ZipDecoder().decodeBytes(bytes))
        if (f.isFile && !f.name.startsWith('__MACOSX') && !f.name.endsWith('.DS_Store'))
          f.name.replaceAll('\\', '/'): f.content as List<int>
    };
    if (patch) return files;
    const marker = '.github/workflows/';
    final flow = files.keys.where((k) => k.contains(marker)).toList()
      ..sort((a, b) => a.length.compareTo(b.length));
    if (flow.isEmpty) {
      throw FormatException(tr('لا يوجد ملف .github/workflows داخل الـ ZIP', 'The ZIP has no .github/workflows file'));
    }
    final root = flow.first.substring(0, flow.first.indexOf(marker));
    return {
      for (final e in files.entries)
        if (e.key.startsWith(root)) e.key.substring(root.length): e.value
    };
  }

  /// يرفع كل الملفات في commit واحد ويعيد (اسم المستودع، رقم الـ commit).
  Future<(String, String)> push(String name, bool private,
      Map<String, List<int>> files, void Function(String, double) progress,
      {String? patchRepo}) async {
    progress(tr('تجهيز المستودع…', 'Preparing repository…'), 0);
    dynamic repo;
    if (patchRepo != null) {
      repo = await call('/repos/$patchRepo');
    } else {
    final user = (await call('/user'))['login'];
    try {
      repo = await call('/user/repos',
          method: 'POST', body: {'name': name, 'private': private, 'auto_init': true});
    } on ApiError catch (e) {
      if (e.code != 422) rethrow;
      repo = await call('/repos/$user/$name');
    }
    }
    final full = repo['full_name'] as String;
    final ref = 'heads/${repo['default_branch']}';
    dynamic head;
    for (var i = 0; head == null; i++) {
      try {
        head = await call('/repos/$full/git/ref/$ref');
      } on ApiError {
        if (i == 5) rethrow;
        await Future.delayed(Duration(seconds: 2));
      }
    }
    // عند رفع التعديل فقط نُبقي باقي ملفات المستودع كما هي.
    String? base;
    if (patchRepo != null) {
      final last = await call('/repos/$full/git/commits/${head['object']['sha']}');
      base = last['tree']['sha'];
      final root = (await call('/repos/$full/git/trees/$base'))['tree'] as List;
      // نزيل المجلد الأب من الـ ZIP إذا لم يكن مجلدًا موجودًا في المشروع.
      final top = files.keys.first.split('/').first;
      if (files.keys.every((k) => k.startsWith('$top/')) &&
          !root.any((e) => e['path'] == top) &&
          !['lib', '.github', 'android', 'app', 'assets', 'icon', 'src'].contains(top)) {
        files = {for (final e in files.entries) e.key.substring(top.length + 1): e.value};
      }
    }
    final tree = <Map<String, String>>[];
    for (final e in files.entries) {
      progress(tr('رفع ${e.key}', 'Uploading ${e.key}'), tree.length / files.length);
      final blob = await call('/repos/$full/git/blobs',
          method: 'POST',
          body: {'content': base64Encode(e.value), 'encoding': 'base64'});
      tree.add({
        'path': e.key,
        'mode': e.key.endsWith('gradlew') || e.key.endsWith('.sh') ? '100755' : '100644',
        'type': 'blob',
        'sha': blob['sha'],
      });
    }
    progress(tr('حفظ الملفات…', 'Saving files…'), 1);
    final t = await call('/repos/$full/git/trees', method: 'POST', body: {if (base != null) 'base_tree': base, 'tree': tree});
    final commit = await call('/repos/$full/git/commits', method: 'POST', body: {
      'message': 'Build',
      'tree': t['sha'],
      'parents': [head['object']['sha']],
    });
    await call('/repos/$full/git/refs/$ref', method: 'PATCH', body: {'sha': commit['sha']});
    return (full, commit['sha'] as String);
  }
}

String friendly(Object e) => switch (e) {
      SocketException() || http.ClientException() => tr('لا يوجد اتصال بالإنترنت', 'No internet connection'),
      FormatException() => e.message,
      _ => '$e',
    };
