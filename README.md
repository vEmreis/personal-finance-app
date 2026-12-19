# Kişisel Finans

Gelir ve harcamaların elle girildiği, gelecek ayın harcamasını makine öğrenmesiyle tahmin eden
Android uygulaması. Ders projesi olarak geliştirildi.

*Personal finance app for Android: Flutter client, FastAPI + SQLite backend, and a scikit-learn model
that forecasts next month's spending per category. The model is trained on synthetic data.*

| Özet | Aylık | Tahmin | Koyu tema |
|:---:|:---:|:---:|:---:|
| <img src="docs/ozet.png" width="200" alt="Özet ekranı: bakiye, sınır uyarısı ve son işlemler"> | <img src="docs/aylik.png" width="200" alt="Aylık ekranı: kategori dağılımını gösteren halka grafik"> | <img src="docs/tahmin.png" width="200" alt="Tahmin ekranı: son 5 ay ve gelecek ayın tahmini"> | <img src="docs/koyu-tema.png" width="200" alt="Özet ekranı, koyu tema"> |

Ekran görüntülerindeki kişi ve tutarlar örnektir. Uygulama gerçek bir bankaya bağlanmaz ve para hareketi
yapmaz; Bankacılık sekmesi yalnızca gösterim amaçlıdır.

## Özellikler

- **İşlemler:** gelir ve harcama ekleme, düzenleme, silme, arama ve kategoriye göre filtreleme
- **Tekrarlar ve taksitler:** her ay yinelenen işlemler, 36 aya kadar taksit, kalan borç
- **Aylık özet:** kategori dağılımı, önceki ayla karşılaştırma, kategori başına harcama sınırı ve uyarı
- **Tahmin:** gelecek ayın kategori bazında harcaması, bilinen taksitler ve sınırlarla karşılaştırma
- **Birikim hedefleri** ve ödemeden bir gün önce gelen **hatırlatmalar**
- **Hesap:** kayıt, giriş, şifre değiştirme, hesap silme, işlemleri CSV olarak kaydetme

## Mimari

```mermaid
flowchart LR
    A["Flutter uygulaması<br>mobile/lib"] -- "JSON / HTTP" --> B["FastAPI sunucusu<br>backend/app.py"]
    B --> C[("SQLite")]
    B --> D["Tahmin modeli<br>model.joblib"]
    E["Eğitim<br>backend/model.py"] -- "üretir" --> D
    A --> F["Android: bildirim ve dosya<br>Kotlin"]
```

| Klasör | İçerik |
|---|---|
| `backend/app.py` | API, veritabanı tabloları, oturumlar |
| `backend/model.py` | Sentetik veri, eğitim, karşılaştırma, tahmin |
| `mobile/lib/screens/` | Ekranlar |
| `mobile/lib/common.dart`, `charts.dart` | Ortak bileşenler ve grafikler |
| `mobile/android/.../kotlin/` | Hatırlatma bildirimleri ve CSV kaydetme |

## Tahmin modeli

Model, her kategorinin son 3 tam ayına ve hedef ayın mevsimine bakarak o kategorinin harcamasını tahmin eder.
İçinde bulunulan ay yarım olduğu için hesaba katılmaz; eğitim de aynı boşlukla yapılır. Tutarlar kişinin
kendi ortalamasına bölünür, böylece model farklı gelir düzeylerinde kullanılabilir.

Veri zamana göre bölünür: yöntem doğrulama aylarındaki en düşük MAE ile seçilir, hata ise seçimde
kullanılmayan son 4 ayda ölçülür.

| Yöntem | Doğrulama MAE | Test MAE | Test RMSE |
|---|---:|---:|---:|
| Son ay | 1.170 | 1.243 | 1.893 |
| 3 ay ortalaması | 1.077 | 1.139 | 1.747 |
| Ridge | 1.118 | 1.178 | 1.756 |
| **Random Forest (seçilen)** | **905** | **957** | **1.495** |

Değerler TL'dir ve bir kategorinin bir aylık tahminindeki hatayı gösterir. Random Forest'ın test hatası (MAE),
en iyi basit yöntem olan 3 ay ortalamasından yaklaşık %16 düşüktür.

> **Sınırlılık:** Model 200 sanal kullanıcının 36 aylık sentetik verisiyle eğitilmiştir. Mevsim etkisi bu veriye
> elle eklenmiştir ve model de bunu öğrenir. Bu yüzden sonuçlar yöntemleri karşılaştırmak içindir,
> gerçek kullanıcılardaki başarıyı göstermez.

Kullanıcının 3 tam aydan az verisi varsa model yerine aylık ortalaması, hiç tam ayı yoksa genel
varsayılan değerler gösterilir. Ekranda hangisinin kullanıldığı yazar.

## Çalıştırma

Gerekenler: Python 3.14, Flutter 3.47 ve bir Android emülatörü. Komutlar PowerShell içindir.

Sunucunun ilk kurulumu ve modelin eğitimi, `backend` klasöründe:

```powershell
py -3.14 -m venv .venv
.venv\Scripts\python -m pip install -r requirements.txt
.venv\Scripts\python model.py
```

Sunucuyu başlatma, `backend` klasöründe:

```powershell
.venv\Scripts\python -m uvicorn app:app
```

Uygulamayı başlatma, emülatör açıkken `mobile` klasöründe:

```powershell
flutter run
```

Hızlı deneme için kayıt olduktan sonra Profil sekmesinde **Örnek veri yükle**'ye basın; 12 aylık sahte veri eklenir.

<details>
<summary>Gerçek telefonda çalıştırma</summary>

Sunucuyu `--host 0.0.0.0` ile açın ve uygulamayı
`flutter run --dart-define=API_URL=http://BILGISAYAR_IP:8000` ile çalıştırın. Trafik şifresizdir,
bunu yalnızca güvendiğiniz bir ağda ve deneme verisiyle yapın.

</details>

## Testler

`backend` klasöründe:

```powershell
.venv\Scripts\python -m pytest
```

`mobile` klasöründe:

```powershell
flutter test
```

Sunucu testleri bakiye hesabını, kullanıcıların birbirinin verisini görememesini, taksit ve tekrar tarihlerini,
sınır uyarılarını ve tahminin yalnızca tamamlanmış ayları kullanmasını kapsar.

## Tasarım kararları

- **Para:** tutarlar kuruş cinsinden tam sayıdır, böylece yuvarlama hatası birikmez. Bakiye saklanmaz,
  işlemlerin toplamından hesaplanır ve eksiye düşebilir.
- **Güvenlik:** şifreler scrypt ile özetlenir. Oturum anahtarlarının sunucuda yalnızca özeti, telefonda ise
  kendisi güvenli depolamada tutulur.
- **Tekrarlar:** zamanlayıcı yoktur; vadesi gelen işlemler, kullanıcının sunucuya yaptığı ilk istekte eklenir.
- **Taksitler:** her taksit kendi ayının harcamasıdır, kuruş farkı ilk taksite eklenir. Tahminde geçmiş taksitler
  ayrılır ve hedef ayda ödenecek taksitler ayrıca eklenir; böylece biten bir taksit tahmini şişirmez.
- **Sınırlar:** uyarı sınırın %80'inde başlar.
- **Hatırlatmalar:** telefonda çalışır, sunucu bildirim göndermez. Uygulama açıldıkça yaklaşan 12 ödeme tarihi
  telefona yazılır, çıkış yapınca silinir.
- **Birikim hedefleri:** yalnızca takip içindir, hedefe eklenen para bakiyeden düşmez.
