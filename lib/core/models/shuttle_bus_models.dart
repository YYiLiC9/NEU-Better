import 'package:flutter/foundation.dart';

/// 学生班车双向路线（对应 `book.neu.edu.cn` 的 `rule/56` 与 `rule/57`）。
enum ShuttleBusDirection {
  nanhuToHunnan(
    ruleId: 56,
    shortLabel: '南湖 → 浑南',
    officialName: '学生班车-南湖',
    departureCampus: '南湖校区',
    boardingPoint: '图书馆北侧广场',
    regularTimes: <String>['11:30', '16:30', '21:10'],
  ),
  hunnanToNanhu(
    ruleId: 57,
    shortLabel: '浑南 → 南湖',
    officialName: '学生班车-浑南',
    departureCampus: '浑南校区',
    boardingPoint: '学生第一宿舍东侧马路',
    regularTimes: <String>['08:00', '13:30', '17:30'],
  );

  const ShuttleBusDirection({
    required this.ruleId,
    required this.shortLabel,
    required this.officialName,
    required this.departureCampus,
    required this.boardingPoint,
    required this.regularTimes,
  });

  final int ruleId;
  final String shortLabel;
  final String officialName;
  final String departureCampus;
  final String boardingPoint;
  final List<String> regularTimes;

  static ShuttleBusDirection? fromRuleId(int? ruleId) {
    for (final direction in ShuttleBusDirection.values) {
      if (direction.ruleId == ruleId) return direction;
    }
    return null;
  }

  static ShuttleBusDirection? fromName(String? name) {
    for (final direction in ShuttleBusDirection.values) {
      if (direction.name == name) return direction;
    }
    return null;
  }
}

/// 下一班校车发车与预约截止倒计时。
@immutable
class ShuttleBusNextDeparture {
  const ShuttleBusNextDeparture({
    required this.direction,
    required this.departureAt,
    required this.isTomorrow,
    required this.remaining,
    required this.bookingDeadline,
    required this.canStillBook,
  });

  final ShuttleBusDirection direction;
  final DateTime departureAt;
  final bool isTomorrow;
  final Duration remaining;
  final DateTime bookingDeadline;
  final bool canStillBook;

  String get timeLabel =>
      '${departureAt.hour.toString().padLeft(2, '0')}:'
      '${departureAt.minute.toString().padLeft(2, '0')}';

  String get dayPrefix => isTomorrow ? '明日 ' : '';

  String get countdownText {
    final totalMinutes = remaining.inMinutes < 0 ? 0 : remaining.inMinutes;
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    if (hours > 0 && minutes > 0) return '$hours小时$minutes分';
    if (hours > 0) return '$hours小时';
    if (minutes > 0) return '$minutes分';
    return '即将发车';
  }
}

/// 根据常规发车时刻表计算下一班校车倒计时（发车前 12 小时关闭预约）。
ShuttleBusNextDeparture computeNextShuttleBus(
  ShuttleBusDirection direction,
  DateTime now,
) {
  DateTime parseTime(DateTime day, String hhmm) {
    final parts = hhmm.split(':');
    final hour = int.parse(parts[0]);
    final minute = int.parse(parts[1]);
    return DateTime(day.year, day.month, day.day, hour, minute);
  }

  DateTime? nextAt;
  var isTomorrow = false;
  for (final slot in direction.regularTimes) {
    final candidate = parseTime(now, slot);
    if (candidate.isAfter(now)) {
      nextAt = candidate;
      break;
    }
  }
  if (nextAt == null) {
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    nextAt = parseTime(tomorrow, direction.regularTimes.first);
    isTomorrow = true;
  }

  final remaining = nextAt.difference(now);
  final deadline = nextAt.subtract(const Duration(hours: 12));
  return ShuttleBusNextDeparture(
    direction: direction,
    departureAt: nextAt,
    isTomorrow: isTomorrow,
    remaining: remaining.isNegative ? Duration.zero : remaining,
    bookingDeadline: deadline,
    canStillBook: now.isBefore(deadline),
  );
}

