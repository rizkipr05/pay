# QryptoPay Backend

Backend API QryptoPay menggunakan Dart Frog + PostgreSQL, dengan frontend mock admin (`frontend_mock/admin.html`).

## 1. Prasyarat

- Dart SDK 3.x
- PostgreSQL (local)
- `psql` client
- Python 3 (untuk serve frontend static)

## 2. Konfigurasi Environment

Buat/cek file `.env` di root project:

```env
DB_HOST=127.0.0.1
DB_PORT=5432
DB_NAME=qryptopay_db
DB_USER=postgres
DB_PASS=your_password

PORT=8081
ENV=development
```

## 3. Buat Database dan Import Data

### Buat database

```bash
PGPASSWORD='your_password' psql -h 127.0.0.1 -p 5432 -U postgres -c "CREATE DATABASE qryptopay_db;"
```

### Import dump

```bash
cd /home/rizky/Documents/Backend-Qryptopay
PGPASSWORD='your_password' psql -h 127.0.0.1 -p 5432 -U postgres -d qryptopay_db -f backup.sql
```

### Verifikasi cepat

```bash
PGPASSWORD='your_password' psql -h 127.0.0.1 -p 5432 -U postgres -d qryptopay_db -c "\dt"
PGPASSWORD='your_password' psql -h 127.0.0.1 -p 5432 -U postgres -d qryptopay_db -c "select count(*) from public.users; select count(*) from public.payments; select count(*) from public.transactions;"
```

Target minimal:
- `users`: 2
- `payments`: 6
- `transactions`: 2

## 4. Jalankan Backend

```bash
cd /home/rizky/Documents/Backend-Qryptopay
dart pub get
~/.pub-cache/bin/dart_frog dev --port 8081
```

Cek endpoint:

```bash
curl -H "x-admin-key: RAHASIA_QARYPTOPAY" http://localhost:8081/api/v1/admin/dashboard
```

## 5. Jalankan Frontend Mock

Pastikan di `frontend_mock/admin.html`:

```js
const BASE_URL = 'http://localhost:8081';
```

Lalu jalankan:

```bash
cd /home/rizky/Documents/Backend-Qryptopay/frontend_mock
python3 -m http.server 5500
```

Buka:

`http://localhost:5500/admin.html`

## 6. Demo Login

Kredensial demo untuk halaman `frontend_mock/login.html`:

- Email: `admin@qryptopay.com`
- Password: `admin12345`

Kredensial user dari data `backup.sql`:

- Email: `demo@qryptopay.com` | Password: `hash123`
- Email: `sultan@crypto.com` | Password: `123456`

## 7. Fitur Currency di Dashboard Admin

Frontend admin mendukung pilihan mata uang:

- IDR
- JPY
- USD
- THB
- MYR

Rate kurs diambil live dari API publik (base IDR), dengan fallback rate lokal jika API gagal.

## 8. Troubleshooting

### `database "qryptopay_db" does not exist`
- Buat database dulu, lalu import `backup.sql`.

### `relation "users" does not exist`
- Import belum sukses atau masuk ke DB lain.

### `syntax error at or near "4"` saat import di pgAdmin Query Tool
- Jalankan import pakai `psql -f backup.sql`, bukan Query Tool.

### `Failed host lookup: 'postgres.railway.internal'`
- Pastikan `.env` benar dan backend direstart.

### `Server does not support SSL, but it was required`
- Koneksi lokal PostgreSQL sudah diset non-SSL pada service client project.
