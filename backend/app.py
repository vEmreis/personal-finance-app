"""Kişisel finans API'si. Çalıştırmak için: uvicorn app:app"""
import csv
import hashlib
import hmac
import io
import os
import secrets
import sqlite3
import time
from calendar import monthrange
from datetime import date
from pathlib import Path
from typing import Annotated, Literal

import joblib
import numpy as np
from fastapi import Depends, FastAPI, Header, HTTPException, Query
from pydantic import BaseModel, Field, StringConstraints, model_validator

from model import CATEGORIES, MODEL_PATH, estimate, synth

DB_PATH = os.environ.get("FINANS_DB", str(Path(__file__).with_name("finans.db")))
SESSION_SECONDS = 30 * 24 * 3600
SCHEMA = """
CREATE TABLE IF NOT EXISTS users (
    id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, password_hash TEXT NOT NULL,
    full_name TEXT NOT NULL, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS sessions (
    token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), expires_at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS transactions (
    id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id),
    type TEXT NOT NULL CHECK (type IN ('income', 'expense')),
    amount INTEGER NOT NULL CHECK (amount > 0),  -- kuruş
    category TEXT, date TEXT NOT NULL, note TEXT NOT NULL DEFAULT '',
    installment INTEGER NOT NULL DEFAULT 0);  -- 1: taksit; tahminde geçmişten değil kalan taksitlerden sayılır
CREATE INDEX IF NOT EXISTS transactions_user_date ON transactions(user_id, date);
CREATE TABLE IF NOT EXISTS predictions (
    id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), target_month TEXT NOT NULL,
    category TEXT NOT NULL, predicted_amount INTEGER NOT NULL, model_version TEXT NOT NULL,
    UNIQUE (user_id, target_month, category));
CREATE TABLE IF NOT EXISTS recurring (
    id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), type TEXT NOT NULL,
    amount INTEGER NOT NULL, category TEXT, note TEXT NOT NULL,
    day INTEGER NOT NULL,  -- ayın günü; kısa aylarda son güne çekilir
    next_date TEXT NOT NULL,
    installments INTEGER, remaining INTEGER);  -- yalnızca taksitte dolu: toplam ve kalan taksit
CREATE TABLE IF NOT EXISTS budgets (
    user_id INTEGER NOT NULL REFERENCES users(id), category TEXT NOT NULL,
    amount INTEGER NOT NULL CHECK (amount > 0), PRIMARY KEY (user_id, category));
CREATE TABLE IF NOT EXISTS goals (
    id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), name TEXT NOT NULL,
    target INTEGER NOT NULL CHECK (target > 0), saved INTEGER NOT NULL DEFAULT 0 CHECK (saved >= 0));
"""
BUDGET_WARNING_PERCENT = 80

if not MODEL_PATH.exists():
    raise RuntimeError("Model yok. Önce çalıştırın: python model.py")
bundle = joblib.load(MODEL_PATH)
app = FastAPI(title="Kişisel Finans")


def fold(text):
    """Aramada büyük/küçük harf ve i/ı farkını yok sayar; SQLite bunu yalnızca ASCII için yapar."""
    return text.translate(str.maketrans("İIı", "iii")).lower()


def connect():
    db = sqlite3.connect(DB_PATH, check_same_thread=False)
    db.row_factory = sqlite3.Row
    db.create_function("fold", 1, fold)
    db.execute("PRAGMA foreign_keys = ON")
    return db


_db = connect()
_db.executescript(SCHEMA)
if "remaining" not in [c["name"] for c in _db.execute("PRAGMA table_info(recurring)")]:  # taksitten önceki veritabanı
    _db.executescript("BEGIN; ALTER TABLE recurring ADD COLUMN installments INTEGER; "
                      "ALTER TABLE recurring ADD COLUMN remaining INTEGER; COMMIT;")
if "installment" not in [c["name"] for c in _db.execute("PRAGMA table_info(transactions)")]:
    # Eski taksitler yalnızca uygulamanın nota yazdığı "(taksit 1/6)" ekinden tanınabilir.
    _db.executescript("BEGIN; ALTER TABLE transactions ADD COLUMN installment INTEGER NOT NULL DEFAULT 0; "
                      "UPDATE transactions SET installment = 1 WHERE type = 'expense' AND note LIKE '%(taksit %/%)'; COMMIT;")
