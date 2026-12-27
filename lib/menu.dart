import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'brand.dart';
import 'github.dart';
import 'i18n.dart';
import 'theme.dart';

class AppDrawer extends StatelessWidget {
  const AppDrawer({
    super.key,
    required this.gh,
    required this.user,
    required this.onProjects,
  });

  final GitHub? gh;
  final String? user;
  final VoidCallback onProjects;

  Future<void> openLink(BuildContext context, String url) async {
    final messenger = ScaffoldMessenger.of(context);
    var ok = false;
    try {
      ok =
          await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok) {
      messenger.showSnackBar(SnackBar(
          content: Text(tr('تعذّر فتح الرابط', 'Could not open the link'))));
    }
  }

  Widget language(String code, String flag, String name) => ListTile(
        leading: Text(flag, style: const TextStyle(fontSize: 22)),
        title: Text(name, style: const TextStyle(fontSize: 14.5)),
        selected: lang.value == code,
        selectedTileColor: const Color(0xFF17243C),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        trailing: lang.value == code
            ? const Icon(Icons.check_circle, color: accent, size: 20)
            : null,
        onTap: () {
          lang.value = code;
          store.write(key: 'lang', value: code);
        },
      );

  Widget tile({
    required BuildContext context,
    required IconData icon,
    required String title,
    String? subtitle,
    String? url,
    VoidCallback? onTap,
  }) =>
      Card(
        color: cardColor,
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 8),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: borderColor)),
        child: ListTile(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          leading: Icon(icon, color: accent, size: 20),
          title: Text(title, style: const TextStyle(fontSize: 14)),
          subtitle: subtitle == null
              ? null
              : Text(subtitle,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: mutedColor, fontSize: 12)),
          trailing: url == null
              ? const Icon(Icons.chevron_left, size: 20, color: mutedColor)
              : const Icon(Icons.open_in_new, size: 16, color: mutedColor),
          onTap: url == null
              ? onTap
              : () {
                  Navigator.pop(context);
                  openLink(context, url);
                },
        ),
      );

  Widget heading(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 16, 6, 8),
        child: Text(text,
            style: const TextStyle(color: mutedColor, fontSize: 12.5)),
      );

  @override
  Widget build(BuildContext context) {
    return Drawer(
      backgroundColor: bgColor,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (user != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: deepColor,
                      foregroundImage:
                          NetworkImage('https://github.com/$user.png?size=120'),
                      onForegroundImageError: (_, __) {},
                      child: const Icon(Icons.person, color: mutedColor),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(user!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 15, fontWeight: FontWeight.w800)),
                          Text('@$user',
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(
                                  color: mutedColor, fontSize: 12)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            if (gh != null)
              tile(
                context: context,
                icon: Icons.folder_outlined,
                title: tr('مشاريعي', 'My projects'),
                onTap: () {
                  Navigator.pop(context);
                  onProjects();
                },
              ),
            heading(tr('اللغة', 'Language')),
            Card(
              color: cardColor,
              elevation: 0,
              margin: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: borderColor)),
              child: Column(
                children: [
                  language('ar', '🇵🇸', 'العربية'),
                  language('en', '🇬🇧', 'English'),
                ],
              ),
            ),
            heading(tr('قناة التحديثات', 'Updates channel')),
            tile(
                context: context,
                icon: Icons.send,
                title: appName,
                subtitle: '@MS4_2',
                url: 'https://t.me/MS4_2'),
            heading(tr('التواصل', 'Contact')),
            tile(
                context: context,
                icon: Icons.chat,
                title: tr('واتساب', 'WhatsApp'),
                subtitle: '01226238292',
                url: 'https://wa.me/201226238292'),
            tile(
                context: context,
                icon: Icons.send,
                title: tr('تليجرام', 'Telegram'),
                subtitle: '@X_C_46',
                url: 'https://t.me/X_C_46'),
          ],
        ),
      ),
    );
  }
}
