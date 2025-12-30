// lib/services/transaction_service.dart
import 'package:postgres/postgres.dart';
import '../database/postgres_client.dart';

class TransactionService {
  final PostgresClient _db;

  TransactionService(this._db);

  Future<Map<String, dynamic>> pay({
    required int userId,
    required double amount,
    required int merchantId,
    String? note,
  }) async {
    // Jalankan Transaksi Database
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      
      // --- LOGIKA BARU: AUTO-CREATE MERCHANT ---
      // 1. Cek apakah Merchant ID ini sudah ada?
      final merchantCheck = await session.execute(
        Sql.named('SELECT id FROM merchants WHERE id = @mid'),
        parameters: {'mid': merchantId},
      );

      // 2. Jika KOSONG (Belum ada), kita BUAT SEKARANG JUGA
      if (merchantCheck.isEmpty) {
        print("⚠️ Merchant $merchantId belum ada. Membuat otomatis...");
        await session.execute(
          Sql.named('INSERT INTO merchants (id, name, city) VALUES (@mid, @name, @city)'),
          parameters: {
            'mid': merchantId,
            'name': 'Merchant $merchantId', // Nama sementara
            'city': 'Unknown City',
          },
        );
      }
      // ------------------------------------------

      // 3. Cek Saldo User (Dari tabel fiat_wallets)
      final Result walletRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'),
        parameters: {'uid': userId},
      );

      if (walletRes.isEmpty) {
        throw Exception("Wallet tidak ditemukan untuk User ID $userId");
      }

      final walletId = walletRes.first[0]; 
      final rawBalance = walletRes.first[1];
      final double currentBalance = (rawBalance is num) 
          ? rawBalance.toDouble() 
          : double.parse(rawBalance.toString());

      // 4. Cek Apakah Saldo Cukup?
      if (currentBalance < amount) {
        throw Exception("Saldo Kurang (Sisa: ${currentBalance.toInt()}, Butuh: ${amount.toInt()})");
      }

      // 5. KURANGI SALDO
      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @wid'),
        parameters: {'amt': amount, 'wid': walletId},
      );

      // 6. CATAT RIWAYAT
      await session.execute(
        Sql.named('''
          INSERT INTO payments (user_id, merchant_id, amount, status, description, created_at)
          VALUES (@uid, @mid, @amt, 'SUCCESS', @desc, NOW())
        '''),
        parameters: {
          'uid': userId,
          'mid': merchantId,
          'amt': amount,
          'desc': note ?? 'QR Payment',
        },
      );

      return {
        'status': 'SUCCESS',
        'message': 'Pembayaran Berhasil',
        'remaining_balance': currentBalance - amount
      };
    });
  }
}