_db.close()


def get_db():
    db = connect()
    try:
        yield db
    finally:
        db.close()


Db = Annotated[sqlite3.Connection, Depends(get_db)]


def sha(token):
    return hashlib.sha256(token.encode()).hexdigest()


def hash_password(password, salt):
    return salt.hex() + ":" + hashlib.scrypt(password.encode(), salt=salt, n=2**14, r=8, p=1).hex()


def password_ok(user, password):
    salt = bytes.fromhex(user["password_hash"].split(":")[0])
    return hmac.compare_digest(user["password_hash"], hash_password(password, salt))


def bearer(authorization: Annotated[str, Header()] = ""):
    return authorization.removeprefix("Bearer ")


def month_index(d):
    return d.year * 12 + d.month - 1


def month_text(index):
    return f"{index // 12}-{index % 12 + 1:02d}"


def insert_transactions(db, user_id, rows, installment=False):
    db.executemany(
        "INSERT INTO transactions (user_id, type, amount, category, date, note, installment) VALUES (?, ?, ?, ?, ?, ?, ?)",
        [(user_id, *r, installment) for r in rows],
    )


def next_month(d, day):
    year, month = divmod(month_index(d) + 1, 12)
    return date(year, month + 1, min(day, monthrange(year, month + 1)[1]))


def installment_note(note, number, total):
    return f"{note[:180]} (taksit {number}/{total})".strip()  # 200 karakterlik not sınırını aşmasın


def add_due_transactions(db, user_id):
    """Vadesi gelen düzenli işlemleri ekler; uygulama kapalıyken geçen aylar da tamamlanır."""
    today = date.today()
    query = "SELECT * FROM recurring WHERE user_id = ? AND next_date <= ?"
    args = (user_id, today.isoformat())
    if db.execute(query, args).fetchone() is None:
        return
    with db:
        db.execute("BEGIN IMMEDIATE")  # aynı anda gelen iki istek aynı ayı iki kez eklemesin
        for r in db.execute(query, args).fetchall():
            due, rows, remaining = date.fromisoformat(r["next_date"]), [], r["remaining"]
            while due <= today and remaining != 0:
                note = r["note"]
                if remaining is not None:
                    note = installment_note(note, r["installments"] - remaining + 1, r["installments"])
                    remaining -= 1
                rows.append((r["type"], r["amount"], r["category"], due.isoformat(), note))
                due = next_month(due, r["day"])
            insert_transactions(db, user_id, rows, remaining is not None)
            if remaining == 0:
                db.execute("DELETE FROM recurring WHERE id = ?", (r["id"],))
            else:
                db.execute(
                    "UPDATE recurring SET next_date = ?, remaining = ? WHERE id = ?", (due.isoformat(), remaining, r["id"])
                )


def current_user(db: Db, token: Annotated[str, Depends(bearer)]):
    user = db.execute(
        "SELECT u.* FROM sessions s JOIN users u ON u.id = s.user_id WHERE s.token_hash = ? AND s.expires_at > ?",
        (sha(token), int(time.time())),
    ).fetchone()
    if user is None:
        raise HTTPException(401, "Oturum geçersiz, yeniden giriş yapın")
    add_due_transactions(db, user["id"])
    return user


User = Annotated[sqlite3.Row, Depends(current_user)]
Email = Annotated[str, StringConstraints(strip_whitespace=True, to_lower=True, max_length=254, pattern=r"^[^@\s]+@[^@\s]+\.[^@\s]+$")]


class Login(BaseModel):
    email: Email
    password: str = Field(max_length=128)


class Register(Login):
    password: str = Field(min_length=8, max_length=128)
    full_name: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=100)]


class Password(BaseModel):
    password: str = Field(max_length=128)


class NewPassword(Password):
    new_password: str = Field(min_length=8, max_length=128)


