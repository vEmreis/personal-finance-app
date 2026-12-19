import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'reminders.dart';

void showMessage(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

const _months = [
  'Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', //
  'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık',
];

String formatDay(String isoDate) => isoDate.split('-').reversed.join('.');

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
                Text('${snapshot.error}'),
                const SizedBox(height: 12),
                FilledButton(onPressed: _reload, child: const Text('Tekrar dene')),
              ]),
            );
          }
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          return widget.builder(snapshot.data as Map<String, dynamic>, _reload);
        },
      );
}

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _register = false;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      await signIn(_register ? '/register' : '/login', {
        'email': _email.text,
        'password': _password.text,
        if (_register) 'full_name': _name.text,
      });
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Form(
                key: _form,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
                  Text('Kişisel Finans',
                      textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium),
                  if (_register)
                    TextFormField(
                      controller: _name,
                      decoration: const InputDecoration(labelText: 'Ad soyad', border: OutlineInputBorder()),
                      validator: (v) => v!.trim().isEmpty ? 'Adınızı yazın' : null,
                    ),
                  TextFormField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'E-posta', border: OutlineInputBorder()),
                    validator: (v) => v!.contains('@') ? null : 'Geçerli bir e-posta yazın',
                  ),
                  TextFormField(
                    controller: _password,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'Şifre', border: OutlineInputBorder()),
                    validator: (v) => _register && v!.length < 8 ? 'En az 8 karakter' : null,
                  ),
                  FilledButton(onPressed: _busy ? null : _submit, child: Text(_register ? 'Kayıt ol' : 'Giriş yap')),
                  TextButton(
                    onPressed: _busy ? null : () => setState(() => _register = !_register),
                    child: Text(_register ? 'Hesabım var, giriş yap' : 'Hesabım yok, kayıt ol'),
                  ),
                ]),
              ),
            ),
          ),
        ),
      );
}

class SummaryScreen extends StatefulWidget {
  const SummaryScreen({super.key});

  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends State<SummaryScreen> {
  static const _all = 'Tümü';
  static const _income = 'Para yükleme';
  final _search = TextEditingController();
  String _filter = _all;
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

  Future<void> _openForm(BuildContext context, String type, Future<void> Function() reload,
      [Map<String, dynamic>? existing]) async {
    final saved = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => TransactionForm(type: type, existing: existing),
    );
    if (saved == null) return;
    if (saved['warning'] != null && context.mounted) showMessage(context, saved['warning'] as String);
    await reload();
  }

  Future<void> _delete(BuildContext context, int id, Future<void> Function() reload) async {
    if (await confirmDelete(context, 'İşlem silinsin mi?', 'Bakiye buna göre güncellenir.', '/transactions/$id')) {
      await reload();
    }
  }

