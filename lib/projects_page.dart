import 'package:flutter/material.dart';
import 'github.dart';
import 'i18n.dart';
import 'project_page.dart';
import 'theme.dart';
import 'ui.dart';

class ProjectsPage extends StatefulWidget {
  const ProjectsPage({super.key, required this.gh});

  final GitHub gh;

  @override
  State<ProjectsPage> createState() => _ProjectsPageState();
}

class _ProjectsPageState extends State<ProjectsPage> {
  final search = TextEditingController();
  List repos = [];
  bool loading = true;
  String? error;
  String query = '';
  int filter = 0; // 0 الكل، 1 خاص، 2 عام

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (mounted) setState(() => error = null);
    try {
      final list = await widget.gh.repos();
      if (!mounted) return;
      setState(() {
        repos = list;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        error = friendly(e);
        loading = false;
      });
    }
  }

  List<dynamic> get shown {
    final q = query.trim().toLowerCase();
    return repos.where((r) {
      final name = '${r['name']}'.toLowerCase();
      if (q.isNotEmpty && !name.contains(q)) return false;
      final isPrivate = r['private'] == true;
      if (filter == 1 && !isPrivate) return false;
      if (filter == 2 && isPrivate) return false;
      return true;
    }).toList();
  }

  void open(Map repo) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ProjectPage(
        gh: widget.gh,
        repo: '${repo['full_name']}',
        branch: '${repo['default_branch'] ?? 'main'}',
        isPrivate: repo['private'] == true,
        pushedAt: DateTime.tryParse('${repo['pushed_at']}'),
      ),
    ));
  }

  Widget repoCard(Map repo) {
    final isPrivate = repo['private'] == true;
    final branch = '${repo['default_branch'] ?? 'main'}';
    final pushed = DateTime.tryParse('${repo['pushed_at']}');
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => open(repo),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${repo['name']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(
                              fontSize: 16.5, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 7),
                      Row(
                        children: [
                          Text(tr('الفرع: ', 'Branch: '),
                              style: const TextStyle(
                                  color: mutedColor, fontSize: 12.5)),
                          Text(branch,
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(
                                  color: mutedColor, fontSize: 12.5)),
                          Flexible(
                            child: Text(' · ${pushed == null ? '' : rel(pushed)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: mutedColor, fontSize: 12.5)),
                          ),
                        ],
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
                  child: Icon(isPrivate ? Icons.lock : Icons.public,
                      color: accent, size: 21),
                ),
                const SizedBox(width: 6),
                const Icon(Icons.chevron_left, color: Color(0xFF5A6A85), size: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget body() {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.only(top: 60),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final items = shown;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null) ErrorBanner(message: error!),
        if (items.isEmpty)
          EmptyHint(
              icon: Icons.folder_off_outlined,
              text: tr('لا توجد مشاريع', 'No projects yet'))
        else
          for (final r in items) repoCard(r as Map),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          leading: const BackButton(color: Colors.white),
          title: Text(tr('مشاريعي', 'My projects')),
          shape: const Border(bottom: BorderSide(color: hairline)),
          actions: [
            PopupMenuButton<int>(
              icon: const Icon(Icons.filter_list),
              tooltip: tr('تصفية', 'Filter'),
              onSelected: (v) => setState(() => filter = v),
              itemBuilder: (_) => [
                for (var i = 0; i < 3; i++)
                  PopupMenuItem<int>(
                    value: i,
                    child: Row(
                      children: [
                        Icon(
                          filter == i
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                          size: 18,
                          color: filter == i ? accent : mutedColor,
                        ),
                        const SizedBox(width: 10),
                        Text([tr('الكل', 'All'), tr('خاص', 'Private'), tr('عام', 'Public')][i]),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: RefreshIndicator(
                onRefresh: load,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(14, 16, 14, 30),
                  children: [
                    SearchBox(
                      hint: tr('ابحث باسم المشروع...', 'Search by project name...'),
                      controller: search,
                      onChanged: (v) => setState(() => query = v),
                    ),
                    const SizedBox(height: 14),
                    body(),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}
