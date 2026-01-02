// lib/services/transaction_service.dart
import 'package:postgres/postgres.dart';
import '../database/postgres_client.dart';

class TransactionService {
  final PostgresClient _db;

  TransactionService(this._db);

  // HARGA DUMMY (Pastikan ini ter-update atau ambil dari API real-time idealnya)
  final Map<String, double> cryptoPrices = {
    'BTC': 15000000.0, 
    'ETH': 40000000.0,   
    'SOL': 500000.0,     
  };

  // ====================================================================
  // 1. FUNGSI PAY (UPDATED: SUPPORT SPLIT PAYMENT)
  // ====================================================================
  Future<Map<String, dynamic>> pay({
    required int userId,
    required double amount,
    required int merchantId,
    String? merchantName,
    String? note,
    bool isSplit = false, 
    String? cryptoAsset,
    // 👇 TAMBAHAN PARAMETER BARU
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

      // 2. Ambil Saldo Fiat User
      final walletRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'), 
        parameters: {'uid': userId}
      );
      if (walletRes.isEmpty) throw Exception("Wallet Fiat tidak ditemukan");
      
      final fiatId = walletRes.first[0];
      final currentFiat = (walletRes.first[1] as num).toDouble();
      
      String sourceDetail = "FIAT";

      // 3. LOGIKA PEMBAYARAN (FULL FIAT vs SPLIT)
      if (!isSplit) {
          // --- KASUS 1: BAYAR FULL PAKAI RUPIAH ---
          if (currentFiat < amount) throw Exception("Saldo Kurang.");
          
          await session.execute(
            Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @fid'), 
            parameters: {'amt': amount, 'fid': fiatId}
          );
      } else {
          // --- KASUS 2: SPLIT PAYMENT (FIAT + CRYPTO) ---
          if (cryptoAsset == null) throw Exception("Aset Crypto harus dipilih untuk Split Payment.");
          
          // a. Hitung berapa Fiat yang akan dipakai
          // Jika fiatAmount null, kita asumsikan habiskan semua saldo fiat yang ada
          double fiatToDeduct = fiatAmount ?? currentFiat; 
          
          // Validasi agar tidak potong lebih dari yang dimiliki
          if (fiatToDeduct > currentFiat) fiatToDeduct = currentFiat;

          // b. Hitung sisa tagihan yang harus dibayar pakai Crypto
          double remainingBill = amount - fiatToDeduct;
          if (remainingBill <= 0) throw Exception("Perhitungan Split Error: Tagihan tertutup Fiat semua.");

          // c. Hitung Konversi Crypto
          double cryptoPrice = cryptoPrices[cryptoAsset] ?? 0.0;
          if (cryptoPrice == 0) throw Exception("Harga $cryptoAsset tidak tersedia.");
          
          double cryptoNeeded = remainingBill / cryptoPrice;

          // d. Cek Wallet Crypto User
          final cryptoRes = await session.execute(
            Sql.named("SELECT id, balance FROM crypto_wallets WHERE user_id = @uid AND symbol = @sym FOR UPDATE"),
            parameters: {'uid': userId, 'sym': cryptoAsset}
          );
          
          if (cryptoRes.isEmpty) throw Exception("Anda tidak memiliki wallet $cryptoAsset.");
          
          final cryptoId = cryptoRes.first[0];
          final currentCrypto = (cryptoRes.first[1] as num).toDouble();

          if (currentCrypto < cryptoNeeded) {
             throw Exception("Saldo $cryptoAsset tidak cukup untuk menutupi kekurangan Rp $remainingBill");
          }

          // e. EKSEKUSI POTONG DUA-DUANYA
          // Potong Fiat
          if (fiatToDeduct > 0) {
            await session.execute(
              Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @fid'), 
              parameters: {'amt': fiatToDeduct, 'fid': fiatId}
            );
          }
          
          // Potong Crypto
          await session.execute(
            Sql.named('UPDATE crypto_wallets SET balance = balance - @amt WHERE id = @cid'), 
            parameters: {'amt': cryptoNeeded, 'cid': cryptoId}
          );

          sourceDetail = "SPLIT (Rp ${fiatToDeduct.toInt()} + ${cryptoNeeded.toStringAsFixed(6)} $cryptoAsset)"; 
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
  // 2. FUNGSI WITHDRAW (TIDAK PERLU DIUBAH - SUDAH BENAR)
  // ====================================================================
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
      final rawBal = walletRes.first[1];
      final currentBalance = (rawBal is num) ? rawBal.toDouble() : double.tryParse(rawBal.toString()) ?? 0.0;

      if (currentBalance < amount) throw Exception('Saldo tidak cukup!');

      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @wid'),
        parameters: {'amt': amount, 'wid': walletId},
      );

      await session.execute(
        Sql.named('''
          INSERT INTO payments (user_id, amount, status, description, created_at, note, source_type)
          VALUES (@uid, @amt, 'SUCCESS', 'WITHDRAWAL', NOW(), @nt, 'FIAT')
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
  // 3. FUNGSI GET HISTORY (TIDAK PERLU DIUBAH - SUDAH BENAR)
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