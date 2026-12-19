import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../common.dart';
import 'transaction_form.dart';

class SummaryScreen extends StatefulWidget {
  const SummaryScreen({super.key});

  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends State<SummaryScreen> {
  static const _all = 'Tümü';
  final _search = TextEditingController();
  String _filter = _all;
  bool _searching = false;
  Timer? _typing;

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  // Her harfte değil, yazma durunca ara.
  void _searchSoon(String _) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 300), () => setState(() {}));
  }

  void _toggleSearch() => setState(() {
        _searching = !_searching;
        _typing?.cancel();
        _search.clear();
        _filter = _all;
      });

  Future<void> _openForm(Future<void> Function() reload, [Map<String, dynamic>? existing]) async {
    final saved = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => TransactionForm(existing: existing),
    );
    if (saved == null) return;
    if (saved['warning'] != null && mounted) showMessage(context, saved['warning'] as String);
    await reload();
  }

  @override
  Widget build(BuildContext context) => Loader(
        path: Uri(path: '/transactions', queryParameters: {
          'q': _search.text,
          if (_filter == incomeLabel) 'type': 'income' else if (_filter != _all) 'category': _filter,
        }).toString(),
        builder: (data, reload) {
          final items = data['items'] as List;
          return Scaffold(
            floatingActionButton: FloatingActionButton.extended(
              onPressed: () => _openForm(reload),
              icon: const Icon(Icons.add),
              label: const Text('İşlem ekle'),
            ),
            body: RefreshIndicator(
              onRefresh: reload,
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), // son satır düğmenin altında kalmasın
                itemCount: items.isEmpty ? 2 : items.length + 1,
                itemBuilder: (context, i) {
                  if (i == 0) return _header(data);
                  if (items.isEmpty) {
                    return _search.text.trim().isNotEmpty || _filter != _all
                        ? const EmptyState(icon: Icons.search_off, text: 'Aramaya uyan işlem yok.')
                        : const EmptyState(
                            icon: Icons.receipt_long_outlined,
                            text: 'Henüz işlem yok.\nİlk harcamanızı veya gelirinizi ekleyin.');
                  }
                  final t = items[i - 1] as Map<String, dynamic>;
                  final newDay = i == 1 || items[i - 2]['date'] != t['date'];
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (newDay)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(dayTitle(t['date'] as String, DateTime.now()),
                            style: Theme.of(context).textTheme.labelLarge),
                      ),
                    _item(t, reload),
                  ]);
                },
              ),
            ),
          );
        },
      );

  Widget _header(Map<String, dynamic> data) {
    final month = data['month'] as Map<String, dynamic>;
    final colors = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _BalanceCard(balance: data['balance'] as int, income: month['income'] as int, expense: month['expense'] as int),
      for (final c in month['categories'] as List)
        if (c['warning'] != null)
          Card(
            margin: const EdgeInsets.only(top: 12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
                Text(c['warning'] as String, style: TextStyle(color: colors.error, fontWeight: FontWeight.w500)),
                ProgressBar((c['spent'] as int) / (c['budget'] as int), color: colors.error),
                Text('${formatTl(c['spent'] as int)} / ${formatTl(c['budget'] as int)}'),
              ]),
            ),
          ),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(child: Text('Son işlemler', style: Theme.of(context).textTheme.titleMedium)),
        IconButton(
          tooltip: _searching ? 'Aramayı kapat' : 'Ara ve filtrele',
          icon: Icon(_searching ? Icons.close : Icons.search),
          onPressed: _toggleSearch,
        ),
      ]),
      if (_searching) ...[
        TextField(
          controller: _search,
          autofocus: true,
          onChanged: _searchSoon,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(labelText: 'Ara', prefixIcon: Icon(Icons.search)),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          for (final f in const [_all, incomeLabel, ...categories])
            ChoiceChip(label: Text(f), selected: _filter == f, onSelected: (_) => setState(() => _filter = f)),
        ]),
      ],
    ]);
  }

  Widget _item(Map<String, dynamic> t, Future<void> Function() reload) {
    final colors = Theme.of(context).colorScheme;
    final income = t['type'] == 'income';
    final note = t['note'] as String;
    return Dismissible(
      key: ValueKey(t['id']),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 16),
        color: colors.errorContainer,
        child: Icon(Icons.delete_outline, color: colors.onErrorContainer),
      ),
      // Satırı Dismissible değil, yenilenen liste kaldırır; bu yüzden hep false döner.
      confirmDismiss: (_) async {
        if (await confirmDeleteTransaction(context, t['id'] as int)) await reload();
        return false;
      },
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        onTap: () => _openForm(reload, t),
        leading: CategoryIcon(t['category'] as String?),
        title: Text(income ? incomeLabel : t['category'] as String),
        subtitle: note.isEmpty ? null : Text(note),
        trailing: Text(
          '${income ? '+' : '-'}${formatTl(t['amount'] as int)}',
          style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: income ? incomeColor(context) : null),
        ),
      ),
    );
  }
}

class _BalanceCard extends StatelessWidget {
  const _BalanceCard({required this.balance, required this.income, required this.expense});
  final int balance;
  final int income;
  final int expense;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme.apply(bodyColor: Colors.white, displayColor: Colors.white);
    Widget part(IconData icon, String label, int amount) => Expanded(
          child: Row(spacing: 8, children: [
            Icon(icon, color: Colors.white, size: 20),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: text.labelMedium),
                FittedBox(fit: BoxFit.scaleDown, child: Text(formatTl(amount), style: text.titleSmall)),
              ]),
            ),
          ]),
        );
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: brandColor, borderRadius: BorderRadius.circular(20)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Bakiye', style: text.labelLarge),
        FittedBox(fit: BoxFit.scaleDown, child: Text(formatTl(balance), style: text.headlineLarge)),
        const SizedBox(height: 16),
        Row(children: [
          part(Icons.south_west, 'Bu ay gelir', income),
          part(Icons.north_east, 'Bu ay harcama', expense),
        ]),
      ]),
    );
  }
}
