// lib/services/energy_service.dart - ПОВНИЙ ВИПРАВЛЕНИЙ КОД
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/energy_data.dart';
import '../services/api_service.dart';

class EnergyService {
  static final EnergyService _instance = EnergyService._internal();
  factory EnergyService() => _instance;
  EnergyService._internal();

  final ApiService _apiService = ApiService();

  // Кеш для швидкого доступу
  final Map<String, List<EnergyData>> _cache = {};
  final Map<String, DateTime> _lastFetch = {};

  // Флаг для синхронізації
  final Map<String, bool> _isSyncing = {};

  // === ГОЛОВНИЙ МЕТОД ДЛЯ MQTT ДАНИХ: ЗАВЖДИ ДОДАЄ ===
  Future<void> addEnergyData(String deviceId, EnergyData data) async {
    try {
      // Ініціалізуємо кеш якщо потрібно
      if (!_cache.containsKey(deviceId)) {
        await _loadFromLocalStorage(deviceId);
        if (!_cache.containsKey(deviceId)) {
          _cache[deviceId] = [];
        }
      }

      // ✨ КРИТИЧНО: Завжди додаємо MQTT дані БЕЗ перевірок на дублікати
      // Це гарантує що всі точки від ESP32 будуть збережені

      _cache[deviceId]!.add(data);

      // Сортуємо за часом
      _cache[deviceId]!.sort((a, b) => a.timestamp.compareTo(b.timestamp));

      print(
          '✅ EnergyService: Added MQTT data point #${_cache[deviceId]!.length} - ${data.powerKw} kW at ${data.timestamp.toString().substring(11, 19)}');

      // Зберігаємо локально НЕГАЙНО
      await _saveToLocalStorage(deviceId);

      // Відправляємо в API асинхронно (не блокуємо)
      _sendToAPI(deviceId, data);

      // Очищуємо дуже старі дані (більше 30 днів) тільки якщо дуже багато
      if (_cache[deviceId]!.length > 10000) {
        _cleanOldData(deviceId);
      }
    } catch (e) {
      print('EnergyService: Error adding MQTT data: $e');
    }
  }

  // === ОТРИМАННЯ ДАНИХ (для UI) ===
  Future<List<EnergyData>> getEnergyData(String deviceId,
      {String period = '24h'}) async {
    try {
      print('EnergyService: Getting data for $deviceId, period: $period');

      // Завантажуємо з кешу спочатку
      if (!_cache.containsKey(deviceId)) {
        await _loadFromLocalStorage(deviceId);
      }

      // Перевіряємо чи потрібно оновити з API (але НЕ блокуємо MQTT дані)
      final shouldFetch = _shouldFetchFromAPI(deviceId);

      if (shouldFetch) {
        // Запускаємо в фоні, не чекаємо
        _fetchFromAPI(deviceId, period);
      }

      // Повертаємо відфільтровані дані з кешу НЕГАЙНО
      final allData = _cache[deviceId] ?? [];
      return _filterByPeriod(allData, period);
    } catch (e) {
      print('EnergyService: Error getting data: $e');
      // Повертаємо кешовані дані навіть при помилці
      return _filterByPeriod(_cache[deviceId] ?? [], period);
    }
  }

  // === ОЧИЩЕННЯ ДАНИХ ===
  Future<void> clearData(String deviceId) async {
    try {
      _cache.remove(deviceId);
      _lastFetch.remove(deviceId);

      // Очищуємо локальне сховище
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('energy_$deviceId');
      await prefs.remove('energy_last_fetch_$deviceId');

      // Очищуємо на сервері (тільки якщо є токен)
      try {
        await _apiService.clearEnergyData(
            null, deviceId); // Токен додається автоматично
        print('EnergyService: Cleared data on server');
      } catch (e) {
        print('EnergyService: Could not clear server data: $e');
      }

      print('EnergyService: All data cleared for $deviceId');
    } catch (e) {
      print('EnergyService: Error clearing data: $e');
    }
  }

  // === ГЕНЕРАЦІЯ ТЕСТОВИХ ДАНИХ ===
  Future<void> generateTestData(String deviceId) async {
    await clearData(deviceId);

    final now = DateTime.now();
    double totalEnergy = 0.0;

    // Генеруємо дані за останні 24 години (кожні 5 хвилин)
    for (int i = 0; i < 288; i++) {
      final timestamp = now.subtract(Duration(minutes: (287 - i) * 5));
      final hour = timestamp.hour;

      // Реалістична потужність залежно від часу доби
      double power;
      if (hour >= 6 && hour < 18) {
        // День: від 0.5 до 3.5 kW
        power = 1.5 + 2.0 * (1 - (hour - 12).abs() / 6) + (i % 10) * 0.1;
      } else {
        // Ніч: дуже мало
        power = 0.05 + (i % 5) * 0.01;
      }

      totalEnergy += power * (5.0 / 60.0); // kWh за 5 хвилин

      final energyData = EnergyData(
        deviceId: deviceId,
        powerKw: double.parse(power.toStringAsFixed(3)),
        energyKwh: double.parse(totalEnergy.toStringAsFixed(3)),
        timestamp: timestamp,
      );

      // Додаємо через основний метод
      await addEnergyData(deviceId, energyData);
    }

    print(
        'EnergyService: Generated ${_cache[deviceId]?.length ?? 0} test points');
  }