  @override
  Widget build(BuildContext context) => Loader(
        path: Uri(path: '/transactions', queryParameters: {
          'q': _search.text,
          if (_filter == _income) 'type': 'income' else if (_filter != _all) 'category': _filter,
        }).toString(),
        builder: (data, reload) {
          final items = data['items'] as List;
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView.builder(
              itemCount: items.isEmpty ? 2 : items.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
                      const Text('Bakiye'),
                      Text(formatTl(data['balance'] as int), style: Theme.of(context).textTheme.headlineLarge),
                      Wrap(spacing: 12, children: [
                        FilledButton.icon(
                          onPressed: () => _openForm(context, 'expense', reload),
                          icon: const Icon(Icons.remove),
                          label: const Text('Harcama ekle'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: () => _openForm(context, 'income', reload),
                          icon: const Icon(Icons.add),
                          label: const Text('Para yükle'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => Navigator.push(
                              context, MaterialPageRoute<void>(builder: (_) => const GoalsScreen())),
                          icon: const Icon(Icons.flag_outlined),
                          label: const Text('Birikim hedefleri'),
                        ),
                      ]),
                      const SizedBox(height: 4),
                      Text('Son işlemler', style: Theme.of(context).textTheme.titleMedium),
                      Row(spacing: 12, children: [
                        Expanded(
                          child: TextField(
                            controller: _search,
                            onChanged: _searchSoon,
                            textInputAction: TextInputAction.search,
                            decoration: const InputDecoration(labelText: 'Ara', border: OutlineInputBorder()),
                          ),
                        ),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: _filter,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Filtre', border: OutlineInputBorder()),
                            items: [
                              for (final f in const [_all, _income, ...categories])
                                DropdownMenuItem(value: f, child: Text(f, overflow: TextOverflow.ellipsis)),
                            ],
                            onChanged: (f) => setState(() => _filter = f!),
                          ),
                        ),
                      ]),
                    ]),
                  );
                }
                if (items.isEmpty) {
                  final searching = _search.text.trim().isNotEmpty || _filter != _all;
                  return Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(searching ? 'Aramaya uyan işlem yok.' : 'Henüz işlem yok.'),
                  );
                }
                final t = items[i - 1] as Map<String, dynamic>;
                final income = t['type'] == 'income';
                final note = t['note'] as String;
                final day = formatDay(t['date'] as String);
                return ListTile(
                  onTap: () => _openForm(context, t['type'] as String, reload, t),
                  title: Text(income ? _income : t['category'] as String),
                  subtitle: Text(note.isEmpty ? day : '$day · $note'),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text('${income ? '+' : '-'}${formatTl(t['amount'] as int)}'),
                    IconButton(
                      tooltip: 'Sil',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _delete(context, t['id'] as int, reload),
                    ),
                  ]),
                );
              },
            ),
          );
        },
      );
}

class TransactionForm extends StatefulWidget {
  const TransactionForm({super.key, required this.type, this.existing});
  final String type;

  /// Doluysa yeni kayıt yerine bu işlem düzenlenir.
  final Map<String, dynamic>? existing;

  @override
  State<TransactionForm> createState() => _TransactionFormState();
}

