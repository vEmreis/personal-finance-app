import 'package:flutter/material.dart';

import '../api.dart';
import '../charts.dart';
import '../common.dart';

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
        style: TextButton.styleFrom(padding: EdgeInsets.zero),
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
          final text = Theme.of(context).textTheme;
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.all(16), children: [
              Text('${months[int.parse(month) - 1]} $year için beklenen harcama'),
              Text('≈ ${formatTl(data['total'] as int)}', style: text.headlineLarge),
              const SizedBox(height: 20),
              ForecastChart(
                history: data['history'] as List,
                targetMonth: data['target_month'] as String,
                forecast: data['total'] as int,
              ),
              const SizedBox(height: 16),
              Text(switch (data['method']) {
                'model' => 'Tamamlanmış son 3 ayınıza göre hesaplandı (${data['model']}).',
                'average' => 'Kaba tahmin: 3 aydan az veriniz olduğu için aylık ortalamanız gösteriliyor.',
                _ => 'Kaba tahmin: tamamlanmış ayınız olmadığı için genel varsayılan değerler gösteriliyor.',
              }),
              const Text('İçinde bulunduğunuz ay, bitene kadar hesaba katılmaz.'),
              if (data['installments'] != 0)
                Text('Bu tutarın ${formatTl(data['installments'] as int)} kadarı o ay ödenecek taksitlerinizdir.'),
              const SectionTitle('Kategoriler'),
              for (final r in rows)
                CategoryRow(
                  category: r['category'] as String,
                  amount: r['amount'] as int,
                  details: [_budgetLine(context, r as Map<String, dynamic>, reload)],
                ),
            ]),
          );
        },
      );
}