  // === ПРИВАТНІ МЕТОДИ ===

  bool _shouldFetchFromAPI(String deviceId) {
    final lastFetch = _lastFetch[deviceId];
    if (lastFetch == null) return true;

    // Оновлюємо з API рідше щоб не блокувати MQTT дані
    return DateTime.now().difference(lastFetch).inMinutes > 5; // Кожні 5 хвилин
  }

  Future<void> _fetchFromAPI(String deviceId, String period) async {
    if (_isSyncing[deviceId] == true) return;

    try {
      _isSyncing[deviceId] = true;
      print('EnergyService: Background API fetch for $deviceId');

      final apiData =
          await _apiService.getEnergyData(null, deviceId, period: period);

      if (apiData.isNotEmpty) {
        // Об'єднуємо API дані з локальним кешем БЕЗ втрати MQTT даних
        final existingData = _cache[deviceId] ?? [];
        final combinedData = <EnergyData>[];

        // Спочатку додаємо всі локальні MQTT дані
        combinedData.addAll(existingData);

        // Потім додаємо API дані які не дублюються з локальними
        for (final api in apiData) {
          final isDuplicate = existingData.any((local) =>
              local.timestamp.difference(api.timestamp).inSeconds.abs() < 5);
          if (!isDuplicate) {
            combinedData.add(api);
          }
        }

        // Сортуємо і зберігаємо
        combinedData.sort((a, b) => a.timestamp.compareTo(b.timestamp));
        _cache[deviceId] = combinedData;

        await _saveToLocalStorage(deviceId);
        _lastFetch[deviceId] = DateTime.now();

        print('EnergyService: Merged ${combinedData.length} total data points');
      }
    } catch (e) {
      print('EnergyService: Background API fetch error: $e');
    } finally {
      _isSyncing[deviceId] = false;
    }
  }

  Future<void> _sendToAPI(String deviceId, EnergyData data) async {
    try {
      // Не чекаємо результат - відправляємо в фоні
      _apiService.addEnergyData(null, deviceId, data).then((_) {
        // Не логуємо кожну відправку щоб не засмічувати консоль
        // print('✅ EnergyService: Sent to API - ${data.powerKw} kW');
      }).catchError((error) {
        // Тільки логуємо критичні помилки
        if (!error.toString().contains('401')) {
          print('⚠️ EnergyService: API send failed: $error');
        }
      });
    } catch (e) {
      // Не кидаємо помилку - локальні дані важливіші
    }
  }

  List<EnergyData> _filterByPeriod(List<EnergyData> data, String period) {
    final now = DateTime.now();

    switch (period) {
      case '1h':
        return data
            .where((d) => now.difference(d.timestamp).inHours <= 1)
            .toList();
      case '6h':
        return data
            .where((d) => now.difference(d.timestamp).inHours <= 6)
            .toList();
      case '24h':
        return data
            .where((d) => now.difference(d.timestamp).inHours <= 24)
            .toList();
      case '7d':
        return data
            .where((d) => now.difference(d.timestamp).inDays <= 7)
            .toList();
      case '30d':
        return data
            .where((d) => now.difference(d.timestamp).inDays <= 30)
            .toList();
      case 'all':
        return data;
      default:
        return data
            .where((d) => now.difference(d.timestamp).inHours <= 24)
            .toList();
    }
  }

  void _cleanOldData(String deviceId) {
    if (!_cache.containsKey(deviceId)) return;

    final cutoffDate = DateTime.now().subtract(const Duration(days: 30));
    final originalCount = _cache[deviceId]!.length;

    _cache[deviceId]!
        .removeWhere((data) => data.timestamp.isBefore(cutoffDate));

    // Також обмежуємо загальну кількість тільки якщо дуже багато
    if (_cache[deviceId]!.length > 8000) {
      _cache[deviceId] =
          _cache[deviceId]!.sublist(_cache[deviceId]!.length - 8000);
    }

    if (_cache[deviceId]!.length < originalCount) {
      print(
          'EnergyService: Cleaned ${originalCount - _cache[deviceId]!.length} old records');
    }
  }