class Transaction(BaseModel):
    type: Literal["income", "expense"]
    amount: int = Field(gt=0, le=10**11)
    category: str | None = None
    date: date
    note: str = Field("", max_length=200)

    @model_validator(mode="after")
    def check(self):
        if self.type == "expense" and self.category not in CATEGORIES:
            raise ValueError("Geçersiz kategori")
        if self.type == "income":
            self.category = None
        if self.date > date.today():
            raise ValueError("Tarih gelecekte olamaz")
        if self.date.year < 2000:
            raise ValueError("Tarih çok eski")
        return self


class NewTransaction(Transaction):
    repeat_monthly: bool = False
    installments: int = Field(1, ge=1, le=36)  # 1'den büyükse amount toplam tutardır

    @model_validator(mode="after")
    def check_installments(self):
        if self.installments > 1 and (self.type == "income" or self.repeat_monthly or self.amount < self.installments):
            raise ValueError("Bu işlem taksitlendirilemez")
        return self


class Budget(BaseModel):
    amount: int = Field(ge=0, le=10**11)  # 0 sınırı kaldırır


class NewGoal(BaseModel):
    name: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=100)]
    target: int = Field(gt=0, le=10**11)


class GoalMoney(BaseModel):
    amount: int = Field(ge=-(10**11), le=10**11)  # eksi tutar hedeften para çıkarır


def open_session(db, user_id):
    token = secrets.token_urlsafe(32)
    db.execute("DELETE FROM sessions WHERE expires_at <= ?", (int(time.time()),))
    db.execute("INSERT INTO sessions VALUES (?, ?, ?)", (sha(token), user_id, int(time.time()) + SESSION_SECONDS))
    return {"token": token}


@app.post("/register", status_code=201)
def register(body: Register, db: Db):
    try:
        with db:
            cur = db.execute(
                "INSERT INTO users (email, password_hash, full_name) VALUES (?, ?, ?)",
                (body.email, hash_password(body.password, secrets.token_bytes(16)), body.full_name),
            )
            return open_session(db, cur.lastrowid)
    except sqlite3.IntegrityError:
        raise HTTPException(409, "Bu e-posta zaten kayıtlı")


# shortcut: giriş denemesi sınırı yok, sunucu internete açılırsa eklenmeli
@app.post("/login")
def login(body: Login, db: Db):
    user = db.execute("SELECT * FROM users WHERE email = ?", (body.email,)).fetchone()
    if user and password_ok(user, body.password):
        with db:
            return open_session(db, user["id"])
    raise HTTPException(401, "E-posta veya şifre hatalı")


@app.post("/logout", status_code=204)
def logout(db: Db, token: Annotated[str, Depends(bearer)]):
    with db:
        db.execute("DELETE FROM sessions WHERE token_hash = ?", (sha(token),))


@app.get("/me")
def me(user: User):
    return {"email": user["email"], "full_name": user["full_name"]}


def require_password(user, password):
    if not password_ok(user, password):
        raise HTTPException(403, "Şifre hatalı")  # 401 uygulamada oturumu kapatır


@app.put("/me/password", status_code=204)
def change_password(body: NewPassword, db: Db, user: User, token: Annotated[str, Depends(bearer)]):
    require_password(user, body.password)
    with db:
        db.execute(
            "UPDATE users SET password_hash = ? WHERE id = ?",
            (hash_password(body.new_password, secrets.token_bytes(16)), user["id"]),
        )
        # Şifre çalındıysa diğer cihazlardaki oturumlar açık kalmasın.
        db.execute("DELETE FROM sessions WHERE user_id = ? AND token_hash <> ?", (user["id"], sha(token)))


@app.post("/me/delete", status_code=204)
def delete_account(body: Password, db: Db, user: User):
    require_password(user, body.password)
    with db:
        for table in ("sessions", "transactions", "predictions", "recurring", "budgets", "goals"):
            db.execute(f"DELETE FROM {table} WHERE user_id = ?", (user["id"],))
        db.execute("DELETE FROM users WHERE id = ?", (user["id"],))


