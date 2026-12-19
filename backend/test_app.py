import os
import tempfile
from datetime import date, timedelta

os.environ["FINANS_DB"] = os.path.join(tempfile.mkdtemp(), "test.db")

import numpy as np
import pytest
from fastapi.testclient import TestClient

import app as server
from model import make_rows

client = TestClient(server.app)
counter = iter(range(1000))


@pytest.fixture
def auth():
    r = client.post("/register", json={"email": f"u{next(counter)}@example.com", "password": "deneme-123", "full_name": "Test"})
    assert r.status_code == 201
    return {"Authorization": "Bearer " + r.json()["token"]}


def add(auth, type, amount, day=None, category=None):
    day = day or date.today()
    return client.post("/transactions", headers=auth, json={"type": type, "amount": amount, "category": category, "date": day.isoformat()})


def months_ago(n):
    i = server.month_index(date.today()) - n
    return date(i // 12, i % 12 + 1, 1)


def predict(auth):
    return client.get("/predict", headers=auth).json()


def test_login_logout():
    body = {"email": "Ali@Example.com", "password": "deneme-123", "full_name": "Ali"}
    assert client.post("/register", json=body).status_code == 201
    assert client.post("/register", json=body | {"email": "ali@example.com"}).status_code == 409
    assert client.post("/login", json={"email": "ali@example.com", "password": "yanlis"}).status_code == 401
    token = client.post("/login", json={"email": "ali@example.com", "password": "deneme-123"}).json()["token"]
    h = {"Authorization": "Bearer " + token}
    assert client.get("/me", headers=h).status_code == 200
    client.post("/logout", headers=h)
    assert client.get("/me", headers=h).status_code == 401
    assert client.get("/predict").status_code == 401


def test_balance_follows_transactions_and_may_be_negative(auth):
    add(auth, "income", 10_000)
    add(auth, "expense", 15_050, category="Market")
    data = client.get("/transactions", headers=auth).json()
    assert data["balance"] == -5_050
    assert (data["month"]["income"], data["month"]["expense"]) == (10_000, 15_050)
    client.delete(f"/transactions/{data['items'][0]['id']}", headers=auth)
    assert client.get("/transactions", headers=auth).json()["balance"] == 10_000


def test_users_are_isolated(auth):
    add(auth, "income", 10_000)
    item = client.get("/transactions", headers=auth).json()["items"][0]
    token = client.post("/register", json={"email": "other@example.com", "password": "deneme-123", "full_name": "B"}).json()["token"]
    other = {"Authorization": "Bearer " + token}
    assert client.get("/transactions", headers=other).json()["items"] == []
    assert client.delete(f"/transactions/{item['id']}", headers=other).status_code == 404


def test_search_and_filter(auth):
    for type, category, note in [("expense", "Market", "IŞIK ampul %5"), ("expense", "Fatura", "İnternet"), ("income", None, "Maaş")]:
        body = {"type": type, "amount": 100, "category": category, "date": date.today().isoformat(), "note": note}
        client.post("/transactions", headers=auth, json=body)

    def found(**params):
        data = client.get("/transactions", headers=auth, params=params).json()
        assert data["balance"] == -100  # bakiye filtreden etkilenmez
        return [i["note"] for i in data["items"]]

    assert len(found()) == 3
    assert found(q=" ışık ") == ["IŞIK ampul %5"]
    assert found(q="internet") == found(q="FATURA") == found(category="Fatura") == ["İnternet"]
    assert found(q="%") == ["IŞIK ampul %5"]  # % joker değil, düz karakterdir
    assert found(type="income") == found(q="yükleme") == ["Maaş"]
    assert found(q="maaş", category="Market") == []


def test_rejects_bad_input(auth):
    assert add(auth, "expense", 100, category="Kumar").status_code == 422
    assert add(auth, "income", 0).status_code == 422
    assert add(auth, "income", 100, day=date.today() + timedelta(days=1)).status_code == 422


def test_demo_data_only_once(auth):
    assert client.post("/demo-data", headers=auth).status_code == 201
    before = client.get("/transactions", headers=auth).json()["balance"]
    assert client.post("/demo-data", headers=auth).status_code == 409
    assert client.get("/transactions", headers=auth).json()["balance"] == before
    p = predict(auth)
    assert p["method"] == "model" and p["total"] > 0


def test_prediction_uses_only_finished_months(auth):
    assert predict(auth)["method"] == "default"
    assert predict(auth)["history"] == []
    add(auth, "expense", 99_999, category="Market")
    assert predict(auth)["method"] == "default"  # içinde bulunulan ay sayılmaz
    add(auth, "expense", 10_000, months_ago(2), "Market")
    add(auth, "expense", 30_000, months_ago(1), "Market")
    p = predict(auth)
    assert (p["method"], p["total"]) == ("average", 20_000)
    client.put("/budgets/Market", headers=auth, json={"amount": 15_000})
    assert [c["budget"] for c in predict(auth)["categories"]] == [15_000] + [None] * 5
    add(auth, "expense", 20_000, months_ago(3), "Market")
    p = predict(auth)
    assert p["method"] == "model"
    assert 10_000 < p["total"] < 40_000
    db = server.connect()
    uid = db.execute("SELECT MAX(id) FROM users").fetchone()[0]
    assert db.execute("SELECT SUM(predicted_amount) FROM predictions WHERE user_id = ?", (uid,)).fetchone()[0] == p["total"]
    db.close()


def test_training_rows_skip_the_unfinished_month():
    data = np.arange(10).reshape(1, 1, 10)
    window, month, _, y = make_rows(data, 0, [6])
    assert window.tolist() == [[2, 3, 4]] and month.tolist() == [6] and y.tolist() == [6]


def test_edit_transaction(auth):
    add(auth, "expense", 5_000, category="Market")
    url = f"/transactions/{client.get('/transactions', headers=auth).json()['items'][0]['id']}"
    body = {"type": "expense", "amount": 7_000, "category": "Fatura", "date": date.today().isoformat(), "note": "x"}
    assert client.put(url, headers=auth, json=body).status_code == 200
    data = client.get("/transactions", headers=auth).json()
    assert data["balance"] == -7_000 and data["items"][0]["category"] == "Fatura"
    token = client.post("/register", json={"email": "edit@example.com", "password": "deneme-123", "full_name": "B"}).json()["token"]
    assert client.put(url, headers={"Authorization": "Bearer " + token}, json=body).status_code == 404


def test_next_month_keeps_the_chosen_day():
    feb = server.next_month(date(2027, 1, 31), 31)
    assert feb == date(2027, 2, 28)
    assert server.next_month(feb, 31) == date(2027, 3, 31)
    assert server.next_month(date(2026, 12, 5), 5) == date(2027, 1, 5)


def test_recurring_fills_missed_months_once_and_can_stop(auth):
    body = {"type": "expense", "amount": 1_000, "category": "Fatura", "date": months_ago(3).isoformat(), "repeat_monthly": True}
    assert client.post("/transactions", headers=auth, json=body).status_code == 201
    for _ in range(2):
        items = client.get("/transactions", headers=auth).json()["items"]
        assert [i["date"] for i in items] == [months_ago(n).isoformat() for n in range(4)]
    rule = client.get("/recurring", headers=auth).json()["items"][0]
    assert rule["next_date"] == months_ago(-1).isoformat()
    assert client.delete(f"/recurring/{rule['id']}", headers=auth).status_code == 204
    assert client.get("/recurring", headers=auth).json()["items"] == []
    assert len(client.get("/transactions", headers=auth).json()["items"]) == 4


def test_budget_warning_limits_and_summary(auth):
    assert client.put("/budgets/Market", headers=auth, json={"amount": 10_000}).status_code == 204
    assert client.put("/budgets/Kumar", headers=auth, json={"amount": 1}).status_code == 404
    assert add(auth, "expense", 7_999, category="Market").json()["warning"] is None
    assert "%80" in add(auth, "expense", 1, category="Market").json()["warning"]
    assert "%100 kadarı" in add(auth, "expense", 2_000, category="Market").json()["warning"]
    assert "aşıldı" in add(auth, "expense", 1, category="Market").json()["warning"]
    add(auth, "expense", 3_000, months_ago(1), "Market")
    add(auth, "income", 50_000)
    s = client.get("/summary", headers=auth, params={"month": date.today().isoformat()[:7]}).json()
    assert (s["income"], s["expense"], s["previous_expense"]) == (50_000, 10_001, 3_000)
    assert s["categories"][0]["budget"] == 10_000 and "aşıldı" in s["categories"][0]["warning"]
    client.put("/budgets/Market", headers=auth, json={"amount": 0})
    assert add(auth, "expense", 1, category="Market").json()["warning"] is None
    assert client.get("/summary", headers=auth, params={"month": "2026-13"}).status_code == 422


def test_goals(auth):
    assert client.post("/goals", headers=auth, json={"name": " ", "target": 1}).status_code == 422
    assert client.post("/goals", headers=auth, json={"name": "Tatil", "target": 0}).status_code == 422
    assert client.post("/goals", headers=auth, json={"name": "Tatil", "target": 20_000}).status_code == 201

    def goals():
        return client.get("/goals", headers=auth).json()["items"]

    url = f"/goals/{goals()[0]['id']}"
    assert client.post(url + "/money", headers=auth, json={"amount": 5_000}).status_code == 204
    assert client.post(url + "/money", headers=auth, json={"amount": -5_001}).status_code == 409
    assert client.post(url + "/money", headers=auth, json={"amount": -2_000}).status_code == 204
    assert (goals()[0]["saved"], goals()[0]["target"]) == (3_000, 20_000)
    assert client.get("/transactions", headers=auth).json()["balance"] == 0  # hedef bakiyeyi değiştirmez
    token = client.post("/register", json={"email": "goal@example.com", "password": "deneme-123", "full_name": "B"}).json()["token"]
    other = {"Authorization": "Bearer " + token}
    assert client.get("/goals", headers=other).json()["items"] == []
    assert client.post(url + "/money", headers=other, json={"amount": 1}).status_code == 404
    assert client.delete(url, headers=other).status_code == 404
    assert client.delete(url, headers=auth).status_code == 204
    assert goals() == []


def buy(auth, total, n, day, **extra):
    body = {"type": "expense", "amount": total, "category": "Diğer", "date": day.isoformat(), "note": "Telefon", "installments": n}
    return client.post("/transactions", headers=auth, json=body | extra)


def test_installments_add_up_and_stop(auth):
    assert buy(auth, 10_000, 3, months_ago(5)).status_code == 201
    for _ in range(2):
        items = client.get("/transactions", headers=auth).json()["items"]
        assert [i["amount"] for i in items] == [3_333, 3_333, 3_334]
    assert [i["date"] for i in items] == [months_ago(n).isoformat() for n in (3, 4, 5)]
    assert items[0]["note"] == "Telefon (taksit 3/3)"
    assert client.get("/recurring", headers=auth).json()["items"] == []  # borç bitti


def test_running_installments_and_bad_ones(auth):
    buy(auth, 12_000, 6, months_ago(1))
    rule = client.get("/recurring", headers=auth).json()["items"][0]
    assert (rule["remaining"], rule["amount"], rule["next_date"]) == (4, 2_000, months_ago(-1).isoformat())
    assert client.get("/transactions", headers=auth).json()["balance"] == -4_000
    assert buy(auth, 5, 6, date.today()).status_code == 422
    assert buy(auth, 600, 37, date.today()).status_code == 422
    assert buy(auth, 600, 6, date.today(), repeat_monthly=True).status_code == 422
    assert buy(auth, 600, 6, date.today(), type="income").status_code == 422
    long = buy(auth, 600, 6, date.today(), note="x" * 200)
    assert long.status_code == 201
    assert len(client.get("/transactions", headers=auth).json()["items"][0]["note"]) <= 200


def test_prediction_counts_known_installments_once(auth):
    add(auth, "expense", 10_000, months_ago(2), "Market")
    add(auth, "expense", 10_000, months_ago(1), "Market")
    assert (predict(auth)["total"], predict(auth)["installments"]) == (10_000, 0)
    buy(auth, 8_000, 2, months_ago(1))  # bu ay bitti, gelecek aya kalmaz
    assert (predict(auth)["total"], predict(auth)["installments"]) == (10_000, 0)
    buy(auth, 12_000, 6, months_ago(1))
    p = predict(auth)
    assert (p["total"], p["installments"], p["method"]) == (12_000, 2_000, "average")
    assert p["categories"][-1]["amount"] == 2_000
    # Geçmiş toplamlarda o ay ödenen taksitler de vardır (4.000 + 2.000).
    assert [h["total"] for h in p["history"]] == [10_000, 16_000]


def test_installment_months():
    rule = {"next_date": "2026-12-28", "remaining": 2}
    december = server.month_index(date(2026, 12, 1))
    assert [server.pays_in(rule, december + n) for n in (-1, 0, 1, 2)] == [False, True, True, False]


def test_export(auth):
    body = {"type": "expense", "amount": 123_405, "category": "Yeme-İçme", "date": "2026-01-02", "note": 'a;b "c"'}
    client.post("/transactions", headers=auth, json=body)
    client.post("/transactions", headers=auth, json={"type": "income", "amount": 50, "date": "2026-01-01"})
    assert client.get("/export", headers=auth).json()["csv"] == (
        "\ufeffTarih;Tür;Kategori;Tutar;Not\r\n"
        "2026-01-01;Gelir;;0,50;\r\n"
        '2026-01-02;Harcama;Yeme-İçme;-1234,05;"a;b ""c"""\r\n'
    )


def sign_in(email, password):
    r = client.post("/login", json={"email": email, "password": password})
    return r.status_code, {"Authorization": "Bearer " + r.json().get("token", "")}


def test_change_password(auth):
    email = client.get("/me", headers=auth).json()["email"]
    _, other_device = sign_in(email, "deneme-123")

    def change(old, new):
        return client.put("/me/password", headers=auth, json={"password": old, "new_password": new}).status_code

    assert change("yanlis", "yeni-sifre") == 403
    assert change("deneme-123", "kisa") == 422
    assert change("deneme-123", "yeni-sifre") == 204
    assert client.get("/me", headers=auth).status_code == 200
    assert client.get("/me", headers=other_device).status_code == 401
    assert sign_in(email, "deneme-123")[0] == 401
    assert sign_in(email, "yeni-sifre")[0] == 200


def test_delete_account_removes_everything_of_that_user_only(auth):
    def rows():
        db = server.connect()
        tables = [t[0] for t in db.execute("SELECT name FROM sqlite_master WHERE type = 'table'")]
        owned = [t for t in tables if "user_id" in [c["name"] for c in db.execute(f"PRAGMA table_info({t})")]]
        counts = {t: db.execute(f"SELECT COUNT(*) FROM {t}").fetchone()[0] for t in [*owned, "users"]}
        db.close()
        return counts

    before = rows()
    email = f"u{next(counter)}@example.com"
    token = client.post("/register", json={"email": email, "password": "deneme-123", "full_name": "X"}).json()["token"]
    h = {"Authorization": "Bearer " + token}
    buy(h, 600, 6, date.today())
    client.put("/budgets/Market", headers=h, json={"amount": 1})
    client.post("/goals", headers=h, json={"name": "Tatil", "target": 1})
    predict(h)
    assert all(rows()[t] > before[t] for t in before)  # yeni tablo eklenirse burada da doldurulmalı
    assert client.post("/me/delete", headers=h, json={"password": "yanlis"}).status_code == 403
    assert client.post("/me/delete", headers=h, json={"password": "deneme-123"}).status_code == 204
    assert rows() == before
    assert client.get("/me", headers=h).status_code == 401
    assert client.get("/me", headers=auth).status_code == 200


def test_upcoming_payment_dates():
    rule = {"next_date": "2027-01-31", "day": 31, "remaining": 3}
    assert server.upcoming(rule) == ["2027-01-31", "2027-02-28", "2027-03-31"]
    assert len(server.upcoming(rule | {"remaining": None})) == 12
    assert len(server.upcoming(rule | {"remaining": 35})) == 12
