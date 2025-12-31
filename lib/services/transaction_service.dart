// lib/services/transaction_service.dart
import 'package:postgres/postgres.dart';
import '../database/postgres_client.dart';

class TransactionService {
  final PostgresClient _db;

  TransactionService(this._db);

  // HARGA DUMMY (Nanti bisa diganti API Realtime)
  final Map<String, double> cryptoPrices = {
    'BTC': 1500000000.0, // 1.5 Miliar
    'ETH': 40000000.0,   // 40 Juta
    'SOL': 500000.0,     // 500 Ribu
  };

  Future<Map<String, dynamic>> pay({
    required int userId,
    required double amount,
    required int merchantId,
    String? merchantName,
    String? note,
    bool useSplitPayment = false, // <--- Parameter Baru
    String? convertFromSymbol,    // <--- Parameter Baru (misal: 'SOL')
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      
      // 1. CEK MERCHANT (Logic Upsert yang tadi)
      final merchantCheck = await session.execute(
        Sql.named('SELECT id, name FROM merchants WHERE id = @mid'),
        parameters: {'mid': merchantId},
      );
      final String actualMerchantName = merchantName ?? 'Merchant $merchantId';

      if (merchantCheck.isEmpty) {
        await session.execute(
          Sql.named('INSERT INTO merchants (id, name, city) VALUES (@mid, @name, @city)'),
          parameters: {'mid': merchantId, 'name': actualMerchantName, 'city': 'Unknown'},
        );
      }

      // 2. CEK SALDO FIAT USER
      final walletRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'),
        parameters: {'uid': userId},
      );

      if (walletRes.isEmpty) throw Exception("Wallet Fiat tidak ditemukan!");
      
      final fiatId = walletRes.first[0]; 
      final double currentFiat = (walletRes.first[1] as num).toDouble();
      
      String sourceInfo = "FIAT"; // Default source info

      // 3. LOGIKA PEMBAYARAN
      if (currentFiat >= amount) {
        // A. SALDO CUKUP (Normal)
        await session.execute(
          Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @wid'),
          parameters: {'amt': amount, 'wid': fiatId},
        );
      } else {
        // B. SALDO KURANG (Split Payment)
        if (!useSplitPayment || convertFromSymbol == null) {
          throw Exception("Saldo Fiat Kurang (Sisa: ${currentFiat.toInt()}). Silakan pilih opsi Crypto.");
        }

        double shortage = amount - currentFiat; // Berapa kekurangannya? (misal 50k)
        print("⚠️ Split Payment: Fiat habis, kurang Rp $shortage. Ambil dari $convertFromSymbol");

        // Cek Harga Koin
        double? price = cryptoPrices[convertFromSymbol];
        if (price == null) throw Exception("Koin $convertFromSymbol tidak didukung.");

        // Hitung butuh berapa Koin
        double cryptoNeeded = shortage / price;

        // Cek Saldo Crypto User
        final cryptoRes = await session.execute(
          Sql.named("SELECT id, balance FROM crypto_wallets WHERE user_id = @uid AND symbol = @sym FOR UPDATE"),
          parameters: {'uid': userId, 'sym': convertFromSymbol},
        );

        if (cryptoRes.isEmpty) throw Exception("Kamu tidak punya wallet $convertFromSymbol");
        
        final cryptoId = cryptoRes.first[0];
        final double currentCrypto = (cryptoRes.first[1] as num).toDouble();

        if (currentCrypto < cryptoNeeded) {
          throw Exception("Saldo $convertFromSymbol juga tidak cukup!");
        }

        // EKSEKUSI POTONGAN:
        // 1. Habiskan Fiat (Set jadi 0)
        await session.execute(
          Sql.named('UPDATE fiat_wallets SET balance = 0 WHERE id = @fid'),
          parameters: {'fid': fiatId},
        );

        // 2. Potong Crypto Sesuai Kekurangan
        await session.execute(
          Sql.named('UPDATE crypto_wallets SET balance = balance - @amt WHERE id = @cid'),
          parameters: {'amt': cryptoNeeded, 'cid': cryptoId},
        );

        sourceInfo = "SPLIT (FIAT + ${cryptoNeeded.toStringAsFixed(6)} $convertFromSymbol)";
      }

      // 4. CATAT HISTORY
      await session.execute(
        Sql.named('''
          INSERT INTO payments (user_id, merchant_id, amount, status, description, created_at, note, source_type)
          VALUES (@uid, @mid, @amt, 'SUCCESS', @desc, NOW(), @nt, @src)
        '''),
        parameters: {
          'uid': userId,
          'mid': merchantId,
          'amt': amount,
          'desc': 'Payment to $actualMerchantName',
          'nt': note ?? '-',
          'src': sourceInfo // <-- Info penting masuk sini
        },
      );

      return {
        'status': 'SUCCESS',
        'message': 'Pembayaran Berhasil',
        'detail': sourceInfo
      };
    });
  }

  // ... (Fungsi withdraw & getHistory tetap ada dibawah sini) ...
  Future<Map<String, dynamic>> withdraw({required int userId, required double amount, required String bankName, required String accountNumber}) async { return {}; }
  Future<List<Map<String, dynamic>>> getHistory(int userId) async { return []; }
}