class _TransactionFormState extends State<TransactionForm> {
  final _form = GlobalKey<FormState>();
  late final _existing = widget.existing;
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
        'type': widget.type,
        'amount': parseTl(_amount.text),
        if (widget.type == 'expense') 'category': _category,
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

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(24, 24, 24, 24 + MediaQuery.viewInsetsOf(context).bottom),
        child: Form(
          key: _form,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
            Text(
                _existing != null ? 'İşlemi düzenle' : (widget.type == 'income' ? 'Para yükle' : 'Harcama ekle'),
                style: Theme.of(context).textTheme.titleLarge),
            TextFormField(
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Tutar', suffixText: 'TL', border: OutlineInputBorder()),
              validator: (v) => parseTl(v!) == null ? 'Geçerli bir tutar yazın, örn. 150,50' : null,
            ),
            if (widget.type == 'expense')
              DropdownButtonFormField(
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'Kategori', border: OutlineInputBorder()),
                items: [for (final c in categories) DropdownMenuItem(value: c, child: Text(c))],
                onChanged: (v) => _category = v!,
              ),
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
              decoration: const InputDecoration(labelText: 'Not (isteğe bağlı)', border: OutlineInputBorder()),
            ),
            if (_existing == null && widget.type == 'expense' && !_repeat)
              DropdownButtonFormField(
                initialValue: _installments,
                decoration: const InputDecoration(
                  labelText: 'Ödeme',
                  helperText: 'Taksitte toplam tutarı yazın, her ay bir taksit eklenir.',
                  helperMaxLines: 2,
                  border: OutlineInputBorder(),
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
          ]),
        ),
      );
}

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
          child: Text('${_months[_month.month - 1]} ${_month.year}',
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
    final colors = Theme.of(context).colorScheme;
    Widget line(String label, int amount) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(label), Text(formatTl(amount))]),
        );
    return RefreshIndicator(
      onRefresh: reload,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        line('Gelir', income),
        line('Harcama', expense),
        line('Kalan', income - expense),
        line('Önceki ayın toplam harcaması', data['previous_expense'] as int),
        const SizedBox(height: 16),
        Text('Kategoriler', style: Theme.of(context).textTheme.titleMedium),
        const Text('Aylık sınır koymak için kategoriye dokunun.'),
        const SizedBox(height: 8),
        for (final row in data['categories'] as List)
          Builder(builder: (_) {
            final spent = row['spent'] as int;
            final budget = row['budget'] as int?;
            final warning = row['warning'] as String?;
            // Sınır yoksa çubuk, ayın toplam harcamasındaki payı gösterir.
            final whole = budget ?? expense;
            return ListTile(
              contentPadding: EdgeInsets.zero,
              onTap: () => _editBudget(row as Map<String, dynamic>, reload),
              title: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text(row['category'] as String),
                Text(formatTl(spent)),
              ]),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
                ExcludeSemantics(
                  child: LinearProgressIndicator(
                    value: whole == 0 ? 0 : (spent / whole).clamp(0, 1).toDouble(),
                    minHeight: 12,
                    borderRadius: BorderRadius.circular(6),
                    color: warning == null ? null : colors.error,
                  ),
                ),
                Text(budget == null ? 'Sınır yok' : 'Sınır: ${formatTl(budget)}'),
                if (warning != null) Text(warning, style: TextStyle(color: colors.error)),
              ]),
            );
          }),
      ]),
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
                Text(items.isEmpty ? 'Henüz hedef yok.' : 'Para eklemek veya çıkarmak için hedefe dokunun.'),
                const Text('Hedefe eklenen para bakiyenizden düşmez.'),
                const SizedBox(height: 8),
                for (final g in items)
                  Builder(builder: (_) {
                    final target = g['target'] as int;
                    final saved = g['saved'] as int;
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      onTap: () => _openDialog(context, reload, g as Map<String, dynamic>),
                      title: Text(g['name'] as String),
                      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
                        ExcludeSemantics(
                          child: LinearProgressIndicator(
                            value: (saved / target).clamp(0, 1).toDouble(),
                            minHeight: 12,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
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

class PredictionScreen extends StatelessWidget {
  const PredictionScreen({super.key});

  Future<void> _useAsBudget(BuildContext context, String category, int amount, Future<void> Function() reload) async {
    try {
      await api('PUT', '/budgets/${Uri.encodeComponent(category)}', {'amount': amount});
      if (context.mounted) showMessage(context, '$category için aylık sınır: ${formatTl(amount)}');
      await reload();
    } on ApiException catch (e) {
      if (context.mounted) showMessage(context, e.message);
    }
  }

  Widget _budgetLine(BuildContext context, Map<String, dynamic> row, Future<void> Function() reload) {
    final amount = row['amount'] as int;
    final budget = row['budget'] as int?;
    if (budget == null) {
      // Sunucuda 0, sınırı kaldırmak demektir; 0 tahmin sınır yapılamaz.
      if (amount == 0) return const Text('Sınır yok');
      return TextButton(
        onPressed: () => _useAsBudget(context, row['category'] as String, amount, reload),
        child: const Text('Tahmini aylık sınır yap'),
      );
    }
    final over = amount - budget;
    return over > 0
        ? Text('Sınır: ${formatTl(budget)}, ${formatTl(over)} aşabilirsiniz',
            style: TextStyle(color: Theme.of(context).colorScheme.error))
        : Text('Sınır: ${formatTl(budget)}, tahmin sınırın içinde');
  }

  @override
  Widget build(BuildContext context) => Loader(
        path: '/predict',
        builder: (data, reload) {
          final [year, month] = (data['target_month'] as String).split('-');
          final rows = data['categories'] as List;
          final highest = rows.map((r) => r['amount'] as int).reduce((a, b) => a > b ? a : b);
          final text = Theme.of(context).textTheme;
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.all(16), children: [
              Text('${_months[int.parse(month) - 1]} $year için beklenen harcama'),
              Text('≈ ${formatTl(data['total'] as int)}', style: text.headlineLarge),
              const SizedBox(height: 8),
              Text(switch (data['method']) {
                'model' => 'Tamamlanmış son 3 ayınıza göre hesaplandı (${data['model']}).',
                'average' => 'Kaba tahmin: 3 aydan az veriniz olduğu için aylık ortalamanız gösteriliyor.',
                _ => 'Kaba tahmin: tamamlanmış ayınız olmadığı için genel varsayılan değerler gösteriliyor.',
              }),
              const Text('İçinde bulunduğunuz ay, bitene kadar hesaba katılmaz.'),
              if (data['installments'] != 0)
                Text('Bu tutarın ${formatTl(data['installments'] as int)} kadarı o ay ödenecek taksitlerinizdir.'),
              const SizedBox(height: 24),
              for (final r in rows) ...[
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Text(r['category'] as String),
                  Text(formatTl(r['amount'] as int)),
                ]),
                const SizedBox(height: 6),
                ExcludeSemantics(
                  child: LinearProgressIndicator(
                    value: highest == 0 ? 0 : (r['amount'] as int) / highest,
                    minHeight: 12,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _budgetLine(context, r as Map<String, dynamic>, reload),
                ),
                const SizedBox(height: 16),
              ],
            ]),
          );
        },
      );
}

class BankScreen extends StatelessWidget {
  const BankScreen({super.key});

  static const _iban = 'TR00 0000 0000 0000 0000 0000 00';

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Align(alignment: Alignment.centerLeft, child: Chip(label: Text('Demo modu: gerçek banka bağlantısı yok'))),
      const SizedBox(height: 12),
      Card(
        color: colors.primary,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: colors.onPrimary, fontSize: 16),
            child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Örnek Kart'),
              SizedBox(height: 40),
              Text('•••• •••• •••• 0000', style: TextStyle(fontSize: 22)),
              SizedBox(height: 12),
              Text('Son kullanma 00/00'),
            ]),
          ),
        ),
      ),
      ListTile(
        title: const Text('Örnek IBAN'),
        subtitle: const Text(_iban),
        trailing: IconButton(
          tooltip: 'IBAN kopyala',
          icon: const Icon(Icons.copy),
          onPressed: () async {
            await Clipboard.setData(const ClipboardData(text: _iban));
            if (context.mounted) showMessage(context, 'Örnek IBAN kopyalandı');
          },
        ),
      ),
      for (final label in const ['Para gönder', 'Para iste', 'Fatura öde'])
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: FilledButton.tonal(onPressed: null, child: Text('$label · Yakında')),
        ),
    ]);
  }
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool _busy = false;
  bool _reminders = false;

  @override
  void initState() {
    super.initState();
    remindersOn().then((on) {
      if (mounted) setState(() => _reminders = on);
    });
  }

  Future<void> _toggleReminders(bool on) async {
    final done = await setRemindersOn(on);
    if (!mounted) return;
    if (done) {
      setState(() => _reminders = on);
    } else {
      showMessage(context, 'Bildirim izni yok. Telefon ayarlarından Finans bildirimlerini açın.');
    }
  }

  Future<void> _loadDemo() async {
    setState(() => _busy = true);
    String message;
    try {
      await api('POST', '/demo-data');
      message = '12 aylık örnek veri yüklendi';
    } on ApiException catch (e) {
      message = e.message;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    showMessage(context, message);
  }

  Future<void> _changePassword() async {
    final done = await showDialog<bool>(context: context, builder: (_) => const PasswordDialog(deleteAccount: false));
    if (done == true && mounted) showMessage(context, 'Şifreniz değiştirildi');
  }

  Future<void> _deleteAccount() async {
    final done = await showDialog<bool>(context: context, builder: (_) => const PasswordDialog(deleteAccount: true));
    if (done == true) await signOut();
  }

  Future<void> _export() async {
    setState(() => _busy = true);
    String? message;
    try {
      final data = await api('GET', '/export');
      final day = DateTime.now().toIso8601String().substring(0, 10);
      final saved = await const MethodChannel('finans/files')
          .invokeMethod<bool>('saveCsv', {'name': 'finans-$day.csv', 'text': data['csv']});
      if (saved == true) message = 'İşlemler kaydedildi';
    } on ApiException catch (e) {
      message = e.message;
    } on PlatformException catch (_) {
      message = 'Dosya kaydedilemedi';
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (message != null) showMessage(context, message);
  }

  @override
  Widget build(BuildContext context) => Loader(
        path: '/me',
        builder: (data, _) => ListView(padding: const EdgeInsets.all(16), children: [
          ListTile(
            leading: const Icon(Icons.person),
            title: Text(data['full_name'] as String),
            subtitle: Text(data['email'] as String),
          ),
          const SizedBox(height: 16),
          FilledButton.tonal(onPressed: _busy ? null : _loadDemo, child: const Text('Örnek veri yükle')),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('12 aylık sahte gelir ve harcama ekler. Yalnızca hiç işlemi olmayan hesapta çalışır.'),
          ),
          const SizedBox(height: 8),
          Text('Düzenli işlemler ve taksitler', style: Theme.of(context).textTheme.titleMedium),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Ödeme hatırlatmaları'),
            subtitle: const Text('Ödemeden bir gün önce, saat 09:00 civarında bildirim gelir.'),
            value: _reminders,
            onChanged: _toggleReminders,
          ),
          Loader(
            path: '/recurring',
            builder: (data, reload) {
              final items = data['items'] as List;
              if (items.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('Yok. İşlem eklerken "Her ay tekrarla" veya taksit seçebilirsiniz.'),
                );
              }
              final debt = items.fold(0, (sum, r) => sum + (r['amount'] as int) * (r['remaining'] as int? ?? 0));
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (debt > 0) Text('Kalan taksit borcu: ${formatTl(debt)}'),
                for (final r in items)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${r['category'] ?? 'Para yükleme'} · ${formatTl(r['amount'] as int)}'),
                    subtitle: Text('Sonraki: ${formatDay(r['next_date'] as String)}'
                        '${r['remaining'] == null ? '' : ' · ${r['remaining']} taksit kaldı'}'
                        '${r['note'] == '' ? '' : ' · ${r['note']}'}'),
                    trailing: IconButton(
                      tooltip: 'Tekrarı sil',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        if (await confirmDelete(context, 'Tekrar silinsin mi?',
                            'Daha önce eklenen işlemler kalır, yenileri eklenmez.', '/recurring/${r['id']}')) {
                          unawaited(syncReminders());
                          await reload();
                        }
                      },
                    ),
                  ),
              ]);
            },
          ),
          const SizedBox(height: 16),
          OutlinedButton(onPressed: _busy ? null : _export, child: const Text('İşlemleri CSV olarak kaydet')),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _changePassword, child: const Text('Şifre değiştir')),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: signOut, child: const Text('Çıkış yap')),
          const SizedBox(height: 24),
          TextButton(
            onPressed: _deleteAccount,
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            child: const Text('Hesabımı sil'),
          ),
        ]),
      );
}

