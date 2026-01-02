// lib/services/transaction_service.dart
import 'package:postgres/postgres.dart';
import '../database/postgres_client.dart';

class TransactionService {
  final PostgresClient _db;

  TransactionService(this._db);

  // HARGA DUMMY (Untuk fitur Smart Pay / Exchange nanti)
  final Map<String, double> cryptoPrices = {
    'BTC': 1500000000.0, 
    'ETH': 40000000.0,   
    'SOL': 500000.0,     
  };

  // ====================================================================
  // 1. FUNGSI PAY (PEMBAYARAN QRIS / MERCHANT)
  // ====================================================================
  Future<Map<String, dynamic>> pay({
    required int userId,
    required double amount,
    required int merchantId,
    String? merchantName,
    String? note,
    bool isSplit = false, 
    String? cryptoAsset,
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      // 1. Cek Merchant & Upsert (Agar tidak error jika merchant baru)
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

      // 2. Ambil Saldo Fiat
      final walletRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'), 
        parameters: {'uid': userId}
      );
      if (walletRes.isEmpty) throw Exception("Wallet Fiat tidak ditemukan");
      
      final fiatId = walletRes.first[0];
      final currentFiat = (walletRes.first[1] as num).toDouble();
      
      String sourceDetail = "FIAT";
      
      // 3. Eksekusi Potong Saldo
      if (!isSplit) {
          if (currentFiat < amount) throw Exception("Saldo Kurang.");
          
          await session.execute(
            Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @fid'), 
            parameters: {'amt': amount, 'fid': fiatId}
          );
      } else {
          // Logika Split (Habiskan Fiat, Sisanya Crypto - Implementasi Sederhana)
          await session.execute(
            Sql.named('UPDATE fiat_wallets SET balance = 0 WHERE id = @fid'), 
            parameters: {'fid': fiatId}
          );
          sourceDetail = "SPLIT PAYMENT"; 
      }

      // 4. Catat History
      await session.execute(
        Sql.named("INSERT INTO payments (user_id, merchant_id, amount, status, description, created_at, note, source_type) VALUES (@uid, @mid, @amt, 'SUCCESS', 'Payment', NOW(), @nt, @src)"),
        parameters: {'uid': userId, 'mid': merchantId, 'amt': amount, 'nt': note, 'src': sourceDetail}
      );

      return {'status': 'SUCCESS', 'message': 'Payment Berhasil'};
    });
  }

  // ====================================================================
  // 2. FUNGSI WITHDRAW (VERSI PRODUCTION / BERSIH)
  // ====================================================================
  Future<Map<String, dynamic>> withdraw({
    required int userId,
    required double amount,
    required String bankName,
    required String accountNumber,
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      
      // A. CEK SALDO
      final walletRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'),
        parameters: {'uid': userId},
      );

      if (walletRes.isEmpty) throw Exception("Wallet tidak ditemukan");

      final walletId = walletRes.first[0];
      final rawBal = walletRes.first[1];
      // Parsing Balance Aman
      final currentBalance = (rawBal is num) ? rawBal.toDouble() : double.tryParse(rawBal.toString()) ?? 0.0;

      // B. VALIDASI
      if (currentBalance < amount) throw Exception('Saldo tidak cukup!');

      // C. ACTION: POTONG SALDO
      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @wid'),
        parameters: {'amt': amount, 'wid': walletId},
      );

      // D. LOGGING: CATAT HISTORY ASLI (Bukan Debug Mode)
      await session.execute(
        Sql.named('''
          INSERT INTO payments (user_id, amount, status, description, created_at, note, source_type)
          VALUES (@uid, @amt, 'SUCCESS', 'WITHDRAWAL', NOW(), @nt, 'FIAT')
        '''),
        parameters: {
          'uid': userId,
          'amt': amount,
          'nt': '$bankName - $accountNumber', // ✅ Mencatat nama Bank & Rekening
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
  // 3. FUNGSI GET HISTORY (FIX RP 0)
  // ====================================================================
  Future<List<Map<String, dynamic>>> getHistory(int userId) async {
    final result = await _db.connection.execute(
      Sql.named('''
        SELECT 
          p.id, p.amount, p.status, p.created_at, p.note, p.description, 
          COALESCE(m.name, 'System') as title, p.source_type
        FROM payments p
        LEFT JOIN merchants m ON p.merchant_id = m.id
        WHERE p.user_id = @uid
        ORDER BY p.created_at DESC
      '''),
      parameters: {'uid': userId},
    );

    return result.map((row) {
      final rawAmount = row[1];
      // ✅ Solusi Anti-Error String/Num
      final double amount = (rawAmount is num) ? rawAmount.toDouble() : double.tryParse(rawAmount.toString()) ?? 0.0;
      final dateRaw = row[3] as DateTime;

      return {
        'id': row[0],
        'amount': amount,
        'status': row[2],
        'date': "${dateRaw.day}/${dateRaw.month}/${dateRaw.year} ${dateRaw.hour}:${dateRaw.minute}",
        'note': row[4] ?? '-',
        'description': row[5],
        'title': (row[5] == 'WITHDRAWAL') ? 'Withdraw / Transfer' : row[6],
        'source': row[7] ?? 'FIAT'
      };
    }).toList();
  }
}