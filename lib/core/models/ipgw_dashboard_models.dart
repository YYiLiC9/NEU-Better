import 'package:flutter/foundation.dart';

/// `:8800` 自助服务账户基础信息。
@immutable
class IpgwBasicInfo {
  const IpgwBasicInfo({required this.username, required this.name});

  final String username;
  final String name;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'username': username,
    'name': name,
  };

  factory IpgwBasicInfo.fromJson(Map<String, dynamic> json) => IpgwBasicInfo(
    username: json['username'] as String? ?? '',
    name: json['name'] as String? ?? '',
  );
}

/// `:8800` 自助服务套餐与余额概况。
@immutable
class IpgwPackageInfo {
  const IpgwPackageInfo({
    required this.usedTrafficBytes,
    required this.usedDurationSeconds,
    required this.packageCostYuan,
    required this.balanceYuan,
    required this.overdue,
  });

  final int usedTrafficBytes;
  final int usedDurationSeconds;
  final double packageCostYuan;
  final double balanceYuan;
  final bool overdue;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'usedTrafficBytes': usedTrafficBytes,
    'usedDurationSeconds': usedDurationSeconds,
    'packageCostYuan': packageCostYuan,
    'balanceYuan': balanceYuan,
    'overdue': overdue,
  };

  factory IpgwPackageInfo.fromJson(Map<String, dynamic> json) {
    final balance = (json['balanceYuan'] as num?)?.toDouble() ?? 0.0;
    return IpgwPackageInfo(
      usedTrafficBytes: (json['usedTrafficBytes'] as num?)?.toInt() ?? 0,
      usedDurationSeconds: (json['usedDurationSeconds'] as num?)?.toInt() ?? 0,
      packageCostYuan: (json['packageCostYuan'] as num?)?.toDouble() ?? 0.0,
      balanceYuan: balance,
      overdue: json['overdue'] == true || balance < 0,
    );
  }
}

/// `:8800` 自助服务在线设备条目。
@immutable
class IpgwOnlineDevice {
  const IpgwOnlineDevice({
    required this.id,
    required this.ip,
    required this.startedAt,
    required this.location,
  });

  final String id;
  final String ip;
  final DateTime startedAt;
  final String location;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'ip': ip,
    'startedAt': startedAt.toIso8601String(),
    'location': location,
  };

  factory IpgwOnlineDevice.fromJson(Map<String, dynamic> json) =>
      IpgwOnlineDevice(
        id: json['id'] as String? ?? '',
        ip: json['ip'] as String? ?? '',
        startedAt:
            DateTime.tryParse(json['startedAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        location: json['location'] as String? ?? '',
      );
}

/// `:8800/home` 首页快照。注意：[csrfToken] 仅驻留内存，绝不落盘缓存。
@immutable
class IpgwHomeSnapshot {
  const IpgwHomeSnapshot({
    this.csrfToken,
    required this.basic,
    required this.package,
    required this.devices,
    required this.fetchedAt,
  });

  final String? csrfToken;
  final IpgwBasicInfo basic;
  final IpgwPackageInfo package;
  final List<IpgwOnlineDevice> devices;
  final DateTime fetchedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'basic': basic.toJson(),
    'package': package.toJson(),
    'devices': [for (final d in devices) d.toJson()],
    'fetchedAt': fetchedAt.toIso8601String(),
  };

  factory IpgwHomeSnapshot.fromJson(Map<String, dynamic> json) {
    final rawDevices = json['devices'];
    return IpgwHomeSnapshot(
      basic: IpgwBasicInfo.fromJson(
        Map<String, dynamic>.from(json['basic'] as Map? ?? const {}),
      ),
      package: IpgwPackageInfo.fromJson(
        Map<String, dynamic>.from(json['package'] as Map? ?? const {}),
      ),
      devices: rawDevices is List
          ? [
              for (final item in rawDevices)
                if (item is Map)
                  IpgwOnlineDevice.fromJson(Map<String, dynamic>.from(item)),
            ]
          : const <IpgwOnlineDevice>[],
      fetchedAt:
          DateTime.tryParse(json['fetchedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// `:8800/statistic/index` 按天流量采样（日期为 `YYYY-MM-DD`，十进制精确字节数）。
@immutable
class IpgwDailyTraffic {
  const IpgwDailyTraffic({required this.date, required this.trafficBytes});

  final String date;
  final int trafficBytes;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'date': date,
    'trafficBytes': trafficBytes,
  };

  factory IpgwDailyTraffic.fromJson(Map<String, dynamic> json) =>
      IpgwDailyTraffic(
        date: json['date'] as String? ?? '',
        trafficBytes: (json['trafficBytes'] as num?)?.toInt() ?? 0,
      );
}

/// `:8800/log/detail` 上网明细记录。
@immutable
class IpgwUsageRecord {
  const IpgwUsageRecord({
    required this.startedAt,
    required this.endedAt,
    required this.ip,
    required this.trafficBytes,
    required this.durationSeconds,
  });

  final DateTime startedAt;
  final DateTime endedAt;
  final String ip;
  final int trafficBytes;
  final int durationSeconds;
}

/// `:8800/log/check-out` 结算账单记录。
@immutable
class IpgwBillRecord {
  const IpgwBillRecord({
    required this.id,
    required this.costYuan,
    required this.trafficBytes,
    required this.durationSeconds,
    required this.date,
  });

  final String id;
  final double costYuan;
  final int trafficBytes;
  final int durationSeconds;
  final String date;
}

/// `:8800/log/pay` 缴费记录。
@immutable
class IpgwRechargeRecord {
  const IpgwRechargeRecord({
    required this.id,
    required this.amountYuan,
    required this.paidAt,
  });

  final String id;
  final double amountYuan;
  final DateTime paidAt;
}

/// 按账号持久化的 `:8800` 缓存数据。
@immutable
class IpgwDashboardCacheData {
  const IpgwDashboardCacheData({
    this.home,
    this.dailyTraffic = const <IpgwDailyTraffic>[],
    required this.updatedAt,
  });

  final IpgwHomeSnapshot? home;
  final List<IpgwDailyTraffic> dailyTraffic;
  final DateTime updatedAt;

  IpgwDashboardCacheData copyWith({
    IpgwHomeSnapshot? home,
    List<IpgwDailyTraffic>? dailyTraffic,
    DateTime? updatedAt,
  }) => IpgwDashboardCacheData(
    home: home ?? this.home,
    dailyTraffic: dailyTraffic ?? this.dailyTraffic,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    if (home != null) 'home': home!.toJson(),
    'dailyTraffic': [for (final d in dailyTraffic) d.toJson()],
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory IpgwDashboardCacheData.fromJson(Map<String, dynamic> json) {
    final rawHome = json['home'];
    final rawDaily = json['dailyTraffic'];
    return IpgwDashboardCacheData(
      home: rawHome is Map
          ? IpgwHomeSnapshot.fromJson(Map<String, dynamic>.from(rawHome))
          : null,
      dailyTraffic: rawDaily is List
          ? [
              for (final item in rawDaily)
                if (item is Map)
                  IpgwDailyTraffic.fromJson(Map<String, dynamic>.from(item)),
            ]
          : const <IpgwDailyTraffic>[],
      updatedAt:
          DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}
