import 'package:flutter/foundation.dart';

/// 校园卡流水自动分类。
enum CampusCardBillCategory {
  dining('食堂餐饮'),
  market('超市购物'),
  utility('淋浴水电'),
  bus('校车交通'),
  recharge('充值补助'),
  other('其他消费');

  const CampusCardBillCategory(this.label);

  final String label;
}

final RegExp _incomeKeywordPattern = RegExp(
  r'充值|补助|补贴|圈存|退款|退费|存款|发放|转入|领取',
);
final RegExp _diningKeywordPattern = RegExp(
  r'食堂|餐厅|餐费|餐饮|美食|咖啡|奶茶|饮品|面包|烘焙|风味|档口|清真|面馆|小吃|水果|煎饼',
);
final RegExp _busKeywordPattern = RegExp(r'班车|校车|公交|交通|乘车');
final RegExp _utilityKeywordPattern = RegExp(
  r'淋浴|洗浴|浴池|热水|饮水|水控|电费|购电|洗衣|开水',
);
final RegExp _marketKeywordPattern = RegExp(
  r'超市|便利|商店|购物|书店|打印|文印|美宜佳|罗森|7-11',
);

/// 判断摘要是否属于充值/补助/退款类收入。
bool isCampusCardIncomeSubject(String subject) =>
    _incomeKeywordPattern.hasMatch(subject);

/// 根据摘要、商户与金额符号推断流水分类。
CampusCardBillCategory classifyCampusCardBill({
  required String subject,
  required String station,
  required double amount,
}) {
  final combined = '$subject $station';
  if (amount > 0 || _incomeKeywordPattern.hasMatch(combined)) {
    return CampusCardBillCategory.recharge;
  }
  if (_diningKeywordPattern.hasMatch(combined)) {
    return CampusCardBillCategory.dining;
  }
  if (_busKeywordPattern.hasMatch(combined)) {
    return CampusCardBillCategory.bus;
  }
  if (_utilityKeywordPattern.hasMatch(combined)) {
    return CampusCardBillCategory.utility;
  }
  if (_marketKeywordPattern.hasMatch(combined)) {
    return CampusCardBillCategory.market;
  }
  return CampusCardBillCategory.other;
}

/// 单条校园卡交易流水。
@immutable
class CampusCardBill {
  const CampusCardBill({
    required this.id,
    required this.time,
    required this.subject,
    required this.amount,
    this.fee,
    this.balanceAfter,
    this.station = '',
    required this.category,
  });

  final String id;
  final DateTime time;
  final String subject;

  /// 支出为负，充值/补助/退款为正。
  final double amount;
  final double? fee;
  final double? balanceAfter;
  final String station;
  final CampusCardBillCategory category;

  bool get isExpense => amount < 0;
  bool get isIncome => amount > 0;
  double get absAmount => amount.abs();
  String get displayTitle =>
      station.trim().isNotEmpty ? station.trim() : subject.trim();

  String get dateKey =>
      '${time.year.toString().padLeft(4, '0')}-'
      '${time.month.toString().padLeft(2, '0')}-'
      '${time.day.toString().padLeft(2, '0')}';

  String get timeLabel =>
      '${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'time': time.toIso8601String(),
    'subject': subject,
    'amount': amount,
    if (fee != null) 'fee': fee,
    if (balanceAfter != null) 'balanceAfter': balanceAfter,
    'station': station,
    'category': category.name,
  };

  static CampusCardBill? fromJson(Map<String, dynamic> json) {
    final time = DateTime.tryParse((json['time'] ?? '').toString());
    final rawAmount = json['amount'];
    final amount = rawAmount is num
        ? rawAmount.toDouble()
        : double.tryParse(rawAmount?.toString() ?? '');
    if (time == null || amount == null || !amount.isFinite) return null;
    final subject = (json['subject'] ?? '').toString().trim();
    final station = (json['station'] ?? '').toString().trim();
    final id = (json['id'] ?? '').toString().trim();
    final rawCat = (json['category'] ?? '').toString().trim();
    final category = CampusCardBillCategory.values.firstWhere(
      (c) => c.name == rawCat,
      orElse: () => classifyCampusCardBill(
        subject: subject,
        station: station,
        amount: amount,
      ),
    );
    return CampusCardBill(
      id: id.isNotEmpty
          ? id
          : '${time.toIso8601String()}|$subject|$amount|$station',
      time: time,
      subject: subject,
      amount: amount,
      fee: _asDouble(json['fee']),
      balanceAfter: _asDouble(json['balanceAfter']),
      station: station,
      category: category,
    );
  }
}

/// 校园卡账户概览（来源：`ecard.neu.edu.cn/selfsearch/User/baseinfo.aspx`）。
@immutable
class CampusCardAccountOverview {
  const CampusCardAccountOverview({
    this.balance,
    this.subsidy,
    this.status = '正常',
    this.viaWebVpn = false,
  });

  final double? balance;
  final double? subsidy;
  final String status;
  final bool viaWebVpn;

  Map<String, dynamic> toJson() => <String, dynamic>{
    if (balance != null) 'balance': balance,
    if (subsidy != null) 'subsidy': subsidy,
    'status': status,
    'viaWebVpn': viaWebVpn,
  };

