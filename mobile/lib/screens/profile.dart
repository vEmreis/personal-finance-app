import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../common.dart';
import '../reminders.dart';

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

  Widget _action(IconData icon, String title, VoidCallback? onTap, {String? subtitle, Color? color}) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon),
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle),
        iconColor: color,
        textColor: color,
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) => Loader(
        path: '/me',
        builder: (data, _) => ListView(padding: const EdgeInsets.all(16), children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(
              backgroundColor: brandColor,
              foregroundColor: Colors.white,
              child: Text((data['full_name'] as String).characters.first),
            ),
            title: Text(data['full_name'] as String),
            subtitle: Text(data['email'] as String),
          ),
          const SectionTitle('Düzenli işlemler ve taksitler'),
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
                    leading: CategoryIcon(r['category'] as String?),
                    title: Text('${r['category'] ?? incomeLabel} · ${formatTl(r['amount'] as int)}'),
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
          const SectionTitle('Veriler'),
          _action(Icons.auto_awesome_outlined, 'Örnek veri yükle', _busy ? null : _loadDemo,
              subtitle: '12 aylık sahte gelir ve harcama ekler. Yalnızca hiç işlemi olmayan hesapta çalışır.'),
          _action(Icons.download_outlined, 'İşlemleri CSV olarak kaydet', _busy ? null : _export),
          const SectionTitle('Hesap'),
          _action(Icons.lock_outline, 'Şifre değiştir', _changePassword),
          _action(Icons.logout, 'Çıkış yap', signOut),
          _action(Icons.delete_outline, 'Hesabımı sil', _deleteAccount, color: Theme.of(context).colorScheme.error),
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