/// 单个可预约班次时段。
@immutable
class ShuttleBusSlot {
  const ShuttleBusSlot({required this.id, required this.value});

  final int id;
  final String value;

  /// `11:30:00` -> `11:30`
  String get displayTime {
    final parts = value.trim().split(':');
    if (parts.length >= 2) {
      return '${parts[0].padLeft(2, '0')}:${parts[1].padLeft(2, '0')}';
    }
    return value.trim();
  }

  Map<String, dynamic> toJson() => <String, dynamic>{'id': id, 'value': value};

  static ShuttleBusSlot? fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    final id = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
    final value = (json['value'] ?? '').toString().trim();
    if (id == null || value.isEmpty || value == '无') return null;
    return ShuttleBusSlot(id: id, value: value);
  }
}

/// 某一日期下的可预约班次列表。
@immutable
class ShuttleBusDaySlots {
  const ShuttleBusDaySlots({required this.date, required this.slots});

  final String date;
  final List<ShuttleBusSlot> slots;

  /// `2026-12-29` -> `12月29日`
  String get shortDateLabel {
    final parsed = DateTime.tryParse(date);
    if (parsed == null) return date;
    return '${parsed.month}月${parsed.day}日';
  }

  String get weekdayLabel {
    final parsed = DateTime.tryParse(date);
    if (parsed == null) return '';
    const labels = <String>['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return labels[parsed.weekday - 1];
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'date': date,
    'slots': slots.map((s) => s.toJson()).toList(growable: false),
  };

  static ShuttleBusDaySlots? fromJson(Map<String, dynamic> json) {
    final date = (json['date'] ?? '').toString().trim();
    if (date.isEmpty) return null;
    final rawSlots = json['slots'] ?? json['busTimeList'];
    final slots = <ShuttleBusSlot>[];
    if (rawSlots is List) {
      for (final item in rawSlots) {
        if (item is Map) {
          final parsed = ShuttleBusSlot.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (parsed != null) slots.add(parsed);
        }
      }
    }
    if (slots.isEmpty) return null;
    return ShuttleBusDaySlots(date: date, slots: List.unmodifiable(slots));
  }
}

/// 单个方向的在线预约规则与可约日期班次。
@immutable
class ShuttleBusRouteSchedule {
  const ShuttleBusRouteSchedule({
    required this.direction,
    this.requiresPay = true,
    this.canBookDay = 3,
    this.days = const <ShuttleBusDaySlots>[],
  });

  final ShuttleBusDirection direction;
  final bool requiresPay;
  final int canBookDay;
  final List<ShuttleBusDaySlots> days;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'direction': direction.name,
    'requiresPay': requiresPay,
    'canBookDay': canBookDay,
    'days': days.map((d) => d.toJson()).toList(growable: false),
  };

  static ShuttleBusRouteSchedule? fromJson(Map<String, dynamic> json) {
    final direction = ShuttleBusDirection.fromName(json['direction']?.toString());
    if (direction == null) return null;
    final rawDays = json['days'];
    final days = <ShuttleBusDaySlots>[];
    if (rawDays is List) {
      for (final item in rawDays) {
        if (item is Map) {
          final parsed = ShuttleBusDaySlots.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (parsed != null) days.add(parsed);
        }
      }
    }
    final rawCanBook = json['canBookDay'];
    final canBookDay = rawCanBook is int
        ? rawCanBook
        : int.tryParse(rawCanBook?.toString() ?? '') ?? 3;
    return ShuttleBusRouteSchedule(
      direction: direction,
      requiresPay: json['requiresPay'] != false,
      canBookDay: canBookDay,
      days: List.unmodifiable(days),
    );
  }
}

/// 校车预约订单状态（与 `book.neu.edu.cn` 官方定义对齐）。
enum ShuttleBusOrderStatus {
  booked(0, '已预约'),
  checkedIn(1, '已核销'),
  checkedOut(2, '已出场'),
  completed(3, '已完成'),
  cancelled(4, '已取消'),
  closed(5, '已关闭'),
  expired(6, '已过期'),
  unpaid(7, '待支付'),
  unknown(-1, '未知');