  Future<void> _saveToLocalStorage(String deviceId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = _cache[deviceId] ?? [];

      if (data.isEmpty) return;

      // Зберігаємо всі дані (не обмежуємо тут)
      final jsonList = data.map((e) => e.toJson()).toList();

      await prefs.setString('energy_$deviceId', json.encode(jsonList));

      // Зберігаємо час останнього запиту до API
      final lastFetch = _lastFetch[deviceId];
      if (lastFetch != null) {
        await prefs.setString(
            'energy_last_fetch_$deviceId', lastFetch.toIso8601String());
      }

      // Не логуємо кожне збереження щоб не засмічувати лог
    } catch (e) {
      print('EnergyService: Error saving locally: $e');
    }
  }

  Future<void> _loadFromLocalStorage(String deviceId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonString = prefs.getString('energy_$deviceId');

      if (jsonString != null && jsonString.isNotEmpty) {
        final jsonList = json.decode(jsonString) as List;
        _cache[deviceId] = jsonList.map((e) => EnergyData.fromJson(e)).toList();
        _cache[deviceId]!.sort((a, b) => a.timestamp.compareTo(b.timestamp));

        // Завантажуємо час останнього запиту
        final lastFetchString = prefs.getString('energy_last_fetch_$deviceId');
        if (lastFetchString != null) {
          _lastFetch[deviceId] = DateTime.parse(lastFetchString);
        }

        print(
            'EnergyService: Loaded ${_cache[deviceId]!.length} points from local storage');
      } else {
        _cache[deviceId] = [];
      }
    } catch (e) {
      print('EnergyService: Error loading from local storage: $e');
      _cache[deviceId] = [];
    }
  }

  // === ПУБЛІЧНІ ГЕТТЕРИ ДЛЯ СТАТИСТИКИ ===
  int getCacheSize(String deviceId) {
    return _cache[deviceId]?.length ?? 0;
  }

  DateTime? getLastFetchTime(String deviceId) {
    return _lastFetch[deviceId];
  }

  bool isSyncing(String deviceId) {
    return _isSyncing[deviceId] ?? false;
  }

  // === СИНХРОНІЗАЦІЯ З СЕРВЕРОМ ===
  Future<void> syncWithServer(String deviceId) async {
    try {
      print('EnergyService: Manual sync requested for $deviceId');
      await _fetchFromAPI(deviceId, 'all');
    } catch (e) {
      print('EnergyService: Sync error: $e');
      rethrow;
    }
  }

  // === СТАТИСТИКА ===
  Future<Map<String, dynamic>?> getEnergyStats(
      String deviceId, String period) async {
    try {
      return await _apiService.getEnergyStats(null, deviceId, period: period);
    } catch (e) {
      print('EnergyService: Error getting stats: $e');
      return null;
    }
  }

  // === МАСОВЕ ВІДПРАВЛЕННЯ НА СЕРВЕР ===
  Future<void> _sendBulkToAPI(
      String deviceId, List<EnergyData> dataList) async {
    try {
      // Відправляємо по частинах щоб не перевантажити сервер
      const batchSize = 50;
      for (int i = 0; i < dataList.length; i += batchSize) {
        final end =
            (i + batchSize < dataList.length) ? i + batchSize : dataList.length;
        final batch = dataList.sublist(i, end);

        for (final data in batch) {
          await _apiService.addEnergyData(null, deviceId, data);
        }

        // Невелика пауза між батчами
        await Future.delayed(const Duration(milliseconds: 100));
      }
      print('EnergyService: Sent ${dataList.length} data points to API');
    } catch (e) {
      print('EnergyService: Error sending bulk data to API: $e');
    }
  }
}

// Розширення для фільтрації (залишаємо для сумісності)
extension EnergyDataFilter on List<EnergyData> {
  List<EnergyData> lastHours(int hours) {
    final start = DateTime.now().subtract(Duration(hours: hours));
    return where((data) => data.timestamp.isAfter(start)).toList();
  }

  List<EnergyData> lastDays(int days) {
    final start = DateTime.now().subtract(Duration(days: days));
    return where((data) => data.timestamp.isAfter(start)).toList();
  }

  List<EnergyData> aggregate(Duration interval) {
    if (isEmpty) return [];

    final result = <EnergyData>[];
    final sorted = List<EnergyData>.from(this)
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

    DateTime currentInterval = sorted.first.timestamp;
    double sumPower = 0;
    double lastEnergy = 0;
    int count = 0;

    for (final data in sorted) {
      if (data.timestamp.difference(currentInterval) > interval) {
        if (count > 0) {
          result.add(EnergyData(
            deviceId: data.deviceId,
            powerKw: sumPower / count,
            energyKwh: lastEnergy,
            timestamp: currentInterval,
          ));
        }

        currentInterval = data.timestamp;
        sumPower = data.powerKw;
        lastEnergy = data.energyKwh;
        count = 1;
      } else {
        sumPower += data.powerKw;
        lastEnergy = data.energyKwh;
        count++;
      }
    }

    if (count > 0 && sorted.isNotEmpty) {
      result.add(EnergyData(
        deviceId: sorted.last.deviceId,
        powerKw: sumPower / count,
        energyKwh: lastEnergy,
        timestamp: currentInterval,
      ));
    }

    return result;
  }
}