  static CampusCardAccountOverview? fromJson(Map<String, dynamic> json) {
    final balance = _asDouble(json['balance']);
    final subsidy = _asDouble(json['subsidy']);
    final status = (json['status'] ?? '正常').toString().trim();
    return CampusCardAccountOverview(
      balance: balance,
      subsidy: subsidy,
      status: status.isEmpty ? '正常' : status,
      viaWebVpn: json['viaWebVpn'] == true,
    );
  }
}

/// 按日期分组的流水视图模型。
@immutable
class CampusCardDayGroup {
  const CampusCardDayGroup({
    required this.dateKey,
    required this.date,
    required this.dayExpense,
    required this.dayIncome,
    required this.items,
  });

  final String dateKey;
  final DateTime date;
  final double dayExpense;
  final double dayIncome;
  final List<CampusCardBill> items;
}

/// 单月校园卡消费流水快照。
@immutable
class CampusCardMonthBills {
  const CampusCardMonthBills({
    required this.year,
    required this.month,
    required this.bills,
    this.truncated = false,
    required this.fetchedAt,
    this.viaWebVpn = false,
    this.accountOverview,
  });

  final int year;
  final int month;
  final List<CampusCardBill> bills;
  final bool truncated;
  final DateTime fetchedAt;
  final bool viaWebVpn;
  final CampusCardAccountOverview? accountOverview;

  String get monthKey =>
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}';

  double get totalExpense => bills
      .where((b) => b.isExpense)
      .fold<double>(0, (sum, b) => sum + b.absAmount);

  double get totalIncome => bills
      .where((b) => b.isIncome)
      .fold<double>(0, (sum, b) => sum + b.amount);

  int get expenseCount => bills.where((b) => b.isExpense).length;

  double todayExpense(DateTime now) => bills
      .where(
        (b) =>
            b.isExpense &&
            b.time.year == now.year &&
            b.time.month == now.month &&
            b.time.day == now.day,
      )
      .fold<double>(0, (sum, b) => sum + b.absAmount);

  /// 支出分类合计（按支出额降序）。
  Map<CampusCardBillCategory, double> get categoryExpenses {
    final totals = <CampusCardBillCategory, double>{};
    for (final bill in bills) {
      if (!bill.isExpense) continue;
      totals[bill.category] = (totals[bill.category] ?? 0) + bill.absAmount;
    }
    final entries = totals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return <CampusCardBillCategory, double>{
      for (final entry in entries)
        if (entry.value > 0) entry.key: entry.value,
    };
  }

  List<CampusCardDayGroup> get groupedByDate => groupBillsByDate(bills);

  static List<CampusCardDayGroup> groupBillsByDate(
    Iterable<CampusCardBill> source,
  ) {
    final byDate = <String, List<CampusCardBill>>{};
    for (final bill in source) {
      byDate.putIfAbsent(bill.dateKey, () => <CampusCardBill>[]).add(bill);
    }
    final keys = byDate.keys.toList()..sort((a, b) => b.compareTo(a));
    return <CampusCardDayGroup>[
      for (final key in keys)
        () {
          final items = byDate[key]!
            ..sort((a, b) => b.time.compareTo(a.time));
          final expense = items
              .where((b) => b.isExpense)
              .fold<double>(0, (sum, b) => sum + b.absAmount);
          final income = items
              .where((b) => b.isIncome)
              .fold<double>(0, (sum, b) => sum + b.amount);
          final first = items.first.time;
          return CampusCardDayGroup(
            dateKey: key,
            date: DateTime(first.year, first.month, first.day),
            dayExpense: expense,
            dayIncome: income,
            items: items,
          );
        }(),
    ];
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'year': year,
    'month': month,
    'bills': bills.map((b) => b.toJson()).toList(growable: false),
    'truncated': truncated,
    'fetchedAt': fetchedAt.toIso8601String(),
    'viaWebVpn': viaWebVpn,
    if (accountOverview != null) 'accountOverview': accountOverview!.toJson(),
  };

  static CampusCardMonthBills? fromJson(Map<String, dynamic> json) {
    final year = _asInt(json['year']);
    final month = _asInt(json['month']);
    if (year == null || month == null || month < 1 || month > 12) return null;
    final rawBills = json['bills'];
    final bills = <CampusCardBill>[];
    if (rawBills is List) {
      for (final item in rawBills) {
        if (item is Map) {
          final parsed = CampusCardBill.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (parsed != null) bills.add(parsed);
        }
      }
    }
    bills.sort((a, b) => b.time.compareTo(a.time));
    final overviewRaw = json['accountOverview'];
    return CampusCardMonthBills(
      year: year,
      month: month,
      bills: bills,
      truncated: json['truncated'] == true,
      fetchedAt:
          DateTime.tryParse((json['fetchedAt'] ?? '').toString()) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      viaWebVpn: json['viaWebVpn'] == true,
      accountOverview: overviewRaw is Map
          ? CampusCardAccountOverview.fromJson(
              Map<String, dynamic>.from(overviewRaw),
            )
          : null,
    );
  }
}

double? _asDouble(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) {
    final cleaned = value.trim().replaceAll(',', '');
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned);
  }
  return null;
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}
