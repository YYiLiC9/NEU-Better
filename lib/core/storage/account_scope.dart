import 'dart:io';

/// 当前账号作用域：所有「用户数据」持久化文件都带上当前学号，
/// 避免同机多账号（如本科/研究生账号）互相串数据。
///
/// 账号 id 由登录态维护；未登录时退化为 `guest`。
/// 注意：登录凭据 / 会话等「用于恢复登录身份」的文件不使用本作用域。
class AccountScope {
  AccountScope._();

  static String _id = '';

  static String get id => _id;

  /// 设置当前账号（学号或任一稳定学生 id）。传入空则视为 guest。
  static void setAccount(String? studentId) {
    _id = _sanitize(studentId);
  }

  static void clear() {
    _id = '';
  }

  static String _sanitize(String? studentId) {
    final text = (studentId ?? '').trim().replaceAll(
      RegExp(r'[^0-9A-Za-z_-]'),
      '_',
    );
    return text.isEmpty ? 'guest' : text;
  }

  /// 把 `timetable.json` 变成 `timetable_<id>.json`。
  static String scopedName(String fileName, {String? account}) {
    final scope = account == null ? id : _sanitize(account);
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0) {
      return '${fileName}_$scope';
    }
    return '${fileName.substring(0, dot)}_$scope${fileName.substring(dot)}';
  }

  /// 数据目录候选顺序（写时逐个尝试；读时同样顺序）。
  ///
  /// - Android：应用私有 `files/NEU Better` 优先，确保覆盖安装后数据保留；
  /// - 测试宿主环境：回退至临时目录与工作目录。
  static List<String> get _dirs {
    final sep = Platform.pathSeparator;
    if (Platform.isAndroid) {
      return <String>[
        '${Directory.systemTemp.parent.path}${sep}files${sep}NEU Better',
        '${Directory.systemTemp.path}${sep}NEU Better',
      ];
    }
    return <String>[
      '${Directory.systemTemp.path}${sep}NEU Better',
      '${Directory.current.path}${sep}data',
    ];
  }

  static List<File> scopedFiles(String fileName, {String? account}) {
    final sep = Platform.pathSeparator;
    final name = scopedName(fileName, account: account);
    return [for (final dir in _dirs) File('$dir$sep$name')];
  }

  static List<File> legacyFiles(String fileName) {
    final sep = Platform.pathSeparator;
    return [for (final dir in _dirs) File('$dir$sep$fileName')];
  }
}