@app.get("/transactions")
def list_transactions(
    db: Db, user: User, q: str = "", type: Literal["income", "expense"] | None = None, category: str | None = None
):
    balance = db.execute(
        "SELECT COALESCE(SUM(CASE type WHEN 'income' THEN amount ELSE -amount END), 0) FROM transactions WHERE user_id = ?",
        (user["id"],),
    ).fetchone()[0]
    # shortcut: yalnızca son 200 işlem döner, daha eskisi gerekirse sayfalama eklenmeli
    items = db.execute(
        "SELECT id, type, amount, category, date, note FROM transactions "
        "WHERE user_id = :user AND (:type IS NULL OR type = :type) AND (:category IS NULL OR category = :category) "
        "AND instr(fold(COALESCE(category, 'Para yükleme') || ' ' || note), fold(:q)) "
        "ORDER BY date DESC, id DESC LIMIT 200",
        {"user": user["id"], "type": type, "category": category, "q": q.strip()},
    ).fetchall()
    month = summary(month_text(month_index(date.today())), db, user)
    return {"balance": balance, "month": month, "items": [dict(i) for i in items]}


@app.get("/export")
def export(db: Db, user: User):
    """Bütün işlemler. Türkçe Excel doğrudan açsın diye noktalı virgül, ondalık virgül ve BOM kullanılır."""
    out = io.StringIO("\ufeff", newline="")
    out.seek(0, io.SEEK_END)
    writer = csv.writer(out, delimiter=";")
    writer.writerow(["Tarih", "Tür", "Kategori", "Tutar", "Not"])
    for t in db.execute("SELECT * FROM transactions WHERE user_id = ? ORDER BY date, id", (user["id"],)):
        income = t["type"] == "income"
        amount = f"{'' if income else '-'}{t['amount'] // 100},{t['amount'] % 100:02d}"
        writer.writerow([t["date"], "Gelir" if income else "Harcama", t["category"], amount, t["note"]])
    return {"csv": out.getvalue()}


def spent_by_category(db, user_id, month):
    return dict(
        db.execute(
            "SELECT category, SUM(amount) FROM transactions "
            "WHERE user_id = ? AND type = 'expense' AND date BETWEEN ? AND ? GROUP BY category",
            (user_id, month + "-01", month + "-31"),
        ).fetchall()
    )


def budgets_by_category(db, user_id):
    return dict(db.execute("SELECT category, amount FROM budgets WHERE user_id = ?", (user_id,)).fetchall())


def budget_warning(category, spent, budget):
    if not budget or spent * 100 < budget * BUDGET_WARNING_PERCENT:
        return None
    percent = spent * 100 // budget
    if spent > budget:
        return f"{category} sınırı aşıldı (%{percent})"
    return f"{category} sınırının %{percent} kadarı harcandı"


def saved(db, user_id, body):
    """Kaydedilen harcama bu aydaysa bütçe uyarısını da döndürür."""
    month = month_text(month_index(date.today()))
    if body.type == "income" or body.date.isoformat()[:7] != month:
        return {"warning": None}
    budget = db.execute(
        "SELECT amount FROM budgets WHERE user_id = ? AND category = ?", (user_id, body.category)
    ).fetchone()
    spent = spent_by_category(db, user_id, month)[body.category]
    return {"warning": budget_warning(body.category, spent, budget and budget["amount"])}


@app.post("/transactions", status_code=201)
def add_transaction(body: NewTransaction, db: Db, user: User):
    n = body.installments
    monthly = body.amount // n
    first = body.amount - monthly * (n - 1)  # bölünmeyen kuruşlar ilk taksite eklenir
    note = installment_note(body.note, 1, n) if n > 1 else body.note
    with db:
        insert_transactions(db, user["id"], [(body.type, first, body.category, body.date.isoformat(), note)], n > 1)
        if body.repeat_monthly or n > 1:
            db.execute(
                "INSERT INTO recurring (user_id, type, amount, category, note, day, next_date, installments, remaining) "
                "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (user["id"], body.type, monthly, body.category, body.note, body.date.day,
                 next_month(body.date, body.date.day).isoformat(), *((n, n - 1) if n > 1 else (None, None))),
            )
    return saved(db, user["id"], body)


@app.put("/transactions/{transaction_id}")
def update_transaction(transaction_id: int, body: Transaction, db: Db, user: User):
    with db:
        cur = db.execute(
            "UPDATE transactions SET type = ?, amount = ?, category = ?, date = ?, note = ? WHERE id = ? AND user_id = ?",
            (body.type, body.amount, body.category, body.date.isoformat(), body.note, transaction_id, user["id"]),
        )
    if cur.rowcount == 0:
        raise HTTPException(404, "İşlem bulunamadı")
    return saved(db, user["id"], body)


