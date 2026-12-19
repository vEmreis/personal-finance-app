import 'package:flutter/material.dart';

import '../api.dart';
import '../charts.dart';
import '../common.dart';

class MonthlyScreen extends StatefulWidget {
  const MonthlyScreen({super.key});

  @override
  State<MonthlyScreen> createState() => _MonthlyScreenState();
}

class _MonthlyScreenState extends State<MonthlyScreen> {
  final _now = DateTime.now();
  late DateTime _month = DateTime(_now.year, _now.month);

  void _move(int months) => setState(() => _month = DateTime(_month.year, _month.month + months));

  Future<void> _editBudget(Map<String, dynamic> row, Future<void> Function() reload) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => BudgetDialog(category: row['category'] as String, budget: row['budget'] as int?),
    );
    if (saved == true) await reload();
  }

  @override
  Widget build(BuildContext context) {
    final path = '/summary?month=${_month.toIso8601String().substring(0, 7)}';
    return Column(children: [
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(tooltip: 'Önceki ay', icon: const Icon(Icons.chevron_left), onPressed: () => _move(-1)),
        SizedBox(
          width: 160,
          child: Text('${months[_month.month - 1]} ${_month.year}',
              textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
        ),
        IconButton(
          tooltip: 'Sonraki ay',
          icon: const Icon(Icons.chevron_right),
          onPressed: _month.isBefore(DateTime(_now.year, _now.month)) ? () => _move(1) : null,
        ),
      ]),
      // key: ay değişince Loader yeni adresle baştan yüklensin.
      Expanded(child: Loader(key: ValueKey(path), path: path, builder: _content)),
    ]);
  }

  Widget _content(Map<String, dynamic> data, Future<void> Function() reload) {
    final income = data['income'] as int;
    final expense = data['expense'] as int;
    final rows = data['categories'] as List;
    final theme = Theme.of(context);
    Widget total(String label, int amount, [Color? color]) => Expanded(
          child: Column(children: [
            Text(label, style: theme.textTheme.labelMedium),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(formatTl(amount), style: theme.textTheme.titleSmall!.copyWith(color: color)),
            ),
          ]),
        );
    return RefreshIndicator(
      onRefresh: reload,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
            child: Row(spacing: 8, children: [
              total('Gelir', income, incomeColor(context)),
              total('Harcama', expense),
              total('Kalan', income - expense, income < expense ? theme.colorScheme.error : null),
            ]),
          ),
        ),
        const SizedBox(height: 24),
        if (expense == 0)
          const EmptyState(icon: Icons.donut_large, text: 'Bu ay için harcama yok.')
        else
          DonutChart(
            parts: [for (final r in rows) (categoryColor(r['category'] as String), r['spent'] as int)],
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Harcama', style: theme.textTheme.labelMedium),
              Text(formatTl(expense), style: theme.textTheme.titleMedium),
            ]),
          ),
        const SizedBox(height: 12),
        Text('Önceki ayın toplam harcaması: ${formatTl(data['previous_expense'] as int)}', textAlign: TextAlign.center),
        const SectionTitle('Kategoriler'),
        const Text('Aylık sınır koymak için kategoriye dokunun.'),
        const SizedBox(height: 8),
        for (final row in rows) _category(row as Map<String, dynamic>, expense, reload),
      ]),
    );
  }

  Widget _category(Map<String, dynamic> row, int expense, Future<void> Function() reload) {
    final spent = row['spent'] as int;
    final budget = row['budget'] as int?;
    final warning = row['warning'] as String?;
    final error = Theme.of(context).colorScheme.error;
    final share = expense == 0 ? 0 : (spent * 100 / expense).round();
    return CategoryRow(
      category: row['category'] as String,
      amount: spent,
      onTap: () => _editBudget(row, reload),
      details: [
        if (budget != null) ProgressBar(spent / budget, color: warning == null ? null : error),
        Text('Payı %$share · ${budget == null ? 'Sınır yok' : 'Sınır: ${formatTl(budget)}'}'),
        if (warning != null) Text(warning, style: TextStyle(color: error)),
      ],
    );
  }
}

class BudgetDialog extends StatefulWidget {
  const BudgetDialog({super.key, required this.category, required this.budget});
  final String category;
  final int? budget;

  @override
  State<BudgetDialog> createState() => _BudgetDialogState();
}

class _BudgetDialogState extends State<BudgetDialog> {
  late final _amount = TextEditingController(
      text: widget.budget == null ? '' : formatTl(widget.budget!).replaceAll(' TL', ''));
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save(int? amount) async {
    if (amount == null) {
      setState(() => _error = 'Geçerli bir tutar yazın, örn. 5000');
      return;
    }
    try {
      await api('PUT', '/budgets/${Uri.encodeComponent(widget.category)}', {'amount': amount});
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('${widget.category} için aylık sınır'),
        content: TextField(
          controller: _amount,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: 'Tutar', suffixText: 'TL', errorText: _error),
        ),
        actions: [
          if (widget.budget != null) TextButton(onPressed: () => _save(0), child: const Text('Sınırı kaldır')),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
          TextButton(onPressed: () => _save(parseTl(_amount.text)), child: const Text('Kaydet')),
        ],
      );
}