/// Şifre değiştirir veya şifre onayıyla hesabı siler; başarılıysa true döner.
class PasswordDialog extends StatefulWidget {
  const PasswordDialog({super.key, required this.deleteAccount});
  final bool deleteAccount;

  @override
  State<PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<PasswordDialog> {
  final _current = TextEditingController();
  final _new = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!widget.deleteAccount && _new.text.length < 8) {
      setState(() => _error = 'Yeni şifre en az 8 karakter olmalı');
      return;
    }
    setState(() => _busy = true);
    try {
      if (widget.deleteAccount) {
        await api('POST', '/me/delete', {'password': _current.text});
      } else {
        await api('PUT', '/me/password', {'password': _current.text, 'new_password': _new.text});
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
    final error = Theme.of(context).colorScheme.error;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.deleteAccount ? 'Hesabınız silinsin mi?' : 'Şifre değiştir'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
        if (widget.deleteAccount)
          const Text('Tüm işlemleriniz, sınırlarınız ve hedefleriniz kalıcı olarak silinir. Bu geri alınamaz.'),
        TextField(
          controller: _current,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Mevcut şifre'),
        ),
        if (!widget.deleteAccount)
          TextField(
            controller: _new,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Yeni şifre (en az 8 karakter)'),
          ),
        if (_error != null) Text(_error!, style: TextStyle(color: error)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
        TextButton(
          onPressed: _busy ? null : _submit,
          style: widget.deleteAccount ? TextButton.styleFrom(foregroundColor: error) : null,
          child: Text(widget.deleteAccount ? 'Kalıcı olarak sil' : 'Değiştir'),
        ),
      ],
    );
  }
}
