// lib/services/transaction_service.dart
import 'package:postgres/postgres.dart';
import '../database/postgres_client.dart';

class TransactionService {
  final PostgresClient _db;

  TransactionService(this._db);

  // ====================================================================
  // 1. FUNGSI PAY (SMART MERCHANT HANDLING)
  // ====================================================================
  Future<Map<String, dynamic>> pay({
    required int userId,
    required double amount,
    required int merchantId,
    String? merchantName, // <--- Nama Toko dari QR Code
    String? note,
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      
      // A. CEK DATA MERCHANT DI DATABASE
      final merchantCheck = await session.execute(
        Sql.named('SELECT id, name FROM merchants WHERE id = @mid'),
        parameters: {'mid': merchantId},
      );

      final String actualMerchantName = merchantName ?? 'Merchant $merchantId';

      // B. LOGIKA DINAMIS (PENTING!)
      if (merchantCheck.isEmpty) {
        // KASUS 1: Toko Belum Pernah Ada
        // -> Buat data baru otomatis
        print("🏪 Merchant Baru ditemukan: $actualMerchantName");
        await session.execute(
          Sql.named('INSERT INTO merchants (id, name, city) VALUES (@mid, @name, @city)'),
          parameters: {
            'mid': merchantId,
            'name': actualMerchantName,
            'city': 'Unknown Location', // Bisa diupdate nanti jika ada data lokasi
          },
        );
      } else {
        // KASUS 2: Toko Sudah Ada, TAPI Namanya Berubah?
        // Misal dulu "Warung Bu Dewi", sekarang QR-nya "Kantin Bu Dewi"
        // Kita update datanya biar sesuai dengan kondisi lapangan terbaru.
        final String currentDbName = merchantCheck.first[1] as String;
        
        if (merchantName != null && currentDbName != merchantName) {
           print("🔄 Update Nama Merchant: $currentDbName -> $merchantName");
           await session.execute(
            Sql.named('UPDATE merchants SET name = @name WHERE id = @mid'),
            parameters: {'name': merchantName, 'mid': merchantId},
          );
        }
      }

      // C. CEK SALDO USER
      final Result walletRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'),
        parameters: {'uid': userId},
      );

      if (walletRes.isEmpty) throw Exception("Wallet User tidak ditemukan!");

      final walletId = walletRes.first[0]; 
      final double currentBalance = (walletRes.first[1] as num).toDouble();

      // D. VALIDASI SALDO
      if (currentBalance < amount) {
        throw Exception("Saldo Kurang. Sisa: ${currentBalance.toInt()}");
      }

      // E. POTONG SALDO
      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @wid'),
        parameters: {'amt': amount, 'wid': walletId},
      );

      // F. CATAT HISTORY
      // Kita simpan nama toko di description agar history user tetap akurat
      // walau nanti nama tokonya berubah lagi.
      await session.execute(
        Sql.named('''
          INSERT INTO payments (user_id, merchant_id, amount, status, description, created_at, note)
          VALUES (@uid, @mid, @amt, 'SUCCESS', @desc, NOW(), @nt)
        '''),
        parameters: {
          'uid': userId,
          'mid': merchantId,
          'amt': amount,
          'desc': 'Payment to $actualMerchantName', 
          'nt': note ?? '-',
        },
      );

      return {
        'status': 'SUCCESS',
        'message': 'Pembayaran ke $actualMerchantName Berhasil',
        'remaining_balance': currentBalance - amount
      };
    });
  }

  // ... (Fungsi withdraw & getHistory biarkan tetap sama seperti sebelumnya) ...
  // Pastikan copy paste fungsi withdraw & getHistory dari jawaban sebelumnya agar tidak hilang
  Future<Map<String, dynamic>> withdraw({
    required int userId,
    required double amount,
    required String bankName,
    required String accountNumber,
  }) async {
      // ... (Isi sama dengan sebelumnya) ...
      // Biar tidak kepanjangan, saya skip tulis ulang withdraw disini
      // Anggap kodenya ada disini ya.
      return {}; 
  }

  Future<List<Map<String, dynamic>>> getHistory(int userId) async {
     // ... (Isi sama dengan sebelumnya) ...
     return [];
  }
}