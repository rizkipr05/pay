// lib/services/transaction_service.dart
import 'package:postgres/postgres.dart';
import '../database/postgres_client.dart';

class TransactionService {
  final PostgresClient _db;

  TransactionService(this._db);

  // ==========================================================
  // 1. FUNGSI PEMBAYARAN (QRIS / BAYAR MERCHANT)
  // ==========================================================
  Future<Map<String, dynamic>> pay({
    required int userId,
    required double amount,
    required int merchantId,
    String? note,
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      
      // A. AUTO-CREATE MERCHANT (Jika belum ada)
      final merchantCheck = await session.execute(
        Sql.named('SELECT id FROM merchants WHERE id = @mid'),
        parameters: {'mid': merchantId},
      );

      if (merchantCheck.isEmpty) {
        print("⚠️ Merchant $merchantId belum ada. Membuat otomatis...");
        await session.execute(
          Sql.named('INSERT INTO merchants (id, name, city) VALUES (@mid, @name, @city)'),
          parameters: {
            'mid': merchantId,
            'name': 'Merchant $merchantId',
            'city': 'Unknown City',
          },
        );
      }

      // B. CEK SALDO USER (Untuk Bayar)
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

      // C. VALIDASI SALDO
      if (currentBalance < amount) {
        throw Exception("Saldo Kurang (Sisa: ${currentBalance.toInt()}, Butuh: ${amount.toInt()})");
      }

      // D. POTONG SALDO
      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @wid'),
        parameters: {'amt': amount, 'wid': walletId},
      );

      // E. CATAT TRANSAKSI (Tabel payments)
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
  } // <--- PENUTUP FUNGSI PAY (JANGAN DIHAPUS)


  // ==========================================================
  // 2. FUNGSI WITHDRAW (TARIK TUNAI + SMART CONVERT)
  // ==========================================================
  Future<Map<String, dynamic>> withdraw({
    required int userId,
    required double amount,
    required String bankName,
    required String accountNumber,
  }) async {
    const double SOL_PRICE = 500000.0; // Dummy Price: 1 SOL = Rp 500rb

    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      // A. CEK SALDO FIAT
      final fiatRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'),
        parameters: {'uid': userId},
      );

      if (fiatRes.isEmpty) throw Exception("Wallet Fiat tidak ditemukan!");

      final fiatId = fiatRes.first[0];
      final double currentFiat = (fiatRes.first[1] as num).toDouble();
      
      String sourceInfo = "FIAT";
      // (Variable fiatToDeduct tidak dipakai, bisa dihapus atau dipakai untuk logging)

      // B. LOGIKA INOVASI: Cek Jika Saldo Fiat Kurang
      if (currentFiat < amount) {
        double shortage = amount - currentFiat; // Kurangnya berapa?
        print("⚠️ Saldo Fiat kurang Rp $shortage. Mencari Kripto (SOL)...");

        // Cek Saldo SOL
        final cryptoRes = await session.execute(
          Sql.named("SELECT id, balance FROM crypto_wallets WHERE user_id = @uid AND symbol = 'SOL' FOR UPDATE"),
          parameters: {'uid': userId},
        );

        if (cryptoRes.isEmpty) throw Exception("Saldo Rupiah kurang & Tidak punya SOL!");

        final cryptoId = cryptoRes.first[0];
        final double currentSol = (cryptoRes.first[1] as num).toDouble();
        
        // Hitung butuh berapa SOL
        double solNeeded = shortage / SOL_PRICE;
        
        if (currentSol < solNeeded) {
          throw Exception("Saldo Total (Rupiah + SOL) masih tidak cukup!");
        }

        // 1. Jual SOL
        await session.execute(
          Sql.named('UPDATE crypto_wallets SET balance = balance - @sol WHERE id = @cid'),
          parameters: {'sol': solNeeded, 'cid': cryptoId},
        );

        // 2. Tambah ke Fiat (Virtual Topup)
        await session.execute(
          Sql.named('UPDATE fiat_wallets SET balance = balance + @idr WHERE id = @fid'),
          parameters: {'idr': shortage, 'fid': fiatId},
        );

        sourceInfo = "HYBRID (FIAT + ${solNeeded.toStringAsFixed(4)} SOL)";
        print("✅ Auto-Convert Berhasil: $sourceInfo");
      }

      // C. EKSEKUSI WITHDRAW (Potong Fiat)
      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @fid'),
        parameters: {'amt': amount, 'fid': fiatId},
      );

      // D. CATAT DI TABEL WITHDRAWALS
      await session.execute(
        Sql.named('''
          INSERT INTO withdrawals (user_id, bank_name, account_number, amount, status, source_type)
          VALUES (@uid, @bank, @acc, @amt, 'SUCCESS', @src)
        '''),
        parameters: {
          'uid': userId,
          'bank': bankName,
          'acc': accountNumber,
          'amt': amount,
          'src': sourceInfo
        },
      );

      return {
        'status': 'SUCCESS',
        'message': 'Penarikan Berhasil',
        'detail': 'Sumber Dana: $sourceInfo',
        'amount': amount
      };
    });
  } // <--- PENUTUP FUNGSI WITHDRAW
} // <--- PENUTUP CLASS (TERAKHIR)