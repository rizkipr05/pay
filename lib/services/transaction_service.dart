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
      
      // 1. Cek Merchant (Opsional)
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

        // Catat Transaksi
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
        // --- CASING B: Bayar Split (Fiat + Crypto) ---
        if (cryptoAsset == null) throw Exception("Pilih aset crypto dulu.");

        double fiatToUse = fiatAmount ?? currentFiat;
        if (fiatToUse > currentFiat) fiatToUse = currentFiat;

        double remainingBill = amount - fiatToUse;
        if (remainingBill <= 0) throw Exception("Tagihan tertutup Fiat semua, matikan mode split.");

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

        // Eksekusi Fiat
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

        // Eksekusi Crypto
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
  // 2. FUNGSI WITHDRAW (ADAPTED FOR SINGLE LEDGER)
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
      final currentBalance = double.parse(walletRes.first[1].toString());

      if (currentBalance < amount) throw Exception('Saldo tidak cukup!');

      // UPDATE SALDO
      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt::numeric WHERE id = @wid'),
        parameters: {'amt': amount, 'wid': walletId},
      );

      // INSERT TRANSACTIONS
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
  // 3. FUNGSI EXCHANGE (JUAL CRYPTO KE FIAT) - NEW!
  // ====================================================================
  Future<Map<String, dynamic>> exchange({
    required int userId,
    required String symbol, 
    required double amount, 
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      
      // A. Ambil Harga Kripto
      double pricePerCoin = cryptoPrices[symbol.toUpperCase()] ?? 0.0;
      if (pricePerCoin == 0) throw Exception("Aset $symbol tidak didukung.");

      double totalFiat = amount * pricePerCoin; 

      // B. Cek & Potong Saldo Crypto
      final cryptoRes = await session.execute(
        Sql.named("SELECT id, balance FROM crypto_wallets WHERE user_id = @uid AND symbol = @sym FOR UPDATE"),
        parameters: {'uid': userId, 'sym': symbol}
      );

      if (cryptoRes.isEmpty) throw Exception("Wallet $symbol tidak ditemukan.");
      final cryptoId = cryptoRes.first[0];
      final cryptoBalance = double.parse(cryptoRes.first[1].toString());

      if (cryptoBalance < amount) throw Exception("Saldo $symbol tidak cukup.");

      await session.execute(
        Sql.named('UPDATE crypto_wallets SET balance = balance - @amt::numeric WHERE id = @cid'),
        parameters: {'amt': amount, 'cid': cryptoId}
      );

      // C. Cek & Tambah Saldo Fiat
      final fiatRes = await session.execute(
        Sql.named("SELECT id FROM fiat_wallets WHERE user_id = @uid FOR UPDATE"),
        parameters: {'uid': userId}
      );
      
      if (fiatRes.isEmpty) throw Exception("Wallet Fiat tidak ditemukan.");
      final fiatId = fiatRes.first[0];

      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance + @amt::numeric WHERE id = @fid'),
        parameters: {'amt': totalFiat, 'fid': fiatId}
      );

      // D. CATAT HISTORY (DOUBLE ENTRY)
      final String refId = "EXC-${DateTime.now().millisecondsSinceEpoch}";

      // 1. Catat CRYPTO KELUAR
      final metaCrypto = jsonEncode({
        'pair': '${symbol.toUpperCase()}/IDR',
        'rate': pricePerCoin,
        'action': 'SELL',
        'ref_id': refId,
        'description': 'Sold $amount $symbol'
      });

      await session.execute(
        Sql.named('''
          INSERT INTO transactions (
            user_id, wallet_id, wallet_type, amount, type, flow, status, metadata, created_at
          ) VALUES (
            @uid, @cid, 'CRYPTO', @amt::numeric, 'EXCHANGE', 'OUT', 'SUCCESS', @meta, NOW()
          )
        '''),
        parameters: {'uid': userId, 'cid': cryptoId, 'amt': amount, 'meta': metaCrypto},
      );

      // 2. Catat FIAT MASUK
      final metaFiat = jsonEncode({
        'pair': '${symbol.toUpperCase()}/IDR',
        'rate': pricePerCoin,
        'action': 'RECEIVE',
        'ref_id': refId,
        'description': 'Received IDR from selling $symbol'
      });

      await session.execute(
        Sql.named('''
          INSERT INTO transactions (
            user_id, wallet_id, wallet_type, amount, type, flow, status, metadata, created_at
          ) VALUES (
            @uid, @fid, 'FIAT', @fiatAmt::numeric, 'EXCHANGE', 'IN', 'SUCCESS', @meta, NOW()
          )
        '''),
        parameters: {'uid': userId, 'fid': fiatId, 'fiatAmt': totalFiat, 'meta': metaFiat},
      );

      return {
        "status": "SUCCESS",
        "message": "Berhasil menjual $amount $symbol",
        "received_idr": totalFiat,
        "new_crypto_balance": cryptoBalance - amount
      };
    });
  }

  // ====================================================================
  // 4. FUNGSI GET HISTORY (UPDATED FOR EXCHANGE LOGIC)
  // ====================================================================
  Future<List<Map<String, dynamic>>> getHistory(int userId) async {
    try {
      final sql = '''
        SELECT * FROM (
            -- 1. DATA DARI TABEL BARU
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

            -- 2. DATA LAMA DARI PAYMENTS
            SELECT 
                id::text, 
                amount, 
                'PAYMENT' as type, 
                'FIAT' as wallet_type, 
                status, 
                created_at, 
                json_build_object(
                    'merchant_name', description, 
                    'note', note,
                    'is_legacy', true
                )::jsonb as metadata 
            FROM payments 
            WHERE user_id = @uid

            UNION ALL

            -- 3. DATA LAMA DARI WITHDRAWALS
            SELECT 
                id::text, 
                amount, 
                'WITHDRAWAL' as type, 
                'FIAT' as wallet_type, 
                status, 
                created_at, 
                json_build_object(
                    'bank_name', 'Bank Lain', 
                    'account_number', '-',
                    'note', 'Legacy Withdrawal',
                    'is_legacy', true
                )::jsonb as metadata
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
          title = meta['merchant_name']?.toString() ?? 'Merchant Payment';
          description = "Payment via $walletType";
          if (meta['is_split'] == true) description += " (Split)";
        } else if (type == 'WITHDRAWAL') {
          title = "Withdraw / Transfer";
          if (meta['is_legacy'] == true) {
             description = "Riwayat Lama";
          } else {
             description = "${meta['bank_name'] ?? '-'} - ${meta['account_number'] ?? '-'}";
          }
        } else if (type == 'TOPUP') {
          title = "Top Up";
          description = meta['provider']?.toString() ?? 'System';
          
        } else if (type == 'EXCHANGE') {
          // --- LOGIKA BARU UNTUK EXCHANGE ---
          title = "Jual Crypto";
          final pair = meta['pair'] ?? '';
          if (meta['action'] == 'SELL') {
             description = "Jual ${row[1]} ke IDR"; // e.g. "Jual 0.001 ke IDR"
          } else {
             description = "Terima IDR dari $pair";
          }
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