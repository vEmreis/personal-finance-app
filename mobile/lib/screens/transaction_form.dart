import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../common.dart';
import '../reminders.dart';

Future<bool> confirmDeleteTransaction(BuildContext context, int id) =>
    confirmDelete(context, 'İşlem silinsin mi?', 'Bakiye buna göre güncellenir.', '/transactions/$id');

class TransactionForm extends StatefulWidget {
  const TransactionForm({super.key, this.existing});

  /// Doluysa yeni kayıt yerine bu işlem düzenlenir.
  final Map<String, dynamic>? existing;

  @override
  State<TransactionForm> createState() => _TransactionFormState();
}

class _TransactionFormState extends State<TransactionForm> {
  final _form = GlobalKey<FormState>();
  late final _existing = widget.existing;
  late String _type = _existing?['type'] as String? ?? 'expense';
  late final _amount = TextEditingController(
      text: _existing == null ? '' : formatTl(_existing['amount'] as int).replaceAll(' TL', ''));
  late final _note = TextEditingController(text: _existing?['note'] as String?);
  late String _category = _existing?['category'] as String? ?? categories.first;
  late DateTime _date = _existing == null ? DateTime.now() : DateTime.parse(_existing['date'] as String);
  bool _repeat = false;
  int _installments = 1;
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  String get _isoDate => _date.toIso8601String().substring(0, 10);

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final saved = await api(_existing == null ? 'POST' : 'PUT',
          _existing == null ? '/transactions' : '/transactions/${_existing['id']}', {
        'type': _type,
        'amount': parseTl(_amount.text),
        if (_type == 'expense') 'category': _category,
        'date': _isoDate,
        'note': _note.text.trim(),
        if (_existing == null) 'repeat_monthly': _repeat,
        if (_existing == null) 'installments': _installments,
      });
      if (_repeat || _installments > 1) unawaited(syncReminders());
      if (mounted) Navigator.pop(context, saved);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      await showDialog<void>(context: context, builder: (_) => AlertDialog(content: Text(e.message)));
    }
  }

  Future<void> _delete() async {
    if (await confirmDeleteTransaction(context, _existing!['id'] as int) && mounted) {
      Navigator.pop(context, <String, dynamic>{}); // boş sonuç: uyarı yok, liste yenilensin
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(24, 0, 24, 24 + MediaQuery.viewInsetsOf(context).bottom),
        child: Form(
          key: _form,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
            Text(_existing == null ? 'İşlem ekle' : 'İşlemi düzenle', style: Theme.of(context).textTheme.titleLarge),
            if (_existing == null)
              SegmentedButton(
                segments: const [
                  ButtonSegment(value: 'expense', label: Text('Harcama')),
                  ButtonSegment(value: 'income', label: Text('Gelir')),
                ],
                selected: {_type},
                onSelectionChanged: (s) => setState(() {
                  _type = s.first;
                  _installments = 1; // gelir taksitlenemez
                }),
              ),
            TextFormField(
              controller: _amount,
              autofocus: _existing == null,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: Theme.of(context).textTheme.headlineSmall,
              decoration: const InputDecoration(labelText: 'Tutar', suffixText: 'TL'),
              validator: (v) => parseTl(v!) == null ? 'Geçerli bir tutar yazın, örn. 150,50' : null,
            ),
            if (_type == 'expense')
              Wrap(spacing: 8, children: [
                for (final c in categories)
                  ChoiceChip(
                    avatar: CategoryIcon(c),
                    showCheckmark: false,
                    label: Text(c),
                    selected: _category == c,
                    onSelected: (_) => setState(() => _category = c),
                  ),
              ]),
            OutlinedButton.icon(
              icon: const Icon(Icons.calendar_today),
              label: Text('Tarih: ${formatDay(_isoDate)}'),
              onPressed: () async {
                final now = DateTime.now();
                final picked = await showDatePicker(
                    context: context, initialDate: _date, firstDate: DateTime(now.year - 5), lastDate: now);
                if (picked != null && mounted) setState(() => _date = picked);
              },
            ),
            TextFormField(
              controller: _note,
              maxLength: 200,
              decoration: const InputDecoration(labelText: 'Not (isteğe bağlı)', counterText: ''),
            ),
            if (_existing == null && _type == 'expense' && !_repeat)
              DropdownButtonFormField(
                initialValue: _installments,
                decoration: const InputDecoration(
                  labelText: 'Ödeme',
                  helperText: 'Taksitte toplam tutarı yazın, her ay bir taksit eklenir.',
                  helperMaxLines: 2,
                ),
                items: [
                  for (final n in const [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 18, 24, 36])
                    DropdownMenuItem(value: n, child: Text(n == 1 ? 'Tek çekim' : '$n taksit')),
                ],
                onChanged: (v) => setState(() => _installments = v!),
              ),
            if (_existing == null && _installments == 1)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Her ay tekrarla'),
                subtitle: const Text('Geçmiş bir tarih seçerseniz aradaki aylar da eklenir.'),
                value: _repeat,
                onChanged: (v) => setState(() => _repeat = v),
              ),
            FilledButton(onPressed: _busy ? null : _save, child: const Text('Kaydet')),
            if (_existing != null)
              TextButton.icon(
                onPressed: _busy ? null : _delete,
                style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
                icon: const Icon(Icons.delete_outline),
                label: const Text('İşlemi sil'),
              ),
          ]),
        ),
      );
}
