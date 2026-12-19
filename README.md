# Kişisel Finans

Gelir ve giderin elle girildiği, gelecek ayın harcamasını tahmin eden mobil uygulama.
Gerçek banka bağlantısı ve para hareketi yoktur; Bankacılık sekmesi yalnızca gösterim amaçlıdır.

- `backend/`: FastAPI + SQLite sunucusu (`app.py`) ve tahmin modeli (`model.py`)
- `mobile/`: Flutter uygulaması (Android)

## Çalıştırma (PowerShell)

İlk kurulum, `backend` klasöründe:

```powershell
py -3.14 -m venv .venv
.venv\Scripts\python -m pip install -r requirements.txt
.venv\Scripts\python model.py
```

Sunucu, `backend` klasöründe:

```powershell
.venv\Scripts\python -m uvicorn app:app
```

Uygulama, emülatör açıkken `mobile` klasöründe:

```powershell
flutter run
```

Gerçek telefonda sunucuyu `--host 0.0.0.0` ile açın ve uygulamayı
`flutter run --dart-define=API_URL=http://BILGISAYAR_IP:8000` ile çalıştırın. Trafik şifresizdir,
bunu yalnızca güvendiğiniz bir ağda ve deneme verisiyle yapın.

Testler: `backend` içinde `.venv\Scripts\python -m pytest`, `mobile` içinde `flutter test`.

## Tasarım kararları

- Tutarlar kuruş cinsinden tam sayıdır. Bakiye saklanmaz, işlemlerin toplamından hesaplanır;
  bu yüzden rapordaki `wallets` tablosu yoktur. Bakiye eksiye düşebilir.
- Oturumlar için `sessions` tablosu eklenmiştir; anahtarların yalnızca özeti saklanır.
- Düzenli işlemler (`recurring`) aylıktır. Zamanlayıcı yoktur: vadesi gelenler, kullanıcının sunucuya
  yaptığı ilk istekte eklenir. Bütçe sınırları `budgets` tablosundadır, uyarı %80'de başlar;
  Tahmin ekranı da gelecek ayın tahminini bu sınırlarla karşılaştırır.
- Taksitler de `recurring` tablosundadır: `remaining` kalan taksit sayısıdır, bitince kayıt silinir.
  Her taksit kendi ayının harcamasıdır; kuruş farkı ilk taksite eklenir.
  Tahminde geçmiş taksitler (`transactions.installment`) ayrılır, hedef ayın bilinen taksitleri eklenir.
- Ödeme hatırlatmaları telefonda çalışır (`Reminders.kt`), sunucu bildirim göndermez. Uygulama açıldıkça
  yaklaşan 12 ödeme tarihi telefona yazılır; çıkış yapınca silinir.
- Birikim hedefleri (`goals`) yalnızca takip içindir; hedefe eklenen para bakiyeden düşmez.
- Tahmin yalnızca tamamlanmış ayları kullanır. 3 tam aydan az veride ortalama, hiç veri yoksa
  genel varsayılan gösterilir.
- Veri zamana göre bölünür: yöntem doğrulama aylarıyla seçilir, hata ayrı tutulan son 4 ayda ölçülür.
- **Model sentetik veriyle eğitilmiştir.** `model.py` çıktısındaki MAE/RMSE gerçek kullanıcılardaki
  başarıyı göstermez.
