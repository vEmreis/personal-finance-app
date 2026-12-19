"""Harcama tahmini. Eğitmek için: python model.py"""
from pathlib import Path

import joblib
import numpy as np
from sklearn.ensemble import RandomForestRegressor
from sklearn.linear_model import Ridge

CATEGORIES = ["Market", "Fatura", "Ulaşım", "Yeme-İçme", "Eğlence", "Diğer"]
MODEL_PATH = Path(__file__).with_name("model.joblib")
WINDOW = 3
# Gelecek ay (t) tahmin edilirken içinde bulunulan ay (t-1) yarım olduğu için
# son tam ay t-2'dir. Eğitim de aynı boşlukla yapılır.
GAP = 2


def synth(rng, n_users, first_month, n_months):
    """Sentetik aylık harcama (kuruş): kullanıcı x kategori x ay. first_month: 0 = Ocak."""
    base = np.array([600_000, 250_000, 180_000, 300_000, 150_000, 200_000])
    base = base * rng.lognormal(0, 0.4, (n_users, 1)) * rng.lognormal(0, 0.3, (n_users, 6))
    month = (first_month + np.arange(n_months)) % 12
    season = np.ones((6, n_months))
    season[1] += 0.35 * np.cos(2 * np.pi * month / 12)  # fatura kışın artar
    season[4] -= 0.30 * np.cos(2 * np.pi * month / 12)  # eğlence yazın artar
    growth = 1.015 ** np.arange(n_months)
    noise = rng.lognormal(0, 0.2, (n_users, 6, n_months))
    return np.rint(base[:, :, None] * season * growth * noise).astype(int)


def make_x(window, month, category):
    """Tutarlar kendi ortalamasına bölünür; böylece model her gelir düzeyinde çalışır."""
    mean = window.mean(axis=1, keepdims=True)
    ratios = np.divide(window, mean, out=np.zeros(window.shape), where=mean > 0)
    angle = 2 * np.pi * month / 12
    return np.column_stack([ratios, np.sin(angle), np.cos(angle), np.eye(6)[category]])


def make_rows(data, first_month, targets):
    users, cats, _ = data.shape
    category = np.tile(np.arange(cats), users)
    windows, months, ys = [], [], []
    for t in targets:
        end = t - GAP + 1
        windows.append(data[:, :, end - WINDOW:end].reshape(-1, WINDOW))
        months.append(np.full(users * cats, (first_month + t) % 12))
        ys.append(data[:, :, t].reshape(-1))
    return np.concatenate(windows), np.concatenate(months), np.tile(category, len(targets)), np.concatenate(ys)


def run(name, model, window, month, category):
    if name == "Son ay":
        return window[:, -1].astype(float)
    mean = window.mean(axis=1)
    if name == "3 ay ortalaması":
        return mean
    return np.maximum(model.predict(make_x(window, month, category)) * mean, 0)


def train():
    rng = np.random.default_rng(42)
    data = synth(rng, 200, 0, 36)
    train_t, val_t, test_t = range(4, 28), range(28, 32), range(32, 36)  # zamana göre bölme

    def fit(model, targets):
        window, month, category, y = make_rows(data, 0, targets)
        return model.fit(make_x(window, month, category), y / window.mean(axis=1))

    def errors(name, model, targets):
        window, month, category, y = make_rows(data, 0, targets)
        diff = run(name, model, window, month, category) - y
        return {"mae": np.abs(diff).mean() / 100, "rmse": np.sqrt((diff**2).mean()) / 100}

    models = {
        "Son ay": None,
        "3 ay ortalaması": None,
        "Ridge": Ridge(),
        "Random Forest": RandomForestRegressor(200, min_samples_leaf=20, random_state=42, n_jobs=-1),
    }
    val = {}
    for name, model in models.items():
        if model is not None:
            fit(model, train_t)
        val[name] = errors(name, model, val_t)
    best = min(val, key=lambda n: val[n]["mae"])  # seçim doğrulama aylarıyla

    test = {}
    for name, model in models.items():  # rapor hiç kullanılmamış son aylarla
        if model is not None:
            fit(model, range(4, 32))
        test[name] = errors(name, model, test_t)
    return {
        "name": best,
        "model": models[best],
        "defaults": np.median(data[:, :, -1], axis=0),
        "validation": val,
        "test": test,
    }


def estimate(bundle, history, target_month):
    """history: kategori x tamamlanmış ay (kuruş). target_month: 0 = Ocak."""
    n = history.shape[1]
    if n == 0:
        return bundle["defaults"].round().astype(int).tolist(), "default"
    if n < WINDOW:
        return history.mean(axis=1).round().astype(int).tolist(), "average"
    out = run(bundle["name"], bundle["model"], history[:, -WINDOW:], np.full(6, target_month), np.arange(6))
    return out.round().astype(int).tolist(), "model"


if __name__ == "__main__":
    bundle = train()
    joblib.dump(bundle, MODEL_PATH)
    print(f"{'Yöntem':<18}{'Doğr. MAE':>11}{'Test MAE':>11}{'Test RMSE':>11}  (TL, kategori başına aylık)")
    for name in bundle["test"]:
        t = bundle["test"][name]
        print(f"{name:<18}{bundle['validation'][name]['mae']:>11.0f}{t['mae']:>11.0f}{t['rmse']:>11.0f}")
    print("Seçilen:", bundle["name"])