@app.delete("/transactions/{transaction_id}", status_code=204)
def delete_transaction(transaction_id: int, db: Db, user: User):
    with db:
        cur = db.execute("DELETE FROM transactions WHERE id = ? AND user_id = ?", (transaction_id, user["id"]))
    if cur.rowcount == 0:
        raise HTTPException(404, "İşlem bulunamadı")


def upcoming(rule):
    """Telefondaki hatırlatmalar için sıradaki en çok 12 ödeme tarihi."""
    # shortcut: uygulama 12 ay hiç açılmazsa hatırlatmalar durur, gerekirse sayı artırılmalı
    due, dates = date.fromisoformat(rule["next_date"]), []
    for _ in range(12 if rule["remaining"] is None else min(rule["remaining"], 12)):
        dates.append(due.isoformat())
        due = next_month(due, rule["day"])
    return dates


@app.get("/recurring")
def list_recurring(db: Db, user: User):
    items = db.execute(
        "SELECT id, type, amount, category, note, day, next_date, remaining FROM recurring WHERE user_id = ? ORDER BY next_date, id",
        (user["id"],),
    ).fetchall()
    return {"items": [dict(i) | {"upcoming": upcoming(i)} for i in items]}


@app.delete("/recurring/{recurring_id}", status_code=204)
def delete_recurring(recurring_id: int, db: Db, user: User):
    with db:
        cur = db.execute("DELETE FROM recurring WHERE id = ? AND user_id = ?", (recurring_id, user["id"]))
    if cur.rowcount == 0:
        raise HTTPException(404, "Düzenli işlem bulunamadı")


@app.put("/budgets/{category}", status_code=204)
def set_budget(category: str, body: Budget, db: Db, user: User):
    if category not in CATEGORIES:
        raise HTTPException(404, "Geçersiz kategori")
    with db:
        if body.amount == 0:
            db.execute("DELETE FROM budgets WHERE user_id = ? AND category = ?", (user["id"], category))
        else:
            db.execute("INSERT OR REPLACE INTO budgets VALUES (?, ?, ?)", (user["id"], category, body.amount))


@app.get("/goals")
def list_goals(db: Db, user: User):
    items = db.execute("SELECT id, name, target, saved FROM goals WHERE user_id = ? ORDER BY id", (user["id"],)).fetchall()
    return {"items": [dict(i) for i in items]}


@app.post("/goals", status_code=201)
def add_goal(body: NewGoal, db: Db, user: User):
    with db:
        db.execute("INSERT INTO goals (user_id, name, target) VALUES (?, ?, ?)", (user["id"], body.name, body.target))


@app.post("/goals/{goal_id}/money", status_code=204)
def move_goal_money(goal_id: int, body: GoalMoney, db: Db, user: User):
    try:
        with db:
            cur = db.execute(
                "UPDATE goals SET saved = saved + ? WHERE id = ? AND user_id = ?", (body.amount, goal_id, user["id"])
            )
    except sqlite3.IntegrityError:
        raise HTTPException(409, "Hedefte bu kadar para yok")
    if cur.rowcount == 0:
        raise HTTPException(404, "Hedef bulunamadı")


@app.delete("/goals/{goal_id}", status_code=204)
def delete_goal(goal_id: int, db: Db, user: User):
    with db:
        cur = db.execute("DELETE FROM goals WHERE id = ? AND user_id = ?", (goal_id, user["id"]))
    if cur.rowcount == 0:
        raise HTTPException(404, "Hedef bulunamadı")


@app.get("/summary")
def summary(month: Annotated[str, Query(pattern=r"^20\d{2}-(0[1-9]|1[0-2])$")], db: Db, user: User):
    income = db.execute(
        "SELECT COALESCE(SUM(amount), 0) FROM transactions WHERE user_id = ? AND type = 'income' AND date BETWEEN ? AND ?",
        (user["id"], month + "-01", month + "-31"),
    ).fetchone()[0]
    spent = spent_by_category(db, user["id"], month)
    previous = month_text(month_index(date.fromisoformat(month + "-01")) - 1)
    budgets = budgets_by_category(db, user["id"])
    return {
        "income": income,
        "expense": sum(spent.values()),
        "previous_expense": sum(spent_by_category(db, user["id"], previous).values()),
        "categories": [
            {
                "category": c,
                "spent": spent.get(c, 0),
                "budget": budgets.get(c),
                "warning": budget_warning(c, spent.get(c, 0), budgets.get(c)),
            }
            for c in CATEGORIES
        ],
    }


