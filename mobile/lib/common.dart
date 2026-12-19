import 'package:flutter/material.dart';

import 'api.dart';

const brandColor = Color(0xFF00695C);
const incomeLabel = 'Para yükleme';

const months = [
  'Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', //
  'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık',
];

const _categoryStyles = <String, (IconData, MaterialColor)>{
  'Market': (Icons.shopping_cart_outlined, Colors.teal),
  'Fatura': (Icons.receipt_long_outlined, Colors.orange),
  'Ulaşım': (Icons.directions_bus_outlined, Colors.deepPurple),
  'Yeme-İçme': (Icons.restaurant_outlined, Colors.pink),
  'Eğlence': (Icons.movie_outlined, Colors.blue),
};
const _otherStyle = (Icons.category_outlined, Colors.blueGrey);
const _incomeStyle = (Icons.payments_outlined, Colors.green);

(IconData, MaterialColor) _styleOf(String? category) =>
    category == null ? _incomeStyle : _categoryStyles[category] ?? _otherStyle;

Color categoryColor(String category) => _styleOf(category).$2.shade400;

Color incomeColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? Colors.green.shade300 : Colors.green.shade800;

void showMessage(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

String formatDay(String isoDate) => isoDate.split('-').reversed.join('.');

/// Liste başlığı: "Bugün", "Dün", "24 Kasım" veya başka yıllar için "24 Kasım 2025".
String dayTitle(String isoDate, DateTime now) {
  final day = DateTime.parse(isoDate);
  if (day == DateTime(now.year, now.month, now.day)) return 'Bugün';
  if (day == DateTime(now.year, now.month, now.day - 1)) return 'Dün';
  return '${day.day} ${months[day.month - 1]}${day.year == now.year ? '' : ' ${day.year}'}';
}

/// Silmeden önce onay ister; silindiyse true döner.
Future<bool> confirmDelete(BuildContext context, String title, String body, String path) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Sil')),
      ],
    ),
  );
  if (ok != true) return false;
  try {
    await api('DELETE', path);
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showMessage(context, e.message);
    return false;
  }
}

/// Veriyi yükler; beklerken gösterge, hatada "Tekrar dene" gösterir.
class Loader extends StatefulWidget {
  const Loader({super.key, required this.path, required this.builder});
  final String path;
  final Widget Function(Map<String, dynamic> data, Future<void> Function() reload) builder;

  @override
  State<Loader> createState() => _LoaderState();
}

class _LoaderState extends State<Loader> {
  late Future<dynamic> _data = api('GET', widget.path);

  // Adres değişince yeni veri gelene kadar eskisi ekranda kalır; arama kutusu odağını kaybetmez.
  @override
  void didUpdateWidget(Loader old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _data = api('GET', widget.path);
  }

  Future<void> _reload() async {
    final next = api('GET', widget.path);
    setState(() {
      _data = next;
    });
    try {
      await next;
    } on ApiException catch (_) {
      // Hatayı FutureBuilder gösterir.
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                EmptyState(icon: Icons.cloud_off_outlined, text: '${snapshot.error}'),
                FilledButton(onPressed: _reload, child: const Text('Tekrar dene')),
              ]),
            );
          }
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          return widget.builder(snapshot.data as Map<String, dynamic>, _reload);
        },
      );
}

/// Kategorinin her ekranda aynı olan renkli simgesi; null gelir demektir.
class CategoryIcon extends StatelessWidget {
  const CategoryIcon(this.category, {super.key});
  final String? category;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = _styleOf(category);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return CircleAvatar(
      backgroundColor: color.withValues(alpha: dark ? 0.25 : 0.15),
      foregroundColor: dark ? color.shade200 : color.shade800,
      child: Icon(icon, size: 20),
    );
  }
}

class ProgressBar extends StatelessWidget {
  const ProgressBar(this.value, {super.key, this.color});
  final double value;
  final Color? color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: LinearProgressIndicator(
          value: value.clamp(0, 1).toDouble(),
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
          color: color,
        ),
      );
}

/// Simge, ad, tutar ve altındaki satırlar; Aylık ve Tahmin ekranlarında ortaktır.
class CategoryRow extends StatelessWidget {
  const CategoryRow({super.key, required this.category, required this.amount, required this.details, this.onTap});
  final String category;
  final int amount;
  final List<Widget> details;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.zero,
        onTap: onTap,
        leading: CategoryIcon(category),
        title: Row(children: [Expanded(child: Text(category)), Text(formatTl(amount))]),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: details),
        ),
      );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 8),
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      );
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 24),
      child: Column(spacing: 12, children: [
        Icon(icon, size: 48, color: color),
        Text(text, textAlign: TextAlign.center, style: TextStyle(color: color)),
      ]),
    );
  }
}
