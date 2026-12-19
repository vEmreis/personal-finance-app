import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../common.dart';

class BankScreen extends StatelessWidget {
  const BankScreen({super.key});

  static const _iban = 'TR00 0000 0000 0000 0000 0000 00';

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Align(alignment: Alignment.centerLeft, child: Chip(label: Text('Demo modu: gerçek banka bağlantısı yok'))),
      const SizedBox(height: 12),
      Card(
        color: brandColor,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: Colors.white, fontSize: 16),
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
