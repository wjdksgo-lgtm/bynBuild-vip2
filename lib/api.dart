import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class Api {
  static String token = '';

  static Map<String, String> get _headers => {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
      };

  static Future<dynamic> call(String method, String path, [Object? body]) async {
    final request = http.Request(method, Uri.parse('https://api.github.com$path'))
      ..headers.addAll(_headers);
    if (body != null) request.body = jsonEncode(body);
    final response = await http.Response.fromStream(
        await request.send().timeout(const Duration(seconds: 60)));
    final text = utf8.decode(response.bodyBytes);
    if (response.statusCode >= 300) {
      var message = 'خطأ ${response.statusCode}';
      if (response.statusCode == 401) message = 'التوكن غير صحيح أو انتهت صلاحيته';
      try {
        message = '$message: ${jsonDecode(text)['message']}';
      } catch (_) {}
      throw Exception(message);
    }
    return text.isEmpty ? null : jsonDecode(text);
  }

  static Map<String, List<int>> readZip(List<int> bytes) {
    final files = <String, List<int>>{};
    for (final f in ZipDecoder().decodeBytes(bytes)) {
      final name = f.name.replaceAll('\\', '/');
      if (!f.isFile || name.startsWith('__MACOSX') || name.split('/').contains('..')) continue;
      files[name] = f.content as List<int>;
    }
    if (files.isEmpty) throw Exception('ملف ZIP فارغ');
    final top = files.keys.first.split('/').first;
    const keep = ['lib', '.github', 'android', 'assets', 'icon', 'app', 'src'];
    if (!keep.contains(top) && files.keys.every((k) => k.startsWith('$top/'))) {
      return files.map((k, v) => MapEntry(k.substring(top.length + 1), v));
    }
    return files;
  }

  /// replace = true يستبدل كل ملفات المشروع، وإلا يضيف/يعدّل ملفات الـ ZIP فقط.
  static Future<void> push(String repo, String branch, Map<String, List<int>> files,
      bool replace, void Function(String) progress) async {
    final ref = await call('GET', '/repos/$repo/git/ref/heads/$branch');
    final parent = ref['object']['sha'];
    final commit = await call('GET', '/repos/$repo/git/commits/$parent');
    final tree = [];
    var i = 0;
    for (final file in files.entries) {
      progress('رفع الملفات ${++i} من ${files.length}');
      final blob = await call('POST', '/repos/$repo/git/blobs',
          {'content': base64Encode(file.value), 'encoding': 'base64'});
      tree.add({'path': file.key, 'mode': '100644', 'type': 'blob', 'sha': blob['sha']});
    }
    progress('حفظ التغييرات');
    final newTree = await call('POST', '/repos/$repo/git/trees',
        {if (!replace) 'base_tree': commit['tree']['sha'], 'tree': tree});
    final newCommit = await call('POST', '/repos/$repo/git/commits', {
      'message': replace ? 'رفع المشروع كاملًا' : 'رفع تعديلات',
      'tree': newTree['sha'],
      'parents': [parent],
    });
    await call('PATCH', '/repos/$repo/git/refs/heads/$branch', {'sha': newCommit['sha']});
  }

  static Future<String> downloadApk(String repo, int runId) async {
    final list = await call('GET', '/repos/$repo/actions/runs/$runId/artifacts');
    final artifacts = (list['artifacts'] as List).where((a) => a['expired'] != true);
    if (artifacts.isEmpty) throw Exception('لا يوجد ملف ناتج أو انتهت صلاحيته، ابدأ بناءً جديدًا');
    final client = http.Client();
    try {
      // رابط التنزيل يحوّل لخادم آخر يرفض ترويسة التوكن
      final request = http.Request('GET', Uri.parse(artifacts.first['archive_download_url']))
        ..headers.addAll(_headers)
        ..followRedirects = false;
      final first = await client.send(request).timeout(const Duration(seconds: 60));
      final location = first.headers['location'];
      if (location == null) throw Exception('تعذّر الحصول على رابط التنزيل');
      final response = await client.get(Uri.parse(location));
      if (response.statusCode != 200) throw Exception('فشل التنزيل ${response.statusCode}');
      final apk = ZipDecoder()
          .decodeBytes(response.bodyBytes)
          .where((f) => f.isFile && f.name.endsWith('.apk'));
      if (apk.isEmpty) throw Exception('الناتج لا يحتوي على APK');
      final file = File('${(await getTemporaryDirectory()).path}/app-$runId.apk');
      await file.writeAsBytes(apk.first.content as List<int>);
      return file.path;
    } finally {
      client.close();
    }
  }
}