  const ShuttleBusOrderStatus(this.code, this.label);

  final int code;
  final String label;

  static ShuttleBusOrderStatus fromCode(int? code) {
    for (final status in ShuttleBusOrderStatus.values) {
      if (status.code == code) return status;
    }
    return ShuttleBusOrderStatus.unknown;
  }
}

/// 单条学生班车预约订单。
@immutable
class ShuttleBusOrder {
  const ShuttleBusOrder({
    required this.id,
    required this.sn,
    required this.ruleId,
    required this.ruleName,
    required this.bookDate,
    required this.periodName,
    this.periodStartTime,
    required this.status,
    this.canCancel = false,
    this.cancelCloseTime,
    this.accessTime,
    this.totalPriceFen,
    this.createTime,
  });

  final String id;
  final String sn;
  final int ruleId;
  final String ruleName;
  final String bookDate;
  final String periodName;
  final DateTime? periodStartTime;
  final ShuttleBusOrderStatus status;
  final bool canCancel;
  final DateTime? cancelCloseTime;
  final DateTime? accessTime;
  final int? totalPriceFen;
  final DateTime? createTime;

  ShuttleBusDirection? get direction => ShuttleBusDirection.fromRuleId(ruleId);

  String get displayDirection => direction?.shortLabel ?? ruleName;

  String get displayPeriod {
    final parts = periodName.trim().split(':');
    if (parts.length >= 2) {
      return '${parts[0].padLeft(2, '0')}:${parts[1].padLeft(2, '0')}';
    }
    return periodName.trim();
  }

  String get priceYuanText {
    final fen = totalPriceFen;
    if (fen == null) return '¥2.00';
    return '¥${(fen / 100).toStringAsFixed(2)}';
  }

  bool canCancelNow(DateTime now) {
    if (!canCancel || status != ShuttleBusOrderStatus.booked) return false;
    final closeAt = cancelCloseTime;
    if (closeAt != null && !now.isBefore(closeAt)) return false;
    return true;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'sn': sn,
    'ruleId': ruleId,
    'ruleName': ruleName,
    'bookDate': bookDate,
    'periodName': periodName,
    if (periodStartTime != null)
      'periodStartTime': periodStartTime!.toIso8601String(),
    'status': status.code,
    'canCancel': canCancel ? 1 : 0,
    if (cancelCloseTime != null)
      'cancelCloseTime': cancelCloseTime!.toIso8601String(),
    if (accessTime != null) 'accessTime': accessTime!.toIso8601String(),
    if (totalPriceFen != null) 'totalPriceFen': totalPriceFen,
    if (createTime != null) 'createTime': createTime!.toIso8601String(),
  };

  static ShuttleBusOrder? fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString().trim();
    if (id.isEmpty) return null;
    final ruleId = _asInt(json['ruleId']) ?? 0;
    final statusCode = _asInt(json['status']);
    final rawDate = (json['bookDate'] ?? '').toString().trim();
    final bookDate = rawDate.length >= 10 ? rawDate.substring(0, 10) : rawDate;
    final rawPrice = json['totalPriceFen'] ?? json['totalPrice'] ?? json['price'];
    final rawCanCancel = json['canCancel'];
    final canCancel =
        rawCanCancel == true || rawCanCancel == 1 || rawCanCancel == '1';
    return ShuttleBusOrder(
      id: id,
      sn: (json['sn'] ?? json['bookNo'] ?? '').toString().trim(),
      ruleId: ruleId,
      ruleName: (json['ruleName'] ?? '').toString().trim(),
      bookDate: bookDate,
      periodName: (json['bookPeriodName'] ?? json['periodName'] ?? '')
          .toString()
          .trim(),
      periodStartTime: _asDateTime(
        json['bookPeriodStartTime'] ?? json['periodStartTime'],
      ),
      status: ShuttleBusOrderStatus.fromCode(statusCode),
      canCancel: canCancel,
      cancelCloseTime: _asDateTime(json['cancelCloseTime']),
      accessTime: _asDateTime(json['accessTime']),
      totalPriceFen: _asInt(rawPrice),
      createTime: _asDateTime(json['createTime']),
    );
  }
}