@app.post("/demo-data", status_code=201)
def demo_data(db: Db, user: User):
    first = month_index(date.today()) - 12
    rng = np.random.default_rng()
    amounts = synth(rng, 1, first % 12, 12)[0]
    rows = []
    for m in range(12):
        month = month_text(first + m)
        rows.append(("income", int(amounts[:, m].sum() * 1.15), None, f"{month}-01", "Örnek maaş"))
        for c, category in enumerate(CATEGORIES):
            total = int(amounts[c, m])
            parts = [total] if category == "Fatura" else [total // 4] * 3 + [total - 3 * (total // 4)]
            for part in parts:
                rows.append(("expense", part, category, f"{month}-{rng.integers(1, 29):02d}", "Örnek veri"))
    with db:
        db.execute("BEGIN IMMEDIATE")  # çift dokunuşta iki kez yüklenmesin
        if db.execute("SELECT 1 FROM transactions WHERE user_id = ?", (user["id"],)).fetchone():
            raise HTTPException(409, "Örnek veri yalnızca hiç işlemi olmayan hesaba yüklenir")
        insert_transactions(db, user["id"], rows)


def pays_in(rule, month):
    """Taksitin bu ayda (month_index) ödemesi var mı?"""
    return 0 <= month - month_index(date.fromisoformat(rule["next_date"])) < rule["remaining"]


@app.get("/predict")
def predict(db: Db, user: User):
    today = date.today()
    this_month = month_index(today)
    sums = db.execute(
        "SELECT substr(date, 1, 7) AS month, category, SUM(CASE WHEN installment THEN 0 ELSE amount END) AS total FROM transactions "
        "WHERE user_id = ? AND type = 'expense' AND date < ? GROUP BY 1, 2 ORDER BY 1",
        (user["id"], today.replace(day=1).isoformat()),
    ).fetchall()
    # shortcut: kullanıcının ilk ayı yarım olsa da tam sayılır, ilk aylarda tahmin düşük çıkabilir
    first = month_index(date.fromisoformat(sums[0]["month"] + "-01")) if sums else this_month
    history = np.zeros((len(CATEGORIES), this_month - first))
    for s in sums:
        m = month_index(date.fromisoformat(s["month"] + "-01"))
        history[CATEGORIES.index(s["category"]), m - first] = s["total"]

    # Grafikte gösterilen son aylar taksitler dahil gerçek toplamlardır.
    past = range(max(first, this_month - 5), this_month)
    totals = [sum(spent_by_category(db, user["id"], month_text(m)).values()) for m in past]

    target = this_month + 1
    amounts, method = estimate(bundle, history, target % 12)
    installments = dict.fromkeys(CATEGORIES, 0)
    for r in db.execute("SELECT * FROM recurring WHERE user_id = ? AND remaining > 0", (user["id"],)):
        if pays_in(r, target):
            installments[r["category"]] += r["amount"]
    amounts = [a + installments[c] for c, a in zip(CATEGORIES, amounts)]
    version = bundle["name"] if method == "model" else method
    budgets = budgets_by_category(db, user["id"])
    with db:
        db.executemany(
            "INSERT OR REPLACE INTO predictions (user_id, target_month, category, predicted_amount, model_version) "
            "VALUES (?, ?, ?, ?, ?)",
            [(user["id"], month_text(target), c, a, version) for c, a in zip(CATEGORIES, amounts)],
        )
    return {
        "target_month": month_text(target),
        "total": sum(amounts),
        "installments": sum(installments.values()),
        "history": [{"month": month_text(m), "total": t} for m, t in zip(past, totals)],
        "method": method,
        "model": version,
        "categories": [{"category": c, "amount": a, "budget": budgets.get(c)} for c, a in zip(CATEGORIES, amounts)],
    }
