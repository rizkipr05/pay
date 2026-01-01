// lib/services/wallet_service.dart
import 'package:postgres/postgres.dart';
import '../database/postgres_client.dart';

class WalletService {
  final PostgresClient _db;

  WalletService(this._db);

  // HARGA PASAR DUMMY (Sama seperti di TransactionService)
  final Map<String, double> cryptoPrices = {
    'BTC': 15000000.0, // 1.5 Miliar / BTC
    'ETH': 40000000.0,   // 40 Juta / ETH
    'SOL': 500000.0,     // 500 Ribu / SOL
  };

  // ====================================================================
  // 1. FITUR TOP UP (Simulasi Bank Transfer)
  // ====================================================================
  Future<Map<String, dynamic>> topUp({
    required int userId,
    required double amount,
    String method = "BANK_TRANSFER",
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      
      // A. Ambil Wallet ID
      final walletRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'),
        parameters: {'uid': userId},
      );

      if (walletRes.isEmpty) throw Exception("Wallet Fiat belum dibuat!");
      final walletId = walletRes.first[0];
      
      // B. Tambah Saldo
      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance + @amt WHERE id = @wid'),
        parameters: {'amt': amount, 'wid': walletId},
      );

      // C. Catat Riwayat (Masuk ke tabel Payments tapi merchant_id NULL)
      await session.execute(
        Sql.named('''
          INSERT INTO payments (user_id, amount, status, description, created_at, note, source_type)
          VALUES (@uid, @amt, 'SUCCESS', 'TOP UP', NOW(), @nt, 'EXTERNAL')
        '''),
        parameters: {
          'uid': userId,
          'amt': amount,
          'nt': 'Top Up via $method',
        },
      );

      return {
        'status': 'SUCCESS',
        'message': 'Top Up Berhasil',
        'amount_added': amount,
      };
    });
  }

  // ====================================================================
  // 2. FITUR EXCHANGE (Beli & Jual Crypto)
  // ====================================================================
  Future<Map<String, dynamic>> exchange({
    required int userId,
    required String type,      // 'BUY' (Fiat->Crypto) atau 'SELL' (Crypto->Fiat)
    required String symbol,    // 'BTC', 'ETH', 'SOL'
    required double amountInput, // Nominal Rupiah (jika BUY) atau Nominal Koin (jika SELL)
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      
      // A. Validasi Harga
      double? price = cryptoPrices[symbol.toUpperCase()];
      if (price == null) throw Exception("Koin $symbol tidak terdaftar.");

      // B. Ambil Data Wallet Fiat
      final fiatRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'),
        parameters: {'uid': userId},
      );
      if (fiatRes.isEmpty) throw Exception("Wallet Fiat tidak ditemukan.");
      final fiatId = fiatRes.first[0];
      final currentFiat = (fiatRes.first[1] as num).toDouble();

      // C. Logic BUY vs SELL
      String description = "";
      double amountResult = 0.0;

      if (type == 'BUY') {
        // --- SKENARIO BELI (Input Rupiah -> Dapat Koin) ---
        description = "Buy $symbol";
        
        // 1. Cek Saldo Rupiah
        if (currentFiat < amountInput) {
          throw Exception("Saldo Rupiah tidak cukup untuk beli.");
        }

        // 2. Hitung Dapat Berapa Koin
        amountResult = amountInput / price; // Misal 500rb / 500rb = 1 SOL

        // 3. Potong Rupiah
        await session.execute(
          Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @fid'),
          parameters: {'amt': amountInput, 'fid': fiatId},
        );

        // 4. Tambah Crypto (UPSERT: Jika belum punya wallet koin itu, buat baru)
        await session.execute(
          Sql.named('''
            INSERT INTO crypto_wallets (user_id, symbol, balance)
            VALUES (@uid, @sym, @amt)
            ON CONFLICT (user_id, symbol) 
            DO UPDATE SET balance = crypto_wallets.balance + @amt
          '''),
          parameters: {'uid': userId, 'sym': symbol, 'amt': amountResult},
        );

      } else if (type == 'SELL') {
        // --- SKENARIO JUAL (Input Koin -> Dapat Rupiah) ---
        description = "Sell $symbol";

        // 1. Cek Saldo Crypto
        final cryptoRes = await session.execute(
          Sql.named("SELECT id, balance FROM crypto_wallets WHERE user_id = @uid AND symbol = @sym FOR UPDATE"),
          parameters: {'uid': userId, 'sym': symbol},
        );
        
        if (cryptoRes.isEmpty) throw Exception("Kamu belum punya aset $symbol.");
        final cryptoId = cryptoRes.first[0];
        final currentCrypto = (cryptoRes.first[1] as num).toDouble();

        if (currentCrypto < amountInput) {
           throw Exception("Saldo $symbol tidak cukup.");
        }

        // 2. Hitung Dapat Berapa Rupiah
        amountResult = amountInput * price; // Misal 1 SOL * 500rb = 500rb

        // 3. Potong Crypto
        await session.execute(
          Sql.named('UPDATE crypto_wallets SET balance = balance - @amt WHERE id = @cid'),
          parameters: {'amt': amountInput, 'cid': cryptoId},
        );

        // 4. Tambah Rupiah
        await session.execute(
          Sql.named('UPDATE fiat_wallets SET balance = balance + @amt WHERE id = @fid'),
          parameters: {'amt': amountResult, 'fid': fiatId},
        );
      } else {
        throw Exception("Tipe transaksi salah (Harus BUY atau SELL)");
      }

      // D. Catat History
      await session.execute(
        Sql.named('''
          INSERT INTO payments (user_id, amount, status, description, created_at, note, source_type)
          VALUES (@uid, @amt, 'SUCCESS', @desc, NOW(), @nt, 'EXCHANGE')
        '''),
        parameters: {
          'uid': userId,
          'amt': (type == 'BUY') ? amountInput : amountResult, // Catat nilai Rupiah-nya
          'desc': description,
          'nt': 'Rate: 1 $symbol = Rp ${price.toInt()}',
        },
      );

      return {
        'status': 'SUCCESS',
        'type': type,
        'symbol': symbol,
        'input': amountInput,
        'result': amountResult,
        'message': '$description Berhasil!'
      };
    });
  }
}