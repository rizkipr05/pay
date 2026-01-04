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
  // 1. FUNGSI PAY (ADAPTED FOR SINGLE LEDGER)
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
      
      // 1. Cek Merchant (Opsional: Jika tabel merchants masih ada)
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
      final currentFiat = double.parse(walletRes.first[1].toString());

      // 3. LOGIKA PEMBAYARAN
      if (!isSplit) {
        // --- CASING A: Bayar Full Fiat ---
        if (currentFiat < amount) {
          throw Exception("Saldo Kurang. Saldo: $currentFiat, Tagihan: $amount");
        }

        // Update Saldo Fiat
        await session.execute(
          Sql.named('UPDATE fiat_wallets SET balance = balance - @amt::numeric WHERE id = @fid'),
          parameters: {'amt': amount, 'fid': fiatId}
        );

        // Siapkan Metadata JSON
        final metadata = jsonEncode({
          'merchant_id': merchantId,
          'merchant_name': merchantName ?? 'Unknown Merchant',
          'note': note ?? '',
          'description': 'Payment via Fiat'
        });

        // Insert ke Transactions
        await session.execute(
          Sql.named('''
            INSERT INTO transactions (
              user_id, wallet_id, wallet_type, amount, type, flow, status, metadata, created_at
            ) VALUES (
              @uid, @fid, 'FIAT', @amt::numeric, 'PAYMENT', 'OUT', 'SUCCESS', @meta, NOW()
            )
          '''),
          parameters: {
            'uid': userId,
            'fid': fiatId,
            'amt': amount,
            'meta': metadata
          }
        );

      } else {
        // --- CASING B: Bayar Split (Fiat + Crypto) ---
        if (cryptoAsset == null) throw Exception("Pilih aset crypto dulu.");

        // Hitung porsi
        double fiatToUse = fiatAmount ?? currentFiat;
        if (fiatToUse > currentFiat) fiatToUse = currentFiat;

        double remainingBill = amount - fiatToUse;
        if (remainingBill <= 0) throw Exception("Tagihan tertutup Fiat semua, matikan mode split.");

        // Hitung Konversi Crypto
        double price = cryptoPrices[cryptoAsset] ?? 0.0;
        if (price == 0) throw Exception("Harga $cryptoAsset error.");
        double cryptoNeeded = remainingBill / price;

        // Cek Saldo Crypto
        final cryptoRes = await session.execute(
          Sql.named("SELECT id, balance FROM crypto_wallets WHERE user_id = @uid AND symbol = @sym FOR UPDATE"),
          parameters: {'uid': userId, 'sym': cryptoAsset}
        );
        if (cryptoRes.isEmpty) throw Exception("Wallet $cryptoAsset kosong.");

        final cryptoId = cryptoRes.first[0];
        final currentCrypto = double.parse(cryptoRes.first[1].toString());

        if (currentCrypto < cryptoNeeded) throw Exception("Saldo $cryptoAsset Kurang.");

        // --- EKSEKUSI FIAT PORTION ---
        if (fiatToUse > 0) {
          await session.execute(
            Sql.named('UPDATE fiat_wallets SET balance = balance - @amt::numeric WHERE id = @fid'),
            parameters: {'amt': fiatToUse, 'fid': fiatId}
          );

          // Catat Transaksi Fiat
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

        // --- EKSEKUSI CRYPTO PORTION ---
        await session.execute(
          Sql.named('UPDATE crypto_wallets SET balance = balance - @amt::numeric WHERE id = @cid'),
          parameters: {'amt': cryptoNeeded, 'cid': cryptoId}
        );

        // Catat Transaksi Crypto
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
  // 2. FUNGSI WITHDRAW (ADAPTED FOR SINGLE LEDGER)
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

      // 2. UPDATE SALDO
      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt::numeric WHERE id = @wid'),
        parameters: {'amt': amount, 'wid': walletId},
      );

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
  // 3. FUNGSI GET HISTORY (HYBRID: Transactions + Old Payments + Old Withdrawals)
  // ====================================================================
  Future<List<Map<String, dynamic>>> getHistory(int userId) async {
    try {
      // Kita gunakan UNION ALL untuk menggabungkan 3 sumber data:
      // 1. Transactions (Tabel Baru)
      // 2. Payments (Tabel Lama)
      // 3. Withdrawals (Tabel Lama - Jika ada)
      
      final sql = '''
        SELECT * FROM (
            -- 1. DATA DARI TABEL BARU (TRANSACTIONS)
            SELECT 
                id::text, 
                amount, 
                type, 
                wallet_type, 
                status, 
                created_at, 
                metadata
            FROM transactions 
            WHERE user_id = @uid

            UNION ALL

            -- 2. DATA LAMA DARI TABEL PAYMENTS (Kita format agar mirip tabel baru)
            SELECT 
                id::text, 
                amount, 
                'PAYMENT' as type, 
                'FIAT' as wallet_type, 
                status, 
                created_at, 
                -- Kita buat JSON palsu dari kolom deskripsi lama agar kode tidak error
                json_build_object(
                    'merchant_name', description, 
                    'note', note,
                    'is_legacy', true
                ) as metadata
            FROM payments 
            WHERE user_id = @uid

            UNION ALL

            -- 3. DATA LAMA DARI TABEL WITHDRAWALS (Jika tabel ini masih ada datanya)
            SELECT 
                id::text, 
                amount, 
                'WITHDRAWAL' as type, 
                'FIAT' as wallet_type, 
                status, 
                created_at, 
                json_build_object(
                    'bank_name', 'Bank Lain', -- Atau ambil dari kolom jika ada
                    'account_number', '-',
                    'note', 'Legacy Withdrawal',
                    'is_legacy', true
                ) as metadata
            FROM withdrawals 
            WHERE user_id = @uid
        ) as combined_history
        ORDER BY created_at DESC;
      ''';

      final result = await _db.connection.execute(
        Sql.named(sql),
        parameters: {'uid': userId}, 
      );

      return result.map((row) {
        final id = row[0].toString();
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
          // Jika data lama, ambil dari metadata buatan kita tadi
          title = meta['merchant_name']?.toString() ?? 'Merchant Payment';
          description = "Payment via $walletType";
          if (meta['is_split'] == true) description += " (Split)";
        } else if (type == 'WITHDRAWAL') {
          title = "Withdraw / Transfer";
          // Cek apakah ini data lama atau baru
          if (meta['is_legacy'] == true) {
             description = "Riwayat Lama";
          } else {
             description = "${meta['bank_name'] ?? '-'} - ${meta['account_number'] ?? '-'}";
          }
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
      // Jika error karena tabel withdrawals sudah dihapus, hapus bagian UNION withdrawals
      throw Exception("Gagal memuat riwayat: $e");
    }
  }
}