/// 校车支付网关参数（对接 `pay.neu.edu.cn/PayPreService/showselect`）。
@immutable
class ShuttleBusPayParams {
  const ShuttleBusPayParams({
    required this.sign,
    required this.jsonData,
    required this.partnerid,
    this.orderId,
  });

  final String sign;
  final String jsonData;
  final String partnerid;
  final String? orderId;

  /// 与官方前端 JS 完全一致的拼接方式，避免对 `jsonData` 二次 URL 编码导致验签失败。
  String get paymentUrl =>
      'https://pay.neu.edu.cn/PayPreService/showselect'
      '?sign=$sign&jsonData=$jsonData&partnerid=$partnerid';
}

/// 校车预约页面完整数据快照。
@immutable
class ShuttleBusSnapshot {
  const ShuttleBusSnapshot({
    required this.schedules,
    required this.orders,
    required this.fetchedAt,
  });

  final Map<ShuttleBusDirection, ShuttleBusRouteSchedule> schedules;
  final List<ShuttleBusOrder> orders;
  final DateTime fetchedAt;

  ShuttleBusRouteSchedule? scheduleFor(ShuttleBusDirection direction) =>
      schedules[direction];

  List<ShuttleBusOrder> get unpaidOrders => orders
      .where((order) => order.status == ShuttleBusOrderStatus.unpaid)
      .toList(growable: false);

  /// 距离当前时间最近的一笔未发车「已预约」订单。
  ShuttleBusOrder? upcomingBookedOrder(DateTime now) {
    ShuttleBusOrder? best;
    for (final order in orders) {
      if (order.status != ShuttleBusOrderStatus.booked) continue;
      final start = order.periodStartTime;
      if (start != null && !start.isAfter(now)) continue;
      if (best == null) {
        best = order;
      } else {
        final bestStart = best.periodStartTime;
        if (start != null && bestStart != null && start.isBefore(bestStart)) {
          best = order;
        }
      }
    }
    return best;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'schedules': <String, dynamic>{
      for (final entry in schedules.entries)
        entry.key.name: entry.value.toJson(),
    },
    'orders': orders.map((o) => o.toJson()).toList(growable: false),
    'fetchedAt': fetchedAt.toIso8601String(),
  };

  static ShuttleBusSnapshot? fromJson(Map<String, dynamic> json) {
    final schedules = <ShuttleBusDirection, ShuttleBusRouteSchedule>{};
    final rawSchedules = json['schedules'];
    if (rawSchedules is Map) {
      for (final entry in rawSchedules.entries) {
        final value = entry.value;
        if (value is Map) {
          final parsed = ShuttleBusRouteSchedule.fromJson(
            Map<String, dynamic>.from(value),
          );
          if (parsed != null) schedules[parsed.direction] = parsed;
        }
      }
    }
    final orders = <ShuttleBusOrder>[];
    final rawOrders = json['orders'];
    if (rawOrders is List) {
      for (final item in rawOrders) {
        if (item is Map) {
          final parsed = ShuttleBusOrder.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (parsed != null) orders.add(parsed);
        }
      }
    }
    final fetchedAt =
        DateTime.tryParse((json['fetchedAt'] ?? '').toString()) ??
        DateTime.fromMillisecondsSinceEpoch(0);
    return ShuttleBusSnapshot(
      schedules: Map.unmodifiable(schedules),
      orders: List.unmodifiable(orders),
      fetchedAt: fetchedAt,
    );
  }
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

DateTime? _asDateTime(Object? value) {
  if (value is DateTime) return value;
  if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
  if (value is String && value.trim().isNotEmpty) {
    return DateTime.tryParse(value.trim());
  }
  return null;
}
