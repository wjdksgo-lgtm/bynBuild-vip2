import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

const bg = Color(0xFF0A0E16);
const panel = Color(0xFF151C2B);
const line = Color(0xFF2A3A5C);
const blue = Color(0xFF4F8CFF);
const green = Color(0xFF5BD88A);
const red = Color(0xFFFF6B6B);

Widget box(Widget child, {VoidCallback? onTap}) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: panel,
        shape: RoundedRectangleBorder(
            side: const BorderSide(color: line), borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.all(14), child: child)),
      ),
    );

String errorText(Object e) => e is SocketException || e is http.ClientException
    ? 'لا يوجد اتصال بالإنترنت'
    : e.toString().replaceFirst('Exception: ', '');

void toast(BuildContext context, String text) {
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }
}

String ago(String iso) {
  final d = DateTime.now().difference(DateTime.parse(iso));
  if (d.inMinutes < 1) return 'الآن';
  if (d.inHours < 1) return 'قبل ${d.inMinutes} دقيقة';
  if (d.inDays < 1) return 'قبل ${d.inHours} ساعة';
  return 'قبل ${d.inDays} يوم';
}

Future<bool> confirm(BuildContext context, String title) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(title: Text(title), actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('تأكيد')),
      ]),
    ) ??
    false;

/// ينفذ مهمة مع نافذة تقدم، ويرجع true عند النجاح.
Future<bool> busy(BuildContext context,
    Future<void> Function(void Function(String)) task) async {
  final status = ValueNotifier('جارٍ التنفيذ...');
  final navigator = Navigator.of(context, rootNavigator: true);
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 16),
          Expanded(
              child: ValueListenableBuilder(
                  valueListenable: status, builder: (_, v, __) => Text(v))),
        ]),
      ),
    ),
  );
  try {
    await task((s) => status.value = s);
    navigator.pop();
    return true;
  } catch (e) {
    navigator.pop();
    if (context.mounted) toast(context, errorText(e));
    return false;
  }
}

Future<List<int>?> pickZip() async {
  final picked = await FilePicker.platform
      .pickFiles(type: FileType.custom, allowedExtensions: ['zip']);
  final path = picked?.files.single.path;
  return path == null ? null : File(path).readAsBytes();
}
