import 'package:flutter/material.dart';
import 'i18n.dart';
import 'theme.dart';

/// وقت نسبي: "قبل 25 دقيقة" / "25m ago".
String rel(DateTime t) {
  final d = DateTime.now().difference(t.toLocal());
  final s = d.inSeconds;
  if (s < 60) return tr('الآن', 'now');
  if (d.inMinutes < 60) return tr('قبل ${d.inMinutes} دقيقة', '${d.inMinutes}m ago');
  if (d.inHours < 24) return tr('قبل ${d.inHours} ساعة', '${d.inHours}h ago');
  if (d.inDays < 30) return tr('قبل ${d.inDays} يوم', '${d.inDays}d ago');
  if (d.inDays < 365) return tr('قبل ${d.inDays ~/ 30} شهر', '${d.inDays ~/ 30}mo ago');
  return tr('قبل ${d.inDays ~/ 365} سنة', '${d.inDays ~/ 365}y ago');
}

/// بطاقة بحواف مستديرة وحدود رقيقة.
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    this.title,
    this.trailing,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  final String? title;
  final Widget? trailing;
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: padding,
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(title!,
                          style: const TextStyle(
                              fontSize: 17.5, fontWeight: FontWeight.w800)),
                    ),
                    if (trailing != null) trailing!,
                  ],
                ),
              ),
            child,
          ],
        ),
      );
}

/// مفتاح اختيار ثنائي/متعدد.
class Segmented extends StatelessWidget {
  const Segmented({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
    this.height = 56,
    this.filled = false,
  });

  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;
  final double height;

  /// المحدد يمتلئ بالأزرق (تبويبات المشروع) بدل الحد الأزرق فقط.
  final bool filled;

  @override
  Widget build(BuildContext context) => Container(
        height: height,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++)
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: i == index
                          ? (filled ? accent : const Color(0xFF17243C))
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                          color: i == index && !filled ? accent : Colors.transparent),
                    ),
                    child: Text(
                      labels[i],
                      style: TextStyle(
                        color: i == index && filled ? Colors.white : (i == index ? accent : mutedColor),
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
}

/// حقل بحث.
class SearchBox extends StatelessWidget {
  const SearchBox({
    super.key,
    required this.hint,
    required this.controller,
    this.onChanged,
  });

  final String hint;
  final TextEditingController controller;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        style: const TextStyle(fontSize: 14.5),
        decoration: InputDecoration(
          hintText: hint,
          isDense: true,
          suffixIcon: const Icon(Icons.search, color: mutedColor, size: 22),
        ),
      );
}

/// شريط خطأ.
class ErrorBanner extends StatelessWidget {
  const ErrorBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF2A1518),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF7A2C33)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.error_outline, color: dangerColor, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(message,
                  style: const TextStyle(
                      color: Color(0xFFFFB4B4), fontSize: 13.5, height: 1.4)),
            ),
          ],
        ),
      );
}

/// بطاقة تقدم طويلة الأمد.
class ProgressPanel extends StatelessWidget {
  const ProgressPanel({super.key, required this.text, this.progress, this.onCancel});

  final String text;
  final double? progress;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) => Panel(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5)),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                backgroundColor: bgColor,
              ),
            ),
            if (onCancel != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: OutlinedButton.icon(
                  onPressed: onCancel,
                  icon: const Icon(Icons.close, size: 18),
                  label: Text(tr('إلغاء الرفع', 'Cancel upload')),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: dangerColor,
                    side: const BorderSide(color: dangerColor),
                    minimumSize: const Size.fromHeight(46),
                  ),
                ),
              ),
          ],
        ),
      );
}

/// رسالة حالة فارغة.
class EmptyHint extends StatelessWidget {
  const EmptyHint({super.key, required this.icon, required this.text, this.padding = 34});

  final IconData icon;
  final String text;
  final double padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.symmetric(vertical: padding),
        child: Column(
          children: [
            Icon(icon, color: const Color(0xFF3E4C66), size: 42),
            const SizedBox(height: 12),
            Text(text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: mutedColor, fontSize: 13.5)),
          ],
        ),
      );
}
