import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'brand.dart';
import 'github.dart';
import 'i18n.dart';

class AppDrawer extends StatelessWidget {
  const AppDrawer({super.key, required this.gh, required this.onProject});
  final GitHub? gh;
  final Future<void> Function(String) onProject;

  Future<void> open(BuildContext context, String url) async {
    final messenger = ScaffoldMessenger.of(context);
    var ok = false;
    try {
      ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok) {
      messenger.showSnackBar(
          SnackBar(content: Text(tr('تعذّر فتح الرابط', 'Could not open the link'))));
    }
  }

  void projects(BuildContext context) {
    final host = Navigator.of(context);
    final request = gh!.call('/user/repos?sort=pushed&per_page=100');
    host.pop();
    showModalBottomSheet(
      context: host.context,
      showDragHandle: true,
      builder: (sheet) => FutureBuilder(
        future: request,
        builder: (_, s) {
          if (s.hasError) return Center(child: Text(friendly(s.error!)));
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final repos = s.data as List;
          if (repos.isEmpty) return Center(child: Text(tr('لا توجد مشاريع', 'No projects')));
          return ListView(children: [
            for (final r in repos)
              ListTile(
                leading: Icon(r['private'] ? Icons.lock : Icons.folder),
                title: Text(r['name'], textDirection: TextDirection.ltr),
                onTap: () {
                  Navigator.pop(sheet);
                  onProject(r['full_name']);
                },
              ),
          ]);
        },
      ),
    );
  }

  Widget link(BuildContext context, IconData icon, String title, String value, String url) =>
      Card(
        child: ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(value, textDirection: TextDirection.ltr),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () => open(context, url),
        ),
      );

  Widget language(String code, String flag, String name) => ListTile(
        leading: Text(flag, style: const TextStyle(fontSize: 24)),
        title: Text(name),
        selected: lang.value == code,
        trailing: lang.value == code ? const Icon(Icons.check_circle) : null,
        onTap: () {
          lang.value = code;
          store.write(key: 'lang', value: code);
        },
      );

  Widget heading(String text) =>
      Padding(padding: const EdgeInsets.fromLTRB(8, 16, 8, 8), child: Text(text));

  @override
  Widget build(BuildContext context) => Drawer(
        child: SafeArea(
          child: ListView(padding: const EdgeInsets.all(12), children: [
            ListTile(
                leading: const Icon(Icons.home),
                title: Text(tr('القائمة الرئيسية', 'Home')),
                onTap: () => Navigator.pop(context)),
            if (gh != null)
              ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(tr('مشاريعي', 'My projects')),
                  onTap: () => projects(context)),
            heading(tr('اللغة', 'Language')),
            Card(
              child: Column(children: [
                language('ar', '🇵🇸', 'العربية'),
                language('en', '🇬🇧', 'English'),
              ]),
            ),
            heading(tr('قناة التحديثات', 'Updates channel')),
            link(context, Icons.send, appName, '@MS4_2', 'https://t.me/MS4_2'),
            heading(tr('التواصل', 'Contact')),
            link(context, Icons.chat, tr('واتساب', 'WhatsApp'), '01226238292',
                'https://wa.me/201226238292'),
            link(context, Icons.send, tr('تليجرام', 'Telegram'), '@X_C_46',
                'https://t.me/X_C_46'),
          ]),
        ),
      );
}
