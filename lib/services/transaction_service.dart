import 'dart:convert'; // Wajib untuk jsonEncode
import 'package:postgres/postgres.dart';
import '../database/postgres_client.dart';

class TransactionService {
  final PostgresClient _db;

  TransactionService(this._db);

  // HARGA DUMMY
  final Map<String, double> cryptoPrices = {
    'BTC': 1500000000.0,
    'ETH': 40000000.0,
    'SOL': 500000.0,
  };

  // ====================================================================
  // 1. FUNGSI PAY (Full Logic + Single Ledger)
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
      
      // A. Cek Merchant (Upsert)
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

      // B. Ambil Saldo Fiat User (Lock Row)
      final walletRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'),
        parameters: {'uid': userId}
      );
      if (walletRes.isEmpty) throw Exception("Wallet Fiat tidak ditemukan");

      final fiatId = walletRes.first[0];
      // Safe Parsing Double
      final currentFiat = double.parse(walletRes.first[1].toString());

      // C. LOGIKA PEMBAYARAN
      if (!isSplit) {
        // --- C.1: Bayar Full Fiat ---
        if (currentFiat < amount) {
          throw Exception("Saldo Kurang. Saldo: $currentFiat, Tagihan: $amount");
        }

        // UPDATE SALDO (Pastikan ::numeric)
        final updateRes = await session.execute(
          Sql.named('UPDATE fiat_wallets SET balance = balance - @amt::numeric WHERE id = @fid'),
          parameters: {'amt': amount, 'fid': fiatId}
        );
        if (updateRes.affectedRows == 0) throw Exception("Gagal update saldo Fiat.");

        // Insert Transactions
        final metadata = jsonEncode({
          'merchant_id': merchantId,
          'merchant_name': merchantName ?? 'Unknown Merchant',
          'note': note ?? '',
          'description': 'Payment via Fiat'
        });

        await session.execute(
          Sql.named('''
            INSERT INTO transactions (
              user_id, wallet_id, wallet_type, amount, type, flow, status, metadata, created_at
            ) VALUES (
              @uid, @fid, 'FIAT', @amt::numeric, 'PAYMENT', 'OUT', 'SUCCESS', @meta, NOW()
            )
          '''),
          parameters: {'uid': userId, 'fid': fiatId, 'amt': amount, 'meta': metadata}
        );

      } else {
        // --- C.2: Bayar Split (Fiat + Crypto) ---
        if (cryptoAsset == null) throw Exception("Pilih aset crypto dulu.");

        // Hitung porsi
        double fiatToUse = fiatAmount ?? currentFiat;
        if (fiatToUse > currentFiat) fiatToUse = currentFiat;

        double remainingBill = amount - fiatToUse;
        if (remainingBill <= 0) throw Exception("Tagihan tertutup Fiat semua, matikan mode split.");

        // Hitung Konversi
        double price = cryptoPrices[cryptoAsset] ?? 0.0;
        if (price == 0) throw Exception("Harga $cryptoAsset error.");
        double cryptoNeeded = remainingBill / price;

        // Cek Wallet Crypto
        final cryptoRes = await session.execute(
          Sql.named("SELECT id, balance FROM crypto_wallets WHERE user_id = @uid AND symbol = @sym FOR UPDATE"),
          parameters: {'uid': userId, 'sym': cryptoAsset}
        );
        if (cryptoRes.isEmpty) throw Exception("Wallet $cryptoAsset kosong.");

        final cryptoId = cryptoRes.first[0];
        final currentCrypto = double.parse(cryptoRes.first[1].toString());

        if (currentCrypto < cryptoNeeded) throw Exception("Saldo $cryptoAsset Kurang.");

        // Eksekusi Potong Fiat
        if (fiatToUse > 0) {
          await session.execute(
            Sql.named('UPDATE fiat_wallets SET balance = balance - @amt::numeric WHERE id = @fid'),
            parameters: {'amt': fiatToUse, 'fid': fiatId}
          );
          
          final metaFiat = jsonEncode({
            'merchant_id': merchantId,
            'merchant_name': merchantName,
            'note': '$note (Split Part 1)',
            'is_split': true
          });

          await session.execute(
            Sql.named('''
              INSERT INTO transactions (
                user_id, wallet_id, wallet_type, amount, type, flow, status, metadata, created_at
              ) VALUES (
                @uid, @fid, 'FIAT', @amt::numeric, 'PAYMENT', 'OUT', 'SUCCESS', @meta, NOW()
              )
            '''),
            parameters: {'uid': userId, 'fid': fiatId, 'amt': fiatToUse, 'meta': metaFiat}
          );
        }

        // Eksekusi Potong Crypto
        await session.execute(
          Sql.named('UPDATE crypto_wallets SET balance = balance - @amt::numeric WHERE id = @cid'),
          parameters: {'amt': cryptoNeeded, 'cid': cryptoId}
        );

        final metaCrypto = jsonEncode({
          'merchant_id': merchantId,
          'merchant_name': merchantName,
          'note': '$note (Split Part 2)',
          'conversion_rate': price,
          'original_bill_portion': remainingBill,
          'is_split': true
        });

        await session.execute(
          Sql.named('''
            INSERT INTO transactions (
              user_id, wallet_id, wallet_type, amount, type, flow, status, metadata, created_at
            ) VALUES (
              @uid, @cid, 'CRYPTO', @amt::numeric, 'PAYMENT', 'OUT', 'SUCCESS', @meta, NOW()
            )
          '''),
          parameters: {'uid': userId, 'cid': cryptoId, 'amt': cryptoNeeded, 'meta': metaCrypto}
        );
      }

      return {'status': 'SUCCESS', 'message': 'Payment Berhasil'};
    });
  }

  // ====================================================================
  // 2. FUNGSI WITHDRAW (FIXED: Minus logic & Update Check)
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
      final currentBalance = double.parse(walletRes.first[1].toString());

      if (currentBalance < amount) throw Exception('Saldo tidak cukup!');

      // 2. UPDATE SALDO (CRITICAL FIX)
      // Menggunakan tanda '-' dan affectedRows check
      final updateResult = await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt::numeric WHERE id = @wid'),
        parameters: {'amt': amount, 'wid': walletId},
      );

      if (updateResult.affectedRows == 0) {
        throw Exception("FATAL: Database gagal mengupdate saldo. Transaksi dibatalkan.");
      }

      // 3. INSERT TRANSACTIONS (Metadata Bank)
      final metadata = jsonEncode({
        'bank_name': bankName,
        'account_number': accountNumber,
        'description': 'Withdrawal via API'
      });

      await session.execute(
        Sql.named('''
          INSERT INTO transactions (
            user_id, wallet_id, wallet_type, amount, type, flow, status, metadata, created_at
          ) VALUES (
            @uid, @wid, 'FIAT', @amt::numeric, 'WITHDRAWAL', 'OUT', 'SUCCESS', @meta, NOW()
          )
        '''),
        parameters: {
          'uid': userId,
          'wid': walletId,
          'amt': amount,
          'meta': metadata,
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
  // 3. FUNGSI GET HISTORY (SAFE JSON PARSING)
  // ====================================================================
  Future<List<Map<String, dynamic>>> getHistory(int userId) async {
    try {
      final result = await _db.connection.execute(
        Sql.named('''
          SELECT 
            id, amount, type, wallet_type, status, created_at, metadata
          FROM transactions
          WHERE user_id = @uid
          ORDER BY created_at DESC
        '''),
        parameters: {'uid': userId}, 
      );

      return result.map((row) {
        final id = row[0];
        final double amount = double.tryParse(row[1].toString()) ?? 0.0;
        final type = row[2].toString(); 
        final walletType = row[3]?.toString() ?? 'FIAT';
        final status = row[4]?.toString() ?? 'PENDING';
        final dateRaw = row[5] as DateTime;

        // Safe JSON Parsing
        Map<String, dynamic> meta = {};
        final rawMeta = row[6];

        if (rawMeta != null) {
          if (rawMeta is String) {
            try {
              meta = jsonDecode(rawMeta) as Map<String, dynamic>;
            } catch (_) {}
          } else if (rawMeta is Map) {
            meta = Map<String, dynamic>.from(rawMeta);
          }
        }

        String title = "Transaksi";
        String description = "-";
        String note = meta['note']?.toString() ?? '-';

        if (type == 'PAYMENT') {
          title = meta['merchant_name']?.toString() ?? 'Merchant Payment';
          description = "Payment via $walletType";
          if (meta['is_split'] == true) description += " (Split)";
        } else if (type == 'WITHDRAWAL') {
          title = "Withdraw / Transfer";
          description = "${meta['bank_name'] ?? '-'} - ${meta['account_number'] ?? '-'}";
        } else if (type == 'TOPUP') {
          title = "Top Up";
          description = meta['provider']?.toString() ?? 'System';
        }

        return {
          'id': id,
          'amount': amount,
          'status': status,
          'type': type,
          'date': "${dateRaw.day}/${dateRaw.month}/${dateRaw.year} ${dateRaw.hour.toString().padLeft(2,'0')}:${dateRaw.minute.toString().padLeft(2,'0')}",
          'title': title,
          'description': description,
          'note': note,
          'source': walletType,
        };
      }).toList();
      
    } catch (e) {
      print("ERROR GET HISTORY: $e");
      throw Exception("Gagal memuat riwayat: $e");
    }
  }
}