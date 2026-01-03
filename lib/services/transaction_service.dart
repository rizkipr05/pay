import 'package:postgres/postgres.dart';
import '../database/postgres_client.dart';

class TransactionService {
  final PostgresClient _db;

  TransactionService(this._db);

  // HARGA DUMMY (Bisa diganti fetch API nantinya)
  final Map<String, double> cryptoPrices = {
    'BTC': 1500000000.0, 
    'ETH': 40000000.0,   
    'SOL': 500000.0,     
  };

  // ====================================================================
  // 1. FUNGSI PAY (UPDATED: SAFE PARSING & SQL FIX)
  // ====================================================================
  Future<Map<String, dynamic>> pay({
    required int userId,
    required double amount,
    required int merchantId,
    String? merchantName,
    String? note,
    bool isSplit = false, 
    String? cryptoAsset,
    double? fiatAmount, 
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      
      // 1. Cek Merchant & Upsert
      final merchantCheck = await session.execute(
        Sql.named('SELECT id FROM merchants WHERE id = @mid'), 
        parameters: {'mid': merchantId}
      );
      if (merchantCheck.isEmpty) {
         await session.execute(
           Sql.named('INSERT INTO merchants (id, name, city) VALUES (@mid, @name, @city)'), 
           parameters: {'mid': merchantId, 'name': merchantName ?? 'Merchant', 'city': 'Unknown'}
         );
      }

      // 2. Ambil Saldo Fiat User (SAFE PARSING)
      final walletRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'), 
        parameters: {'uid': userId}
      );
      if (walletRes.isEmpty) throw Exception("Wallet Fiat tidak ditemukan");
      
      final fiatId = walletRes.first[0];
      // 🔥 SAFE PARSING: Ubah ke String dulu baru parse ke double
      final currentFiat = double.parse(walletRes.first[1].toString()); 
      
      String sourceDetail = "FIAT";

      // 3. LOGIKA PEMBAYARAN
      if (!isSplit) {
          // --- Bayar Full Fiat ---
          if (currentFiat < amount) throw Exception("Saldo Kurang. Saldo: ${currentFiat}, Tagihan: $amount");
          
          // ✅ FIX: Tambahkan ::numeric agar update saldo terbaca oleh Postgres
          await session.execute(
            Sql.named('UPDATE fiat_wallets SET balance = balance - @amt::numeric WHERE id = @fid'), 
            parameters: {'amt': amount, 'fid': fiatId}
          );
      } else {
          // --- Bayar Split (Fiat + Crypto) ---
          if (cryptoAsset == null) throw Exception("Pilih aset crypto dulu.");
          
          // Gunakan fiatAmount yang dikirim Frontend, atau habiskan saldo fiat
          double fiatToUse = fiatAmount ?? currentFiat;
          if (fiatToUse > currentFiat) fiatToUse = currentFiat;

          double remainingBill = amount - fiatToUse;
          if (remainingBill <= 0) throw Exception("Tagihan tertutup Fiat semua.");

          // Hitung Konversi Crypto
          double price = cryptoPrices[cryptoAsset] ?? 0.0;
          if (price == 0) throw Exception("Harga $cryptoAsset error.");
          double cryptoNeeded = remainingBill / price;

          // Cek Saldo Crypto (SAFE PARSING)
          final cryptoRes = await session.execute(
            Sql.named("SELECT id, balance FROM crypto_wallets WHERE user_id = @uid AND symbol = @sym FOR UPDATE"),
            parameters: {'uid': userId, 'sym': cryptoAsset}
          );
          if (cryptoRes.isEmpty) throw Exception("Wallet $cryptoAsset kosong.");
          
          final cryptoId = cryptoRes.first[0];
          // 🔥 SAFE PARSING DI SINI JUGA
          final currentCrypto = double.parse(cryptoRes.first[1].toString());

          if (currentCrypto < cryptoNeeded) throw Exception("Saldo $cryptoAsset Kurang.");

          // Eksekusi Potong Dua-duanya (DENGAN FIX ::numeric)
          if (fiatToUse > 0) {
            await session.execute(
              Sql.named('UPDATE fiat_wallets SET balance = balance - @amt::numeric WHERE id = @fid'), 
              parameters: {'amt': fiatToUse, 'fid': fiatId}
            );
          }
          await session.execute(
            Sql.named('UPDATE crypto_wallets SET balance = balance - @amt::numeric WHERE id = @cid'), 
            parameters: {'amt': cryptoNeeded, 'cid': cryptoId}
          );

          sourceDetail = "SPLIT (Rp ${fiatToUse.toInt()} + ${cryptoNeeded.toStringAsFixed(6)} $cryptoAsset)"; 
      }

      // 4. Catat History (Note + Source digabung)
      String finalNote = (note ?? "") + (isSplit ? " | $sourceDetail" : "");
      
      // FIX: Gunakan ::numeric saat insert history juga agar aman
      await session.execute(
        Sql.named("INSERT INTO payments (user_id, merchant_id, amount, status, description, created_at, note) VALUES (@uid, @mid, @amt::numeric, 'SUCCESS', 'Payment', NOW(), @nt)"),
        parameters: {'uid': userId, 'mid': merchantId, 'amt': amount, 'nt': finalNote}
      );

      return {'status': 'SUCCESS', 'message': 'Payment Berhasil'};
    });
  }

  // ====================================================================
  // 2. FUNGSI WITHDRAW (SAFE PARSING + SQL FIX)
  // ====================================================================
  Future<Map<String, dynamic>> withdraw({
    required int userId,
    required double amount,
    required String bankName,
    required String accountNumber,
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      
      // 1. Cek Saldo & Lock Row
      final walletRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'),
        parameters: {'uid': userId},
      );

      if (walletRes.isEmpty) throw Exception("Wallet tidak ditemukan");

      final walletId = walletRes.first[0];
      
      // 🔥 SAFE PARSING: Mengubah apapun dari DB menjadi String dulu, baru di-parse ke double
      final currentBalance = double.parse(walletRes.first[1].toString());

      if (currentBalance < amount) throw Exception('Saldo tidak cukup!');

      // 2. UPDATE SALDO (DENGAN FIX ::numeric)
      // Wajib pakai ::numeric agar Postgres mau mengurangi saldo
      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt::numeric WHERE id = @wid'),
        parameters: {'amt': amount, 'wid': walletId},
      );

      // 3. INSERT HISTORY (Tanpa source_type, dengan ::numeric)
      await session.execute(
        Sql.named('''
          INSERT INTO payments (user_id, amount, status, description, created_at, note)
          VALUES (@uid, @amt::numeric, 'SUCCESS', 'WITHDRAWAL', NOW(), @nt)
        '''),
        parameters: {
          'uid': userId,
          'amt': amount,
          'nt': '$bankName - $accountNumber', 
        },
      );

      return {
        "status": "SUCCESS",
        "message": "Penarikan Berhasil",
        "remaining_balance": currentBalance - amount,
        "detail": "Transfer ke $bankName"
      };
    });
  }

  // ====================================================================
  // 3. FUNGSI GET HISTORY (SAFE PARSING)
  // ====================================================================
  Future<List<Map<String, dynamic>>> getHistory(int userId) async {
    final result = await _db.connection.execute(
      Sql.named('''
        SELECT 
          p.id, p.amount, p.status, p.created_at, p.note, p.description, 
          COALESCE(m.name, 'System')
        FROM payments p
        LEFT JOIN merchants m ON p.merchant_id = m.id
        WHERE p.user_id = @uid
        ORDER BY p.created_at DESC
      '''),
      parameters: {'uid': userId},
    );

    return result.map((row) {
      // 🔥 SAFE PARSING:
      final double amount = double.tryParse(row[1].toString()) ?? 0.0;
      final dateRaw = row[3] as DateTime;

      return {
        'id': row[0],
        'amount': amount,
        'status': row[2],
        'date': "${dateRaw.day}/${dateRaw.month}/${dateRaw.year} ${dateRaw.hour}:${dateRaw.minute}",
        'note': row[4] ?? '-',
        'description': row[5],
        'title': (row[5] == 'WITHDRAWAL') ? 'Withdraw / Transfer' : row[6],
        'source': 'FIAT' // Hardcode karena kolom source_type tidak ada di DB
      };
    }).toList();
  }
}