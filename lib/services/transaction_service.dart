import 'package:postgres/postgres.dart';
import '../database/postgres_client.dart';

class TransactionService {
  final PostgresClient _db;

  TransactionService(this._db);

  final Map<String, double> cryptoPrices = {
    'BTC': 1500000000.0, 
    'ETH': 40000000.0,   
    'SOL': 500000.0,     
  };

  // 1. FUNGSI PAY (FIX: Sudah menerima parameter 'fiatAmount')
  Future<Map<String, dynamic>> pay({
    required int userId,
    required double amount,
    required int merchantId,
    String? merchantName,
    String? note,
    bool isSplit = false, 
    String? cryptoAsset,
    // 👇 Parameter ini WAJIB ada agar sinkron dengan pay.dart
    double? fiatAmount, 
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      
      // A. Cek Merchant & Upsert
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

      // B. Ambil Saldo Fiat User
      final walletRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'), 
        parameters: {'uid': userId}
      );
      if (walletRes.isEmpty) throw Exception("Wallet Fiat tidak ditemukan");
      
      final fiatId = walletRes.first[0];
      final currentFiat = (walletRes.first[1] as num).toDouble();
      
      String sourceDetail = "FIAT";

      // C. LOGIKA SPLIT PAYMENT
      if (!isSplit) {
          // Bayar Full Fiat
          if (currentFiat < amount) throw Exception("Saldo Kurang.");
          await session.execute(
            Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @fid'), 
            parameters: {'amt': amount, 'fid': fiatId}
          );
      } else {
          // Bayar Split (Fiat + Crypto)
          if (cryptoAsset == null) throw Exception("Pilih aset crypto dulu.");
          
          double fiatToUse = fiatAmount ?? currentFiat;
          if (fiatToUse > currentFiat) fiatToUse = currentFiat;

          double remainingBill = amount - fiatToUse;
          if (remainingBill <= 0) throw Exception("Tagihan tertutup Fiat semua.");

          double price = cryptoPrices[cryptoAsset] ?? 0.0;
          if (price == 0) throw Exception("Harga $cryptoAsset error.");
          double cryptoNeeded = remainingBill / price;

          final cryptoRes = await session.execute(
            Sql.named("SELECT id, balance FROM crypto_wallets WHERE user_id = @uid AND symbol = @sym FOR UPDATE"),
            parameters: {'uid': userId, 'sym': cryptoAsset}
          );
          if (cryptoRes.isEmpty) throw Exception("Wallet $cryptoAsset kosong.");
          
          final cryptoId = cryptoRes.first[0];
          final currentCrypto = (cryptoRes.first[1] as num).toDouble();

          if (currentCrypto < cryptoNeeded) throw Exception("Saldo $cryptoAsset Kurang.");

          if (fiatToUse > 0) {
            await session.execute(
              Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @fid'), 
              parameters: {'amt': fiatToUse, 'fid': fiatId}
            );
          }
          await session.execute(
            Sql.named('UPDATE crypto_wallets SET balance = balance - @amt WHERE id = @cid'), 
            parameters: {'amt': cryptoNeeded, 'cid': cryptoId}
          );

          sourceDetail = "SPLIT (Rp ${fiatToUse.toInt()} + ${cryptoNeeded.toStringAsFixed(6)} $cryptoAsset)"; 
      }

      // D. Catat History
      // Note digabung dengan Source agar info lengkap
      String finalNote = (note ?? "") + (isSplit ? " | $sourceDetail" : "");

      await session.execute(
        Sql.named("INSERT INTO payments (user_id, merchant_id, amount, status, description, created_at, note) VALUES (@uid, @mid, @amt, 'SUCCESS', 'Payment', NOW(), @nt)"),
        parameters: {'uid': userId, 'mid': merchantId, 'amt': amount, 'nt': finalNote}
      );

      return {'status': 'SUCCESS', 'message': 'Payment Berhasil'};
    });
  }

  // 2. FUNGSI WITHDRAW (Sudah Aman)
  Future<Map<String, dynamic>> withdraw({
    required int userId,
    required double amount,
    required String bankName,
    required String accountNumber,
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      final walletRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'),
        parameters: {'uid': userId},
      );
      if (walletRes.isEmpty) throw Exception("Wallet tidak ditemukan");
      final walletId = walletRes.first[0];
      final currentBalance = (walletRes.first[1] as num).toDouble();

      if (currentBalance < amount) throw Exception('Saldo tidak cukup!');

      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @wid'),
        parameters: {'amt': amount, 'wid': walletId},
      );
      // Hapus source_type dari INSERT karena tidak ada di DB
      await session.execute(
        Sql.named("INSERT INTO payments (user_id, amount, status, description, created_at, note) VALUES (@uid, @amt, 'SUCCESS', 'WITHDRAWAL', NOW(), @nt)"),
        parameters: {'uid': userId, 'amt': amount, 'nt': '$bankName - $accountNumber'},
      );
      return {"status": "SUCCESS", "message": "Penarikan Berhasil", "remaining_balance": currentBalance - amount};
    });
  }

  // 3. GET HISTORY (FIX: Parse amount safely)
  Future<List<Map<String, dynamic>>> getHistory(int userId) async {
    // Hapus source_type dari SELECT karena tidak ada di DB
    final result = await _db.connection.execute(
      Sql.named("SELECT p.id, p.amount, p.status, p.created_at, p.note, p.description, COALESCE(m.name, 'System') FROM payments p LEFT JOIN merchants m ON p.merchant_id = m.id WHERE p.user_id = @uid ORDER BY p.created_at DESC"),
      parameters: {'uid': userId},
    );
    return result.map((row) {
      final double amount = (row[1] is num) ? (row[1] as num).toDouble() : double.tryParse(row[1].toString()) ?? 0.0;
      final dateRaw = row[3] as DateTime;
      return {
        'id': row[0], 'amount': amount, 'status': row[2],
        'date': "${dateRaw.day}/${dateRaw.month}/${dateRaw.year} ${dateRaw.hour}:${dateRaw.minute}",
        'note': row[4] ?? '-', 'description': row[5],
        'title': (row[5] == 'WITHDRAWAL') ? 'Withdraw / Transfer' : row[6],
        'source': 'FIAT' // Hardcode karena kolom hilang
      };
    }).toList();
  }
}