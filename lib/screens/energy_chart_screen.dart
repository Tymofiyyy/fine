// lib/screens/energy_chart_screen.dart - З БАЗОЮ ДАНИХ І СИНХРОНІЗАЦІЄЮ
import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'dart:async';
import 'dart:math';
import '../models/device.dart';
import '../models/energy_data.dart';
import '../services/energy_service.dart';
import '../providers/mqtt_provider.dart';
import '../providers/device_provider.dart';
import '../providers/auth_provider.dart';
import 'debug_screen.dart';

class EnergyChartScreen extends StatefulWidget {
  final Device device;

  const EnergyChartScreen({super.key, required this.device});

  @override
  State<EnergyChartScreen> createState() => _EnergyChartScreenState();
}

class _EnergyChartScreenState extends State<EnergyChartScreen>
    with SingleTickerProviderStateMixin {
  List<EnergyData> _filteredData = [];
  String _selectedPeriod = '24h';
  bool _isLoading = true;
  StreamSubscription? _mqttSubscription;
  final EnergyService _energyService = EnergyService();

  // Анімація для нових точок
  late AnimationController _animationController;
  late Animation<double> _pulseAnimation;

  // Статистика
  int _totalDataPoints = 0;
  DateTime? _lastUpdateTime;
  bool _isOnline = false;
  bool _isSyncing = false;

  final Map<String, String> _periodOptions = {
    '1h': '1 година',
    '6h': '6 годин',
    '24h': '24 години',
    '7d': '7 днів',
    '30d': '30 днів',
    'all': 'Весь час',
  };

  @override
  void initState() {
    super.initState();

    // Ініціалізуємо анімацію
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 800),
      vsync: this,
    );

    _pulseAnimation = Tween<double>(
      begin: 1.0,
      end: 1.3,
    ).animate(CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeInOut,
    ));

    // Завантажуємо дані при старті
    _loadData();

    // Підписуємось на оновлення MQTT
    _setupMqttListener();

    // Періодично оновлюємо дані
    Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted && !_isLoading) {
        _loadData();
      }
    });
  }

  void _setupMqttListener() {
    final mqttProvider = context.read<MqttProvider>();
    _mqttSubscription = mqttProvider.energyStream.listen((data) {
      if (data['deviceId'] == widget.device.deviceId && mounted) {
        setState(() {
          _lastUpdateTime = data['timestamp'] as DateTime;
          _isOnline = true;
        });

        // Анімуємо отримання нових даних
        _animationController.forward().then((_) {
          _animationController.reverse();
        });

        // Перезавантажуємо дані через 2 секунди
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted && !_isLoading) {
            _loadData();
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _animationController.dispose();
    _mqttSubscription?.cancel();
    super.dispose();
  }

  Future<void> _loadData() async {
    if (_isSyncing) return;

    try {
      setState(() {
        if (_filteredData.isEmpty) {
          _isLoading = true;
        }
        _isSyncing = true;
      });

      // Отримуємо дані з EnergyService (API + кеш)
      final data = await _energyService.getEnergyData(
        widget.device.deviceId,
        period: _selectedPeriod,
      );

      if (mounted) {
        setState(() {
          _filteredData = data;
          _totalDataPoints =
              _energyService.getCacheSize(widget.device.deviceId);
          _isLoading = false;
          _isSyncing = false;
        });
      }
    } catch (e) {
      print('Error loading energy data: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isSyncing = false;
        });
      }
    }
  }

  Future<void> _generateTestData() async {
    setState(() => _isLoading = true);

    try {
      await _energyService.generateTestData(widget.device.deviceId);
      await _loadData();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('✅ Тестові дані згенеровано та збережено в БД')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('❌ Помилка генерації даних: $e')),
        );
      }
    }
  }

  Future<void> _clearData() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Очистити дані?'),
        content: const Text(
            'Це видалить всі енергетичні дані як локально, так і на сервері. Ця дія незворотна.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Скасувати'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Видалити'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);

      try {
        await _energyService.clearData(widget.device.deviceId);
        await _loadData();

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('🗑️ Дані очищено')),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('❌ Помилка очищення: $e')),
          );
        }
      }
    }
  }

  Future<void> _syncWithServer() async {
    setState(() => _isSyncing = true);

    try {
      await _energyService.syncWithServer(widget.device.deviceId);
      await _loadData();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('✅ Синхронізація з сервером завершена')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('❌ Помилка синхронізації: $e')),
        );
      }
    } finally {
      setState(() => _isSyncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer3<MqttProvider, DeviceProvider, AuthProvider>(
      builder: (context, mqttProvider, deviceProvider, authProvider, _) {
        // Оновлюємо статус підключення
        _isOnline = mqttProvider.isConnected;

        // Отримуємо актуальний пристрій
        final currentDevice = deviceProvider.devices.firstWhere(
          (d) => d.deviceId == widget.device.deviceId,
          orElse: () => widget.device,
        );

        return Scaffold(
          appBar: AppBar(
            title: Text('Енергія - ${currentDevice.name}'),
            backgroundColor: const Color(0xFF3B82F6),
            foregroundColor: Colors.white,
            actions: [
              // Індикатор статусу підключення з анімацією
              AnimatedBuilder(
                animation: _pulseAnimation,
                builder: (context, child) {
                  return Transform.scale(
                    scale: _isOnline ? _pulseAnimation.value : 1.0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      margin: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: _isOnline ? Colors.green : Colors.red,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _isOnline ? Icons.cloud_done : Icons.cloud_off,
                            size: 16,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _isOnline ? 'ONLINE' : 'OFFLINE',
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              IconButton(
                icon: _isSyncing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor:
                              AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      )
                    : const Icon(Icons.refresh),
                onPressed: _isSyncing ? null : _loadData,
                tooltip: 'Оновити',
              ),
              PopupMenuButton<String>(
                onSelected: (value) {
                  switch (value) {
                    case 'debug':
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => DebugScreen(device: currentDevice),
                        ),
                      );
                      break;
                    case 'generate':
                      _generateTestData();
                      break;
                    case 'clear':
                      _clearData();
                      break;
                    case 'sync':
                      _syncWithServer();
                      break;
                  }
                },
                itemBuilder: (context) => [
                  const PopupMenuItem(
                    value: 'debug',
                    child: Row(
                      children: [
                        Icon(Icons.bug_report, color: Colors.orange),
                        SizedBox(width: 8),
                        Text('Debug MQTT'),
                      ],
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: 'sync',
                    child: Row(
                      children: [
                        Icon(Icons.sync, color: Colors.blue),
                        SizedBox(width: 8),
                        Text('Синхронізувати з сервером'),
                      ],
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: 'generate',
                    child: Row(
                      children: [
                        Icon(Icons.science, color: Colors.blue),
                        SizedBox(width: 8),
                        Text('Тестові дані'),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'clear',
                    child: Row(
                      children: [
                        Icon(Icons.delete_outline, color: Colors.red),
                        SizedBox(width: 8),
                        Text('Очистити'),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          body: _isLoading && _filteredData.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    // Статус панель
                    _buildStatusPanel(currentDevice),

                    // Селектор періоду
                    _buildPeriodSelector(),

                    // Статистика
                    if (_filteredData.isNotEmpty) _buildStatistics(),

                    const SizedBox(height: 8),

                    // Графіки
                    Expanded(
                      child: _filteredData.length < 2
                          ? _buildEmptyState()
                          : _buildCharts(currentDevice),
                    ),
                  ],
                ),
        );
      },
    );
  }

  Widget _buildStatusPanel(Device device) {
    final hasData = _filteredData.isNotEmpty;
    final currentPower = device.status?.powerKw ?? 0.0;
    final currentEnergy = device.status?.energyKwh ?? 0.0;
    final lastFetch = _energyService.getLastFetchTime(widget.device.deviceId);

    return Container(
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: hasData ? Colors.green[50] : Colors.orange[50],
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: hasData ? Colors.green : Colors.orange,
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                hasData
                    ? Icons.storage
                    : Icons
                        .hourglass_empty, // Замінили Icons.database на Icons.storage
                color: hasData ? Colors.green : Colors.orange,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasData
                          ? 'Дані синхронізуються з базою даних'
                          : 'Очікування даних...',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      'Показано: ${_filteredData.length} | Всього в кеші: $_totalDataPoints',
                      style: const TextStyle(fontSize: 12),
                    ),
                    if (lastFetch != null)
                      Text(
                        'Останнє завантаження: ${DateFormat('HH:mm:ss').format(lastFetch)}',
                        style:
                            const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                  ],
                ),
              ),
              // Поточні значення
              AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.1),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    Text(
                      '${currentPower.toStringAsFixed(2)} kW',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: Colors.orange,
                      ),
                    ),
                    const Text(
                      'Зараз',
                      style: TextStyle(fontSize: 10, color: Colors.grey),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // Індикатор синхронізації
          if (_isSyncing) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Text(
                  'Синхронізація з сервером...',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.blue[700],
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            ),
          ],

          // Час останнього оновлення від MQTT
          if (_lastUpdateTime != null) ...[
            const SizedBox(height: 4),
            Text(
              'MQTT оновлення: ${DateFormat('HH:mm:ss').format(_lastUpdateTime!)}',
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPeriodSelector() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: _periodOptions.entries.map((entry) {
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(entry.value),
                selected: _selectedPeriod == entry.key,
                onSelected: (selected) {
                  if (selected) {
                    setState(() {
                      _selectedPeriod = entry.key;
                    });
                    _loadData();
                  }
                },
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildStatistics() {
    if (_filteredData.isEmpty) return const SizedBox();

    final powers = _filteredData.map((e) => e.powerKw).toList();
    final minPower = powers.reduce(min);
    final maxPower = powers.reduce(max);
    final avgPower = powers.reduce((a, b) => a + b) / powers.length;
    final lastPower = _filteredData.last.powerKw;
    final lastEnergy = _filteredData.last.energyKwh;
    final firstEnergy = _filteredData.first.energyKwh;
    final energyGenerated = lastEnergy - firstEnergy;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _StatCard(
                title: 'Мін',
                value: '${minPower.toStringAsFixed(2)} kW',
                icon: Icons.arrow_downward,
                color: Colors.blue,
              ),
              _StatCard(
                title: 'Макс',
                value: '${maxPower.toStringAsFixed(2)} kW',
                icon: Icons.arrow_upward,
                color: Colors.red,
              ),
              _StatCard(
                title: 'Середнє',
                value: '${avgPower.toStringAsFixed(2)} kW',
                icon: Icons.trending_flat,
                color: Colors.purple,
              ),
              _StatCard(
                title: 'Зараз',
                value: '${lastPower.toStringAsFixed(2)} kW',
                icon: Icons.flash_on,
                color: Colors.orange,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _StatCard(
                title: 'Всього',
                value: '${lastEnergy.toStringAsFixed(1)} kWh',
                icon: Icons.battery_full,
                color: Colors.green,
              ),
              _StatCard(
                title: 'Згенеровано',
                value: '${energyGenerated.toStringAsFixed(2)} kWh',
                icon: Icons.add_circle,
                color: Colors.teal,
              ),
              _StatCard(
                title: 'Записів',
                value: '${_filteredData.length}',
                icon: Icons.data_usage,
                color: Colors.indigo,
              ),
              _StatCard(
                title: 'Період',
                value: _periodOptions[_selectedPeriod] ?? _selectedPeriod,
                icon: Icons.schedule,
                color: Colors.grey,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.show_chart,
            size: 80,
            color: Colors.grey[300],
          ),
          const SizedBox(height: 16),
          Text(
            _filteredData.isEmpty
                ? 'Немає даних для відображення'
                : 'Потрібно мінімум 2 точки (є ${_filteredData.length})',
            style: const TextStyle(fontSize: 16, color: Colors.grey),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          const Text(
            'Дані збираються автоматично в базу даних\nабо згенеруйте тестові дані',
            style: TextStyle(fontSize: 14, color: Colors.grey),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          ElevatedButton.icon(
            onPressed: _generateTestData,
            icon: const Icon(Icons.science),
            label: const Text('Згенерувати тестові дані'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blue,
            ),
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: _syncWithServer,
            icon: const Icon(Icons.sync),
            label: const Text('Синхронізувати з сервером'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.green,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCharts(Device device) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          _ChartCard(
            title: 'Потужність (kW)',
            subtitle: 'Дані з бази даних',
            child: SizedBox(
              height: 200,
              child: _buildPowerChart(),
            ),
          ),
          const SizedBox(height: 16),
          _ChartCard(
            title: 'Накопичена енергія (kWh)',
            subtitle: 'Дані з бази даних',
            child: SizedBox(
              height: 200,
              child: _buildEnergyChart(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPowerChart() {
    if (_filteredData.length < 2) return const SizedBox();

    final spots = _filteredData.map((data) {
      return FlSpot(
        data.timestamp.millisecondsSinceEpoch.toDouble(),
        data.powerKw,
      );
    }).toList();

    final double minX = spots.first.x;
    final double maxX = spots.last.x;
    final powers = spots.map((s) => s.y).toList();
    final double maxY = powers.reduce(max) * 1.2;
    final double minY = 0;

    return LineChart(
      LineChartData(
        gridData: const FlGridData(show: true),
        titlesData: FlTitlesData(
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 30,
              interval: (maxX - minX) / 4,
              getTitlesWidget: (value, meta) {
                final date = DateTime.fromMillisecondsSinceEpoch(value.toInt());
                return SideTitleWidget(
                  axisSide: meta.axisSide,
                  child: Text(
                    DateFormat('HH:mm').format(date),
                    style: const TextStyle(fontSize: 10),
                  ),
                );
              },
            ),
          ),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 40,
              getTitlesWidget: (value, meta) {
                return Text(
                  value.toStringAsFixed(1),
                  style: const TextStyle(fontSize: 12),
                );
              },
            ),
          ),
          rightTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          topTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        ),
        borderData: FlBorderData(show: true),
        minX: minX,
        maxX: maxX,
        minY: minY,
        maxY: maxY > 0 ? maxY : 5,
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: true,
            curveSmoothness: 0.3,
            color: Colors.orange,
            barWidth: 3,
            dotData: FlDotData(
              show: spots.length <= 100,
              getDotPainter: (spot, percent, barData, index) {
                // Виділяємо останню точку
                final isLast = index == spots.length - 1;
                return FlDotCirclePainter(
                  radius: isLast ? 5 : 3,
                  color:
                      isLast ? Colors.orange : Colors.orange.withOpacity(0.8),
                  strokeWidth: isLast ? 2 : 1,
                  strokeColor: Colors.white,
                );
              },
            ),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                colors: [
                  Colors.orange.withOpacity(0.3),
                  Colors.orange.withOpacity(0.1),
                ],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
            ),
          ),
        ],
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipItems: (spots) {
              return spots.map((spot) {
                final date =
                    DateTime.fromMillisecondsSinceEpoch(spot.x.toInt());
                return LineTooltipItem(
                  '${spot.y.toStringAsFixed(2)} kW\n${DateFormat('HH:mm:ss').format(date)}',
                  const TextStyle(color: Colors.white, fontSize: 12),
                );
              }).toList();
            },
          ),
        ),
      ),
    );
  }

  Widget _buildEnergyChart() {
    if (_filteredData.length < 2) return const SizedBox();

    final spots = _filteredData.map((data) {
      return FlSpot(
        data.timestamp.millisecondsSinceEpoch.toDouble(),
        data.energyKwh,
      );
    }).toList();

    final double minX = spots.first.x;
    final double maxX = spots.last.x;
    final energies = spots.map((s) => s.y).toList();
    final double minY = energies.reduce(min) * 0.9;
    final double maxY = energies.reduce(max) * 1.1;

    return LineChart(
      LineChartData(
        gridData: const FlGridData(show: true),
        titlesData: FlTitlesData(
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 30,
              interval: (maxX - minX) / 4,
              getTitlesWidget: (value, meta) {
                final date = DateTime.fromMillisecondsSinceEpoch(value.toInt());
                return SideTitleWidget(
                  axisSide: meta.axisSide,
                  child: Text(
                    DateFormat('HH:mm').format(date),
                    style: const TextStyle(fontSize: 10),
                  ),
                );
              },
            ),
          ),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 50,
              getTitlesWidget: (value, meta) {
                return Text(
                  value.toStringAsFixed(2),
                  style: const TextStyle(fontSize: 12),
                );
              },
            ),
          ),
          rightTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          topTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        ),
        borderData: FlBorderData(show: true),
        minX: minX,
        maxX: maxX,
        minY: minY >= 0 ? minY : 0,
        maxY: maxY > 0 ? maxY : 10,
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: true,
            curveSmoothness: 0.3,
            color: Colors.green,
            barWidth: 3,
            dotData: FlDotData(
              show: spots.length <= 100,
              getDotPainter: (spot, percent, barData, index) {
                // Виділяємо останню точку
                final isLast = index == spots.length - 1;
                return FlDotCirclePainter(
                  radius: isLast ? 5 : 3,
                  color: isLast ? Colors.green : Colors.green.withOpacity(0.8),
                  strokeWidth: isLast ? 2 : 1,
                  strokeColor: Colors.white,
                );
              },
            ),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                colors: [
                  Colors.green.withOpacity(0.3),
                  Colors.green.withOpacity(0.1),
                ],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
            ),
          ),
        ],
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipItems: (spots) {
              return spots.map((spot) {
                final date =
                    DateTime.fromMillisecondsSinceEpoch(spot.x.toInt());
                return LineTooltipItem(
                  '${spot.y.toStringAsFixed(2)} kWh\n${DateFormat('HH:mm:ss').format(date)}',
                  const TextStyle(color: Colors.white, fontSize: 12),
                );
              }).toList();
            },
          ),
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;
  final Color color;

  const _StatCard({
    super.key,
    required this.title,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 18),
              const SizedBox(height: 4),
              Text(
                title,
                style: const TextStyle(fontSize: 9, color: Colors.grey),
                textAlign: TextAlign.center,
              ),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChartCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget child;

  const _ChartCard({
    required this.title,
    this.subtitle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (subtitle != null)
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: Colors.blue,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.blue.withOpacity(0.5),
                              blurRadius: 4,
                              spreadRadius: 1,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        subtitle!,
                        style: const TextStyle(
                          fontSize: 10,
                          color: Colors.blue,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
  }
}
