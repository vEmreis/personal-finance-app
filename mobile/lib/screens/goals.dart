import 'package:flutter/material.dart';

import '../api.dart';
import '../common.dart';

class GoalsScreen extends StatelessWidget {
  const GoalsScreen({super.key});

  Future<void> _openDialog(BuildContext context, Future<void> Function() reload, [Map<String, dynamic>? goal]) async {
    final saved = await showDialog<bool>(context: context, builder: (_) => GoalDialog(goal: goal));
    if (saved == true) await reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Birikim hedefleri')),
        body: Loader(
          path: '/goals',
          builder: (data, reload) {
            final items = data['items'] as List;
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                FilledButton.icon(
                  onPressed: () => _openDialog(context, reload),
                  icon: const Icon(Icons.add),
                  label: const Text('Yeni hedef'),
                ),
                const SizedBox(height: 12),
                if (items.isEmpty)
                  const EmptyState(icon: Icons.flag_outlined, text: 'Henüz hedef yok.')
                else
                  const Text('Para eklemek veya çıkarmak için hedefe dokunun.'),
                const Text('Hedefe eklenen para bakiyenizden düşmez.'),
                const SizedBox(height: 8),
                for (final g in items)
                  Builder(builder: (_) {
                    final target = g['target'] as int;
                    final saved = g['saved'] as int;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        onTap: () => _openDialog(context, reload, g as Map<String, dynamic>),
                        title: Text(g['name'] as String),
                        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
                          ProgressBar(saved / target),
                          Text('${formatTl(saved)} / ${formatTl(target)} (%${saved * 100 ~/ target})'),
                          Text(saved < target ? 'Kalan: ${formatTl(target - saved)}' : 'Hedefe ulaştınız!'),
                        ]),
                        trailing: IconButton(
                          tooltip: 'Hedefi sil',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () async {
                            if (await confirmDelete(context, 'Hedef silinsin mi?',
                                '"${g['name']}" ve birikim kaydı silinir. Bakiyeniz değişmez.', '/goals/${g['id']}')) {
                              await reload();
                            }
                          },
                        ),
                      ),
                    );
                  }),
              ]),
            );
          },
        ),
      );
}

/// Hedef verilmezse yeni hedef açar, verilirse o hedefe para ekler veya çıkarır.
class GoalDialog extends StatefulWidget {
  const GoalDialog({super.key, this.goal});
  final Map<String, dynamic>? goal;

  @override
  State<GoalDialog> createState() => _GoalDialogState();
}

class _GoalDialogState extends State<GoalDialog> {
  final _name = TextEditingController();
  final _amount = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save({int sign = 1}) async {
    final goal = widget.goal;
    final amount = parseTl(_amount.text);
    final name = _name.text.trim();
    if (amount == null || (goal == null && name.isEmpty)) {
      setState(() => _error = amount == null ? 'Geçerli bir tutar yazın, örn. 5000' : 'Hedefe bir ad verin');
      return;
    }
    setState(() => _busy = true);
    try {
      if (goal == null) {
        await api('POST', '/goals', {'name': name, 'target': amount});
      } else {
        await api('POST', '/goals/${goal['id']}/money', {'amount': sign * amount});
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.goal == null;
    return AlertDialog(
      scrollable: true,
      title: Text(isNew ? 'Yeni hedef' : widget.goal!['name'] as String),
      content: Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
        if (isNew)
          TextField(
            controller: _name,
            autofocus: true,
            maxLength: 100,
            decoration: const InputDecoration(labelText: 'Ad, örn. Tatil'),
          ),
        TextField(
          controller: _amount,
          autofocus: !isNew,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
              labelText: isNew ? 'Hedef tutar' : 'Tutar', suffixText: 'TL', errorText: _error),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
        if (!isNew) TextButton(onPressed: _busy ? null : () => _save(sign: -1), child: const Text('Çıkar')),
        TextButton(onPressed: _busy ? null : _save, child: Text(isNew ? 'Kaydet' : 'Ekle')),
      ],
    );
  }
}
