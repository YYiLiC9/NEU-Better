const campusGatewayUsageHint = '联机网关后获取更多信息';

String formatCampusBalance(double? balance) =>
    balance == null ? '—' : '¥${balance.toStringAsFixed(2)}';

/// 与学校 `:8800` 账单统计一致的十进制流量格式（1 GB = 1,000,000,000 B）。
String formatCampusTraffic(int? bytes) {
  if (bytes == null || bytes < 0) return '—';
  const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  return '${value.toStringAsFixed(unit == 0 ? 0 : 2)} ${units[unit]}';
}

/// 格式化网关累计在线时长。
String formatCampusDuration(int? seconds) {
  if (seconds == null || seconds < 0) return '—';
  if (seconds < 60) return '$seconds秒';
  if (seconds < 3600) return '${seconds ~/ 60}分';
  if (seconds < 86400) {
    final hours = seconds ~/ 3600;
    final mins = (seconds % 3600) ~/ 60;
    return mins == 0 ? '$hours小时' : '$hours小时$mins分';
  }
  final days = seconds ~/ 86400;
  final hours = (seconds % 86400) ~/ 3600;
  return hours == 0 ? '$days天' : '$days天$hours小时';
}
